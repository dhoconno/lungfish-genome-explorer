// SPDX-License-Identifier: MIT
import Foundation

/// Source fragment identity never depends on viewport enumeration order.
package struct GBZWalkOrigin: Sendable {
    package let pathIndex: Int
    package let fragment: Int
    package let entry: GBZPosition
    package let clippedLeft: Bool
    package let clippedRight: Bool
}

extension PanGBZ {
    package struct DenseRegion: LocalizedError {
        package var errorDescription: String? { "Too many local traversals. Try a nearby position." }
    }

    /// Never truncate individual walks to satisfy the budget. Reload a smaller
    /// induced graph at the same focal base and report its actual extent.
    package func adaptiveQuery(track: Track, start: Int, end: Int, focus: Int) throws -> (Window, Bool) {
        do { return (try query(track: track, start: start, end: end, focus: focus), false) }
        catch is DenseRegion where end - start >= 100 {
            let lower = min(track.last - 99, max(track.first, focus - 49))
            return (try query(track: track, start: lower, end: lower + 99, focus: focus), true)
        }
    }

    /// Inclusive one-based window. A gap splits the coordinate system into
    /// separate fragments. Never bridge one with inferred sequence.
    package func query(track: Track, start: Int, end: Int, focus: Int? = nil) throws -> Window {
        try Task.checkCancellation()
        guard let parts = byTrack[track], start >= track.first, start <= end, end <= track.last,
              end - start < 5000 else { throw PanError("Choose up to 5,000 bases within this sequence.") }
        let base = focus ?? (start + (end - start) / 2)
        guard (start...end).contains(base) else { throw PanError("Choose a base within the requested region.") }
        guard let part = parts.first(where: {
            graph.paths[$0.path].start < base && base <= $0.end
        }) else {
            let previous = parts.last(where: { $0.end < base })?.end ?? track.first
            let next = parts.first(where: { $0.end > base }).map { graph.paths[$0.path].start + 1 } ?? track.last
            throw PanError("No recorded path here. Try base \(previous.formatted()) or \(next.formatted()).")
        }
        let lower = max(start - 1, graph.paths[part.path].start)
        let upper = min(end, part.end)
        let marker = try part.lookup(lower)
        var current: GBZPosition? = marker.visit
        var cursor = marker.base
        var builder = GBZRegionBuilder(source: try graph.cursor())
        var anchor: GBZPosition?
        var first = 0, count = 0
        while cursor < upper {
            if count & 127 == 0 { try Task.checkCancellation() }
            guard let visit = current, count < 5512 else { throw PanError("Incomplete GBZ checkpoint interval.") }
            let item = try builder.source.advance(visit)
            guard item.length > 0, item.length <= part.end - cursor else { throw PanError("Invalid GBZ path length.") }
            if cursor + item.length > lower {
                if anchor == nil {
                    first = cursor + 1
                    anchor = visit
                }
                try builder.include(visit.handle)
            }
            cursor += item.length
            count += 1
            current = item.next
        }
        guard let anchor else { throw PanError("Empty GBZ interval.") }
        try builder.expand()
        try builder.trace(anchor: anchor, path: part.path, first: first)
        return try builder.window()
    }
}

/// Build the induced subgraph locally. A GBWT offset distinguishes repeat
/// visits to the same oriented node. Its LF successor identifies one exact
/// edge, including in duplicated regions where topology alone is ambiguous.
private struct GBZRegionBuilder {
    let source: GBZGraph
    var segments = [GFASegment]()
    var segmentIndex = [String: Int]()
    var steps = [Int: GFAStep]()
    var handles = [Int]()
    var nodes = [Int: GBZNode]()
    // Query-local dense indices keep the common LF step free of dictionary
    // lookups. Nodes outside the window are decoded only on first use.
    struct Locate {
        let handle: Int
        let samples: [(key: Int, value: Int)]
        var node: GBZNode?
    }

    /// For first <= offset < end, the exact LF successor is
    /// (target, offset + shift). Initially empty for every new record.
    struct Move {
        var first: Int = 0
        var end: Int = 0
        var shift: Int = 0
        var target: Int = 0
    }

    var moves = [Move]()
    var locations = [Locate]()
    var locationIndex = [Int: Int]()
    var bases = [Int: Int]()
    var links = [GFALink]()
    var total = 0, sequenceSize = 0, work = 0, decodedRuns = 0
    var paths = [GFAPath]()
    var occurrences = [[GFAOccurrence]]()
    var sampleEntries = 0
    var reference: (path: Int, first: Int)?
    static let pathLimit = 20_000
    var dense: PanGBZ.DenseRegion { PanGBZ.DenseRegion() }
    var invalid: PanError { PanError("Inconsistent GBWT traversal in this interval.") }

