// SPDX-License-Identifier: MIT
import Foundation

/// One-based inclusive coordinates. A copy can have multiple matching loci.
package struct PanPileupLocation: Hashable, Sendable {
    package let track: PanGBZ.Track
    package let range: ClosedRange<Int>
}

extension PanPileupIndex {
    /// Test both full aligned spellings against forward source paths.
    /// Query strand changes the read arrow but not the set of locations.
    @concurrent package func locations(of id: Int, on copy: Int,
                                       archive: PanGBZ) async throws -> [PanPileupLocation] {
        try Task.checkCancellation()
        if let graphSHA256, graphSHA256 != archive.index.digest {
            throw PanError("This mapping belongs to another graph.")
        }
        guard reads.indices.contains(id), copies.indices.contains(copy) else {
            throw PanError("Select a read and a chromosome copy in this result.")
        }
        let read = reads[id]
        guard let matches = read.compatible else { throw PanError("This read’s path matches are unresolved.") }
        guard matches.contains(copy) else { return [] }
        guard let first = read.nodes.first, let last = read.nodes.last else {
            throw PanError("This alignment has no graph coordinates.")
        }
        let span = read.nodes.reduce(0) { $0 + $1.offsets.count }
        var search = try PileupLocationSearch(archive, copy: copies[copy])
        var found = Set<PanPileupLocation>()
        for reverse in [false, true] {
            let handle = reverse ? last.handle ^ 1 : first.handle
            let trim = reverse ? last.length - last.offsets.upperBound : first.offsets.lowerBound
            let visits = try search.reader.node(handle).visits
            guard visits <= search.remaining else { throw PileupLocationSearch.limit }
            for offset in 0..<visits {
                let start = GBZPosition(handle: handle, offset: offset)
                guard let hit = try search.find(start, nodes: read.nodes, reverse: reverse) else { continue }
                let lower = hit.base + trim
                guard lower >= hit.track.first - 1, span > 0, span <= hit.track.last - lower else {
                    throw PanError("Read outside the indexed path.")
                }
                found.insert(.init(track: hit.track, range: (lower + 1)...(lower + span)))
                guard found.count <= 4096 else { throw PileupLocationSearch.limit }
            }
        }
        return found.sorted {
            if $0.track.contig != $1.track.contig {
                return $0.track.contig.localizedStandardCompare($1.track.contig) == .orderedAscending
            }
            return $0.range.lowerBound < $1.range.lowerBound
        }
    }
}

/// Seek from a candidate visit to its next checkpoint or fragment end.
/// Each GBWT position identifies one occurrence even in a repeated node.
private struct PileupLocationSearch {
    struct Anchor {
        let track: PanGBZ.Track
        let base: Int
    }

    static var limit: PanError { PanError("Too many graph steps or locations to list every match for this read.") }
    let reader: GBZGraph
    private var checkpoints = [GBZPosition: Anchor]()
    private var ends = [Int: Anchor]()
    var remaining = 1_000_000

    init(_ archive: PanGBZ, copy: PanPileupIndex.Copy) throws {
        reader = try archive.graph.cursor()
        for track in archive.tracks {
            try Task.checkCancellation()
            guard let parts = archive.byTrack[track] else { continue }
            for part in parts {
                let path = reader.paths[part.path]
                guard path.sample == copy.sample, path.phase == copy.phase else { continue }
                guard checkpoints.count + part.count <= 500_000 else { throw Self.limit }
                ends[2 * part.path] = Anchor(track: track, base: part.end)
                for i in 0..<part.count {
                    if i.isMultiple(of: 1024) { try Task.checkCancellation() }
                    let marker = try part.marker(i)
                    checkpoints[marker.visit] = Anchor(track: track, base: marker.base)
                }
            }
        }
        guard !ends.isEmpty else { throw PanError("This copy has no indexed coordinate track in the graph.") }
    }

    mutating func find(_ start: GBZPosition, nodes: [PanAlignedNode], reverse: Bool) throws -> Anchor? {
        var position = start
        var distance = 0
        var source: Anchor?
        var hit: Anchor?
        var step = 0
        while true {
            if remaining.isMultiple(of: 128) { try Task.checkCancellation() }
            guard remaining > 0 else { throw Self.limit }
            remaining -= 1
            if step < nodes.count {
                let expected = reverse ? nodes[nodes.count - 1 - step].handle ^ 1 : nodes[step].handle
                guard position.handle == expected else { return nil }
            }
            if hit == nil {
                if let anchor = checkpoints[position] {
                    hit = Anchor(track: anchor.track, base: anchor.base - distance)
                } else if step >= PanGBZ.IndexedSpan.stepStride {
                    // Every indexed forward path would already have reached
                    // its next checkpoint or the end of a fragment.
                    return nil
                } else if source == nil, let sequence = try reader.sample(position) {
                    guard let end = ends[sequence] else { return nil }
                    source = end
                }
            }
            if step + 1 >= nodes.count, let hit { return hit }
            let current = try reader.advance(position)
            distance += current.length
            step += 1
            guard let next = current.next else {
                guard step >= nodes.count else { return nil }
                guard let source else { throw PanError("Could not identify the fragment at the end of this read.") }
                return Anchor(track: source.track, base: source.base - distance)
            }
            position = next
        }
    }
}
