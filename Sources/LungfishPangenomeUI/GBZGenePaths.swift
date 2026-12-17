// SPDX-License-Identifier: MIT

import LungfishIO

/// Recorded visits between reference flanks, ordered by increasing reference
/// coordinate regardless of the annotated gene strand. These are traversals,
/// including possible bypasses, and cannot establish functional gene presence.
struct GBZGenePaths: Sendable {
    enum Status: String, Sendable {
        case spanning = "Spans flanks"
        case leftOnly = "Unpaired left visit"
        case rightOnly = "Unpaired right visit"
        case repeatAnchor = "Revisits left flank"
        case limit = "Traversal limit"
        case opposite = "Opposite flank orientation"
    }

    struct Row: Identifiable, Sendable {
        let id: Int
        let pathIndex: Int
        let sample: String
        let phase: Int?
        let contig: String
        /// Zero-based source fragment start, not a reference coordinate.
        let fragment: Int
        let reverse: Bool
        let isReference: Bool
        let status: Status
        /// Bases strictly between the two flanking bases. Zero is a bypass.
        let baseCount: Int?
        /// All visited steps including both flanking segments.
        let stepCount: Int?
        /// The exact signed visit at the left flank, or right for unpaired rights.
        let entry: GBZPosition
    }

    let rows: [Row]
    let leftVisits: Int
    let rightVisits: Int
    let spanningVisits: Int
    let distinctSpanningPaths: Int
    let leftAnchor: GFAStep
    let rightAnchor: GFAStep
    let leftBase: Int
    let rightBase: Int
}

extension GBZGenePaths {
    /// Read only the two exact endpoint windows, then follow archive positions
    /// without joining independent local graphs or enumerating topology.
    static func query(_ archive: PanGBZ, track: PanGBZ.Track, range: ClosedRange<Int>) throws -> Self {
        try Task.checkCancellation()
        guard range.lowerBound > track.first, range.upperBound < track.last else {
            throw PanError("This interval needs a recorded reference base on each side.")
        }
        guard range.count <= 1_000_000 else {
            throw PanError("Choose a gene interval of at most 1,000,000 bases for traversal.")
        }
        let left = try Anchor(archive, track: track, base: range.lowerBound - 1)
        let right = try Anchor(archive, track: track, base: range.upperBound + 1)
        guard left.path == right.path else {
            throw PanError("The gene flanks are in separate reference fragments. No continuous reference connects them.")
        }
        guard left.position == right.position || left.position.handle >> 1 != right.position.handle >> 1 else {
            throw ambiguous
        }
        var scan = Scan(source: try archive.graph.cursor())
        return try scan.report(left: left, right: right, length: range.count)
    }

    fileprivate static var ambiguous: PanError {
        PanError("A flanking segment repeats within this reference interval. The two flanks are ambiguous.")
    }

    struct Anchor {
        let base: Int
        let path: Int
        let position: GBZPosition
        let step: GFAStep
        let offset: Int

        init(_ archive: PanGBZ, track: PanGBZ.Track, base: Int) throws {
            let window = try archive.query(track: track, start: base, end: base)
            let record = window.graph.paths[window.pathIndex]
            let local = Int64(base - window.first)
            let hits = window.graph.occurrences(pathIndex: window.pathIndex, in: local..<(local + 1))
            guard hits.count == 1, let hit = hits.first, let start = hit.offset,
                  let origin = record.gbzOrigin else { throw PanError("Cannot resolve this reference flank.") }
            // The local reference slice can begin many steps before the flank,
            // especially in repeats. Recover the exact GBWT rank for this visit.
            var cursor = origin.entry
            if hit.stepIndex > 0 {
                let reader = try archive.graph.cursor()
                for i in 0..<hit.stepIndex {
                    if i & 255 == 0 { try Task.checkCancellation() }
                    guard let next = try reader.next(cursor) else { throw PanError("Incomplete reference flank.") }
                    cursor = next
                }
            }
            let step = record.steps[hit.stepIndex]
            guard step.id == String(cursor.handle >> 1), step.reverse == (cursor.handle & 1 == 1) else {
                throw PanError("The archived reference flank does not match its indexed segment.")
            }
            self.base = base
            path = origin.pathIndex
            position = cursor
            self.step = step
            offset = Int(local - start)
        }
    }

    private struct Traversal {
        let status: Status
        var exit: GBZPosition?
        var bases: Int?
        var steps: Int?
    }

    /// A query owns its positional reader and all temporary caches. Exhaustion
    /// of a global budget fails the report rather than presenting a prefix.
    struct Scan {
        let source: GBZGraph
        var nodes = [Int: GBZNode]()
        var sizes = [Int: Int]()
        var samples = [Int: [Int: Int]]()
        var work = 0
        var runs = 0
        var sampleCount = 0

        var dense: PanError { PanError("Too many visits or steps for a complete flank report. Try a shorter interval.") }
        var invalid: PanError { PanError("Inconsistent GBWT path identity or flank coordinates.") }

        mutating func node(_ handle: Int) throws -> GBZNode {
            if let cached = nodes[handle] { return cached }
            guard nodes.count < 150_000 else { throw dense }
            let node = try source.node(handle)
            runs += node.runs + node.edges.count
            guard runs <= 2_000_000 else { throw dense }
            nodes[handle] = node
            return node
        }

