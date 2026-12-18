// SPDX-License-Identifier: MIT

import Foundation
import Synchronization

/// The handle is twice the source node ID plus a reverse bit. Offset identifies
/// one visit within the GBWT record, not a base or a source path ordinal.
package struct GBZPosition: Codable, Hashable, Sendable {
    package let handle: Int
    package let offset: Int
    package init(handle: Int, offset: Int) {
        self.handle = handle
        self.offset = offset
    }
}

package struct GBZPath: Sendable {
    package let sample: String
    package let contig: String
    package let phase: Int
    package let start: Int
}

package struct GBZEdge: Sendable {
    package let handle: Int
    package let rank: Int
    package internal(set) var visits: Int
}

package struct GBZNode: Sendable {
    struct Run: Sendable {
        let start: Int
        let handle: Int
        let rank: Int
    }

    package let handle: Int
    package let visits: Int
    package var runs: Int { body.count }
    package let edges: [GBZEdge]
    let body: [Run]

    /// LF mapping, restricted to a single decoded node. Handle zero is the endmarker.
    package func next(_ offset: Int) throws -> GBZPosition? {
        guard (0..<visits).contains(offset), !body.isEmpty else { throw PanError("Invalid GBWT visit offset.") }
        var low = 0, high = body.count
        while low + 1 < high {
            let mid = (low + high) / 2
            if body[mid].start <= offset { low = mid } else { high = mid }
        }
        let run = body[low]
        if run.handle == 0 { return nil }
        return GBZPosition(handle: run.handle, offset: run.rank + (offset - run.start))
    }
}

