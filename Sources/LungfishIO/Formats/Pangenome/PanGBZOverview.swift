// SPDX-License-Identifier: MIT

extension PanGBZ {
    /// An exact covered interval and the one-based base at each checkpoint.
    /// Successive starts enclose exactly 512 reference steps. The last
    /// checkpoint is followed by 1...512 steps, not necessarily 512.
    package struct IndexedSpan: Sendable {
        package let range: ClosedRange<Int>
        package let starts: [Int]
        package static let stepStride = 512
    }

    /// Read the verified in-memory project index. No graph traversal, sampled
    /// path expansion or sequence decoding is necessary at chromosome scale.
    @concurrent package func referenceProfile(for track: Track) async throws -> [IndexedSpan] {
        guard let parts = byTrack[track] else { throw PanError("Unknown indexed reference.") }
        return try parts.map { part in
            try Task.checkCancellation()
            var starts = [Int]()
            starts.reserveCapacity(part.count)
            for i in 0..<part.count {
                if i.isMultiple(of: 4096) { try Task.checkCancellation() }
                starts.append(try part.marker(i).base + 1)
            }
            guard let first = starts.first else { throw PanError("Empty reference index.") }
            return IndexedSpan(range: first...part.end, starts: starts)
        }
    }
}

extension PanGBZ {
    /// Exact reference traversal, without constructing the induced graph of
    /// every overlapping haplotype. Coordinates are the last bases before
    /// splits. Repeated visits contribute at their own reference positions.
    package struct ReferenceStrip: Sendable {
        package let range: ClosedRange<Int>
        package let recorded: Int
        package let splits: [Int]
        package let steps: Int
    }

    @concurrent package func referenceStrip(for track: Track, range: ClosedRange<Int>) async throws -> ReferenceStrip {
        guard let parts = byTrack[track], range.lowerBound >= track.first,
              range.upperBound <= track.last, range.count <= 1_000_000 else {
            throw PanError("Choose up to 1,000,000 bases within this reference.")
        }
        try Task.checkCancellation()
        let reader = try graph.cursor()
        var splits = [Int]()
        var recorded = 0, steps = 0, work = 0
        for part in parts {
            let start = max(graph.paths[part.path].start, range.lowerBound - 1)
            let end = min(part.end, range.upperBound)
            guard start < end else { continue }
            let marker = try part.lookup(start)
            var cursor = marker.base
            var visit: GBZPosition? = marker.visit
            var skipped = 0
            while cursor < end {
                if steps.isMultiple(of: 64) { try Task.checkCancellation() }
                guard let position = visit, skipped < 512 else {
                    throw PanError("Incomplete indexed reference walk.")
                }
                let length = try reader.length(position.handle)
                guard length > 0, length <= part.end - cursor else { throw PanError("Invalid reference step.") }
                let next = cursor + length
                if next <= start {
                    skipped += 1
                    visit = try reader.next(position)
                } else {
                    let node = try reader.node(position.handle)
                    work += node.runs + node.edges.count
                    guard steps < 250_000, work <= 12_000_000 else {
                        throw PanError("Too many graph records. Zoom in to see reference splits.")
                    }
                    visit = try node.next(position.offset)
                    recorded += min(end, next) - max(start, cursor)
                    steps += 1
                    if next <= end {
                        var first: Int?
                        for edge in node.edges where edge.handle != 0 && edge.visits > 0 {
                            if let first, first != edge.handle {
                                splits.append(next)
                                break
                            }
                            first = edge.handle
                        }
                    }
                }
                cursor = next
            }
        }
        return ReferenceStrip(range: range, recorded: recorded, splits: splits, steps: steps)
    }
}
