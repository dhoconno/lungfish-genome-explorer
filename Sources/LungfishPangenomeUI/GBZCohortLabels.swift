// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

/// Annotation evidence on each assembly's own contigs. A missing key means the
/// comparison could not be made. An empty array means the query found no match.
struct GBZCohortLabels: Sendable {
    struct Label: Sendable {
        let name: String
        let contig: String
        let range: ClosedRange<Int>
        let hints: [String]
        let related: Bool
    }

    struct Consensus: Sendable {
        var candidates = Set<String>()
        var count = 0
        var group: String {
            guard count > 0 else { return "No candidates" }
            return candidates.isEmpty ? "Conflicting" : candidates.sorted().joined(separator: " / ")
        }

        mutating func add(_ values: String) {
            let hints = Set(values.split(separator: ",").map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }.filter { !$0.isEmpty && $0 != "." })
            guard !hints.isEmpty else { return }
            candidates = count == 0 ? hints : candidates.intersection(hints)
            count += 1
        }
    }

    let summaries: [String: Consensus]
    let byReference: [String: [Label]]

    struct Sources: Equatable, Sendable {
        let active: GBZGeneSource?
        let available: [GBZGeneSource]
        let bundle: GBZAnnotationBundle?
        let revision: UUID

        @MainActor init(_ genes: GBZGenes) {
            active = genes.source
            available = genes.sources
            bundle = genes.bundle
            revision = genes.refreshID
        }
    }

    @concurrent static func load(
        sources: Sources, tracks: [PanGBZ.Track], feature: GBZGeneHit
    ) async throws -> Self {
        try Task.checkCancellation()
        let match = Match(feature)
        var summaries = [String: Consensus]()
        let keys = feature.qualifiers.keys.filter { $0.hasPrefix("inferred_") && $0.hasSuffix("_groups") }
        var result = [String: [Label]]()
        let guides = Dictionary(grouping: tracks, by: \.reference)
        var resolved = try PangenomeAnnotations.comparisonSources(
            bundle: sources.bundle, active: sources.active, available: sources.available, references: Set(guides.keys))
        if let active = sources.active, !active.isEmbedded,
           PangenomeAnnotations.matches(source: active, reference: feature.track.reference) {
            resolved[feature.track.reference] = active
        }
        for (reference, sequences) in guides {
            try Task.checkCancellation()
            guard let source = resolved[reference] else { continue }
            do {
                let index = try await PangenomeAnnotations.index(
                    source: source, tracks: sequences, confirmed: false, onlyTrackID: feature.trackID)
                guard index.databases.count == 1, let database = index.databases.first?.db else { continue }
                result[reference] = try match.read(database, index: index)
                if match.gene, keys.count == 1, let key = keys.first {
                    summaries[reference] = try match.summary(database, tracks: index.tracks, key: key)
                }
            } catch {
                // A missing or unreadable track on one assembly must not turn
                // into negative evidence, or obscure results on other assemblies.
                try Task.checkCancellation()
            }
        }
        try Task.checkCancellation()
        return Self(summaries: summaries, byReference: result)
    }
}

private extension GBZCohortLabels {
    struct Locus: Hashable {
        let contig: String
        let range: ClosedRange<Int>
        let name: String
        let related: Bool
    }

    struct Match {
        let type: String
        let name: String
        let id: String
        let gene: Bool

        init(_ feature: GBZGeneHit) {
            type = feature.type
            gene = type.lowercased() == "gene"
            name = gene ? String(feature.name.prefix { $0 != "*" }) : feature.name
            id = feature.id
        }

        /// Return nil for an unrelated label. A shared prefix alone is never
        /// enough to merge a numbered paralog with the selected gene.
        func relationship(_ candidate: String, id candidateID: String) -> Bool? {
            if !gene {
                if valid(name), candidate == name { return false }
                if valid(id), candidateID == id { return false }
                return nil
            }
            guard valid(name) else { return nil }
            if candidate == name { return false }
            if candidate == name + "-like" || candidate.hasPrefix(name + "-like*") { return true }
            if candidate.hasPrefix(name + "*") { return candidate.hasSuffix("-like") }
            return nil
        }

        func valid(_ value: String) -> Bool {
            !value.isEmpty && value != "." && !value.utf8.contains(0)
        }

