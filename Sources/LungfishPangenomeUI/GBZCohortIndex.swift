// SPDX-License-Identifier: MIT

import LungfishIO

/// Optional, document-scoped expansion of small GBZ collections. A walk is
/// exactly one stored forward path. Its reverse is implicit, so indexing both
/// orientations of a node never doubles the biological visit count.
final class GBZCohortIndex: Sendable {
    struct Hit: Sendable, Equatable {
        private let value: UInt32
        var pathIndex: Int { Int(value >> 24) }
        var stepIndex: Int { Int(value & 0x00ff_ffff) }

        fileprivate init(path: Int, step: Int) {
            value = UInt32(path << 24 | step)
        }
    }

    fileprivate struct Visit: Sendable {
        let handle: UInt32
        let rank: UInt32
        let end: UInt32  // Exclusive base offset within this fragment.
    }

    struct Walk: Sendable {
        let path: GBZPath
        fileprivate let visits: ArraySlice<Visit>
        var count: Int { visits.count }
        var first: Int { path.start + 1 }
        var last: Int { path.start + Int(visits.last?.end ?? 0) }

        func handle(_ i: Int) -> Int { Int(visits[visits.startIndex + i].handle) }

        /// GBWT position on the stored strand, including the exact repeat copy.
        func position(_ i: Int) -> GBZPosition {
            let visit = visits[visits.startIndex + i]
            return GBZPosition(handle: Int(visit.handle), offset: Int(visit.rank))
        }

        /// Absolute one-based coordinates on the source contig.
        func start(_ i: Int) -> Int {
            i == 0 ? first : first + Int(visits[visits.startIndex + i - 1].end)
        }

        func length(_ i: Int) -> Int {
            first + Int(visits[visits.startIndex + i].end) - start(i)
        }

        func step(at base: Int) -> Int? {
            guard base >= first, base <= last else { return nil }
            let offset = UInt32(base - first)
            var low = visits.startIndex, high = visits.endIndex
            while low < high {
                let mid = (low + high) / 2
                if visits[mid].end <= offset { low = mid + 1 } else { high = mid }
            }
            return low - visits.startIndex
        }
    }

    let walks: [Walk]
    private let firstNode: Int
    private let offsets: [UInt32]
    private let hits: [Hit]

    /// Canonical node ID (signed handle >> 1). Sorted by archive path index
    /// then local step, including reverse visits and every distinct repeat.
    func occurrences(of nodeID: Int) -> ArraySlice<Hit> {
        guard nodeID >= firstNode, nodeID - firstNode < offsets.count - 1 else { return [] }
        let slot = nodeID - firstNode
        return hits[Int(offsets[slot])..<Int(offsets[slot + 1])]
    }

    static func resourceLimit(paths: Int, visits: Int, nodeSpan: Int) -> String? {
        if paths < 2 { return "Needs at least two paths" }
        if paths > 256 { return "Over 256 paths" }
        if visits > 40_000_000 { return "Over 40 million visits" }
        if nodeSpan > 2_000_000 { return "Node ID span exceeds 2 million" }
        return nil
    }

    private static func resourceLimit(_ graph: GBZGraph) -> String? {
        resourceLimit(paths: graph.paths.count, visits: graph.visitCount,
                      nodeSpan: graph.maxNodeID - graph.minNodeID + 1)
    }

    static func restriction(_ graph: GBZGraph) -> String? {
        if let reason = resourceLimit(graph) { return reason }
        let references = Set(graph.references)
        var phases = [String: Set<Int>]()
        for path in graph.paths {
            guard references.contains(path.sample) else { return "Every sample must be a reference" }
            phases[path.sample, default: []].insert(path.phase)
        }
        return (2...64).contains(phases.values.reduce(0) { $0 + $1.count }) ? nil : "Requires 2–64 haplotypes"
    }

    static func eligible(_ graph: GBZGraph) -> Bool { restriction(graph) == nil }

    static func load(_ graph: GBZGraph) async throws -> GBZCohortIndex {
        try Task.checkCancellation()
        let task = Task.detached(priority: .userInitiated) { try GBZCohortIndex(graph) }
        return try await withTaskCancellationHandler {
            let result = try await task.value
            try Task.checkCancellation()
            return result
        } onCancel: {
            task.cancel()
        }
    }

