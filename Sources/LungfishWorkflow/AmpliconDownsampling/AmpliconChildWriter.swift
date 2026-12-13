// AmpliconChildWriter.swift - Writes the kept reads, amplicons.tsv, kept-ids.txt and the child's manifest
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

/// One row of `amplicons.tsv`.
public struct AmpliconGroupRow: Sendable, Equatable {
    /// The 1-based group number, or `unassigned`.
    public let group: String
    /// The centroid label or BED amplicon name.
    public let name: String
    public let counts: AmpliconGroupCount
    public let result: String
}

/// What the writer wrote.
struct AmpliconWrittenReads {
    var members: [URL] = []
    var keptIDs: [String] = []
    var reads = 0
    var bases: Int64 = 0
    var minLength = Int.max
    var maxLength = 0
}

/// Plain or gzip output of FASTQ records, buffered.
final class AmpliconReadsSink {
    private let gzip: GzipFileSink?
    private let handle: FileHandle
    private var buffer: [UInt8] = []

    init(url: URL, gzip: Bool) throws {
        if gzip {
            let sink = try GzipFileSink(destination: url)
            self.gzip = sink
            handle = sink.writeHandle
        } else {
            FileManager.default.createFile(atPath: url.path, contents: nil)
            self.gzip = nil
            handle = try FileHandle(forWritingTo: url)
        }
        buffer.reserveCapacity(1 << 20)
    }

    func write(_ record: AmpliconFASTQRecord) throws {
        buffer.append(UInt8(ascii: "@"))
        buffer.append(contentsOf: record.header)
        buffer.append(0x0A)
        buffer.append(contentsOf: record.sequence)
        buffer.append(contentsOf: [0x0A, UInt8(ascii: "+"), 0x0A])
        buffer.append(contentsOf: record.quality)
        buffer.append(0x0A)
        if buffer.count >= 1 << 20 { try flush() }
    }

    private func flush() throws {
        guard !buffer.isEmpty else { return }
        try handle.write(contentsOf: buffer)
        buffer.removeAll(keepingCapacity: true)
    }

    func finish() throws {
        try flush()
        if let gzip { try gzip.finish() } else { try handle.close() }
    }

    func abort() {
        if let gzip { gzip.abort() } else { try? handle.close() }
    }
}

/// Writes the child (Q-S5): the kept records in the parent's order and layout, gzip when the parent is gzip, then the
/// members and the manifest.
enum AmpliconChildWriter {

    /// The reads members' file names, the parent's own names.
    static func readNames(_ reads: AmpliconDownsampleInput.Reads) -> [String] {
        switch reads {
        case .single(let url):
            return [url.lastPathComponent]
        case .paired(let r1, let r2):
            if r1.lastPathComponent != r2.lastPathComponent { return [r1.lastPathComponent, r2.lastPathComponent] }
            let suffix = r1.pathExtension.lowercased() == "gz" ? ".fastq.gz" : ".fastq"
            return ["R1" + suffix, "R2" + suffix]
        }
    }

    /// Writes the kept records and, when `assignments` is given, a unit and group row for every unit.
    static func writeReads(reads: AmpliconDownsampleInput.Reads, layout: AmpliconReadLayout, kept: [Bool], gzip: Bool,
                           child: URL, assignments: URL?, groupLabel: (Int) -> String) throws -> AmpliconWrittenReads {
        var written = AmpliconWrittenReads()
        let names = readNames(reads)
        written.members = names.map { child.appendingPathComponent($0) }
        let sinks = try written.members.map { try AmpliconReadsSink(url: $0, gzip: gzip) }
        let table = try assignments.map { url -> AmpliconByteWriter in
            let writer = try AmpliconByteWriter(url: url)
            try writer.append(Array("unit_id\tgroup\n".utf8))
            return writer
        }
        var unit = 0
        func note(_ records: [AmpliconFASTQRecord], id: String) throws {
            try AmpliconUnitReader.checkCancelled(every: unit)
            defer { unit += 1 }
            try table?.append(Array("\(id)\t\(groupLabel(unit))\n".utf8))
            guard unit < kept.count, kept[unit] else { return }
            written.keptIDs.append(id)
            for (offset, record) in records.enumerated() {
                try sinks[min(offset, sinks.count - 1)].write(record)
                written.reads += 1
                written.bases += Int64(record.sequence.count)
                written.minLength = min(written.minLength, record.sequence.count)
                written.maxLength = max(written.maxLength, record.sequence.count)
            }
        }
        do {
            switch reads {
            case .paired(let r1URL, let r2URL):
                let r1 = try AmpliconFASTQRecordReader(url: r1URL)
                let r2 = try AmpliconFASTQRecordReader(url: r2URL)
                while let first = try r1.next(), let second = try r2.next() {
                    try note([first, second], id: AmpliconUnitID.pairUnitID(first.headerString, second.headerString) ?? "")
                }
            case .single(let url):
                let reader = try AmpliconFASTQRecordReader(url: url)
                while let first = try reader.next() {
                    if layout == .interleaved, let second = try reader.next() {
                        try note([first, second], id: AmpliconUnitID.pairUnitID(first.headerString, second.headerString) ?? "")
                    } else {
                        try note([first], id: AmpliconUnitID.singleUnitID(first.headerString))
                    }
                }
            }
            for sink in sinks { try sink.finish() }
            try table?.close()
        } catch {
            sinks.forEach { $0.abort() }
            throw error
        }
        written.keptIDs.sort { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }
        if written.reads == 0 { written.minLength = 0 }
        return written
    }

