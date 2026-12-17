// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

/// Positions are offsets between reference bases, in [0, width]. A zero
/// length interval is a detour between adjacent reference segments.
struct GBZTransitPlan: Sendable {
    let walk: GBZTransitWalk
    let detours: [[Range<Int>]]
    let lengths: [[Int]]

    init(_ walk: GBZTransitWalk) throws {
        self.walk = walk
        let ref = walk.lines[0]
        let offsets = ref.lengths.reduce(into: [-ref.firstTrim]) { $0.append($0.last! + $1) }
        let index = Self.unique(ref.steps)
        var lengths = [[Int]]()
        detours = try walk.lines.map { line in
            lengths.append([])
            try Task.checkCancellation()
            guard line.steps != ref.steps else { return [] }
            let matches = Self.chain(index, line.steps)
            var result = [Range<Int>]()
            for (a, b) in zip(matches, matches.dropFirst()) {
                let left = (a.ref + 1)..<b.ref
                let right = (a.alt + 1)..<b.alt
                if left.isEmpty && right.isEmpty { continue }
                // Identical repeated regions need no deviation. Unmatched
                // interiors remain opaque rather than guessing an alignment.
                if !ref.steps[left].elementsEqual(line.steps[right]) {
                    lengths[lengths.count - 1].append(line.lengths[right].reduce(0, +))
                    result.append(offsets[left.lowerBound]..<offsets[left.upperBound])
                }
            }
            return result
        }
        self.lengths = lengths
    }

    static func unique(_ steps: [GFAStep]) -> [GFAStep: Int] {
        var positions = [GFAStep: Int](minimumCapacity: steps.count)
        for (i, step) in steps.enumerated() {
            positions[step] = positions[step] == nil ? i : -1
        }
        return positions
    }

    /// Longest order-preserving chain of unique, oriented graph steps.
    /// Both terminal steps are verified when walking the GBWT. No global
    /// sequence alignment, crossing anchors, or projected sample coordinates.
    static func chain(_ index: [GFAStep: Int], _ alt: [GFAStep]) -> [(ref: Int, alt: Int)] {
        let positions = unique(alt)
        var tails = [Int]()
        var links = [(ref: Int, alt: Int, prev: Int)]()
        for (i, step) in alt.enumerated() {
            guard let r = index[step], r >= 0, positions[step] == i else { continue }
            var lo = 0, hi = tails.count
            while lo < hi {
                let m = (lo + hi) / 2
                if links[tails[m]].ref < r { lo = m + 1 } else { hi = m }
            }
            links.append((r, i, lo == 0 ? -1 : tails[lo - 1]))
            if lo == tails.count { tails.append(links.count - 1) }
            else { tails[lo] = links.count - 1 }
        }
        var chain = [(Int, Int)]()
        var cursor = tails.last ?? -1
        while cursor >= 0 {
            let item = links[cursor]
            chain.append((item.ref, item.alt))
            cursor = item.prev
        }
        return chain.reversed()
    }
}

struct GBZTransitResult: Sendable {
    let key: GBZScan
    let plan: GBZTransitPlan?
    let message: String?
}

extension GBZState {
    var transitRange: ClosedRange<Int> {
        overviewRange ?? (transitFit ? trackBounds : region?.range ?? trackBounds)
    }

    var transitKey: GBZScan { GBZScan(track: track, range: transitRange) }

    func trace(_ key: GBZScan) async {
        guard transitResult?.key != key else { return }
        guard key.range.count <= 100_000 else {
            transitResult = GBZTransitResult(key: key, plan: nil, message: nil)
            return
        }
        do {
            try await Task.sleep(for: .milliseconds(60))
            // A single-base query would condition every example on carrying
            // the selected allele. Crop a wider context instead, clipped to
            // the recorded fragment so we never cross a reference gap.
            var query = key.range
            if query.count < 1000 {
                let spans = try await archive.referenceProfile(for: key.track)
                if let span = spans.first(where: { $0.range.contains(query.lowerBound) && $0.range.contains(query.upperBound) }) {
                    query = GBZScale(span.range, width: 1000, anchor: query.lowerBound + (query.count - 1) / 2).range
                }
            }
            let worker = Task.detached(priority: .userInitiated) { [archive, query] in
                try GBZTransitPlan(GBZTransitWalk.query(archive, track: key.track, range: query))
            }
            let plan = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: { worker.cancel() }
            guard !Task.isCancelled, key == transitKey else { return }
            transitResult = GBZTransitResult(key: key, plan: plan, message: plan.walk.reason)
        } catch {
            guard !Task.isCancelled, key == transitKey else { return }
            transitResult = GBZTransitResult(key: key, plan: nil, message: error.localizedDescription)
        }
    }
}
