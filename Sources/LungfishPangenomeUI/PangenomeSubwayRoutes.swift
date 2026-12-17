// SPDX-License-Identifier: MIT

import LungfishIO

/// Local walks oriented to the selected segment. A count is a count of
/// visits, including repeats and reference paths. No unobserved link creates
/// a route, and no path crosses a jump or a source fragment boundary.
struct SubwayRoutes: Sendable {
    enum Boundary: String, Sendable {
        case more = "More steps"
        case clipped = "Outside region"
        case gap = "Gap"
        case end = "Recording boundary"
        case mixed = "Mixed boundaries"

        static func at(_ path: GFAPath, _ i: Int, _ delta: Int) -> Boundary {
            if path.steps.indices.contains(i + delta) {
                return path.jumpAfter.contains(min(i, i + delta)) ? .gap : .more
            }
            if let origin = path.gbzOrigin, delta < 0 ? origin.clippedLeft : origin.clippedRight { return .clipped }
            return .end
        }
    }

    struct Route: Sendable {
        let steps: [GFAStep]
        let center: Int
        let count: Int
        let pathIndex: Int
        /// Source step ordinal of the focus in the representative record.
        let stepIndex: Int
        /// True if displaying the reverse complement of the source record.
        let reverse: Bool
        let followed: Bool
        /// Distinct sample names explicitly marked by a reference header tag.
        let referenceNames: [String]
        /// Number of observed visits per explicit reference, including repeats.
        let referenceVisits: [String: Int]
        /// Excess visits to this route from the same source record or fragment.
        let repeatedRecordVisits: Int
        /// Visits read in the opposite orientation from the displayed route.
        let oppositeVisits: Int
        /// One-based map line. Nil for a catalog entry not currently drawn.
        let displayLine: Int?
        let haplotypeCount: Int
        let left: Boundary
        let right: Boundary

        init(steps: [GFAStep], center: Int, count: Int, pathIndex: Int, stepIndex: Int,
             reverse: Bool, followed: Bool, referenceNames: [String] = [], haplotypeCount: Int = 0,
             left: Boundary = .end, right: Boundary = .end,
             referenceVisits: [String: Int] = [:], repeatedRecordVisits: Int = 0, oppositeVisits: Int = 0,
             displayLine: Int? = nil) {
            self.steps = steps
            self.center = center
            self.count = count
            self.pathIndex = pathIndex
            self.stepIndex = stepIndex
            self.reverse = reverse
            self.followed = followed
            self.referenceNames = referenceNames
            self.referenceVisits = referenceVisits
            self.repeatedRecordVisits = repeatedRecordVisits
            self.oppositeVisits = oppositeVisits
            self.displayLine = displayLine
            self.haplotypeCount = haplotypeCount
            self.left = left
            self.right = right
        }

        /// A station always leads back to the specific source occurrence.
        func target(at i: Int) -> PanSelection {
            let column = steps.indices.contains(i) ? i : center
            let delta = column - center
            return PanSelection(pathIndex: pathIndex, stepIndex: stepIndex + (reverse ? -delta : delta),
                                segmentID: steps[column].id, reverse: reverse)
        }
    }

    let routes: [Route]
    let visits: Int
    let omitted: Int
    let branchCopies: [GFAStep: Int]
    let branchReferences: [GFAStep: [String]]

    /// All retained groups by decreasing visit count, independent of line order.
    let catalog: [Route]
    let uncataloguedVisits: Int
    var catalogueComplete: Bool { uncataloguedVisits == 0 }

    static let lineLimit = 6
    // Keep the first 512 groups plus at most six novel continuations, the
    // requested branch and the followed visit. All retained counts are exact.
    private static let candidateLimit = 512
    private static let visitLimit = 131_072

    /// The center is part of the key. In a short tandem repeat the *entire*
    /// step vector can be identical for two different visits on one path.
    struct Signature: Hashable {
        let steps: [GFAStep]
        let center: Int
        private static let radius = 5

        var next: GFAStep? { center + 1 < steps.count ? steps[center + 1] : nil }

