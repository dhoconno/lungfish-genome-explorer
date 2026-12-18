// SPDX-License-Identifier: MIT
import Foundation

/// One-based inclusive guide coordinates. A read appears once even when
/// several copies carry it or only part of its route follows the guide.
package struct PanPileupWindow: Sendable {
    package struct Row: Sendable {
        package let id: Int
        package let segments: [Segment]
        package let edits: [Edit]
        /// Conflicting local repeat projections are shown without adding depth.
        package let ambiguous: Bool

        package init(id: Int, segments: [Segment], edits: [Edit], ambiguous: Bool) {
            self.id = id
            self.segments = segments
            self.edits = edits
            self.ambiguous = ambiguous
        }
    }
    package struct Segment: Sendable, Equatable {
        package let bases: ClosedRange<Int>
        package let reverse: Bool

        package init(bases: ClosedRange<Int>, reverse: Bool) {
            self.bases = bases
            self.reverse = reverse
        }
    }
    package struct Edit: Sendable, Equatable {
        package let base: Int
        package let label: String

        package init(base: Int, label: String) {
            self.base = base
            self.label = label
        }
    }
    package let range: ClosedRange<Int>
    package let sequence: String?
    package let rows: [Row]
    /// Gaps are preserved. A limited scope can miss repeats beyond these coordinates.
    package let repeatScope: ClosedRange<Int>

    package init(range: ClosedRange<Int>, sequence: String?, rows: [Row], repeatScope: ClosedRange<Int>? = nil) {
        self.range = range
        self.sequence = sequence
        self.rows = rows
        self.repeatScope = repeatScope ?? range
    }
}

extension PanPileupIndex {
    /// Find a covered segment rather than jumping to the middle of a
    /// deletion or a repeat whose flanks actually place it elsewhere.
    /// Larger guides use bounded pages, stopping in the first covered page.
    @concurrent package func firstCoveredBase(archive: PanGBZ, track: PanGBZ.Track) async throws -> Int? {
        let end = min(track.last, track.first + 1_999_999)
        var start = track.first
        var remaining = 300_000
        var budget = 1_000_000
        while start <= end, remaining > 0 {
            let range = start...min(end, start + 99_999)
            let context = try await pileupGuide.inventory(self, archive: archive, track: track, range: range)
            var ranked = [(ordinal: Int, score: Int)]()
            for (node, visits) in context.positions {
                let support = candidates(nodeID: node).count
                let score = visits.count == 1 ? support : 0
                for ordinal in visits { ranked.append((ordinal, score)) }
            }
            ranked.sort { $0.score == $1.score ? $0.ordinal < $1.ordinal : $0.score > $1.score }
            var fallback: Int?
            for entry in ranked {
                let visit = context.steps[entry.ordinal]
                let node = visit.handle >> 1
                let visible = visit.start..<(visit.start + visit.length)
                for id in candidates(nodeID: node) {
                    try Task.checkCancellation()
                    guard let row = try Self.project(reads[id], id: id, context: context, visits: [node: [visit]],
                                                     visible: visible, budget: &budget),
                          let segment = row.segments.max(by: { $0.bases.count < $1.bases.count }) else { continue }
                    let base = segment.bases.lowerBound + segment.bases.count / 2
                    if !row.ambiguous { return base }
                    if fallback == nil { fallback = base }
                    if entry.score == 0 { return fallback }
                }
            }
            if let fallback { return fallback }
            remaining -= context.steps.count
            start = context.scope.upperBound + 1
        }
        return nil
    }