        // Compare only the same attribute on genes fully contained in this
        // assembly's indexed fragments. A capped scan never yields a call.
        func summary(_ db: AnnotationDatabase, tracks: [String: PanGBZ.Track], key: String) throws -> Consensus? {
            db.installExportQueryTimeout(seconds: 4, cancelCheck: { Task.isCancelled })
            defer { db.removeExportQueryTimeout() }
            var summary = Consensus()
            var remaining = 10_000
            for (name, track) in tracks {
                try Task.checkCancellation()
                let rows = try db.queryForTableExport(types: [type], chromosome: name,
                    regionStart: track.first - 1, regionEnd: track.last, limit: remaining + 1)
                guard rows.count <= remaining else { return nil }
                remaining -= rows.count
                for row in rows where row.type == type && row.chromosome == name &&
                    row.start >= track.first - 1 && row.end > row.start && row.end <= track.last {
                    guard let raw = row.attributes, let value = AnnotationDatabase.parseAttributes(raw)[key] else { continue }
                    summary.add(value)
                }
            }
            return summary
        }

        func read(_ db: AnnotationDatabase, index: GBZFeatureIndex) throws -> [Label]? {
            let tracks = index.tracks
            guard valid(type), valid(name) || (!gene && valid(id)) else { return nil }
            db.installExportQueryTimeout(seconds: 8, cancelCheck: { Task.isCancelled })
            defer { db.removeExportQueryTimeout() }

            var loci = [Locus: Set<String>]()
            // Some GTF identifiers only occur in exon_id, transcript_id or
            // protein_id. Recheck each candidate using the drawer's identity.
            func collect(_ rows: [AnnotationDatabaseRecord]) throws {
                for (offset, row) in rows.enumerated() {
                    if offset.isMultiple(of: 64) { try Task.checkCancellation() }
                    guard row.type == type, let track = tracks[row.chromosome],
                          let range = index.guideRange(chromosome: row.chromosome, start: row.start, end: row.end)
                    else { continue }
                    if !gene, row.name != name, row.name != id {
                        guard valid(id), let raw = row.attributes, raw.contains(id) || raw.contains("%") else { continue }
                    }
                    let attributes = row.attributes.map(AnnotationDatabase.parseAttributes) ?? [:]
                    let (label, identifier) = PangenomeAnnotations.identity(row, attributes: attributes)
                    guard let related = relationship(label, id: identifier) else { continue }
                    let locus = Locus(contig: track.contig, range: range,
                                      name: label, related: related)
                    var hints = Set<String>()
                    // parseAttributes has already decoded percent escapes once.
                    for (key, value) in attributes where key.hasPrefix("inferred_") && key.hasSuffix("_groups") {
                        for part in value.split(separator: ",") {
                            let hint = part.trimmingCharacters(in: .whitespacesAndNewlines)
                            if valid(hint) { hints.insert(hint) }
                        }
                    }
                    loci[locus, default: []].formUnion(hints)
                }
            }

            // Bound memory while retaining all loci. A dense query splits on
            // the stored zero-based start, so an interval spanning two pages
            // is read only once. Never advertise a truncated result as complete.
            guard let end = tracks.values.map(\.last).max() else { return nil }
            let scope = Set(tracks.keys)
            let batch = 10_000
            var pending = [0..<end]
            while let region = pending.popLast() {
                try Task.checkCancellation()
                let rows = try db.queryForTableExport(
                    nameFilter: gene ? name : "", types: [type],
                    columnFilters: [
                        .init(key: "start", op: ">=", value: String(region.lowerBound)),
                        .init(key: "start", op: "<", value: String(region.upperBound))
                    ],
                    allowedChromosomes: scope, limit: batch + 1
                )
                if rows.count <= batch {
                    try collect(rows)
                } else {
                    guard region.count > 1 else { return nil }
                    let middle = region.lowerBound + region.count / 2
                    pending.append(middle..<region.upperBound)
                    pending.append(region.lowerBound..<middle)
                }
            }
            return loci.map { locus, hints in
                Label(name: locus.name, contig: locus.contig, range: locus.range,
                      hints: hints.sorted(), related: locus.related)
            }.sorted {
                if $0.contig != $1.contig { return $0.contig < $1.contig }
                if $0.range.lowerBound != $1.range.lowerBound { return $0.range.lowerBound < $1.range.lowerBound }
                if $0.range.upperBound != $1.range.upperBound { return $0.range.upperBound < $1.range.upperBound }
                return $0.name < $1.name
            }
        }
    }
}
