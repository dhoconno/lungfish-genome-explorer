// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

/// Segment-local metadata reported by the producer. This does not establish an
/// alignment to other stable sequences or guarantee unique placement.
package struct GFAStableInterval: Sendable, Equatable {
    package let name: String
    package let rank: Int64
    package let range: Range<Int64>
}

extension GFASegment {
    package var stableInterval: GFAStableInterval? {
        guard let length, length > 0,
              let name = tags.first(where: { $0.hasPrefix("SN:Z:") })?.dropFirst(5),
              !name.isEmpty, !name.contains(" "), name != "*",
              let offsetTag = tags.first(where: { $0.hasPrefix("SO:i:") }),
              let rankTag = tags.first(where: { $0.hasPrefix("SR:i:") }),
              let offset = Int64(offsetTag.dropFirst(5)), offset >= 0,
              let rank = Int64(rankTag.dropFirst(5)), rank >= 0 else { return nil }
        let (end, overflow) = offset.addingReportingOverflow(length)
        guard !overflow else { return nil }
        return GFAStableInterval(name: String(name), rank: rank, range: offset..<end)
    }
}

extension GFAGraph {
    /// Find visits intersecting a zero-based half-open range local to a single
    /// path or W fragment. A base shared by an overlap can return several hits.
    /// The query clips at the right end and rejects negative local coordinates.
    /// A missing path length disables the coordinate axis for the whole record.
    package func occurrences(pathIndex: Int, in range: Range<Int64>, limit: Int = 50) -> [GFAOccurrence] {
        guard paths.indices.contains(pathIndex), limit > 0, !range.isEmpty, range.lowerBound >= 0 else { return [] }
        let path = paths[pathIndex]
        guard let length = path.length, range.lowerBound < length else { return [] }
        // Each verified overlap fits in both segments. Consequently both starts
        // and ends are nondecreasing, even for fully overlapping visits.
        var lower = 0
        var upper = path.ends.count
        while lower < upper {
            let mid = lower + (upper - lower) / 2
            if path.ends[mid] <= range.lowerBound { lower = mid + 1 }
            else { upper = mid }
        }
        var hits = [GFAOccurrence]()
        for i in lower..<path.ends.count {
            let start = i == 0 ? 0 : path.ends[i - 1] - Int64(path.trim[i])
            guard start < range.upperBound, hits.count < limit else { break }
            if path.ends[i] > start {
                hits.append(GFAOccurrence(pathIndex: pathIndex, stepIndex: i, offset: start))
            }
        }
        return hits
    }
}
