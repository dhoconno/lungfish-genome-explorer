// SPDX-License-Identifier: MIT
import Foundation

struct PileupVisit: Sendable {
    let fragment: Int
    let ordinal: Int
    let handle: Int
    let start: Int // zero-based
    let length: Int
}

extension PanPileupIndex {
    /// Seek each fragment separately, skipping gaps and preserving repeated visits.
    func traverse(
        _ archive: PanGBZ, _ track: PanGBZ.Track, _ range: ClosedRange<Int>, limit: Int,
        body: (PileupVisit, GBZGraph) throws -> Bool
    ) throws {
        try Task.checkCancellation()
        if let graphSHA256, graphSHA256 != archive.index.digest {
            throw PanError("This mapping belongs to another graph.")
        }
        guard let parts = archive.byTrack[track] else { throw PanError("Unknown guide sequence.") }
        let reader = try archive.graph.cursor()
        var ordinal = 0
        for part in parts {
            let lower = max(archive.graph.paths[part.path].start, range.lowerBound - 1)
            let upper = min(part.end, range.upperBound)
            guard lower < upper else { continue }
            let marker = try part.lookup(lower)
            var position: GBZPosition? = marker.visit
            var cursor = marker.base
            var skipped = 0
            while cursor < upper, ordinal < limit {
                if ordinal.isMultiple(of: 64) { try Task.checkCancellation() }
                guard let visit = position, skipped < 512 else { throw PanError("Incomplete GBZ checkpoint interval.") }
                let step = try reader.advance(visit)
                guard step.length > 0, step.length <= part.end - cursor else { throw PanError("Invalid GBZ step.") }
                if cursor + step.length > lower {
                    let here = PileupVisit(fragment: part.path, ordinal: ordinal, handle: visit.handle,
                                           start: cursor, length: step.length)
                    if try !body(here, reader) { return }
                    ordinal += 1
                } else { skipped += 1 }
                position = step.next
                cursor += step.length
            }
            if ordinal >= limit { break }
        }
    }
}

struct PanPileupGuide: Sendable {
    let scope: ClosedRange<Int>
    let steps: [PileupVisit]
    let positions: [Int: [Int]]

    func visible(_ range: ClosedRange<Int>) -> ArraySlice<PileupVisit> {
        var lower = 0, upper = steps.count
        while lower < upper {
            let mid = (lower + upper) / 2
            let step = steps[mid]
            if step.start + step.length < range.lowerBound { lower = mid + 1 }
            else { upper = mid }
        }
        return steps[lower...].prefix { $0.start < range.upperBound }
    }
}

/// One immutable inventory per selected guide. Replacing it leaves a previous
/// in-flight projection with its own copy-on-write snapshot. The actor owns no
/// graph, index or project handle between requests.
actor PanPileupGuideCache {
    private var key: PanGBZ.Track?
    private var digest: String?
    private var cached: PanPileupGuide?

    func inventory(
        _ index: PanPileupIndex, archive: PanGBZ, track: PanGBZ.Track, range: ClosedRange<Int>
    ) throws -> PanPileupGuide {
        try Task.checkCancellation()
        let same = key == track && digest == archive.index.digest
        let full = track.first...track.last
        // Stable tiles make the result independent of previous panning or
        // zooming. Each tile includes flanks for reads crossing its edges.
        let width = 16_384
        let lower = (range.lowerBound - 1) / width * width + 1
        let upper = ((range.upperBound - 1) / width + 1) * width
        let local = max(track.first, lower - width / 2)...min(track.last, upper + width / 2)
        if same, let cached, cached.scope == full || cached.scope == local { return cached }
        var scope = full
        var steps = [PileupVisit]()
        if !same, full.count <= 10_000_000 {
            try index.traverse(archive, track, full, limit: 300_001) { visit, _ in
                steps.append(visit)
                return true
            }
        }
        if same || full.count > 10_000_000 || steps.count > 300_000 {
            steps.removeAll(keepingCapacity: false)
            scope = local
            try index.traverse(archive, track, scope, limit: scope.count) { visit, _ in
                steps.append(visit)
                return true
            }
        }
        var positions = [Int: [Int]]()
        for step in steps {
            if step.ordinal.isMultiple(of: 1024) { try Task.checkCancellation() }
            let node = step.handle >> 1
            if !index.candidates(nodeID: node).isEmpty {
                positions[node, default: []].append(step.ordinal)
            }
        }
        let snapshot = PanPileupGuide(scope: scope, steps: steps, positions: positions)
        key = track
        digest = archive.index.digest
        cached = snapshot
        return snapshot
    }
}
