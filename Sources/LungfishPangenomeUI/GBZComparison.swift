// SPDX-License-Identifier: MIT

import LungfishIO

/// Columns compare real paths between two common, signed graph nodes. A
/// number has meaning only within its own column. Neighboring cells may
/// describe different fragments and never imply a reconstructed haplotype.
struct GBZComparison: Sendable {
    enum Cell: Hashable, Sendable {
        case same
        case alternative(Int)
        case unresolved
        case multiple
    }

    struct Block: Sendable {
        /// Display interval on the one-based reference. The shared right
        /// anchor belongs to the following column, except at the final edge.
        let range: ClosedRange<Int>
        let cells: [Cell]
        var evidence: [Evidence] = []
    }

    let blocks: [Block]
    let limited: Bool

    static func make(index: GBZCohortIndex, map: GBZCohortMap) throws -> GBZComparison {
        try Task.checkCancellation()
        var scan = try Scan(index, map)
        let anchors = try scan.anchors(in: map.range)
        guard anchors.count > 1 else { return Self(blocks: [], limited: scan.limited) }
        let rows = try scan.boundaries(anchors)
        var blocks = [Block]()
        for (i, pair) in zip(anchors, anchors.dropFirst()).enumerated() {
            try Task.checkCancellation()
            let (left, right) = pair
            let low = max(map.range.lowerBound, scan.ref.start(left))
            var high = scan.ref.start(right) - 1
            if i + 2 == anchors.count { high = min(map.range.upperBound, high + scan.ref.length(right)) }
            let cells = try scan.compare(rows, column: i)
            blocks.append(Block(range: low...high, cells: cells))
        }
        for i in rows.indices {
            try Task.checkCancellation()
            let notes = explain(rows[i], reference: rows[scan.reference], cells: blocks.map { $0.cells[i] },
                                mainPath: map.members[i].trace?.path)
            for j in blocks.indices { blocks[j].evidence.append(notes[j]) }
        }
        try Task.checkCancellation()
        return Self(blocks: blocks, limited: scan.limited)
    }
}

private extension GBZComparison {
    typealias Walk = GBZCohortIndex.Walk

    struct Candidate {
        let step: Int
        let support: Int
        let distance: Int
    }

    struct Scan {
        let index: GBZCohortIndex
        let ref: Walk
        let reference: Int
        let rowByPath: [Int]
        let rowCount: Int
        var limited = false
        var remainingSteps = 10_000_000

        init(_ index: GBZCohortIndex, _ map: GBZCohortMap) throws {
            let invalid = PanError("The comparison needs one reference fragment and distinct sample phases.")
            guard map.members.count <= 64, map.range.count <= 100_000,
                  let row = map.members.firstIndex(where: \.isReference),
                  let path = map.members[row].trace?.path, index.walks.indices.contains(path) else {
                throw invalid
            }
            var rows = Array(repeating: -1, count: index.walks.count)
            for (i, member) in map.members.enumerated() {
                guard let first = member.fragments.first, rows.indices.contains(first) else { throw invalid }
                let identity = index.walks[first].path
                for p in member.fragments {
                    guard rows.indices.contains(p), rows[p] == -1,
                          index.walks[p].path.sample == identity.sample,
                          index.walks[p].path.phase == identity.phase else { throw invalid }
                    rows[p] = i
                }
            }
            guard rows[path] == row, !rows.contains(-1) else { throw invalid }
            self.index = index
            ref = index.walks[path]
            reference = row
            rowByPath = rows
            rowCount = map.members.count
        }