    @concurrent package func project(
        archive: PanGBZ, track: PanGBZ.Track, range: ClosedRange<Int>
    ) async throws -> PanPileupWindow {
        guard range.lowerBound >= track.first, range.upperBound <= track.last, range.count <= 100_000 else {
            throw PanError("Choose up to 100,000 bases within the guide sequence.")
        }
        var dna = range.count <= 500 ? [UInt8](repeating: 45, count: range.count) : []
        var visits = [Int: [PileupVisit]]()
        var ids = Set<Int>()
        var work = 0
        let lower = range.lowerBound - 1
        let context = try await pileupGuide.inventory(self, archive: archive, track: track, range: range)
        let reader = try archive.graph.cursor()
        for visit in context.visible(range) {
            if visit.ordinal.isMultiple(of: 256) { try Task.checkCancellation() }
            if !dna.isEmpty {
                let bases = try reader.sequence(visit.handle).utf8
                let first = max(visit.start, lower)
                let end = min(visit.start + visit.length, range.upperBound)
                let piece = bases.dropFirst(first - visit.start).prefix(end - first)
                dna.replaceSubrange((first - lower)..<(end - lower), with: piece.map { $0 & 0xDF })
            }
            let node = visit.handle >> 1
            if visits[node] == nil {
                let candidates = candidates(nodeID: node)
                work += candidates.count
                guard work <= 4_000_000 else { throw Self.dense }
                ids.formUnion(candidates)
                guard ids.count <= 250_000 else { throw Self.dense }
            }
            visits[node, default: []].append(visit)
        }
        var rows = [PanPileupWindow.Row]()
        var budget = 1_000_000
        for id in ids {
            try Task.checkCancellation()
            let row = try Self.project(reads[id], id: id, context: context, visits: visits,
                                       visible: lower..<range.upperBound, budget: &budget)
            if let row { rows.append(row) }
        }
        rows.sort {
            let a = $0.segments.first?.bases.lowerBound ?? Int.max
            let b = $1.segments.first?.bases.lowerBound ?? Int.max
            return a == b ? $0.id < $1.id : a < b
        }
        try Task.checkCancellation()
        let sequence = dna.isEmpty ? nil : String(decoding: dna, as: UTF8.self)
        return PanPileupWindow(range: range, sequence: sequence, rows: rows, repeatScope: context.scope)
    }

    private static var dense: PanError { PanError("Too many overlapping graph alignments. Try a smaller interval or another guide. A single densely covered segment can exceed the display limit.") }

}

extension PanPileupIndex {
    /// A line identifies consecutive steps of this read along one guide
    /// fragment. It includes direction, so inversions never form a bridge.
    private struct Line: Hashable {
        let fragment: Int
        let origin: Int
        let flipped: Bool
    }

    /// Half-open intervals of equal length on the aligned walk and guide.
    private struct Hit {
        let line: Line
        let path: Range<Int>
        let guide: Range<Int>

        func coordinate(_ offset: Int) -> Int {
            let delta = offset - path.lowerBound
            return line.flipped ? guide.upperBound - delta - 1 : guide.lowerBound + delta
        }

        func bases(_ interval: Range<Int>) -> ClosedRange<Int> {
            let a = coordinate(interval.lowerBound)
            let b = coordinate(interval.upperBound - 1)
            return (min(a, b) + 1)...(max(a, b) + 1)
        }
    }

    /// Seed at the least frequent node, then test both route and orientation
    /// against every step, including flanks outside this viewport. A single
    /// exact line resolves a repeat. Partial agreement never breaks a tie.
    private static func exactRoutes(
        _ nodes: [Node], context: PanPileupGuide, budget: inout Int
    ) throws -> Set<Line> {
        var seed = 0
        var count = Int.max
        for (i, node) in nodes.enumerated() {
            guard let positions = context.positions[node.handle >> 1] else { return [] }
            if positions.count < count { seed = i; count = positions.count }
        }
        var result = Set<Line>()
        for ordinal in context.positions[nodes[seed].handle >> 1] ?? [] {
            let step = context.steps[ordinal]
            let flipped = step.handle != nodes[seed].handle
            let origin = step.ordinal + (flipped ? seed : -seed)
            let last = origin + (flipped ? 1 - nodes.count : nodes.count - 1)
            guard context.steps.indices.contains(origin), context.steps.indices.contains(last),
                  context.steps[origin].fragment == step.fragment, context.steps[last].fragment == step.fragment else {
                continue
            }
            var agrees = true
            for (i, node) in nodes.enumerated() {
                guard budget > 0 else { throw dense }
                budget -= 1
                let handle = context.steps[origin + (flipped ? -i : i)].handle
                if handle != (node.handle ^ (flipped ? 1 : 0)) {
                    agrees = false
                    break
                }
            }
            if agrees { result.insert(Line(fragment: step.fragment, origin: origin, flipped: flipped)) }
        }
        return result
    }

