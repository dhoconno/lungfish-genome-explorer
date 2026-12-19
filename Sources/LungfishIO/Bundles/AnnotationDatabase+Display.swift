// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import SQLite3

/// These options affect the contents of a density plot. Detail rows remain unfiltered for hit testing.
public struct AnnotationDensityRequest: Hashable, Sendable {
    public let binCount: Int
    public let sequenceLength: Int
    public let types: Set<AnnotationType>?
    public let localKeys: Set<String>?
    public let hiddenTrackIDs: Set<String>
    public let filterText: String

    public init(
        binCount: Int, sequenceLength: Int, types: Set<AnnotationType>? = nil,
        localKeys: Set<String>? = nil, hiddenTrackIDs: Set<String> = [], filterText: String = ""
    ) {
        self.binCount = max(1, min(65_536, binCount))
        self.sequenceLength = sequenceLength
        self.types = types
        self.localKeys = localKeys
        self.hiddenTrackIDs = hiddenTrackIDs
        self.filterText = filterText.lowercased()
    }
}

public struct AnnotationDensityTrack: Sendable {
    public let id: String
    /// Visible database rows. A long feature can contribute to many bins but counts only once here.
    public let count: Int
    public let bins: [Int]
    public let dominant: [AnnotationType?]
}

public struct AnnotationDisplay: Sendable {
    /// Coverage is exact. A summary may only be reused for this viewport with the same request.
    public let region: GenomicRegion
    public let annotations: [SequenceAnnotation]
    public let density: [AnnotationDensityTrack]?
}

extension ReferenceBundle {
    /// First try detail rows including the pan buffer. If the buffer is too large, try the
    /// visible interval alone. A dense viewport requires a complete scan, with no row limit.
    public func annotationDisplay(
        trackIDs: [String], region: GenomicRegion, expandedRegion: GenomicRegion,
        request: AnnotationDensityRequest, detailLimit: Int = 50_000
    ) throws -> AnnotationDisplay {
        let tracks = try trackIDs.compactMap { id -> DisplaySource? in
            guard let track = annotationTrack(id: id) else { throw ReferenceBundleError.trackNotFound(id) }
            guard let path = track.databasePath else { return nil }
            let url = try memberURL(for: path, field: "annotations[\(id)].databasePath")
            let database = try AnnotationDatabase(url: url)
            let names = annotationQueryChromosomes(for: region.chromosome, database: database)
            return DisplaySource(id: id, database: database, names: names)
        }
        return try DisplaySource.load(tracks, region: region, expandedRegion: expandedRegion,
                                      request: request, detailLimit: max(0, detailLimit))
    }
}

struct DisplaySource {
    let id: String
    let database: AnnotationDatabase
    let names: [String]

    static func load(
        _ tracks: [Self], region: GenomicRegion, expandedRegion: GenomicRegion,
        request: AnnotationDensityRequest, detailLimit: Int
    ) throws -> AnnotationDisplay {
        let candidates = expandedRegion != region && expandedRegion.contains(region)
            ? [expandedRegion, region] : [region]
        // Count only up to the detail budget, without decoding qualifiers or sorting an entire chromosome.
        for scope in candidates {
            var remaining = detailLimit
            for track in tracks {
                remaining -= try track.database.displayCount(chromosomes: track.names, region: scope, limit: remaining)
                if remaining < 0 { break }
            }
            if remaining < 0 { continue }
            var details: [SequenceAnnotation] = []
            for track in tracks {
                try track.database.readDisplayRows(chromosomes: track.names, region: scope, trackID: track.id,
                                                   limit: detailLimit, into: &details)
            }
            return AnnotationDisplay(region: scope, annotations: details, density: nil)
        }

        var density: [AnnotationDensityTrack] = []
        for track in tracks where !request.hiddenTrackIDs.contains(track.id) {
            let summary = try track.database.annotationDensity(
                trackID: track.id, chromosomes: track.names, region: region, request: request
            )
            if summary.count > 0 { density.append(summary) }
        }
        return AnnotationDisplay(region: region, annotations: [], density: density)
    }
}