    mutating func fetch(_ h: Int) throws -> GBZNode {
        if let value = nodes[h] { return value }
        guard nodes.count < 100_000 else { throw dense }
        let value = try source.node(h)
        decodedRuns += value.runs + value.edges.count
        guard decodedRuns <= 2_000_000 else { throw dense }
        nodes[h] = value
        return value
    }

    mutating func include(_ h: Int) throws {
        let forward = h & ~1
        guard steps[forward] == nil else { return }
        try Task.checkCancellation()
        let id = String(h >> 1)
        let size = try source.length(forward)
        guard size > 0, size <= (16 << 20) - sequenceSize, segments.count < 8192 else { throw dense }
        sequenceSize += size
        let sequence = try source.sequence(forward)
        guard sequence.utf8.count == size else { throw invalid }
        segmentIndex[id] = segments.count
        segments.append(GFASegment(id: id, sequence: sequence, length: Int64(size), tags: []))
        occurrences.append([])
        for oriented in [forward, forward + 1] {
            let node = try fetch(oriented)
            guard node.visits <= 2_000_000 - total else { throw dense }
            steps[oriented] = GFAStep(id: id, reverse: oriented != forward)
            handles.append(oriented)
            bases[oriented] = total
            total += node.visits
        }
    }

    mutating func expand() throws {
        var index = 0
        for _ in 0..<2 {
            let end = handles.count
            while index < end {
                let node = try fetch(handles[index])
                for edge in node.edges where edge.handle > 0 && edge.visits > 0 {
                    try include(edge.handle)
                }
                index += 1
            }
        }
    }

    var missingSample: PanError {
        PanError("This GBZ needs a sampled GBWT document array with a shorter locate interval.")
    }

    mutating func locateIndex(_ h: Int) throws -> Int {
        if let found = locationIndex[h] { return found }
        let entries = try source.samples(on: h)
        sampleEntries += entries.count
        guard sampleEntries <= 2_000_000 else { throw dense }
        let i = locations.count
        locationIndex[h] = i
        locations.append(Locate(handle: h, samples: entries.sorted { $0.key < $1.key }))
        moves.append(Move())
        return i
    }

    /// Return the exact document at a sample. Otherwise cache the intersection
    /// of this GBWT run with the gap between its nearest document samples.
    /// LF preserves relative offsets within a run, so every offset in that
    /// intersection can take the same shift without passing over a sample.
    mutating func refresh(_ i: Int, _ offset: Int) throws -> Int? {
        let entries = locations[i].samples
        var lo = 0, hi = entries.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if entries[mid].key < offset { lo = mid + 1 } else { hi = mid }
        }
        if lo < entries.count, entries[lo].key == offset { return entries[lo].value }
        let gapStart = lo > 0 ? entries[lo - 1].key + 1 : 0
        let gapEnd = lo < entries.count ? entries[lo].key : Int.max