        init(_ path: GFAPath, at index: Int, reverse: Bool) {
            let delta = reverse ? -1 : 1
            var first = index
            for _ in 0..<Self.radius {
                let previous = first - delta
                guard path.steps.indices.contains(previous),
                      !path.jumpAfter.contains(min(previous, first)) else { break }
                first = previous
            }
            let before = abs(first - index)
            var values = [GFAStep]()
            values.reserveCapacity(before + 1 + Self.radius)
            var cursor = first
            for _ in 0..<(before + 1 + Self.radius) {
                let step = path.steps[cursor]
                values.append(GFAStep(id: step.id, reverse: step.reverse != reverse))
                let next = cursor + delta
                guard path.steps.indices.contains(next),
                      !path.jumpAfter.contains(min(cursor, next)) else { break }
                cursor = next
            }
            steps = values
            center = before
        }
    }

    static func make(_ graph: GFAGraph, _ key: PanSelection, preserving prior: [Route] = []) throws -> SubwayRoutes {
        try Task.checkCancellation()
        let focus = graph.focus(key)
        let visits = graph.occurrences(of: focus.id)
        let empty = SubwayRoutes(routes: [], visits: visits.count, omitted: visits.count,
                                 branchCopies: [:], branchReferences: [:], catalog: [], uncataloguedVisits: visits.count)
        // Never publish approximate counts after a partial scan.
        guard !visits.isEmpty, visits.count <= visitLimit else { return empty }
        let referenceNames = Set(graph.headerTags.filter { $0.hasPrefix("RS:Z:") }
            .flatMap { $0.dropFirst(5).split(separator: " ").map(String.init) })
        var groups = [Group]()
        var slots = [Signature: Int]()
        var continuations = Set<GFAStep>()
        var copies = [GFAStep: Set<Copy>]()
        var references = [GFAStep: Set<String>]()
        var byteBudget = 64 << 20

        // Reserve the followed signature from its first occurrence, which
        // may be earlier than the requested representative and beyond the cap.
        var anchor: Signature?
        if let record = key.pathIndex, let step = key.stepIndex, graph.paths.indices.contains(record) {
            let path = graph.paths[record]
            if path.steps.indices.contains(step), path.steps[step].id == focus.id {
                anchor = Signature(path, at: step, reverse: path.steps[step].reverse != focus.reverse)
            }
        }

        for (ordinal, hit) in visits.enumerated() {
            if ordinal & 255 == 0 { try Task.checkCancellation() }
            let path = graph.paths[hit.pathIndex]
            let reverse = path.steps[hit.stepIndex].reverse != focus.reverse
            let signature = Signature(path, at: hit.stepIndex, reverse: reverse)
            for step in signature.steps { byteBudget -= step.id.utf8.count }
            byteBudget -= path.sample?.utf8.count ?? 0
            byteBudget -= path.haplotype?.utf8.count ?? 0
            guard byteBudget >= 0 else { return empty }
            var copy: Copy?
            var reference: String?
            if let sample = path.sample {
                if referenceNames.contains(sample) {
                    reference = sample
                    if let next = signature.next { references[next, default: []].insert(sample) }
                } else if let phase = path.haplotype {
                    let label = Copy(sample: sample, phase: phase)
                    copy = label
                    if let next = signature.next { copies[next, default: []].insert(label) }
                }
            }
            let slot: Int
            if let existing = slots[signature] {
                slot = existing
            } else {
                var newBranch = false
                if let next = signature.next, continuations.count < lineLimit || next == key.branch {
                    newBranch = continuations.insert(next).inserted
                }
                guard groups.count < candidateLimit || newBranch || anchor == signature else { continue }
                slot = groups.count
                slots[signature] = slot
                groups.append(Group(signature: signature, path: hit.pathIndex, step: hit.stepIndex, reverse: reverse))
            }
            let followed = hit.pathIndex == key.pathIndex && hit.stepIndex == key.stepIndex
            groups[slot].include(path, hit, reverse, copy, reference, followed: followed)
        }

        try Task.checkCancellation()
        return assemble(groups, visits: visits.count, key: key, prior: prior,
                        branchCopies: copies.mapValues { $0.count },
                        branchReferences: references.mapValues { $0.sorted() })
    }
}
