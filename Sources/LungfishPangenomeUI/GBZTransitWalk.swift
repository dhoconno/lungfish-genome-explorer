// SPDX-License-Identifier: MIT

import LungfishIO

/// Exact compressed-archive walks through two signed boundary segments.
/// The selected reference is always first. Other lines are examples from
/// deterministic GBWT ranks, not counts or a representative population.
struct GBZTransitWalk: Sendable {
    struct Line: Sendable {
        let pathIndex: Int
        let sample: String
        let phase: Int?
        let contig: String
        let fragment: Int
        let reverse: Bool
        let isReference: Bool
        let entry: GBZPosition
        let steps: [GFAStep]
        /// Full segment lengths in display order, before either trim.
        let lengths: [Int]
        let firstTrim: Int
        let lastTrim: Int
        let baseCount: Int
    }

    let range: ClosedRange<Int>
    let lines: [Line]
    let leftVisits: Int
    let rightVisits: Int
    /// Number of alternate starts examined, excluding the indexed reference.
    let attempted: Int
    let reason: String?

    static func query(_ archive: PanGBZ, track: PanGBZ.Track, range: ClosedRange<Int>) throws -> Self {
        try Task.checkCancellation()
        guard range.lowerBound >= track.first, range.upperBound <= track.last, range.count <= 1_000_000 else {
            throw PanError("Choose up to 1,000,000 bases on this reference.")
        }
        // Resolve only the first position. Never stitch reference windows or
        // pair independent endpoint hits on the basis of their path names.
        let left = try GBZGenePaths.Anchor(archive, track: track, base: range.lowerBound)
        var scan = WalkScan(reader: .init(source: try archive.graph.cursor()))
        return try scan.run(left, range: range)
    }
}

private extension GBZTransitWalk {
    struct Segment {
        let record: GBZNode
        let step: GFAStep
        let length: Int
    }

    struct Candidate {
        let entry: GBZPosition
        let sequence: Int
        let slots: [Int]
        let bases: Int
    }

    struct WalkScan {
        var reader: GBZGenePaths.Scan
        var segments = [Segment]()
        var indices = [Int: Int]()
        var remaining = 1_500_000
        var limited = false

        mutating func slot(_ handle: Int) throws -> Int {
            if let cached = indices[handle] { return cached }
            let node = try reader.node(handle)
            let length = try reader.length(handle)
            let step = GFAStep(id: String(handle >> 1), reverse: handle & 1 == 1)
            let i = segments.count
            indices[handle] = i
            segments.append(Segment(record: node, step: step, length: length))
            return i
        }

        mutating func run(_ left: GBZGenePaths.Anchor, range: ClosedRange<Int>) throws -> GBZTransitWalk {
            var cursor = left.position
            var bases = -left.offset
            var slots = [Int]()
            var middle = 0
            while bases < range.count {
                if slots.count & 255 == 0 { try Task.checkCancellation() }
                guard slots.count < 100_000 else { throw PanError("Too many reference steps. Zoom in to see walks.") }
                let i = try slot(cursor.handle)
                slots.append(i)
                if bases <= (range.count - 1) / 2 { middle = i }
                bases += segments[i].length
                if bases >= range.count { break }
                guard let next = try segments[i].record.next(cursor.offset) else {
                    throw PanError("This view crosses a reference fragment boundary. Zoom in to one fragment.")
                }
                cursor = next
            }
            guard let first = slots.first, let last = slots.last,
                  try reader.sequence(cursor) == 2 * left.path else { throw reader.invalid }
            let reference = Candidate(entry: left.position, sequence: left.path * 2, slots: slots, bases: range.count)
            let rightTrim = bases - range.count
            let count = segments[first].record.visits
            let rightVisits = segments[last].record.visits
            var chosen = [reference]
            var attempted = 0
            let reason: String?
            if slots.count > 1 && ambiguous(slots, first, last) {
                reason = "A boundary segment repeats in the reference. Only the indexed walk is shown."
            } else {
                var paths: Set<Int> = [left.path]
                var candidates = [Candidate]()
                let ranks = sampleRanks(count, excluding: left.position.offset)
                for rank in ranks {
                    try Task.checkCancellation()
                    if remaining <= 0 { limited = true; break }
                    attempted += 1
                    let entry = GBZPosition(handle: left.position.handle, offset: rank)
                    let seq = try reader.sequence(entry)
                    guard !paths.contains(seq >> 1) else { continue }
                    if let candidate = try trace(entry, seq, first: first, last: last,
                                                 trims: left.offset + rightTrim, span: range.count) {
                        paths.insert(seq >> 1)
                        candidates.append(candidate)
                    }
                }
                chosen += select(candidates, reference: reference, focal: middle)
                if limited {
                    reason = "Some walks exceeded the tracing limit. Only complete examples are shown."
                } else if chosen.count == 1 {
                    reason = "No other sampled path connected both boundaries unambiguously."
                } else if candidates.count < attempted {
                    reason = "Repeated paths and incomplete or ambiguous traversals are omitted."
                } else {
                    reason = nil
                }
            }
            let references = Set(reader.source.references)
            let lines = try chosen.map { item in
                try Task.checkCancellation()
                let path = reader.source.paths[item.sequence >> 1]
                return Line(pathIndex: item.sequence >> 1, sample: path.sample,
                            phase: path.phase == Int(UInt32.max) ? nil : path.phase, contig: path.contig,
                            fragment: path.start, reverse: item.sequence & 1 == 1,
                            isReference: references.contains(path.sample), entry: item.entry,
                            steps: item.slots.map { segments[$0].step }, lengths: item.slots.map { segments[$0].length },
                            firstTrim: left.offset, lastTrim: rightTrim, baseCount: item.bases)
            }
            return GBZTransitWalk(range: range, lines: lines, leftVisits: count, rightVisits: rightVisits,
                                  attempted: attempted, reason: reason)
        }

