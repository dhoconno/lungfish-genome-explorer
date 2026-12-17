// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

/// Inclusive one-based display coordinates. Slide a centered window at either
/// edge of a track. Subtract first to avoid adding a span to Int.max.
struct GBZRegion: Equatable, Sendable {
    let position: Int
    let span: Int
    let range: ClosedRange<Int>

    init(first: Int, last: Int, position: Int, span: Int, custom: Bool = false) throws {
        guard first >= 1, first <= last, position >= first, position <= last else {
            throw PanError("Choose a base from \(first.formatted()) to \(last.formatted()) on this sequence.")
        }
        guard [100, 1000, 5000].contains(span) || custom && (1...5000).contains(span) else {
            throw PanError("Choose a window of 100 bp, 1 kb or 5 kb.")
        }
        self.position = position
        self.span = span
        let delta = min(span - 1, last - first)
        let lower = min(last - delta, max(first, position - delta / 2))
        range = lower...(lower + delta)
    }

    private init(position: Int, span: Int, range: ClosedRange<Int>) {
        self.position = position
        self.span = span
        self.range = range
    }

    func focused(at base: Int) -> Self {
        range.contains(base) ? Self(position: base, span: span, range: range) : self
    }

    func nextPosition(towardEnd: Bool, first: Int, last: Int) -> Int {
        let delta = min(span - 1, last - first)
        let lower = range.lowerBound
        let next = towardEnd
            ? lower + min(span, (last - delta) - lower)
            : lower - min(span, lower - first)
        return next + delta / 2
    }

    static func parse(_ text: String, allowOverview: Bool = false) throws -> (contig: String?, position: Int, interval: ClosedRange<Int>?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let delimiter = value.lastIndex(of: ":")
        let name = delimiter.map { String(value[..<$0]) }
        let number = delimiter.map { String(value[value.index(after: $0)...]) } ?? value
        let fields = number.split(omittingEmptySubsequences: false) { $0 == "-" || $0 == "–" }
        guard name?.isEmpty != true, fields.count <= 2, let field = fields.first,
              let base = GraphLocus.number(String(field)), let position = Int(exactly: base) else {
            throw PanError("Enter a position or a range such as contig:1,001-2,000.")
        }
        guard fields.count == 2 else { return (name, position, nil) }
        guard let last = GraphLocus.number(String(fields[1])), let upper = Int(exactly: last),
              upper >= position, allowOverview || upper - position < 5000 else {
            throw PanError("Use increasing one-based coordinates.")
        }
        return (name, position + (upper - position) / 2, position...upper)
    }
}

/// Reference visits retain the original step ordinal. The same segment can
/// produce multiple ticks if a walk returns to it.
struct GBZRuler: Sendable {
    struct Visit: Sendable {
        let step: Int
        let bases: ClosedRange<Int>
    }

    let pathIndex: Int
    let range: ClosedRange<Int>
    let visits: [Visit]
    let splits: [Int]
    private let referenceBases: [UInt8]
    var clipped: Bool { range != requested }
    private let requested: ClosedRange<Int>

    init(graph: GFAGraph, pathIndex: Int, first: Int, region: GBZRegion) throws {
        guard graph.paths.indices.contains(pathIndex), first > 0,
              let length = graph.paths[pathIndex].length, length > 0,
              let count = Int(exactly: length), count - 1 <= Int.max - first else {
            throw PanError("The returned reference walk has no usable base coordinates.")
        }
        let lower = max(first, region.range.lowerBound)
        let upper = min(first + (count - 1), region.range.upperBound)
        guard lower <= region.position, region.position <= upper else {
            throw PanError("The reference has a gap here. Try a different position or another sequence.")
        }
        let path = graph.paths[pathIndex]
        let local = Int64(lower - first)..<Int64(upper - first + 1)
        let hits = graph.occurrences(pathIndex: pathIndex, in: local, limit: region.span + 1)
        // A GBZ walk spells consecutive, whole segments. Reject an overlap or
        // gap instead of choosing an arbitrary visit for a reference base.
        var rows = [Visit]()
        var decisions = [Int]()
        var sequence = [UInt8]()
        var seen = [GFAStep: Bool]()
        var expected = lower
        for (i, hit) in hits.enumerated() {
            if i.isMultiple(of: 128) { try Task.checkCancellation() }
            let node = path.steps[hit.stepIndex]
            guard let offset = hit.offset, offset >= 0, offset < length,
                  let size = graph.segment(node.id)?.length, size > 0, size <= length - offset else {
                throw PanError("A reference step has no usable sequence length.")
            }
            let start = first + Int(offset)
            let end = start + Int(size - 1)
            let clippedStart = max(start, lower), clippedEnd = min(end, upper)
            guard clippedStart == expected, clippedStart <= clippedEnd else {
                throw PanError("A reference overlap or gap prevents unambiguous base navigation.")
            }
            // Read only the part inside the ruler. A position within a long
            // segment must report its own base, including for reverse steps.
            let bases = try graph.sequence(for: node).utf8
            guard bases.count == size else { throw PanError("The reference sequence length has changed.") }
            sequence.append(contentsOf: bases.dropFirst(clippedStart - start).prefix(clippedEnd - clippedStart + 1))
            expected = clippedEnd == Int.max ? clippedEnd : clippedEnd + 1
            let split: Bool
            if let saved = seen[node] {
                split = saved
            } else {
                // Count different destinations, including a reverse traversal
                // of a bidirected link. Parallel links alone are not a split.
                var destinations = Set<GFAStep>()
                for edge in graph.neighbors(of: node.id, limit: graph.links.count) where !edge.isJump {
                    if edge.from == node { destinations.insert(edge.to) }
                    if edge.to.id == node.id && edge.to.reverse != node.reverse {
                        destinations.insert(GFAStep(id: edge.from.id, reverse: !edge.from.reverse))
                    }
                    if destinations.count > 1 { break }
                }
                split = destinations.count > 1
                seen[node] = split
            }
            if split && end <= upper { decisions.append(end) }
            rows.append(Visit(step: hit.stepIndex, bases: clippedStart...clippedEnd))
        }
        guard rows.last?.bases.upperBound == upper else {
            throw PanError("The returned reference walk does not span the requested bases.")
        }
        self.pathIndex = pathIndex
        range = lower...upper
        visits = rows
        splits = decisions
        referenceBases = sequence
        requested = region.range
    }

