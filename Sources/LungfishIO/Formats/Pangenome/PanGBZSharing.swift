// SPDX-License-Identifier: MIT
import Foundation

/// Identity by sequence over one anchored interval. The group labels have no
/// meaning outside that interval. In particular, no ancestry is inferred.
package struct PanGBZSharing: Sendable {
    package let range: ClosedRange<Int>
    package let groups: [[String]]
    package let missing: [String]
    package let panelSize: Int
}

extension PanGBZ {
    /// Compare a small phased panel without building a whole-genome cohort index.
    /// Only the reference needs coordinate checkpoints. Both boundary occurrences
    /// must be unique in the given phase across all its contigs and fragments.
    package func localSharing(track: Track, position: Int, width: Int) throws -> PanGBZSharing {
        try Task.checkCancellation()
        guard [1000, 25_000, 100_000].contains(width),
              let part = byTrack[track]?.first(where: {
                  graph.paths[$0.path].start < position && position <= $0.end
              }) else { throw PanError("Choose a base on a recorded reference path.") }
        let roster = try SharingScan.panel(graph.paths)
        let first = graph.paths[part.path].start
        let lower = max(first, min(position - 1 - width / 2, part.end - width))
        let upper = min(part.end, lower + width)
        let marker = try part.lookup(lower)
        var scan = SharingScan(reader: try graph.cursor())
        let pair = try scan.boundaries(
            start: marker.visit, coordinate: marker.base, requested: lower..<upper,
            focus: position - 1, panelSize: roster.count
        )
        return try scan.compare(pair.0, pair.1, panel: roster, reference: part.path)
    }
}

private struct SharingScan {
    struct Boundary {
        let visit: GBZPosition
        let offset: Int
        let coordinate: Int
        let count: Int
    }

    let reader: GBZGraph
    var cache = [Int: Data]()
    var budget = 32 << 20
    var steps = 0

    static func label(_ path: GBZPath) -> String? {
        guard path.sample != "_gbwt_ref", path.phase >= 0, path.phase < Int(UInt32.max) else { return nil }
        return "\(path.sample)#\(path.phase)"
    }

    static func panel(_ paths: [GBZPath]) throws -> [String] {
        var panel = Set<String>()
        for (i, path) in paths.enumerated() {
            if i & 255 == 0 { try Task.checkCancellation() }
            if let name = label(path) { panel.insert(name) }
            guard panel.count <= 128 else { throw PanError("Local DNA groups support up to 128 phased copies.") }
        }
        guard panel.count > 1 else { throw PanError("This comparison needs at least two named, phased copies.") }
        return panel.sorted()
    }

    /// Prefer a common boundary within the outer tenth of each side. Selection
    /// uses only the reference and traversal counts, never similarity inside.
    func boundaries(
        start: GBZPosition, coordinate: Int, requested: Range<Int>, focus: Int, panelSize: Int
    ) throws -> (Boundary, Boundary) {
        var cursor: GBZPosition? = start
        var base = coordinate
        var left: Boundary?
        var right: Boundary?
        let tolerance = requested.count / 10
        let cap = max(32, panelSize * 2)
        while base < requested.upperBound {
            try Task.checkCancellation()
            guard let here = cursor else { throw PanError("Incomplete reference interval.") }
            let item = try reader.advance(here)
            guard item.length > 0, item.length <= 64 << 20 else { throw PanError("Invalid reference segment.") }
            let end = base + item.length
            let low = max(base, requested.lowerBound)
            let high = min(end, requested.upperBound)
            let nearLeft = low <= requested.lowerBound + tolerance && low <= focus
            let nearRight = high >= requested.upperBound - tolerance && high > focus
            if high > low && (nearLeft || nearRight) {
                let n = try reader.node(here.handle).visits
                if n > 0 && n <= cap {
                    let l = Boundary(visit: here, offset: low - base, coordinate: low, count: n)
                    let r = Boundary(visit: here, offset: high - base, coordinate: high, count: n)
                    if nearLeft && better(l, than: left, expected: panelSize, preferLater: false) { left = l }
                    if nearRight && better(r, than: right, expected: panelSize, preferLater: true) { right = r }
                }
            }
            base = end
            cursor = item.next
        }
        guard let l = left, let r = right else { throw PanError("The boundaries are repetitive. Try another position or width.") }
        return (l, r)
    }

