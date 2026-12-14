// AmpliconChildWriter.swift - Writes the kept reads, amplicons.tsv, kept-ids.txt and the child's manifest
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import CryptoKit
import Foundation
import LungfishIO

/// One row of `amplicons.tsv`.
public struct AmpliconGroupRow: Sendable, Equatable {
    /// The 1-based group number, or `unassigned`.
    public let group: String
    /// The BED amplicon name.
    public let name: String
    public let counts: AmpliconGroupCount
    public let result: String
}

/// What the writer wrote.
struct AmpliconWrittenReads {
    var members: [URL] = []
    /// The SHA-256 of each reads member's bytes on disk, by file name.
    var checksums: [String: String] = [:]
    var keptIDs: [String] = []
    var reads = 0
    var bases: Int64 = 0
    var minLength = Int.max
    var maxLength = 0
}

/// Plain or gzip output of FASTQ records, buffered. ``finish()`` syncs the member to disk and returns the SHA-256 of
/// its bytes. A plain member is hashed as it is written. A gzip member's bytes are gzip's, written by gzip itself, so
/// they are read back once after gzip ends.
final class AmpliconReadsSink {
    private let url: URL
    private let gzip: GzipFileSink?
    private let handle: FileHandle
    private var buffer: [UInt8] = []
    private var hasher: SHA256?

    init(url: URL, gzip: Bool) throws {
        self.url = url
        if gzip {
            let sink = try GzipFileSink(destination: url)
            self.gzip = sink
            handle = sink.writeHandle
        } else {
            FileManager.default.createFile(atPath: url.path, contents: nil)
            self.gzip = nil
            handle = try FileHandle(forWritingTo: url)
            hasher = SHA256()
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
        hasher?.update(data: buffer)
        buffer.removeAll(keepingCapacity: true)
    }

    /// Ends the member, syncs it to disk and returns the SHA-256 of its bytes on disk.
    func finish() throws -> String {
        try flush()
        if let gzip { try gzip.finish() } else { try handle.close() }
        try AmpliconChildWriter.syncToDisk(url)
        if let hasher { return hasher.finalize().map { String(format: "%02x", $0) }.joined() }
        return try PayloadChecksum.sha256Hex(fileAt: url)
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
            for (sink, member) in zip(sinks, written.members) {
                written.checksums[member.lastPathComponent] = try sink.finish()
            }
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

    /// Sees each member and folder the writer syncs, in order, so a test can tell that the reads reach the disk before
    /// the manifest is published.
    @TaskLocal static var syncProbe: (@Sendable (URL) -> Void)?

    /// Writes the bytes of the member at `url` through to the disk.
    static func syncToDisk(_ url: URL) throws {
        let descriptor = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else {
            throw AmpliconDownsampleError.failed("Could not open \(url.lastPathComponent) to save it to disk.")
        }
        defer { close(descriptor) }
        guard fsync(descriptor) == 0 else {
            throw AmpliconDownsampleError.failed("Could not save \(url.lastPathComponent) to disk.")
        }
        syncProbe?(url)
    }

    /// Writes the entries of the child folder through to the disk, then flushes the drive (`F_FULLFSYNC`, or `fsync` on
    /// a volume that refuses it), so every synced member is on stable storage before the manifest's name exists.
    static func flushFolder(_ folder: URL) throws {
        let descriptor = open(folder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else {
            throw AmpliconDownsampleError.failed("Could not open \(folder.lastPathComponent) to save it to disk.")
        }
        defer { close(descriptor) }
        if fcntl(descriptor, F_FULLFSYNC) != 0, fsync(descriptor) != 0 {
            throw AmpliconDownsampleError.failed("Could not save \(folder.lastPathComponent) to disk.")
        }
        syncProbe?(folder)
    }

    /// The child's manifest, published last and durably: the reads members are synced as they end
    /// (``AmpliconReadsSink/finish()``), the child folder is flushed, and then ``FASTQBundle/publishDerivedManifest(_:in:)``
    /// publishes the manifest. A child without a manifest is never taken for a finished run, and after a crash a child
    /// with one has its reads on disk.
    ///
    /// The parent path is project-relative (`@/...`) when the child sits in a project, as the demultiplex writers store
    /// it, so it survives the App's move of the child into `derivatives/`. A child outside a project climbs with `..`
    /// through ``RNASeqResultWriter/parentPointer(from:to:)``, the module's existing helper that does so on
    /// ``CanonicalFilePath``, because `@/` resolves only from a child that sits in a project (path-helpers ratchet,
    /// land-L1 Finding 1). The root follows the one root rule, ``FASTQDerivedPayloadRoot/fullChildRoot(of:)``: the child
    /// holds its reads, so it is its own root (`"."`) with its first member, whatever the parent's root is. The lineage
    /// is the parent's lineage plus the downsample. `payloadChecksums` holds each reads member's SHA-256, and the state
    /// names the first member's.
    static func writeManifest(child: URL, parent: URL, layout: AmpliconReadLayout,
                              operation: FASTQDerivativeOperation, written: AmpliconWrittenReads) throws {
        let members = written.members
        let parentPath = (FASTQBundle.findProjectRoot(from: child) != nil
            ? FASTQBundle.projectRelativePath(for: parent, from: child) : nil)
            ?? RNASeqResultWriter.parentPointer(from: child, to: parent)
        let payload: FASTQDerivativePayload = members.count == 2
            ? .fullPaired(r1Filename: members[0].lastPathComponent, r2Filename: members[1].lastPathComponent)
            : .full(fastqFilename: members[0].lastPathComponent)
        let root = FASTQDerivedPayloadRoot.fullChildRoot(of: payload)
            ?? (FASTQDerivedPayloadRoot.selfRootPath, members[0].lastPathComponent)
        let names = Set(members.map(\.lastPathComponent))
        let checksums = written.checksums.filter { names.contains($0.key) }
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
            rootBundleRelativePath: root.relativePath,
            rootFASTQFilename: root.rootFASTQFilename,
            payload: payload,
            lineage: (FASTQBundle.loadDerivedManifest(in: parent)?.lineage ?? []) + [operation],
            operation: operation,
            cachedStatistics: statistics,
            pairingMode: pairing,
            sequenceFormat: .fastq,
            payloadChecksums: PayloadChecksum(checksums: checksums),
            materializationState: checksums[root.rootFASTQFilename].map { .materialized(checksum: $0) }
        )
        try flushFolder(child)
        try FASTQBundle.publishDerivedManifest(manifest, in: child)
    }
}
