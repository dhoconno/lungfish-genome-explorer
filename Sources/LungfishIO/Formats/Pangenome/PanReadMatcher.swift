// SPDX-License-Identifier: MIT
import Foundation

/// Search the GBWT directly. No expansion of all source walks, index of the
/// whole graph, or per-query history is needed.
final class PanReadMatcher {
    final class Counter {
        let sample: String
        let phase: Int
        var exclusive = 0, shared = 0
        private var encoded: Data?

        init(sample: String, phase: Int) {
            self.sample = sample
            self.phase = phase
        }

        var summary: PanReadEvidence.Assembly? {
            guard exclusive + shared > 0 else { return nil }
            return .init(sample: sample, phase: phase, exclusive: exclusive, shared: shared)
        }

        func label(cacheBytes: inout Int) throws -> Data {
            if let encoded { return encoded }
            let phaseText = phase == Int(UInt32.max) ? "null" : String(phase)
            var data = Data("[".utf8)
            data.append(try JSONEncoder().encode(sample))
            data.append(contentsOf: ",\(phaseText)]".utf8)
            // A long sample name can occur on many phases. Cache only a
            // bounded total of expanded JSON labels, even in that case.
            if cacheBytes + data.count <= 8 << 20 {
                cacheBytes += data.count
                encoded = data
            }
            return data
        }
    }

    private let graph: GBZGraph
    private let assemblyByPath: [Int]
    let assemblies: [Counter]

    init(graph: GBZGraph) throws {
        self.graph = try graph.evidenceCursor()
        struct Key: Hashable {
            let sample: String
            let phase: Int
        }
        let keys = graph.paths.map { Key(sample: $0.sample, phase: $0.phase) }
        let sorted = Set(keys).sorted {
            $0.sample == $1.sample ? $0.phase < $1.phase : $0.sample < $1.sample
        }
        assemblies = sorted.map { Counter(sample: $0.sample, phase: $0.phase) }
        let index = Dictionary(uniqueKeysWithValues: sorted.enumerated().map { ($1, $0) })
        assemblyByPath = try keys.map {
            guard let id = index[$0] else { throw PanError("Missing GBWT sample and phase.") }
            return id
        }
    }

    // Cache recently used records and their sampled or resolved sequence IDs.
    // A lookup advances from a specific visit. Two visits at the same node can
    // have different successors, or even belong to opposite orientations.
    private final class Record {
        let node: GBZNode
        var identities: [Int: Int]?
        init(_ node: GBZNode) { self.node = node }
    }

    private var records = [Int: Record]()
    private var lengths = [Int: Int]()
    private var cacheSize = 0
    private var work = 0
    private var lastInterval: (handle: Int, offsets: Range<Int>, ids: [Int])?

    private func record(_ handle: Int) throws -> Record {
        if let cached = records[handle] { return cached }
        let node = try graph.node(handle)
        if cacheSize > 1_000_000 {
            records.removeAll(keepingCapacity: true)
            cacheSize = 0
        }
        let result = Record(node)
        cacheSize += 8 + node.runs + node.edges.count
        records[handle] = result
        return result
    }

    private func length(_ handle: Int) throws -> Int {
        let id = handle >> 1
        if let cached = lengths[id] { return cached }
        let value = try graph.length(handle)
        if lengths.count >= 65_536 { lengths.removeAll(keepingCapacity: true) }
        lengths[id] = value
        return value
    }