    struct Context: Equatable {
        let preceding: String
        let base: String
        let following: String
    }

    func context(at base: Int) -> Context? {
        guard range.contains(base) else { return nil }
        let offset = base - range.lowerBound
        return Context(
            preceding: String(decoding: referenceBases[..<offset].suffix(5), as: UTF8.self),
            base: String(decoding: referenceBases[offset...offset], as: UTF8.self),
            following: String(decoding: referenceBases[(offset + 1)...].prefix(5), as: UTF8.self)
        )
    }

    /// A cursor can lie inside a long segment. Its outgoing choices occur
    /// after the final reference base of this specific visit.
    func splitAfter(_ selection: PanSelection?) -> Int? {
        guard let selection, selection.pathIndex == pathIndex, !selection.reverse,
              let step = selection.stepIndex, let visit = visits.first(where: { $0.step == step }),
              splits.contains(visit.bases.upperBound) else { return nil }
        return visit.bases.upperBound
    }

    func suggestedBase(near base: Int) -> Int {
        // Choose a nearby branch only on the first visit or an explicit reset.
        // A typed coordinate must always resolve to that exact position.
        splits.min { abs($0 - base) < abs($1 - base) } ?? base
    }

    func base(at fraction: Double) -> Int {
        GBZExtent(first: range.lowerBound, last: range.upperBound).base(at: fraction)
    }

    func fraction(at base: Int) -> Double {
        GBZExtent(first: range.lowerBound, last: range.upperBound).fraction(at: base)
    }

    func selection(at base: Int, in graph: GFAGraph) -> PanSelection? {
        guard let visit = visits.first(where: { $0.bases.contains(base) }) else { return nil }
        return PanSelection(pathIndex: pathIndex, stepIndex: visit.step, segmentID: graph.paths[pathIndex].steps[visit.step].id)
    }
}

struct GBZExtent: Sendable {
    let first: Int
    let last: Int

    func fraction(at base: Int) -> Double {
        guard first < last else { return 0.5 }
        return Double(min(last, max(first, base)) - first) / Double(last - first)
    }

    func base(at fraction: Double) -> Int {
        guard fraction.isFinite, fraction > 0, first < last else { return first }
        let width = last - first
        guard fraction < 1, let delta = Int(exactly: (Double(width) * fraction).rounded()) else { return last }
        return first + min(width, delta)
    }
}

struct GBZPage: Sendable {
    let identity = UUID()
    let requested: GBZRegion
    let graph: GFAGraph
    let ruler: GBZRuler
    let extent: GBZRegion
    let scope: String
    let totals: PangenomeGraphTotals

    @concurrent static func fetch(_ archive: PanGBZ, track: PanGBZ.Track, region: GBZRegion) async throws -> Self {
        try Task.checkCancellation()
        // Keep retries inside the requested interval, including a zoom
        // at an off-center pointer. Never truncate a walk to make it fit.
        var extent = region
        var result: PanGBZ.Window
        while true {
            do {
                result = try archive.query(track: track, start: extent.range.lowerBound,
                                           end: extent.range.upperBound, focus: region.position)
                break
            } catch is PanGBZ.DenseRegion where extent.span > 1 {
                extent = try GBZRegion(first: region.range.lowerBound, last: region.range.upperBound,
                                       position: region.position, span: extent.span > 100 ? 100 : 1, custom: true)
            }
        }
        try Task.checkCancellation()
        let ruler = try GBZRuler(graph: result.graph, pathIndex: result.pathIndex, first: result.first, region: extent)
        let totals = try await PangenomeGraphTotals.query(result.graph)
        return Self(requested: region, graph: result.graph, ruler: ruler, extent: extent, scope: result.scope, totals: totals)
    }
}

extension GBZPage {
    /// The reference cursor stays put when following another sample. Only
    /// retain its split label for a unique matching oriented stop in this window.
    func referenceBoundary(at position: Int, for focus: GFAStep) -> UInt64? {
        guard let anchor = ruler.selection(at: position, in: graph), graph.focus(anchor) == focus,
              let base = ruler.splitAfter(anchor) else { return nil }
        let steps = graph.paths[ruler.pathIndex].steps
        guard !ruler.visits.contains(where: { $0.step != anchor.stepIndex && steps[$0.step] == focus }) else { return nil }
        return UInt64(base)
    }
}
