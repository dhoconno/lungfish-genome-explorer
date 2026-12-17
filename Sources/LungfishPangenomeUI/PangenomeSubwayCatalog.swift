// SPDX-License-Identifier: MIT

import LungfishIO

extension SubwayRoutes {
    struct Copy: Hashable {
        let sample: String
        let phase: String
    }

    /// Transient per-signature accumulation. Only summaries, never full sets
    /// of haplotypes or record IDs, survive in the map and catalog.
    struct Group {
        let signature: Signature
        var path: Int
        var step: Int
        var reverse: Bool
        var followed = false
        var count = 0
        var references = [String: Int]()
        var haplotypes = Set<Copy>()
        var lastRecord: Int?
        var repeated = 0
        var opposite = 0
        var left: Boundary?
        var right: Boundary?

        mutating func include(_ record: GFAPath, _ hit: GFAOccurrence, _ reversed: Bool,
                              _ copy: Copy?, _ reference: String?, followed: Bool) {
            let delta = reversed ? -1 : 1
            let start = Boundary.at(record, hit.stepIndex - delta * signature.center, -delta)
            let end = Boundary.at(record, hit.stepIndex + delta * (signature.steps.count - 1 - signature.center), delta)
            left = left == nil || left == start ? start : .mixed
            right = right == nil || right == end ? end : .mixed
            if let copy { haplotypes.insert(copy) }
            if let reference { references[reference, default: 0] += 1 }
            // GFAGraph indexes occurrences by source record, then step.
            if lastRecord == hit.pathIndex { repeated += 1 }
            lastRecord = hit.pathIndex
            count += 1
            if reversed { opposite += 1 }
            if followed {
                self.followed = true
                path = hit.pathIndex
                step = hit.stepIndex
                reverse = reversed
            }
        }

        func route(line: Int?) -> Route {
            Route(steps: signature.steps, center: signature.center, count: count,
                  pathIndex: path, stepIndex: step, reverse: reverse, followed: followed,
                  referenceNames: references.keys.sorted(), haplotypeCount: haplotypes.count,
                  left: left ?? .end, right: right ?? .end, referenceVisits: references,
                  repeatedRecordVisits: repeated, oppositeVisits: opposite, displayLine: line)
        }
    }

    /// Rank by support with ties in order of first occurrence. Selecting a
    /// representative changes line priority but never reorders the catalog.
    static func assemble(_ groups: [Group], visits: Int, key: PanSelection, prior: [Route],
                         branchCopies: [GFAStep: Int], branchReferences: [GFAStep: [String]]) -> SubwayRoutes {
        let ranked = groups.indices.sorted {
            groups[$0].count == groups[$1].count ? $0 < $1 : groups[$0].count > groups[$1].count
        }
        var shown = [Int]()
        var represented = Set<GFAStep>()
        func include(_ i: Int) {
            guard shown.count < lineLimit, !shown.contains(i) else { return }
            shown.append(i)
            if let next = groups[i].signature.next { represented.insert(next) }
        }
        if let anchor = ranked.first(where: { groups[$0].followed }) { include(anchor) }
        if let branch = key.branch, !represented.contains(branch),
           let index = ranked.first(where: { groups[$0].signature.next == branch }) { include(index) }
        for index in ranked where shown.count < lineLimit {
            if let next = groups[index].signature.next, !represented.contains(next) { include(index) }
        }
        for index in ranked where shown.count < lineLimit { include(index) }

        // Preserve slots by matching the signed steps AND focal ordinal.
        if !prior.isEmpty {
            var ordered = [Int?](repeating: nil, count: shown.count)
            var newcomers = [Int]()
            for i in shown {
                let signature = groups[i].signature
                if let index = prior.firstIndex(where: { $0.center == signature.center && $0.steps == signature.steps }),
                   ordered.indices.contains(index) {
                    ordered[index] = i
                } else {
                    newcomers.append(i)
                }
            }
            var replacements = newcomers.makeIterator()
            shown = ordered.compactMap { $0 ?? replacements.next() }
        }
        let routes = shown.enumerated().map { groups[$0.element].route(line: $0.offset + 1) }
        // Reuse each visible route in the catalog so its line, count and
        // representative always match, including selections in a repeat.
        let catalog = ranked.map { i in
            if let index = shown.firstIndex(of: i) { return routes[index] }
            return groups[i].route(line: nil)
        }
        return SubwayRoutes(routes: routes, visits: visits, omitted: visits - routes.reduce(0) { $0 + $1.count },
                            branchCopies: branchCopies, branchReferences: branchReferences,
                            catalog: catalog, uncataloguedVisits: visits - catalog.reduce(0) { $0 + $1.count })
    }
}
