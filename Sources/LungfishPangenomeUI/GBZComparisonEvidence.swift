// SPDX-License-Identifier: MIT
import Foundation

extension GBZComparison {
    /// One entry per member, independent of the normalized step class.
    /// A bridge describes the whole run. Its individual cells remain unknown.
    struct Evidence: Sendable, Equatable {
        var note: String?
        var symbol: String?
        var bridge: ClosedRange<Int>?  // Reference bases strictly between outer anchors.
        var columns: Range<Int>?       // Zero-based block indices covered by that comparison.
    }

    /// Locations are meaningful only when the canonical segment occurs once
    /// across the member's fragments, counting both stored orientations.
    struct Boundary: Sendable {
        var count = 0
        var path = -1
        var contig = ""
        var step = 0
        var start = 0
        var end = 0
        var flipped = false

        func connects(_ other: Self) -> Bool {
            count == 1 && other.count == 1 && path == other.path && flipped == other.flipped
                && (flipped ? step > other.step : step < other.step)
        }

        func interior(to other: Self) -> Int {
            max(start, other.start) - min(end, other.end) - 1
        }

        /// Remote occurrences could be different loci. Treat them as a
        /// placement uncertainty without consuming the word comparison budget.
        func local(to other: Self, referenceBases: Int) -> Bool {
            abs(step - other.step) - 1 <= 128_000 && interior(to: other) <= max(100_000, 4 * referenceBases)
        }

        func location(to other: Self) -> String {
            let lo = min(start, other.start), hi = max(end, other.end)
            return "\(contig) \(lo.formatted())–\(hi.formatted()) · fragment \(path + 1) · \(flipped ? "reverse" : "forward")"
        }
    }

    // A single distant paralog must not mark every intervening segment as
    // displaced. Keep anchors that are mandatory in every longest ordered
    // chain on their fragment and strand. Mark both sides of a tied choice.
    private static func ambiguousOrder(_ row: [Boundary]) -> Set<Int> {
        var conflicts = Set<Int>()
        let ids = row.indices.filter { row[$0].count == 1 }
        let groups = Dictionary(grouping: ids) { row[$0].path * 2 + (row[$0].flipped ? 1 : 0) }
        for ids in groups.values {
            var left = Array(repeating: 1, count: row.count)
            var right = left
            var longest = 1
            for j in ids {
                for i in ids where i < j && row[i].connects(row[j]) {
                    left[j] = max(left[j], left[i] + 1)
                }
                longest = max(longest, left[j])
            }
            for i in ids.reversed() {
                for j in ids where j > i && row[i].connects(row[j]) {
                    right[i] = max(right[i], right[j] + 1)
                }
            }
            let viable = ids.filter { left[$0] + right[$0] - 1 == longest }
            let levels = Dictionary(grouping: viable) { left[$0] }
            for i in ids where left[i] + right[i] - 1 != longest || levels[left[i]]?.count != 1 {
                conflicts.insert(i)
            }
        }
        return conflicts
    }

    private struct Placement {
        var dominant: Bool?
        var warning: String?
    }

    /// A fragment's stored orientation is arbitrary. Count its unique
    /// anchors independently, including when two fragments share a contig.
    /// Split by physical gaps in walk order so a single distant copy cannot
    /// split the main locus into two competing groups in reference order.
    private static func placements(_ row: [Boundary], reference: [Boundary]) -> [Placement] {
        var result = Array(repeating: Placement(), count: row.count)
        let visits = row.indices.filter { row[$0].count == 1 }
        let fragments = Dictionary(grouping: visits) { row[$0].path }
        for ids in fragments.values {
            let reverse = ids.filter { row[$0].flipped }.count
            let forward = ids.count - reverse
            if max(reverse, forward) >= 2 && max(reverse, forward) * 3 >= ids.count * 2 {
                for i in ids { result[i].dominant = reverse > forward }
            }

            var groups = [[Int]]()
            for i in ids.sorted(by: { row[$0].step < row[$1].step }) {
                if let j = groups.last?.last,
                   row[j].local(to: row[i], referenceBases: reference[j].interior(to: reference[i])) {
                    groups[groups.count - 1].append(i)
                } else {
                    groups.append([i])
                }
            }
            guard groups.count > 1, let peak = groups.map(\.count).max() else { continue }
            let tied = groups.filter { $0.count == peak }.count > 1
            let reason = tied ? "Distant groups of anchors tie on this fragment. Main placement unclear"
                : "Far from the main placement on this fragment"
            for group in groups where tied || group.count < peak {
                for i in group { result[i].warning = reason }
            }
        }
        return result
    }