    /// `amplicons.tsv`: one row per group, `unassigned` last, with no prose line (R2-UX OB2).
    static func writeAmpliconsTable(_ rows: [AmpliconGroupRow], unit: FASTQAmpliconDownsampleParameters.Unit, to url: URL) throws {
        var text = "group\tunit\tname\tunits_in\tdropped_by_quality\tdropped_by_length\ttopped_up\tkept\tresult\n"
        for row in rows {
            let c = row.counts
            text += "\(row.group)\t\(unit.rawValue)\t\(row.name)\t\(c.unitsIn)\t\(c.droppedByQuality)\t\(c.droppedByLength)\t"
                + "\(c.toppedUp)\t\(c.kept)\t\(row.result)\n"
        }
        try Data(text.utf8).write(to: url)
    }

    /// `kept-ids.txt`: the kept unit IDs in byte order, so the file does not depend on the input order.
    static func writeKeptIDs(_ ids: [String], to url: URL) throws {
        var text = ids.joined(separator: "\n")
        if !ids.isEmpty { text += "\n" }
        try Data(text.utf8).write(to: url)
    }

    /// The child's manifest, written last so a child without one is never taken for a finished run.
    ///
    /// Each bundle path is project-relative (`@/...`) when the child sits in a project, as the demultiplex writers store
    /// it, so it survives the App's move of the child into `derivatives/`. A child outside a project climbs with `..`
    /// through ``RNASeqResultWriter/parentPointer(from:to:)``, the module's existing helper that does so on
    /// ``CanonicalFilePath``, because `@/` resolves only from a child that sits in a project, and the lane keeps no path
    /// helper of its own (path-helpers ratchet, land-L1 Finding 1). A derived parent's root is resolved through
    /// ``FASTQBundle/resolveBundle(relativePath:from:)``, which reads both the `@/` and the `../` form (review L1b, B1).
    static func writeManifest(child: URL, parent: URL, reads: AmpliconDownsampleInput.Reads, layout: AmpliconReadLayout,
                              members: [URL], operation: FASTQDerivativeOperation, written: AmpliconWrittenReads) throws {
        let inProject = FASTQBundle.findProjectRoot(from: child) != nil
        func pointer(to target: URL) -> String {
            (inProject ? FASTQBundle.projectRelativePath(for: target, from: child) : nil)
                ?? RNASeqResultWriter.parentPointer(from: child, to: target)
        }
        let parentPath = pointer(to: parent)
        let parentManifest = FASTQBundle.loadDerivedManifest(in: parent)
        let rootPath: String
        let rootFilename: String
        if let parentManifest {
            let root = FASTQBundle.resolveBundle(relativePath: parentManifest.rootBundleRelativePath, from: parent)
            rootPath = pointer(to: root)
            rootFilename = parentManifest.rootFASTQFilename
        } else {
            rootPath = parentPath
            rootFilename = reads.files[0].lastPathComponent
        }
        let payload: FASTQDerivativePayload = members.count == 2
            ? .fullPaired(r1Filename: members[0].lastPathComponent, r2Filename: members[1].lastPathComponent)
            : .full(fastqFilename: members[0].lastPathComponent)
        let pairing: IngestionMetadata.PairingMode = switch layout {
        case .single: .singleEnd
        case .interleaved: .interleaved
        case .splitPaired: .pairedEnd
        }
        let statistics = FASTQDatasetStatistics(
            readCount: written.reads, baseCount: written.bases,
            meanReadLength: written.reads == 0 ? 0 : Double(written.bases) / Double(written.reads),
            minReadLength: written.minLength, maxReadLength: written.maxLength,
            medianReadLength: 0, n50ReadLength: 0,
            meanQuality: 0, q20Percentage: 0, q30Percentage: 0, gcContent: 0,
            readLengthHistogram: [:], qualityScoreHistogram: [:],
            perPositionQuality: []
        )
        let manifest = FASTQDerivedBundleManifest(
            name: child.deletingPathExtension().lastPathComponent,
            parentBundleRelativePath: parentPath,
            rootBundleRelativePath: rootPath,
            rootFASTQFilename: rootFilename,
            payload: payload,
            lineage: (parentManifest?.lineage ?? []) + [operation],
            operation: operation,
            cachedStatistics: statistics,
            pairingMode: pairing,
            sequenceFormat: .fastq
        )
        try FASTQBundle.saveDerivedManifest(manifest, in: child)
    }
}
