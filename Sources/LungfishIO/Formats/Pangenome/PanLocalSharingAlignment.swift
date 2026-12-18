// SPDX-License-Identifier: MIT
import Foundation

extension PanLocalSharing {
    /// Supplied externally. A resolved assignment certifies that all compatible
    /// copies refer to this interval. Graph-wide compatibility cannot prove it.
    package enum Assignment: Sendable {
        case resolved(Interval)
        case switching
        case unlocalized
    }

    /// One graph placement. The index is a zero-based GAF record number,
    /// never an end ordinal. Query names can recur across ends and placements.
    package struct Alignment: Sendable {
        package let index: Int
        package let graphSHA256: String
        package let query: String
        package let walk: String
        package let pathRange: Range<Int>
        package let secondary: Bool
        package let clipped: Bool
        /// Nil means unmapped or unresolved. Empty means no full walk match.
        package let compatible: [Copy]?

        init(index: Int, digest: String, row: PanReadGAF, matches: [Int]?, matcher: PanReadMatcher) {
            self.index = index
            graphSHA256 = digest
            // Only the opt-in observer pays for reconstructing the original
            // query label and materializing a sample and phase list.
            let escaped = String(row.tsv.prefix { $0 != "\t" })
            query = escaped.removingPercentEncoding ?? escaped
            walk = row.walk
            pathRange = row.pathStart..<row.pathEnd
            secondary = row.secondary
            clipped = row.clipped
            compatible = matches?.map { id in
                let entry = matcher.assemblies[id]
                return Copy(sample: entry.sample, phase: entry.phase)
            }
        }

        package func placement(assignedTo assignment: Assignment) -> Placement {
            switch assignment {
            case .switching: return .switching
            case .unlocalized: return .unlocalized
            case .resolved(let interval):
                guard interval.graphSHA256 == graphSHA256 else { return .unlocalized }
                guard let compatible, !compatible.isEmpty else { return .incomplete }
                return .resolved(interval: interval, compatible: compatible)
            }
        }
    }
}