        mutating func length(_ handle: Int) throws -> Int {
            if let size = sizes[handle] { return size }
            let size = try source.length(handle)
            guard size > 0 else { throw invalid }
            sizes[handle] = size
            return size
        }

        mutating func charge() throws {
            work += 1
            if work & 511 == 0 { try Task.checkCancellation() }
            guard work <= 32_000_000 else { throw dense }
        }

        /// Sequence IDs retain the stored direction bit. The other orientation
        /// of the same source walk is never counted a second time at one flank.
        mutating func sequence(_ start: GBZPosition) throws -> Int {
            var cursor = start
            for _ in 0...4096 {
                try charge()
                let handle = cursor.handle
                if samples[handle] == nil {
                    let entries = try source.samples(on: handle)
                    sampleCount += entries.count
                    guard sampleCount <= 2_000_000 else { throw dense }
                    samples[handle] = entries
                }
                if let id = samples[handle]?[cursor.offset] {
                    guard source.paths.indices.contains(id >> 1) else { throw invalid }
                    return id
                }
                guard let next = try node(handle).next(cursor.offset) else { break }
                cursor = next
            }
            throw PanError("Cannot identify every flank visit within the GBWT sample limit.")
        }

        private mutating func follow(_ entry: GBZPosition, left: Anchor, right: Anchor, limit: Int) throws -> Traversal {
            if left.position == right.position {
                return Traversal(status: .spanning, exit: entry, bases: right.offset - left.offset - 1, steps: 1)
            }
            var cursor = entry
            var bases = try length(entry.handle) - left.offset - 1
            for count in 2...250_000 {
                try charge()
                guard bases <= limit else { return Traversal(status: .limit) }
                guard let next = try node(cursor.handle).next(cursor.offset) else {
                    return Traversal(status: .leftOnly)
                }
                if next.handle == right.position.handle {
                    guard bases + right.offset <= limit else { return Traversal(status: .limit) }
                    return Traversal(status: .spanning, exit: next, bases: bases + right.offset, steps: count)
                }
                if next.handle == entry.handle { return Traversal(status: .repeatAnchor) }
                if next.handle == (entry.handle ^ 1) || next.handle == (right.position.handle ^ 1) {
                    return Traversal(status: .opposite)
                }
                bases += try length(next.handle)
                cursor = next
            }
            return Traversal(status: .limit)
        }

        mutating func report(left: Anchor, right: Anchor, length: Int) throws -> GBZGenePaths {
            let n = try node(left.position.handle).visits
            let m = try node(right.position.handle).visits
            guard n <= 8192, m <= 8192 else { throw dense }
            let limit = min(2_000_000, max(16_384, 3 * length))
            // Preserve every right GBWT rank. An ID filter can prove a missing
            // signed endpoint but cannot prove connectivity or pair repeats.
            let rightIDs = try (0..<m).map {
                try sequence(GBZPosition(handle: right.position.handle, offset: $0))
            }
            let possible = Set(rightIDs)
            let references = Set(source.references)
            var rows = [Row]()
            var paired = [Int: Int]()
            var spanning = Set<Int>()
            var verified = false
            func add(_ entry: GBZPosition, _ seq: Int, _ traversal: Traversal) {
                let path = source.paths[seq >> 1]
                rows.append(Row(id: rows.count, pathIndex: seq >> 1,
                                sample: path.sample, phase: path.phase == Int(UInt32.max) ? nil : path.phase,
                                contig: path.contig, fragment: path.start, reverse: seq & 1 == 1,
                                isReference: references.contains(path.sample), status: traversal.status,
                                baseCount: traversal.bases, stepCount: traversal.steps, entry: entry))
            }
            for rank in 0..<n {
                try Task.checkCancellation()
                let entry = GBZPosition(handle: left.position.handle, offset: rank)
                let seq = try sequence(entry)
                let traversal: Traversal
                if possible.contains(seq) {
                    traversal = try follow(entry, left: left, right: right, limit: limit)
                } else {
                    traversal = Traversal(status: possible.contains(seq ^ 1) ? .opposite : .leftOnly)
                }
                if entry == left.position {
                    guard seq == 2 * left.path else { throw invalid }
                    if traversal.status == .limit { throw dense }
                    guard traversal.exit == right.position else { throw GBZGenePaths.ambiguous }
                    guard traversal.bases == length else { throw invalid }
                    verified = true
                }
                if let exit = traversal.exit {
                    guard (0..<m).contains(exit.offset), paired.updateValue(seq, forKey: exit.offset) == nil else {
                        throw invalid
                    }
                    spanning.insert(seq >> 1)
                }
                add(entry, seq, traversal)
            }
            guard verified else { throw invalid }
            // Verify both the signed endpoint ID and the rank. Account for
            // every unmatched right visit, even on a path already represented.
            for rank in 0..<m {
                try Task.checkCancellation()
                let entry = GBZPosition(handle: right.position.handle, offset: rank)
                let seq = rightIDs[rank]
                if let expected = paired[rank] {
                    guard expected == seq else { throw invalid }
                } else {
                    add(entry, seq, Traversal(status: .rightOnly))
                }
            }
            return GBZGenePaths(rows: rows, leftVisits: n, rightVisits: m,
                                spanningVisits: paired.count, distinctSpanningPaths: spanning.count,
                                leftAnchor: left.step, rightAnchor: right.step, leftBase: left.base, rightBase: right.base)
        }
    }
}