        /// Test every candidate in the window against *all* cohort fragments.
        /// Two UInt64 masks count distinct rows with a single canonical visit.
        /// Prefer common boundaries over private changes or repeated copies.
        mutating func anchors(in range: ClosedRange<Int>) throws -> [Int] {
            guard let first = ref.step(at: range.lowerBound), let last = ref.step(at: range.upperBound) else {
                throw PanError("The comparison interval crosses a reference fragment boundary.")
            }
            guard first < last else { return [] }
            let bins = min(49, range.count)
            var best = Array<Candidate?>(repeating: nil, count: bins)
            var budget = 10_000_000
            let referenceBit = UInt64(1) << reference
            for i in first...last {
                if i & 255 == 0 { try Task.checkCancellation() }
                let hits = index.occurrences(of: ref.handle(i) >> 1)
                // A highly repetitive node is excluded as a boundary. Never
                // truncate the occurrence list and call the remainder unique.
                guard hits.count > 1, hits.count <= 512 else { continue }
                budget -= hits.count
                guard budget >= 0 else { limited = true; break }
                var seen: UInt64 = 0, repeated: UInt64 = 0
                for hit in hits {
                    let bit = UInt64(1) << rowByPath[hit.pathIndex]
                    repeated |= seen & bit
                    seen |= bit
                }
                guard repeated & referenceBit == 0 else { continue }
                let support = (seen & ~repeated).nonzeroBitCount
                let x = max(0, ref.start(i) - range.lowerBound)
                let slot = x * bins / range.count
                let target = slot * (range.count - 1) / (bins - 1)
                let distance = abs(x - target)
                if let previous = best[slot], previous.support > support ||
                    (previous.support == support && previous.distance <= distance) { continue }
                best[slot] = Candidate(step: i, support: support, distance: distance)
            }
            let candidates = best.compactMap { $0 }
            // In a sparse bin, omitting a rare boundary preserves a longer
            // informative comparison between its two better-supported neighbors.
            let peak = candidates.map(\.support).max() ?? 0
            let strong = candidates.filter { $0.support * 3 >= peak * 2 }
            // A short locus may offer only one common anchor. Permit its
            // weaker neighbor, keeping duplicate or missing cells explicit.
            return (strong.count >= 2 ? strong : candidates).map(\.step)
        }

        func boundaries(_ anchors: [Int]) throws -> [[Boundary]] {
            var rows = Array(repeating: Array(repeating: Boundary(), count: anchors.count), count: rowCount)
            for (column, step) in anchors.enumerated() {
                try Task.checkCancellation()
                let handle = ref.handle(step)
                for hit in index.occurrences(of: handle >> 1) {
                    let p = hit.pathIndex, j = hit.stepIndex, i = rowByPath[p]
                    if rows[i][column].count == 0 {
                        let walk = index.walks[p]
                        let start = walk.start(j)
                        rows[i][column] = Boundary(count: 1, path: p, contig: walk.path.contig, step: j, start: start,
                                                   end: start + walk.length(j) - 1, flipped: walk.handle(j) != handle)
                    } else {
                        rows[i][column].count += 1
                    }
                }
            }
            return rows
        }

        mutating func compare(_ rows: [[Boundary]], column: Int) throws -> [Cell] {
            let referenceBases = rows[reference][column].interior(to: rows[reference][column + 1])
            var cells = Array(repeating: Cell.unresolved, count: rowCount)
            // Array keys compare every signed step for equality on hash
            // collisions. An empty word is a real direct adjacency.
            var classes = [[UInt32]: Cell]()
            var blockBudget = 512_000
            // Register the reference word first, even if rows were reordered.
            for j in 0...rowCount {
                let i = j == 0 ? reference : j - 1
                if j != 0 && i == reference { continue }
                let x = rows[i][column], y = rows[i][column + 1]
                guard x.count > 0, y.count > 0 else { continue }
                guard x.count == 1, y.count == 1 else { cells[i] = .multiple; continue }
                guard x.connects(y), x.local(to: y, referenceBases: referenceBases) else { continue }
                let walk = index.walks[x.path]
                let flip = x.flipped ? 1 : 0
                let length = abs(x.step - y.step) - 1
                guard length <= blockBudget, length <= remainingSteps else {
                    limited = true
                    if i == reference { return cells }
                    continue
                }
                blockBudget -= length
                remainingSteps -= length
                var word = [UInt32]()
                word.reserveCapacity(length)
                let direction = x.flipped ? -1 : 1
                for k in 0..<length {
                    if k & 2047 == 0 { try Task.checkCancellation() }
                    let step = x.step + (k + 1) * direction
                    word.append(UInt32(walk.handle(step) ^ flip))
                }
                if let known = classes[word] {
                    cells[i] = known
                } else {
                    let code: Cell = i == reference ? .same : .alternative(classes.count)
                    classes[word] = code
                    cells[i] = code
                }
            }
            return cells
        }
    }
}