    private static func project(
        _ read: Read, id: Int, context: PanPileupGuide, visits: [Int: [PileupVisit]], visible: Range<Int>, budget: inout Int
    ) throws -> PanPileupWindow.Row? {
        var span = 0
        var hits = [Hit]()
        var used = Set<Int>()
        var conflict = false
        for (i, node) in read.nodes.enumerated() {
            let steps = visits[node.handle >> 1] ?? []
            guard steps.count <= budget, hits.count + steps.count <= 250_000 else { throw dense }
            budget -= steps.count
            if let positions = context.positions[node.handle >> 1] {
                if positions.count > 1 || !used.insert(node.handle >> 1).inserted { conflict = true }
            }
            for step in steps {
                guard node.length == step.length else { throw PanError("Inconsistent graph segment length.") }
                let flipped = step.handle != node.handle
                let top = step.start + step.length
                let first = flipped ? top - node.offsets.upperBound : step.start + node.offsets.lowerBound
                let full = first..<(first + node.offsets.count)
                let guide = full.clamped(to: visible)
                guard !guide.isEmpty else { continue }
                let shift = flipped ? full.upperBound - guide.upperBound : guide.lowerBound - full.lowerBound
                let path = (span + shift)..<(span + shift + guide.count)
                let line = Line(fragment: step.fragment, origin: step.ordinal + (flipped ? i : -i), flipped: flipped)
                hits.append(Hit(line: line, path: path, guide: guide))
            }
            span += node.offsets.count
        }
        guard !hits.isEmpty else { return nil }
        if conflict, read.nodes.count > 1 {
            let complete = try exactRoutes(read.nodes, context: context, budget: &budget)
            if !complete.isEmpty {
                hits.removeAll { !complete.contains($0.line) }
                if hits.isEmpty { return nil }
                conflict = complete.count > 1
            }
        }
        hits.sort { $0.guide.lowerBound < $1.guide.lowerBound }
        let differences = try PanPileupEdits(read.cs, span: span)
        var segments = [PanPileupWindow.Segment]()
        var edits = [PanPileupWindow.Edit]()
        var previous: Line?
        for hit in hits {
            let reverse = hit.line.flipped != read.reverse
            var cursor = hit.path.lowerBound
            var pieces = [Range<Int>]()
            let changes = differences.overlapping(hit.path)
            guard changes.count <= budget else { throw dense }
            budget -= changes.count
            for event in changes {
                let range = event.offsets.clamped(to: hit.path)
                let label: String
                switch event.change {
                case .substitution(let alt):
                    let byte = hit.line.flipped ? GFADNA.complement[Int(alt)] : alt
                    label = String(UnicodeScalar(byte))
                case .insertion: label = "+"
                case .deletion:
                    if cursor < range.lowerBound { pieces.append(cursor..<range.lowerBound) }
                    cursor = range.upperBound
                    label = "-"
                }
                if !conflict { edits.append(.init(base: hit.bases(range).lowerBound, label: label)) }
            }
            if cursor < hit.path.upperBound { pieces.append(cursor..<hit.path.upperBound) }
            if hit.line.flipped { pieces.reverse() }
            for piece in pieces {
                let bases = hit.bases(piece)
                if let last = segments.last, previous == hit.line, last.bases.upperBound + 1 == bases.lowerBound {
                    let merged = last.bases.lowerBound...bases.upperBound
                    segments[segments.count - 1] = .init(bases: merged, reverse: reverse)
                } else {
                    segments.append(.init(bases: bases, reverse: reverse))
                }
                previous = hit.line
            }
        }
        guard !segments.isEmpty else { return nil }
        if conflict {
            // Draw the union of alternatives. The direction of a conflicting
            // projection is not reliable. The UI excludes this row from depth.
            segments.sort { $0.bases.lowerBound < $1.bases.lowerBound }
            var union = [PanPileupWindow.Segment]()
            for segment in segments {
                if let last = union.last, last.bases.overlaps(segment.bases) {
                    let end = max(last.bases.upperBound, segment.bases.upperBound)
                    union[union.count - 1] = .init(bases: last.bases.lowerBound...end, reverse: last.reverse)
                } else { union.append(segment) }
            }
            segments = union
        }
        edits.sort { $0.base < $1.base }
        return .init(id: id, segments: segments, edits: edits, ambiguous: conflict)
    }
}