        if locations[i].node == nil {
            let h = locations[i].handle
            let value = try fetch(h)
            locations[i].node = value
        }
        guard let node = locations[i].node, offset >= 0, offset < node.visits, !node.body.isEmpty else { throw invalid }
        lo = 0
        hi = node.body.count
        while lo + 1 < hi {
            let mid = (lo + hi) / 2
            if node.body[mid].start <= offset { lo = mid } else { hi = mid }
        }
        let run = node.body[lo]
        guard run.handle > 0 else { throw missingSample }
        let end = hi < node.body.count ? node.body[hi].start : node.visits
        let destination = try locateIndex(run.handle)
        moves[i] = Move(first: max(gapStart, run.start), end: min(gapEnd, end),
                        shift: run.rank - run.start, target: destination)
        return nil
    }

    mutating func identity(_ start: GBZPosition) throws -> Int {
        var offset = start.offset
        var i = try locateIndex(start.handle)
        for _ in 0...4096 {
            work += 1
            if work & 1023 == 0 {
                try Task.checkCancellation()
                guard work < 8_000_000 else { throw dense }
            }
            if offset < moves[i].first || offset >= moves[i].end {
                if let value = try refresh(i, offset) { return value }
            }
            offset += moves[i].shift
            i = moves[i].target
        }
        throw missingSample
    }

    /// Dense per-handle metadata avoids a segment name lookup at every visit.
    struct TraceNode {
        let node: GBZNode
        let step: GFAStep
        let segment: Int
        let size: Int
    }

    mutating func trace(anchor: GBZPosition, path: Int, first: Int) throws {
        // Incoming ranks are consecutive on each edge. Mark them once, then
        // trace from every remaining root. An induced walk may exit and reenter.
        var incoming = [Bool](repeating: false, count: total)
        var roots = total
        var local = [Int: Int]()
        var decoded = [TraceNode]()
        decoded.reserveCapacity(handles.count)
        local.reserveCapacity(handles.count)
        for h in handles {
            try Task.checkCancellation()
            guard let node = nodes[h], let from = steps[h], let segment = segmentIndex[from.id],
                  let size = segments[segment].length else { throw invalid }
            local[h] = decoded.count
            decoded.append(TraceNode(node: node, step: from, segment: segment, size: Int(size)))
            for edge in node.edges where edge.visits > 0 {
                let k = edge.handle
                guard let base = bases[k], let target = nodes[k], let to = steps[k] else { continue }
                guard edge.rank >= 0, edge.rank <= target.visits - edge.visits else { throw invalid }
                roots -= edge.visits
                let begin = base + edge.rank
                for i in begin..<(begin + edge.visits) {
                    guard !incoming[i] else { throw invalid }
                    incoming[i] = true
                }
                if h <= (k ^ 1) {
                    links.append(GFALink(from: from, to: to, overlap: "0M", isJump: false, tags: [], line: 0))
                }
            }
        }
        // A bidirectional GBWT contains both orientations of each walk.
        // Reject excessive fragment counts before the costly locate phase.
        guard roots <= 2 * Self.pathLimit else { throw dense }
        paths.reserveCapacity(roots / 2)
        var visited = 0
        for h in handles {
            guard let base = bases[h], let node = nodes[h] else { throw invalid }
            for i in 0..<node.visits where !incoming[base + i] {
                try Task.checkCancellation()
                var pos = GBZPosition(handle: h, offset: i)
                let entry = pos
                let seq = try identity(pos)
                let forward = seq & 1 == 0
                var route = [GFAStep](), ends = [Int64]()
                var origin: Int?
                var length = 0
                while let ordinal = local[pos.handle] {
                    visited += 1
                    if visited & 1023 == 0 { try Task.checkCancellation() }
                    guard visited <= total else { throw invalid }
                    if forward {
                        if pos == anchor {
                            guard seq / 2 == path, length < first, reference == nil else { throw invalid }
                            origin = first - length
                            reference = (paths.count, first - length)
                        }
                        let index = decoded[ordinal].segment
                        occurrences[index].append(GFAOccurrence(pathIndex: paths.count, stepIndex: route.count,
                                                               offset: Int64(length)))
                        route.append(decoded[ordinal].step)
                        length += decoded[ordinal].size
                        ends.append(Int64(length))
                    }
                    guard let next = try decoded[ordinal].node.next(pos.offset) else { break }
                    pos = next
                }
                if forward {
                    let id = seq / 2
                    let info = GBZWalkOrigin(pathIndex: id, fragment: source.paths[id].start, entry: entry,
                                             clippedLeft: try source.start(of: id) != entry, clippedRight: local[pos.handle] == nil)
                    try append(info, origin: origin, route: route, ends: ends)
                }
            }
        }
        guard visited == total else { throw invalid }
    }

    mutating func append(_ info: GBZWalkOrigin, origin: Int?, route: [GFAStep], ends: [Int64]) throws {
        let index = info.pathIndex
        guard source.paths.indices.contains(index), let length = ends.last else { throw invalid }
        guard paths.count < Self.pathLimit else { throw dense }
        let p = source.paths[index]
        let phase = p.phase == Int(UInt32.max) ? nil : String(p.phase)
        let name = [p.sample, phase, p.contig].compactMap { $0 }.joined(separator: "#")
        let id = "\(name) · path \(index) · fragment \(info.fragment) · entry \(info.entry.handle):\(info.entry.offset)"
        let start = origin.map { Int64($0 - 1) }
        paths.append(GFAPath(id: id, sample: p.sample, haplotype: phase, contig: p.contig, start: start,
                             end: start.map { $0 + length }, isWalk: true, steps: route, jumpAfter: [], tags: [],
                             length: length, issue: nil, trim: Array(repeating: 0, count: route.count), ends: ends, gbzOrigin: info))
    }

    func window() throws -> PanGBZ.Window {
        guard let reference else { throw invalid }
        var incidents = [[Int]](repeating: [], count: segments.count)
        for (i, link) in links.enumerated() {
            guard let a = segmentIndex[link.from.id], let b = segmentIndex[link.to.id] else { throw invalid }
            incidents[a].append(i)
            if a != b { incidents[b].append(i) }
        }
        var tags = ["VN:Z:1.1"]
        if !source.references.isEmpty { tags.append("RS:Z:" + source.references.joined(separator: " ")) }
        let graph = GFAGraph(segments: segments, paths: paths, links: links, warnings: [], warningCount: 0,
                             jumpCount: 0, headerTags: tags, segmentIndex: segmentIndex,
                             incidents: incidents, visits: occurrences)
        return PanGBZ.Window(graph: graph, pathIndex: reference.path, first: reference.first,
                             scope: "Local walks include two neighboring steps on each side.")
    }
}