extension AnnotationDatabase {
    /// Read only the fields needed for the current mode. Each distinct chromosome name is
    /// queried once. Rows under different names are disjoint because chromosome is a scalar.
    private func scanDisplay(
        _ selection: String, chromosomes: [String], region: GenomicRegion, suffix: String = "",
        row: (OpaquePointer) throws -> Void
    ) throws {
        guard !region.isEmpty else { return }
        connectionLock.lock()
        defer { connectionLock.unlock() }
        guard let db else { throw AnnotationDatabaseError.queryFailed("Closed annotation database") }
        let sql = """
        SELECT \(selection) FROM annotations
        WHERE chromosome = ? AND end > ? AND start < ? \(suffix)
        """
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        func failure() -> AnnotationDatabaseError { .queryFailed(String(cString: sqlite3_errmsg(db))) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let stmt = statement else {
            throw failure()
        }
        var seen = Set<String>()
        for name in chromosomes where seen.insert(name).inserted {
            guard sqlite3_reset(stmt) == SQLITE_OK,
                  sqlite3_bind_text(stmt, 1, (name as NSString).utf8String, -1, annotationDatabaseSQLiteTransient) == SQLITE_OK,
                  sqlite3_bind_int64(stmt, 2, Int64(region.start)) == SQLITE_OK,
                  sqlite3_bind_int64(stmt, 3, Int64(region.end)) == SQLITE_OK else { throw failure() }
            var status = sqlite3_step(stmt)
            while status == SQLITE_ROW {
                try row(stmt)
                status = sqlite3_step(stmt)
            }
            guard status == SQLITE_DONE else { throw failure() }
        }
    }

    package func displayCount(chromosomes: [String], region: GenomicRegion, limit: Int) throws -> Int {
        var count = 0
        let budget = min(max(0, limit), Int.max - 1) + 1
        try scanDisplay("1", chromosomes: chromosomes, region: region, suffix: "LIMIT \(budget)") { _ in
            count += 1
        }
        return count
    }

    fileprivate func readDisplayRows(
        chromosomes: [String], region: GenomicRegion, trackID: String, limit: Int, into result: inout [SequenceAnnotation]
    ) throws {
        try scanDisplay(
            "rowid, name, type, chromosome, start, end, strand, attributes, block_count, block_sizes, block_starts, gene_name",
            chromosomes: chromosomes, region: region, suffix: "ORDER BY start ASC, end ASC, name COLLATE NOCASE ASC"
        ) { stmt in
            guard result.count < limit else {
                throw AnnotationDatabaseError.queryFailed("Annotations changed during loading. Reload the reference.")
            }
            result.append(Self.decodeRecord(stmt).toAnnotation(trackID: trackID))
        }
    }

    /// Histograms use a difference array per observed type. Memory scales with display width,
    /// not chromosome length, and a long gene contributes only two updates per row.
    public func annotationDensity(
        trackID: String, chromosomes: [String], region: GenomicRegion, request: AnnotationDensityRequest
    ) throws -> AnnotationDensityTrack {
        let width = request.binCount
        let span = Double(region.length)
        let containerCutoff = Int(Double(max(region.length, request.sequenceLength)) * 0.98)
        var deltas: [AnnotationType: [Int]] = [:]
        var count = 0
        let fields = "rowid, type, start, end" + (request.filterText.isEmpty ? "" : ", name")
        if !request.hiddenTrackIDs.contains(trackID) {
            try scanDisplay(fields, chromosomes: chromosomes, region: region) { stmt in
                let typeName = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
                let type = AnnotationDatabaseRecord.annotationType(forStoredType: typeName).type
                if let types = request.types, !types.contains(type) { return }
                if let keys = request.localKeys, !keys.contains("\(trackID):\(sqlite3_column_int64(stmt, 0))") { return }
                if !request.filterText.isEmpty {
                    let name = sqlite3_column_text(stmt, 4).map { String(cString: $0) } ?? ""
                    guard name.lowercased().contains(request.filterText) else { return }
                }
                let start = max(0, Int(sqlite3_column_int64(stmt, 2)))
                let end = Int(sqlite3_column_int64(stmt, 3))
                guard end > start, type != .region || end - start < containerCutoff else { return }
                // Half-open intervals ending exactly on a boundary never enter the next bin.
                let left = max(start, region.start) - region.start
                let right = min(end, region.end) - region.start
                let lo = min(width - 1, Int(Double(left) * Double(width) / span))
                let hi = min(width, Int(ceil(Double(right) * Double(width) / span)))
                deltas[type, default: Array(repeating: 0, count: width + 1)][lo] += 1
                deltas[type, default: Array(repeating: 0, count: width + 1)][hi] -= 1
                count += 1
            }
        }

        var bins = Array(repeating: 0, count: width)
        var peak = bins
        var dominant = [AnnotationType?](repeating: nil, count: width)
        for type in AnnotationType.allCases {
            guard let diff = deltas[type] else { continue }
            var running = 0
            for i in bins.indices {
                running += diff[i]
                bins[i] += running
                if running > peak[i] {
                    peak[i] = running
                    dominant[i] = type
                }
            }
        }
        return AnnotationDensityTrack(id: trackID, count: count, bins: bins, dominant: dominant)
    }
}
