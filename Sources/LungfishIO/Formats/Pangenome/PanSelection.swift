// SPDX-License-Identifier: MIT
import Foundation

/// A path visit in source order. The branch is the next step in display order.
package struct PanSelection: Codable, Hashable, Sendable {
    package var pathIndex: Int?
    package var stepIndex: Int?
    package var segmentID: String
    package var reverse: Bool
    package var branch: GFAStep?
    package var segmentReverse: Bool

    package init(pathIndex: Int? = nil, stepIndex: Int? = nil, segmentID: String,
                 reverse: Bool = false, branch: GFAStep? = nil, segmentReverse: Bool = false) {
        self.pathIndex = pathIndex
        self.stepIndex = stepIndex
        self.segmentID = segmentID
        self.reverse = reverse
        self.branch = branch
        self.segmentReverse = segmentReverse
    }
}

extension GFAGraph {
    package var initialSelection: PanSelection {
        if let first = paths.first?.steps.first {
            return PanSelection(pathIndex: 0, stepIndex: 0, segmentID: first.id)
        }
        return PanSelection(segmentID: segments.first?.id ?? "")
    }

    package func accepts(_ s: PanSelection) -> Bool {
        guard segment(s.segmentID) != nil, s.branch.map({ segment($0.id) != nil }) ?? true else { return false }
        var source = GFAStep(id: s.segmentID, reverse: s.segmentReverse)
        if let p = s.pathIndex, let i = s.stepIndex {
            guard paths.indices.contains(p), paths[p].steps.indices.contains(i),
                  paths[p].steps[i].id == s.segmentID else { return false }
            source = paths[p].steps[i]
        } else if s.pathIndex != nil || s.stepIndex != nil { return false }
        guard let branch = s.branch else { return true }
        // The validated path can pass through an edge beyond the drawing budget.
        if let p = s.pathIndex, let i = s.stepIndex {
            let j = i + (s.reverse ? -1 : 1)
            let path = paths[p]
            if path.steps.indices.contains(j), !path.jumpAfter.contains(min(i, j)),
               path.steps[j] == (s.reverse ? branch.opposite : branch) { return true }
        }
        if s.reverse { source = source.opposite }
        return neighbors(of: source.id, limit: 100).contains { edge in
            !edge.isJump && ((source == edge.from && branch == edge.to)
                || (source == edge.to.opposite && branch == edge.from.opposite))
        }
    }

    package func focus(_ s: PanSelection) -> GFAStep {
        let strand: Bool
        if accepts(s), let p = s.pathIndex, let i = s.stepIndex {
            strand = paths[p].steps[i].reverse
        } else {
            strand = s.segmentReverse
        }
        return GFAStep(id: s.segmentID, reverse: strand != s.reverse)
    }

    /// Include the anchor continuation even on a busy junction. Use the smaller
    /// incidence list to locate its source record without loading the entire hub.
    package func localLinks(_ s: PanSelection) -> (links: [GFALink], clipped: Bool) {
        let result = neighbors(of: s.segmentID, limit: 101)
        var window = Array(result.prefix(100))
        let clipped = result.count > 100
        guard clipped, let p = s.pathIndex, let i = s.stepIndex, accepts(s) else { return (window, clipped) }
        let j = i + (s.reverse ? -1 : 1)
        let path = paths[p]
        guard path.steps.indices.contains(j) else { return (window, clipped) }
        let a = path.steps[min(i,j)], b = path.steps[max(i,j)]
        let jump = path.jumpAfter.contains(min(i,j))
        func matches(_ link: GFALink) -> Bool {
            link.isJump == jump && ((link.from == a && link.to == b)
                || (link.to.opposite == a && link.from.opposite == b))
        }
        if let index = window.firstIndex(where: matches) {
            window.insert(window.remove(at: index), at: 0)
        } else if clipped, let u = segmentIndex[a.id], let v = segmentIndex[b.id] {
            let candidates = incidents[u].count < incidents[v].count ? incidents[u] : incidents[v]
            if let id = candidates.first(where: { matches(links[$0]) }) {
                window.insert(links[id], at: 0)
            }
        }
        return (window, clipped)
    }

    package func support(_ s: PanSelection) -> [GFAOccurrence] {
        let selected = focus(s)
        return occurrences(of: s.segmentID).filter { hit in
            let path = paths[hit.pathIndex]
            let i = hit.stepIndex
            guard (path.steps[i].reverse != s.reverse) == selected.reverse else { return false }
            guard let branch = s.branch else { return true }
            let j = i + (s.reverse ? -1 : 1)
            return path.steps.indices.contains(j) && !path.jumpAfter.contains(min(i, j))
                && path.steps[j].id == branch.id && (path.steps[j].reverse != s.reverse) == branch.reverse
        }
    }

    package func segmentFASTA(_ selection: PanSelection) throws -> String {
        let step = focus(selection)
        return ">\(step.label)\n\(try sequence(for: step))\n"
    }

    package func pathFASTA(_ selection: PanSelection) throws -> String {
        guard accepts(selection), let p = selection.pathIndex else { throw PanError("Select a recorded path first.") }
        let bases = try sequence(for: paths[p])
        let displayed: String
        if selection.reverse {
            var bytes = [UInt8]()
            bytes.reserveCapacity(bases.utf8.count)
            try GFADNA.appendReverse(bases, to: &bytes)
            displayed = String(decoding: bytes, as: UTF8.self)
        } else {
            displayed = bases
        }
        return ">\(paths[p].id) strand=\(selection.reverse ? "-" : "+")\n\(displayed)\n"
    }

    package func evidenceTSV(_ selection: PanSelection) throws -> String {
        let first = focus(selection)
        let hits = support(selection)
        let sampleCount = Set(paths.compactMap(\.sample)).count
        var output = "path\tsample\thaplotype\tstep_1based\tfragment_offset_0based\tdisplay_strand\tsegment\tnext_segment\ttotal_path_records\tknown_samples\n"
        for hit in hits {
            try Task.checkCancellation()
            let path = paths[hit.pathIndex]
            let fields = [path.id, path.sample ?? "", path.haplotype ?? "", String(hit.stepIndex + 1),
                          hit.offset.map(String.init) ?? "", selection.reverse ? "-" : "+", first.label,
                          selection.branch?.label ?? "", String(paths.count), String(sampleCount)]
            output += fields.joined(separator: "\t") + "\n"
            guard output.utf8.count < 128 << 20 else { throw PanError("This table exceeds the 128 MB export limit.") }
        }
        return output
    }
}

package struct PanError: LocalizedError, Sendable {
    package var errorDescription: String?
    package init(_ text: String) { errorDescription = text }
}
