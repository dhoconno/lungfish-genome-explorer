// SPDX-License-Identifier: MIT
import CryptoKit
import Darwin
import Foundation
import LungfishCore

/// One aligned occurrence, including each return to a repeated node.
/// Offsets run along the oriented handle, zero based with an exclusive end.
package struct PanAlignedNode: Sendable, Hashable {
    package let handle: Int
    package let length: Int
    package let offsets: Range<Int>

    package init(handle: Int, length: Int, offsets: Range<Int>) {
        self.handle = handle
        self.length = length
        self.offsets = offsets
    }
}

/// Immutable, in-memory postings over a saved graph alignment. The query
/// name can be identical on both mates. Each mapped primary has its own ID
/// (position in reads), stable in GAF order regardless of viewer filters.
package final class PanPileupIndex: Sendable {
    package typealias Node = PanAlignedNode

    package struct Copy: Sendable, Hashable {
        package let sample: String
        package let phase: Int

        package init(sample: String, phase: Int) {
            self.sample = sample
            self.phase = phase
        }
    }

    package struct Read: Sendable {
        package let name: String
        package let mapq: Int
        package let reverse: Bool
        package let length: Int
        package let nodes: [Node]
        /// Indices into copies. Nil means unresolved, empty means no full match.
        package let compatible: [Int]?
        package let cs: String?

        package init(name: String, mapq: Int, reverse: Bool, length: Int, nodes: [Node],
                     compatible: [Int]?, cs: String?) {
            self.name = name
            self.mapq = mapq
            self.reverse = reverse
            self.length = length
            self.nodes = nodes
            self.compatible = compatible
            self.cs = cs
        }
    }

    let graphSHA256: String?
    let pileupGuide = PanPileupGuideCache()
    package let copies: [Copy]
    /// Compact results decode only the records touched by a viewport.
    package struct Reads: RandomAccessCollection, Sendable {
        let eager: [Read]
        let packed: PanPileupStorage?
        package var startIndex: Int { 0 }
        package var endIndex: Int { packed?.offsets.count ?? eager.count }
        package subscript(_ position: Int) -> Read { packed?.read(position) ?? eager[position] }
    }
    package let reads: Reads
    private let postings: [Int: [Int]]

    /// Node ID is handle >> 1. Each read occurs once even if both strands
    /// of the node were traversed. Projection must still examine all steps.
    package func candidates(nodeID: Int) -> [Int] { postings[nodeID] ?? [] }

    private init(copies: [Copy], reads: [Read], digest: String?, postings: [Int: [Int]],
                 packed: PanPileupStorage? = nil) {
        self.copies = copies
        self.reads = Reads(eager: reads, packed: packed)
        self.graphSHA256 = digest
        self.postings = postings
    }

    package convenience init(copies: [Copy], reads: [Read]) {
        var postings = [Int: [Int]]()
        for (id, read) in reads.enumerated() {
            Self.insert(read.nodes, id: id, into: &postings)
        }
        self.init(copies: copies, reads: reads, digest: nil, postings: postings)
    }

    private static func insert(_ nodes: [Node], id: Int, into postings: inout [Int: [Int]]) {
        for node in nodes {
            let key = node.handle >> 1
            if postings[key]?.last != id { postings[key, default: []].append(id) }
        }
    }

    /// Replay the same GBWT walk match used by the mapper. This also works
    /// on older results missing a receipt. No cache or sidecar is written.
    @concurrent package static func load(folder: URL, record: PanReadMappingRecord,
                                         archive: PanGBZ) async throws -> PanPileupIndex {
        try Task.checkCancellation()
        guard record.graphSHA256 == archive.index.digest,
              try PanReadMappingRecord.load(from: folder) == record else {
            throw PanError("The mapping or its graph has changed. Refresh Read Mapping.")
        }
        if record.pileupIndexed == false {
            throw PanError("This run exceeds the alignment viewer's limits. Map a smaller read set to view individual reads.")
        }
        let receipt = try PileupReceipt.read(folder)
        if record.pileupIndexed == true, receipt?.pileup == nil {
            throw PanError("Missing the saved graph alignment index checksum. Check the mapping receipt.")
        }
        let file = try openRegular(folder.appendingPathComponent("alignments.gaf"))
        defer { try? file.close() }
        var hash = SHA256()
        let matcher = try PanReadMatcher(graph: archive.graph)
        if let receipt, let packed = receipt.pileup {
            while try autoreleasepool(invoking: {
                try Task.checkCancellation()
                guard let bytes = try file.read(upToCount: 4 << 20), !bytes.isEmpty else { return false }
                hash.update(data: bytes)
                return true
            }) {}
            let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
            guard digest == receipt.gaf else { throw PanError("The graph alignments failed the saved checksum.") }
            let sidecar = try openRegular(folder.appendingPathComponent("pileup.bin"))
            defer { try? sidecar.close() }
            var postings = [Int: [Int]]()
            let storage = try PanPileupStorage.load(sidecar, sha256: packed, gaf: digest, record: record,
                                                    graph: archive.graph, matcher: matcher, postings: &postings)
            let copies = matcher.assemblies.map { Copy(sample: $0.sample, phase: $0.phase) }
            return PanPileupIndex(copies: copies, reads: [], digest: record.graphSHA256, postings: postings, packed: storage)
        }
        var totals = PanReadEvidence.Totals()
        totals.unmapped = record.omittedUnmapped ?? 0
        totals.alignments = totals.unmapped
        var reads = [Read]()
        var postings = [Int: [Int]]()
        // Allow for array growth, node buckets and postings as well as
        // variable-size labels, edit strings and compatibility lists.
        var remaining = 384 << 20
        try PanReadGAF.read(file, forPileup: true, observeBytes: { hash.update(data: $0) }) { row in
            if totals.alignments.isMultiple(of: 1024) { try Task.checkCancellation() }
            guard totals.alignments < record.summary.alignments else {
                throw PanError("More alignments than expected in this mapping.")
            }
            var matches: [Int]?
            if let detail = row.detail {
                var nodes = [Node]()
                matches = try matcher.match(row) { nodes = $0 }
                let ids = matches ?? []
                remaining -= 256 + nodes.count * 192 + ids.count * 16
                remaining -= detail.name.utf8.count + (detail.cs?.utf8.count ?? 0)
                guard remaining >= 0 else {
                    throw PanError("This mapping is too large for the in-memory alignment viewer. Try a smaller read set.")
                }
                for id in ids {
                    if ids.count == 1 { matcher.assemblies[id].exclusive += 1 }
                    else { matcher.assemblies[id].shared += 1 }
                }
                insert(nodes, id: reads.count, into: &postings)
                reads.append(Read(name: detail.name, mapq: detail.mapq, reverse: detail.reverse,
                                  length: detail.length, nodes: nodes, compatible: matches, cs: detail.cs))
            }
            totals.include(row, status: .init(record: row, matches: matches))
        }
        try Task.checkCancellation()
        if let receipt {
            let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
            guard digest == receipt.gaf else { throw PanError("The graph alignments failed the saved checksum.") }
        }
        guard totals.summary(matcher.assemblies.compactMap(\.summary)) == record.summary else {
            throw PanError("The graph alignments disagree with the saved mapping summary.")
        }
        let copies = matcher.assemblies.map { Copy(sample: $0.sample, phase: $0.phase) }
        return PanPileupIndex(copies: copies, reads: reads, digest: record.graphSHA256, postings: postings)
    }

    private static func openRegular(_ url: URL) throws -> FileHandle {
        let fd = Darwin.open(url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw PanError("Cannot open \(url.lastPathComponent). Check the mapping folder.") }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var metadata = stat()
        guard fstat(fd, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG else {
            throw PanError("Expected a regular file for \(url.lastPathComponent).")
        }
        return file
    }

    /// Only inspect output descriptors. A moved project remains valid and
    /// recorded paths never select the files to open.
    private struct PileupReceipt: Decodable {
        struct Output: Decodable {
            let path: String
            let checksumSHA256: String
        }
        let outputs: [Output]

        static func read(_ folder: URL) throws -> (gaf: String, pileup: String?)? {
            let url = folder.appendingPathComponent(BundleAttachmentFilenamePolicy.provenanceSidecarSuffix)
            var metadata = stat()
            if lstat(url.path, &metadata) != 0 && errno == ENOENT { return nil }
            let file = try PanPileupIndex.openRegular(url)
            defer { try? file.close() }
            guard let data = try file.read(upToCount: (32 << 20) + 1), data.count <= 32 << 20,
                  let receipt = try? JSONDecoder().decode(Self.self, from: data) else {
                throw PanError("Cannot verify the saved mapping receipt.")
            }
            let placements = receipt.outputs.filter { $0.path.hasSuffix("/alignments.gaf") || $0.path == "alignments.gaf" }
            guard placements.count == 1 else { throw PanError("Expected one GAF in the mapping receipt.") }
            let index = receipt.outputs.filter { $0.path.hasSuffix("/pileup.bin") || $0.path == "pileup.bin" }
            guard index.count <= 1 else { throw PanError("Duplicate pileup in the mapping receipt.") }
            return (placements[0].checksumSHA256, index.first?.checksumSHA256)
        }
    }
}