    /// A nil result signals incomplete evidence. Discard all candidate labels
    /// for such a record, since a partial set could suggest false exclusivity.
    /// Publish the oriented steps only after the entire walk validates.
    /// Its geometry can remain useful even if the copy search times out.
    func match(_ row: PanReadGAF, observeWalk: (([PanAlignedNode]) -> Void)? = nil) throws -> [Int]? {
        var steps = [PanAlignedNode]()
        try Task.checkCancellation()
        guard row.mapped else { return nil }
        work = 0
        // GBZGraph accepts bidirectional, untranslated GBWTs. Both strands of
        // each path are indexed. Reversing the query therefore leaves its set
        // of compatible assemblies unchanged. Path offsets are on the GAF walk.
        var previous: GBZNode?
        var range = 0..<0
        var base = 0
        var bytes = row.walk.utf8[...]
        while let direction = bytes.popFirst() {
            let reverse = direction == UInt8(ascii: "<")
            guard reverse || direction == UInt8(ascii: ">") else { return nil }
            var id = 0
            while let digit = bytes.first, (48...57).contains(digit) {
                id = id * 10 + Int(digit - 48)
                guard id <= graph.maxNodeID else { return nil }
                bytes = bytes.dropFirst()
            }
            guard id >= graph.minNodeID, try withinBudget() else { return nil }
            let handle = 2 * id + (reverse ? 1 : 0)
            let size = try length(handle)
            guard size > 0, size <= row.pathLength - base else { return nil }
            let end = base + size
            // Ignore whole flanking nodes outside the aligned half-open range.
            if base < row.pathEnd && end > row.pathStart {
                if observeWalk != nil {
                    guard steps.count < 262_144 else { throw PanPileupWriter.CapacityExceeded() }
                    let offsets = (max(base, row.pathStart) - base)..<(min(end, row.pathEnd) - base)
                    steps.append(.init(handle: handle, length: size, offsets: offsets))
                }
                let node = try record(handle).node
                guard node.visits > 0 else { return nil }
                if let previous {
                    if !range.isEmpty {
                        guard let next = try extend(range, on: previous, to: handle) else { return nil }
                        guard next.upperBound <= node.visits else { throw PanError("Invalid GBWT interval.") }
                        range = next
                    }
                } else {
                    range = 0..<node.visits
                }
                previous = node
            }
            base = end
        }
        guard base == row.pathLength, let previous else { return nil }
        observeWalk?(steps)
        if let cached = lastInterval, cached.handle == previous.handle, cached.offsets == range {
            return cached.ids
        }
        var supported = Set<Int>()
        for offset in range {
            guard let sequence = try locate(GBZPosition(handle: previous.handle, offset: offset)) else { return nil }
            let id = assemblyByPath[sequence >> 1]
            let sample = assemblies[id].sample
            guard !sample.isEmpty, sample != "_gbwt_ref", sample != "*" else { return nil }
            supported.insert(id)
        }
        let ids = supported.sorted()
        lastInterval = (previous.handle, range, ids)
        return ids
    }

    /// LF maps all visits in the current interval that take the requested edge
    /// to one contiguous interval on the target. Search by run rather than by
    /// individual visit, even for long walks through highly repeated sequence.
    private func extend(_ range: Range<Int>, on node: GBZNode, to handle: Int) throws -> Range<Int>? {
        var low = 0, high = node.runs
        while low + 1 < high {
            let mid = (low + high) / 2
            if node.body[mid].start <= range.lowerBound { low = mid } else { high = mid }
        }
        var first = 0, count = 0
        for i in low..<node.runs {
            let run = node.body[i]
            if run.start >= range.upperBound { break }
            guard try withinBudget() else { return nil }
            if run.handle != handle { continue }
            let lower = max(run.start, range.lowerBound)
            let end = i + 1 < node.runs ? node.body[i + 1].start : node.visits
            if count == 0 { first = run.rank + lower - run.start }
            count += min(end, range.upperBound) - lower
        }
        return first..<(first + count)
    }

    private func locate(_ start: GBZPosition) throws -> Int? {
        var current = start
        for _ in 0...4096 {
            guard try withinBudget() else { return nil }
            let item = try record(current.handle)
            if item.identities == nil {
                let samples = try graph.samples(on: current.handle)
                item.identities = samples
                cacheSize += samples.count * 2
            }
            if let id = item.identities?[current.offset] {
                if current != start, cacheSize < 1_000_000, let startNode = records[start.handle] {
                    startNode.identities?[start.offset] = id
                    cacheSize += 2
                }
                return id
            }
            guard let next = try item.node.next(current.offset) else { return nil }
            current = next
        }
        return nil
    }

    private func withinBudget() throws -> Bool {
        work += 1
        if work.isMultiple(of: 1024) { try Task.checkCancellation() }
        return work <= 8_000_000
    }
}