    private func better(_ b: Boundary, than old: Boundary?, expected: Int, preferLater: Bool) -> Bool {
        guard let old else { return true }
        let a = abs(b.count - expected)
        let c = abs(old.count - expected)
        return a < c || (a == c && preferLater)
    }

    struct Occurrence {
        let visit: GBZPosition
        let document: Int
    }

    func occurrences(_ boundary: Boundary) throws -> [String: Occurrence] {
        var unique = [String: Occurrence]()
        var seen = Set<String>()
        for offset in 0..<boundary.count {
            try Task.checkCancellation()
            let v = GBZPosition(handle: boundary.visit.handle, offset: offset)
            guard let id = try reader.locate(v), reader.paths.indices.contains(id >> 1) else {
                throw PanError("Cannot identify every boundary occurrence. Try another position.")
            }
            guard let label = Self.label(reader.paths[id >> 1]) else { continue }
            if seen.insert(label).inserted { unique[label] = Occurrence(visit: v, document: id) }
            else { unique[label] = nil }
        }
        return unique
    }

    mutating func compare(_ left: Boundary, _ right: Boundary, panel: [String], reference: Int) throws -> PanGBZSharing {
        let starts = try occurrences(left)
        let stops = try occurrences(right)
        if let ref = Self.label(reader.paths[reference]) {
            guard starts[ref]?.visit == left.visit, stops[ref]?.visit == right.visit,
                  starts[ref]?.document == reference * 2, stops[ref]?.document == reference * 2 else {
                throw PanError("Repeated reference boundary. Try another position or width.")
            }
        }
        var groups = [Data: [String]]()
        var missing = [String]()
        for name in panel {
            guard let a = starts[name], let b = stops[name], a.document == b.document,
                  let dna = try spell(a.visit, b.visit, from: left.offset, to: right.offset) else {
                missing.append(name)
                continue
            }
            groups[dna, default: []].append(name)
        }
        let ordered = groups.values.sorted {
            $0.count == $1.count ? $0.lexicographicallyPrecedes($1) : $0.count > $1.count
        }
        return PanGBZSharing(range: (left.coordinate + 1)...right.coordinate, groups: ordered, missing: missing, panelSize: panel.count)
    }

    mutating func spell(_ start: GBZPosition, _ stop: GBZPosition, from: Int, to: Int) throws -> Data? {
        var dna = Data()
        var next: GBZPosition? = start
        while let visit = next {
            try Task.checkCancellation()
            steps += 1
            guard steps <= 2_000_000 else { throw PanError("Dense interval. Try a smaller width.") }
            let handle = visit.handle
            if cache[handle] == nil {
                let length = try reader.length(handle)
                guard length > 0, length <= 1 << 20 else { return nil }
                guard length <= budget else { throw PanError("Large interval. Try a smaller width.") }
                budget -= length
                cache[handle] = Data(try reader.sequence(handle).uppercased().utf8)
            }
            guard let bases = cache[handle] else { throw PanError("Missing sequence.") }
            let lower = visit == start ? from : 0
            let upper = visit == stop ? to : bases.count
            guard lower < upper, upper <= bases.count, dna.count + upper - lower <= 400_000 else { return nil }
            let part = bases[lower..<upper]
            guard part.allSatisfy({ $0 == 65 || $0 == 67 || $0 == 71 || $0 == 84 }) else { return nil }
            dna.append(part)
            if visit == stop { return dna }
            next = try reader.next(visit)
        }
        return nil
    }
}
