// SPDX-License-Identifier: MIT
import Foundation
import LungfishIO

struct PanPileupFilter: Equatable, Sendable {
    enum Match: String, CaseIterable, Sendable {
        case all = "All reads", single = "One copy", shared = "Shared", other = "No full match", unknown = "Unresolved"
    }
    var copy: Int?
    var minimum = 0
    var match = Match.all

    func accepts(_ read: PanPileupIndex.Read) -> Bool {
        if minimum > 0 && (read.mapq == 255 || read.mapq < minimum) { return false }
        if let copy, read.compatible?.contains(copy) != true { return false }
        let n = read.compatible?.count ?? 0
        switch match {
        case .all: return true
        case .single: return n == 1
        case .shared: return n > 1
        case .other: return read.compatible?.isEmpty == true
        case .unknown: return read.compatible == nil
        }
    }
}

/// One read end is one row, even when its walk occurs on many copies.
/// Per-copy tracks are projections onto the same guide as the pileup.
struct PanPileupLayout: Sendable {
    typealias Row = PanPileupWindow.Row
    let index: PanPileupIndex
    let window: PanPileupWindow
    let rows: [Row]
    let lanes: [[Row]]
    let depth: [Int]
    let peak: Int
    let omitted: Int
    let shared: Int
    let ambiguous: Int
    let byCopy: [[Int]] // positions in rows, never one entry per segment

    /// Equivalent to repeatedly painting 48% opacity, coalesced off the
    /// main actor. Saturation avoids redrawing a high-depth exon thousands
    /// of times. The exact depth and all row memberships stay available.
    struct Band: Equatable, Sendable {
        let bases: ClosedRange<Int>
        let layers: Int
    }
    let bands: [[Band]]

    private static func bands(_ rows: [Row], tracks: [[Int]], range: ClosedRange<Int>) throws -> [[Band]] {
        var result = [[Band]]()
        // Count runs via signed boundary events. Touch only covered endpoints
        // for sparse tracks, even in a wide window on a large cohort.
        var deltas = [Int](repeating: 0, count: range.count + 1)
        var seen = [Bool](repeating: false, count: deltas.count)
        var points = [Int]()
        func update(_ i: Int, _ delta: Int) {
            if !seen[i] {
                seen[i] = true
                points.append(i)
            }
            deltas[i] += delta
        }
        var work = 0
        for members in tracks {
            try Task.checkCancellation()
            for i in members {
                for segment in rows[i].segments {
                    work += 1
                    if work.isMultiple(of: 4096) { try Task.checkCancellation() }
                    guard work <= 12_000_000 else { throw PanError("Zoom in to compare fewer read segments.") }
                    update(segment.bases.lowerBound - range.lowerBound, 1)
                    update(segment.bases.upperBound - range.lowerBound + 1, -1)
                }
            }
            var spans = [Band]()
            var last = 0
            var count = 0
            for i in points.sorted() {
                let before = min(count, 10)
                count += deltas[i]
                if min(count, 10) != before {
                    if before > 0 {
                        let bases = (range.lowerBound + last)...(range.lowerBound + i - 1)
                        spans.append(Band(bases: bases, layers: before))
                    }
                    last = i
                }
                deltas[i] = 0
                seen[i] = false
            }
            result.append(spans)
            points.removeAll(keepingCapacity: true)
        }
        return result
    }

    @concurrent static func make(_ window: PanPileupWindow, index: PanPileupIndex,
                                 filter: PanPileupFilter) async throws -> Self {
        let rows = filter == PanPileupFilter() ? window.rows : try window.rows.filter {
            try Task.checkCancellation()
            return filter.accepts(index.reads[$0.id])
        }
        var tracks = Array(repeating: [Int](), count: index.copies.count)
        var lanes = [[Row]]()
        var ends = [Int]()
        var earliest = 0
        var deltas = Array(repeating: 0, count: window.range.count + 1)
        var shared = 0, ambiguous = 0, omitted = 0, assignments = 0
        let gap = max(1, window.range.count / 300)
        for (i, row) in rows.enumerated() {
            if i.isMultiple(of: 128) { try Task.checkCancellation() }
            let matches = index.reads[row.id].compatible ?? []
            if matches.count > 1 { shared += 1 }
            if row.ambiguous { ambiguous += 1 }
            else {
                assignments += matches.count
                guard assignments <= 4_000_000 else { throw PanError("Zoom in to compare fewer reads at once.") }
                for copy in matches { tracks[copy].append(i) }
                for segment in row.segments {
                    deltas[segment.bases.lowerBound - window.range.lowerBound] += 1
                    deltas[segment.bases.upperBound - window.range.lowerBound + 1] -= 1
                }
            }
            guard let first = row.segments.map(\.bases.lowerBound).min(),
                  let last = row.segments.map(\.bases.upperBound).max(), i - omitted < 8000 else {
                omitted += 1
                continue
            }
            if lanes.count == 512, first - earliest <= gap {
                omitted += 1
                continue
            }
            // Reserve space for the complete span so separated pieces remain selectable.
            if let lane = ends.firstIndex(where: { first - $0 > gap }) {
                ends[lane] = last
                lanes[lane].append(row)
            } else if lanes.count < 512 {
                lanes.append([row])
                ends.append(last)
            } else {
                omitted += 1
                earliest = ends.min() ?? 0
            }
        }
        var total = 0
        let depth = deltas.dropLast().map { total += $0; return total }
        return Self(index: index, window: window, rows: rows, lanes: lanes,
                    depth: depth, peak: depth.max() ?? 0, omitted: omitted,
                    shared: shared, ambiguous: ambiguous, byCopy: tracks,
                    bands: try bands(rows, tracks: tracks, range: window.range))
    }
}

extension PanPileupIndex.Copy {
    var displayName: String {
        phase == Int(UInt32.max) ? "\(sample) · copy not numbered" : "\(sample) · copy \(phase)"
    }
}