    /// At most 49 boundaries per row. Look for changes of orientation and
    /// conflicts with the order of other unique anchors on the same fragment.
    /// Neither is a structural variant call or a claim of synteny.
    static func explain(_ row: [Boundary], reference: [Boundary], cells: [Cell], mainPath: Int?) -> [Evidence] {
        let positions = placements(row, reference: reference)
        let conflicts = ambiguousOrder(row)
        var result = [Evidence]()
        for i in cells.indices {
            let a = row[i], b = row[i + 1]
            let bases = reference[i].interior(to: reference[i + 1])
            let displaced = conflicts.contains(i) || conflicts.contains(i + 1)
            result.append(describe(a, b, cell: cells[i], referenceBases: bases,
                                   placement: positions[i], displaced: displaced, mainPath: mainPath))
        }

        // Bridge only a contiguous run of *missing* interior anchors.
        // A repeated or discordant anchor is a hard break, never skipped.
        var i = 0
        while i < cells.count {
            let lo = i
            i += 1
            while i < row.count && row[i].count == 0 { i += 1 }
            guard i < row.count, i > lo + 1 else { continue }
            let a = row[lo], b = row[i]
            guard a.connects(b), cells[lo..<i].allSatisfy({ $0 == .unresolved }) else { continue }
            let start = reference[lo].end + 1, end = reference[i].start - 1
            guard start <= end else { continue }
            let bases = end - start + 1
            let span = a.interior(to: b)
            let detail: Evidence
            if !a.local(to: b, referenceBases: bases) {
                detail = Evidence(note: "Outer anchors too far apart for local comparison (\(span.formatted()) bp between them).",
                                  symbol: "↗")
            } else if conflicts.contains(lo) || conflicts.contains(i) {
                detail = Evidence(note: "Outer anchors conflict with the order elsewhere on this fragment.", symbol: "↗")
            } else {
                let summary = span == 0 ? "Direct step skips \(bases.formatted()) reference bp"
                    : "Different walk · \(span.formatted()) bp between anchors versus \(bases.formatted()) reference bp"
                let warning = positions[lo].warning.map { " " + $0 + "." } ?? ""
                detail = Evidence(note: "\(summary). Across \(i - lo) blocks, individual routes unresolved. \(a.location(to: b)).\(warning)",
                                  symbol: span == 0 ? "↷" : "≠", bridge: start...end, columns: lo..<i)
            }
            for column in lo..<i { result[column] = detail }
        }
        return result
    }

    private static func describe(_ a: Boundary, _ b: Boundary, cell: Cell, referenceBases: Int,
                                 placement: Placement, displaced: Bool, mainPath: Int?) -> Evidence {
        if a.count > 1 || b.count > 1 {
            return Evidence(note: "Repeated boundary anywhere on this haplotype. Visits · left \(a.count), right \(b.count). No unique placement.")
        }
        if a.count == 0 || b.count == 0 {
            let missing = a.count == b.count ? "Both anchors missing" : (a.count == 0 ? "Left anchor missing" : "Right anchor missing")
            return Evidence(note: "\(missing) on this member’s recorded paths.")
        }
        guard a.path == b.path else {
            return Evidence(note: "Anchors on separate fragments (\(a.contig) \(a.start.formatted()) and \(b.contig) \(b.start.formatted())).")
        }
        guard a.connects(b) else {
            return Evidence(note: "Anchor order or orientations disagree on \(a.contig) at \(a.start.formatted()) and \(b.start.formatted()).",
                            symbol: a.flipped == b.flipped ? "↗" : "↶")
        }
        let location = a.location(to: b)
        guard a.local(to: b, referenceBases: referenceBases) else {
            return Evidence(note: "Outside local comparison · \(a.interior(to: b).formatted()) bp between anchors. \(location).",
                            symbol: "↗")
        }
        guard cell != .unresolved else { return Evidence(note: "Steps not checked within the search budget. \(location).") }
        var detail = [String]()
        var symbol: String?
        if case .alternative = cell {
            let pathBases = a.interior(to: b)
            detail.append("Path \(pathBases.formatted()) bp · reference \(referenceBases.formatted()) bp between boundaries")
            if pathBases == 0 && referenceBases > 0 {
                detail.append("Direct join skips the intervening reference bases")
                symbol = "↷"
            }
        }
        detail.append(location)
        if let dominant = placement.dominant {
            if a.flipped != dominant {
                detail.append("Reversed relative to the main anchor direction")
                symbol = symbol ?? "↶"
            }
        } else {
            detail.append("Main anchor direction unclear on this fragment")
            symbol = symbol ?? "↗"
        }
        if let warning = placement.warning {
            detail.append(warning)
            symbol = symbol ?? "↗"
        }
        if displaced {
            detail.append("Out of order relative to other anchors on this fragment")
            symbol = symbol ?? "↗"
        } else if let mainPath, a.path != mainPath {
            detail.append("On a different fragment from the main trace")
        }
        detail.append("Only graph steps compared")
        return Evidence(note: detail.joined(separator: ". ") + ".", symbol: symbol)
    }
}