package final class GBZGraph: Sendable {
    package let paths: [GBZPath]
    package let samples: [String]
    package let contigs: [String]
    package let references: [String]
    package let nodeCount: Int
    package let haplotypeCount: Int
    package let minNodeID: Int
    package let maxNodeID: Int
    /// One base per stored character, before expanding reverse complements.
    package var forwardBaseCount: Int { index.sequences.data.count }
    package let visitCount: Int

    private let reader: Mutex<GBZReader>
    var hasSamples: Bool { index.samples != nil }
    private let index: GBZIndex
    private let info: GBZInfo

    package convenience init(file: FileHandle, pages: [Data]? = nil) throws {
        let reader = try GBZReader(file, pages: pages)
        let (index, info) = try GBZIndex.load(reader)
        self.init(reader: reader, index: index, info: info)
    }

    private init(reader: sending GBZReader, index: GBZIndex, info: GBZInfo) {
        self.reader = Mutex(reader)
        self.index = index
        self.info = info
        paths = info.paths
        samples = info.samples
        contigs = info.contigs
        references = info.references
        nodeCount = info.nodes
        haplotypeCount = info.haplotypes
        minNodeID = (index.offset + 1) >> 1
        maxNodeID = (index.alphabet - 1) >> 1
        visitCount = info.visits
    }

    /// Independent 64 MiB positional cache, shared immutable indexes.
    package func cursor() throws -> GBZGraph {
        try reader.withLock { r in
            GBZGraph(reader: try r.clone(), index: index, info: info)
        }
    }

    /// Evidence uses the record and sample indexes and sequence lengths, never
    /// the packed DNA after the sequence index. On a random scan, repeatedly
    /// rereading and hashing the same MiB pages would dominate the lookup cost.
    func evidenceCursor() throws -> GBZGraph {
        let available = Int(ProcessInfo.processInfo.physicalMemory >> 23) // one eighth, in MiB
        let pages = min(4096, max(64, available), 1 + (index.sequences.data.address >> 20))
        return try reader.withLock { r in
            GBZGraph(reader: try r.clone(pageLimit: pages), index: index, info: info)
        }
    }

    package func node(_ handle: Int) throws -> GBZNode {
        if handle == 0 { return index.endmarker }
        return try reader.withLock { r in
            var code = try index.code(r, handle)
            return try code.decode(handle, offset: index.offset, alphabet: index.alphabet)
        }
    }

    package func sequence(_ handle: Int) throws -> String {
        try reader.withLock { r in
            let bytes = try index.sequences.decode(r, index.labelIndex(handle), limit: 64 << 20)
            guard bytes.allSatisfy({ GFADNA.complement[Int($0)] != 0 }) else { throw PanError("Invalid GBZ DNA.") }
            if handle & 1 == 0 { return String(decoding: bytes, as: UTF8.self) }
            return String(decoding: bytes.reversed().map { GFADNA.complement[Int($0)] }, as: UTF8.self)
        }
    }

    package func length(_ handle: Int) throws -> Int {
        try reader.withLock { r in try length(r, handle) }
    }

    private func length(_ r: GBZReader, _ handle: Int) throws -> Int {
        let seq = index.sequences
        return try seq.index.range(r, index.labelIndex(handle), end: seq.data.count).count
    }

    package func start(of pathIndex: Int, reverse: Bool = false) throws -> GBZPosition? {
        guard paths.indices.contains(pathIndex) else { throw PanError("Invalid GBWT path ID.") }
        return try index.endmarker.next(pathIndex * 2 + (reverse ? 1 : 0))
    }

    package func next(_ position: GBZPosition) throws -> GBZPosition? {
        try reader.withLock { r in try next(r, position) }
    }

    private func next(_ r: GBZReader, _ position: GBZPosition) throws -> GBZPosition? {
        if position.handle == 0 { return try index.endmarker.next(position.offset) }
        var code = try index.code(r, position.handle)
        return try code.next(position, offset: index.offset, alphabet: index.alphabet)
    }

    package func advance(_ position: GBZPosition) throws -> (length: Int, next: GBZPosition?) {
        try reader.withLock { r in
            (try length(r, position.handle), try next(r, position))
        }
    }

    /// Sparse document-array samples for a node, keyed by visit offset.
    /// Enumerate only the sampled positions, regardless of total visit count.
    package func samples(on handle: Int) throws -> [Int: Int] {
        if handle == 0 {
            return Dictionary(uniqueKeysWithValues: (0..<index.sequenceCount).map { ($0, $0) })
        }
        guard handle > index.offset, handle < index.alphabet else { throw PanError("Invalid GBWT handle.") }
        return try reader.withLock { r in
            try index.samples?.samples(r, record: handle - index.offset, sequenceCount: index.sequenceCount) ?? [:]
        }
    }

    /// Oriented sequence ID (twice the path index plus one for the reverse).
    package func sample(_ position: GBZPosition) throws -> Int? {
        try reader.withLock { r in try sample(r, position) }
    }

    private func sample(_ r: GBZReader, _ position: GBZPosition) throws -> Int? {
        guard position.offset >= 0 else { throw PanError("Invalid GBWT visit.") }
        if position.handle == 0 {
            guard position.offset < index.sequenceCount else { throw PanError("Invalid endmarker visit.") }
            return position.offset
        }
        guard position.handle > index.offset, position.handle < index.alphabet else { throw PanError("Invalid GBWT handle.") }
        guard let value = try index.samples?.sample(r, position.handle - index.offset, position.offset) else { return nil }
        guard value < index.sequenceCount else { throw PanError("Invalid sampled GBWT sequence.") }
        return value
    }

    /// Follow LF up to the limit or end of the path. Unknown identity stays nil.
    package func locate(_ position: GBZPosition, limit: Int = 4096) throws -> Int? {
        guard limit >= 0, limit <= 1_000_000 else { throw PanError("Invalid GBWT locate limit.") }
        return try reader.withLock { r in
            var cursor = position
            for step in 0...limit {
                if step & 255 == 0 { try Task.checkCancellation() }
                if let hit = try sample(r, cursor) { return hit }
                guard step < limit, let next = try next(r, cursor) else { return nil }
                cursor = next
            }
            return nil
        }
    }
}