        /// Even a visit on the opposite strand can make the endpoint ambiguous.
        func ambiguous(_ slots: [Int], _ first: Int, _ last: Int) -> Bool {
            let left = segments[first].record.handle >> 1
            let right = segments[last].record.handle >> 1
            if left == right { return true }
            return slots.dropFirst().dropLast().contains {
                let id = segments[$0].record.handle >> 1
                return id == left || id == right
            }
        }

        /// Spread a small sample across the rank order without a full cohort
        /// traversal. Keep the first and last available rank when possible.
        func sampleRanks(_ count: Int, excluding reference: Int) -> [Int] {
            let n = min(24, count - 1)
            guard n > 0 else { return [] }
            return (0..<n).map { i in
                let rank = i * (count - 2) / max(1, n - 1)
                return rank >= reference ? rank + 1 : rank
            }
        }

        mutating func trace(_ entry: GBZPosition, _ seq: Int, first: Int, last: Int,
                            trims: Int, span: Int) throws -> Candidate? {
            let target = segments[last].record.handle
            let maxBases = max(16_384, 3 * span)
            var cursor = entry
            var steps = [first]
            var bases = segments[first].length - trims
            while cursor.handle != target {
                if remaining & 255 == 0 { try Task.checkCancellation() }
                guard remaining > 0, steps.count < 100_000, bases <= maxBases else {
                    limited = true
                    return nil
                }
                remaining -= 1
                guard let i = steps.last, let next = try segments[i].record.next(cursor.offset) else { return nil }
                if next.handle >> 1 == entry.handle >> 1 || next.handle == (target ^ 1) { return nil }
                let j = try slot(next.handle)
                steps.append(j)
                bases += segments[j].length
                cursor = next
            }
            guard bases > 0 else { throw reader.invalid }
            guard bases <= maxBases else { limited = true; return nil }
            guard try reader.sequence(cursor) == seq else { throw reader.invalid }
            return Candidate(entry: entry, sequence: seq, slots: steps, bases: bases)
        }

        /// Prefer distinct neighborhoods around a unique midpoint visit, then
        /// distinct full walks. Preserve every selected line verbatim.
        func select(_ candidates: [Candidate], reference: Candidate, focal: Int) -> [Candidate] {
            func neighborhood(_ path: Candidate) -> [Int] {
                guard let i = path.slots.firstIndex(of: focal), i == path.slots.lastIndex(of: focal) else { return [] }
                return Array(path.slots[max(0, i - 3)..<min(i + 4, path.slots.count)])
            }
            var contexts: Set<[Int]> = [neighborhood(reference)]
            var signatures: Set<[Int]> = [reference.slots]
            var local = [Candidate](), distinct = [Candidate](), other = [Candidate]()
            for path in candidates {
                if !signatures.insert(path.slots).inserted { other.append(path) }
                else if contexts.insert(neighborhood(path)).inserted { local.append(path) }
                else { distinct.append(path) }
            }
            return Array((local + distinct + other).prefix(5))
        }
    }
}