    /// Resource checks are independent of the all-reference presentation policy.
    /// The caller owns the index and decides when to release it.
    init(_ graph: GBZGraph) throws {
        try Task.checkCancellation()
        guard Self.resourceLimit(graph) == nil else { throw PanError("This GBZ exceeds the cohort view limits.") }
        firstNode = graph.minNodeID
        let span = graph.maxNodeID - firstNode + 1
        let count = (graph.visitCount - 2 * graph.paths.count) / 2
        var ends = [UInt32](repeating: 0, count: span + 1)
        let decoded = try Self.decode(graph.cursor(), count: count, ends: &ends)
        var walks = [Walk]()
        for (i, path) in graph.paths.enumerated() {
            walks.append(Walk(path: path, visits: decoded.visits[decoded.bounds[i]..<decoded.bounds[i + 1]]))
        }
        self.walks = walks

        // Counting sort. Fill backwards so cumulative ends become starts in
        // place. The hit buffer and walk slices use 16 bytes per source visit.
        for i in 1...span { ends[i] += ends[i - 1] }
        var hits = [Hit](repeating: Hit(path: 0, step: 0), count: count)
        for path in walks.indices.reversed() {
            let walk = walks[path]
            for i in (0..<walk.count).reversed() {
                if i & 0x3fff == 0 { try Task.checkCancellation() }
                let node = (walk.handle(i) >> 1) - graph.minNodeID
                ends[node] -= 1
                hits[Int(ends[node])] = Hit(path: path, step: i)
            }
        }
        self.offsets = ends
        self.hits = hits
    }
}

private extension GBZCohortIndex {
    /// A single run maps every offset to rank + offset. Only branching
    /// records need the full decoded run list. Handle 1 is reserved in GBWT.
    struct Jump {
        var target: UInt32 = 0
        var rank: UInt32 = 0
        var visits: UInt32 = 0
    }

    static func decode(_ graph: GBZGraph, count: Int, ends: inout [UInt32]) throws
        -> (visits: [Visit], bounds: [Int]) {
        let invalid = PanError("Invalid GBZ path or visit count for the cohort view.")
        guard graph.visitCount % 2 == 0 else { throw invalid }
        let span = ends.count - 1
        var jumps = [Jump](repeating: Jump(), count: 2 * span)
        var lengths = [UInt32](repeating: 0, count: span)
        var branching = [GBZNode]()
        var visits = [Visit]()
        visits.reserveCapacity(count)
        var bounds = [0]
        var runBudget = 8_000_000
        for path in graph.paths.indices {
            try Task.checkCancellation()
            var cursor = try graph.start(of: path)
            var end = 0
            while let current = cursor {
                if visits.count & 0xfff == 0 { try Task.checkCancellation() }
                let slot = current.handle - 2 * graph.minNodeID
                let node = slot >> 1
                guard visits.count < count, jumps.indices.contains(slot) else { throw invalid }
                var jump = jumps[slot]
                if jump.visits == 0 {
                    let record = try graph.node(current.handle)
                    guard record.visits > 0, record.visits <= count else { throw invalid }
                    jump.visits = UInt32(record.visits)
                    if record.runs == 1 {
                        if let next = try record.next(0) {
                            guard next.offset < count else { throw invalid }
                            jump.target = UInt32(next.handle)
                            jump.rank = UInt32(next.offset)
                        }
                    } else {
                        runBudget -= record.runs + record.edges.count
                        guard runBudget >= 0 else { throw PanError("Too many GBZ branches for the cohort view.") }
                        jump.target = 1
                        jump.rank = UInt32(branching.count)
                        branching.append(record)
                    }
                    jumps[slot] = jump
                    if lengths[node] == 0 {
                        let length = try graph.length(current.handle)
                        guard length > 0, length <= UInt32.max else { throw invalid }
                        lengths[node] = UInt32(length)
                    }
                }
                guard current.offset >= 0, current.offset < jump.visits else { throw invalid }
                end += Int(lengths[node])
                guard visits.count - bounds[path] < 1 << 24, end <= UInt32.max else {
                    throw PanError("This GBZ fragment is too long for the cohort view.")
                }
                visits.append(Visit(handle: UInt32(current.handle), rank: UInt32(current.offset), end: UInt32(end)))
                ends[node] += 1
                switch jump.target {
                case 0: cursor = nil
                case 1: cursor = try branching[Int(jump.rank)].next(current.offset)
                default: cursor = GBZPosition(handle: Int(jump.target), offset: Int(jump.rank) + current.offset)
                }
            }
            guard visits.count > bounds[path] else { throw invalid }
            bounds.append(visits.count)
        }
        guard visits.count == count else { throw invalid }
        return (visits, bounds)
    }
}
