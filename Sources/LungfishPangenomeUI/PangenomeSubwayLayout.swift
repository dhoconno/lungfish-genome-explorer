// SPDX-License-Identifier: MIT

import LungfishIO

/// A station is a shared oriented step in an ordered column, not an
/// assertion of homology. Repeats on the same line occupy distinct columns.
/// Edge geometry never determines connectivity. Only recorded steps do.
struct SubwayLayout: Sendable {
    struct Station: Sendable {
        let step: GFAStep
        let lanes: [Int]
    }
    struct Column: Sendable {
        let ordinals: [Int: Int]
        let stations: [Station]
        /// A lane can pass through an insertion column without visiting a stop.
        let bypass: [Int]
    }
    let columns: [Column]
    let center: Int

    init(_ lines: [SubwayRoutes.Route]) {
        let left = Self.wing(lines, direction: -1)
        let right = Self.wing(lines, direction: 1)
        let focus = Dictionary(uniqueKeysWithValues: lines.indices.map { ($0, lines[$0].center) })
        let cells = Array(left.reversed()) + [focus] + right
        center = left.count
        columns = cells.indices.map { index in
            let row = cells[index]
            var grouped = [GFAStep: [Int]](), order = [GFAStep](), bypass = [Int]()
            for lane in lines.indices {
                if let ordinal = row[lane] {
                    let step = lines[lane].steps[ordinal]
                    if grouped[step] == nil { order.append(step) }
                    grouped[step, default: []].append(lane)
                } else if cells.prefix(index).contains(where: { $0[lane] != nil }),
                          cells.dropFirst(index + 1).contains(where: { $0[lane] != nil }) {
                    bypass.append(lane)
                }
            }
            return Column(ordinals: row, stations: order.map { Station(step: $0, lanes: grouped[$0] ?? []) },
                          bypass: bypass)
        }
    }

    /// Align each flank independently to the existing set of lines. Prefer
    /// matching signed steps over equally spaced columns. Use a gap to leave
    /// room for an observed detour when a later step rejoins the other lines.
    private static func wing(_ lines: [SubwayRoutes.Route], direction: Int) -> [[Int: Int]] {
        var cells = [[Int: Int]]()
        for (lane, line) in lines.enumerated() {
            let steps = Array(stride(from: line.center + direction, to: direction > 0 ? line.steps.count : -1, by: direction))
            let m = cells.count, n = steps.count
            var scores = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)
            var moves = scores
            for i in (0...m).reversed() {
                for j in (0...n).reversed() {
                    if i == m { moves[i][j] = 1; scores[i][j] = j - n; continue }
                    if j == n { moves[i][j] = 2; scores[i][j] = i - m; continue }
                    let same = cells[i].contains { lines[$0.key].steps[$0.value] == line.steps[steps[j]] }
                    let options = [scores[i+1][j+1] + (same ? 12 : 0), scores[i][j+1] - 1, scores[i+1][j] - 1]
                    let score = options.max() ?? 0
                    scores[i][j] = score
                    moves[i][j] = options.firstIndex(of: score) ?? 0
                }
            }
            var i = 0, j = 0, result = [[Int: Int]]()
            while i < m || j < n {
                let move = moves[i][j]
                var row = [Int: Int]()
                if move != 1 { row = cells[i]; i += 1 }
                if move != 2 { row[lane] = steps[j]; j += 1 }
                result.append(row)
            }
            cells = result
        }
        return cells
    }
}

extension SubwayRoutes.Route {
    var nextStep: GFAStep? { steps.indices.contains(center + 1) ? steps[center + 1] : nil }
}

extension PangenomeGraphSnapshot {
    /// Only report a split coordinate for the actual forward reference visit.
    /// A selected base can be in the middle of a long segment.
    func splitBase(in graph: GFAGraph, reference: Int?) -> UInt64? {
        guard !key.reverse, let reference, key.pathIndex == reference, graph.paths.indices.contains(reference),
              let start = contigBase(on: graph.paths[reference]), let length = graph.segment(focus.id)?.length,
              length > 0, outgoing.filter({ !$0.jump }).count > 1 else { return nil }
        return start + UInt64(length - 1)
    }
}
