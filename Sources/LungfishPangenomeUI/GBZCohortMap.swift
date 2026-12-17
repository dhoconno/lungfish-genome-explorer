// SPDX-License-Identifier: MIT
import Foundation
import LungfishIO

/// A cohort is a set of sample + phase identities. Fragments remain separate.
/// Anchors drive a schematic comparison, never a liftover or a genotype call.
struct GBZCohortMap: Sendable {
    struct Member: Sendable, Identifiable {
        let id: String
        let fragments: [Int]
        let isReference: Bool
        let trace: Trace?
        let crossings: [GBZCohortEvidence.Span]
        let copies: [GBZCohortEvidence.Span]
        var consensus: GBZCohortLabels.Consensus?
        var labels: [GBZCohortLabels.Label]?

        var group: String {
            guard let labels else { return "No annotation data" }
            let direct = labels.filter { !$0.related }
            if direct.isEmpty { return labels.isEmpty ? "No matching label" : "Related labels" }
            let hints = Set(direct.flatMap(\.hints)).sorted()
            if !hints.isEmpty { return hints.joined(separator: " / ") }
            return Set(direct.map(\.name)).sorted().joined(separator: " · ")
        }
    }

    struct Trace: Sendable {
        let path: Int
        let reverse: Bool
        let source: ClosedRange<Int>
        let covered: ClosedRange<Int>
        let bends: [Range<Int>]
        let anchors: Int
        let bypass: Bool
    }

    let range: ClosedRange<Int>
    let feature: ClosedRange<Int>?
    let limited: Bool
    var members: [Member]
    let names: [String]
    let contigs: [String]
    var canCompareGenes: Bool { members.contains { ($0.consensus?.count ?? 0) > 0 } }
    var hasHints: Bool { members.contains { $0.labels?.contains { !$0.hints.isEmpty } == true } }

    private struct Anchor {
        let ref: Int
        let alt: Int
    }

    static func query(_ index: GBZCohortIndex, track: PanGBZ.Track, range: ClosedRange<Int>,
                      feature: ClosedRange<Int>?) throws -> Self {
        let walks = index.walks
        var phases = [String: Set<Int>]()
        for walk in walks { phases[walk.path.sample, default: []].insert(walk.path.phase) }
        let names = walks.map { walk in
            let p = walk.path
            return phases[p.sample]?.count == 1 ? p.sample : p.sample + "#" + String(p.phase)
        }
        let grouped = Dictionary(grouping: walks.indices, by: { names[$0] })
        guard range.count <= 100_000, let refID = walks.indices.first(where: {
            names[$0] == track.reference && walks[$0].path.contig == track.contig &&
                walks[$0].first <= range.lowerBound && walks[$0].last >= range.upperBound
        }) else { throw PanError("This interval needs one continuous reference fragment.") }
        let ref = walks[refID]
        let selected = feature.flatMap { ref.first <= $0.lowerBound && $0.upperBound <= ref.last ? $0 : nil }
        let evidence = try GBZCohortEvidence.query(index: index, reference: refID, range: range, feature: selected)
        let edges = Dictionary(grouping: evidence.crossings, by: { names[$0.pathIndex] })
        let copies = Dictionary(grouping: evidence.copies, by: { names[$0.pathIndex] })
        let pad = max(1_000, min(12_000, range.count / 4))
        guard let first = ref.step(at: max(ref.first, range.lowerBound - pad)),
              let last = ref.step(at: min(ref.last, range.upperBound + pad)) else { throw PanError("Missing reference.") }
        var count = [Int: Int]()
        for i in first...last { count[ref.handle(i) >> 1, default: 0] += 1 }
        var matches = Array(repeating: [Anchor](), count: walks.count * 2)
        var budget = 1_500_000
        var limited = evidence.limited
        // Each candidate is unique within this reference context and on
        // this particular fragment. Repeats are counted separately above.
        for i in first...last {
            if i & 127 == 0 { try Task.checkCancellation() }
            let handle = ref.handle(i)
            guard count[handle >> 1] == 1 else { continue }
            let hits = index.occurrences(of: handle >> 1)
            guard hits.count <= max(128, grouped.count * 6) else { continue }
            guard hits.count <= budget else { limited = true; break }
            budget -= hits.count
            for j in hits.indices {
                let hit = hits[j]
                let path = hit.pathIndex
                if path == refID || (j > hits.startIndex && hits[j - 1].pathIndex == path)
                    || (j + 1 < hits.endIndex && hits[j + 1].pathIndex == path) { continue }
                let dir = walks[path].handle(hit.stepIndex) == handle ? 0 : 1
                matches[path * 2 + dir].append(Anchor(ref: i, alt: hit.stepIndex))
            }
        }
        let order = grouped.keys.sorted { a, b in
            if a == track.reference || b == track.reference { return a == track.reference && a != b }
            return a < b
        }
        var members = [Member]()
        for name in order {
            try Task.checkCancellation()
            let paths = grouped[name] ?? []
            var trace: Trace?
            if name == track.reference {
                trace = Trace(path: refID, reverse: false, source: range, covered: range,
                              bends: [], anchors: last - first + 1, bypass: false)
            } else {
                for p in paths {
                    for d in 0...1 {
                        let hits = matches[p * 2 + d]
                        guard hits.count >= 2, hits.count > (trace?.anchors ?? 0) else { continue }
                        let candidate = try project(hits, ref, walks[p], p, d == 1, range, selected)
                        if let candidate, candidate.anchors > (trace?.anchors ?? 0) { trace = candidate }
                    }
                }
            }
            members.append(Member(id: name, fragments: paths, isReference: name == track.reference,
                                  trace: trace, crossings: edges[name] ?? [], copies: copies[name] ?? []))
        }
        return Self(range: range, feature: selected, limited: limited, members: members,
                    names: names, contigs: walks.map { $0.path.contig })
    }

    private static func project(_ hits: [Anchor], _ r: GBZCohortIndex.Walk, _ a: GBZCohortIndex.Walk,
                                _ path: Int, _ reverse: Bool, _ range: ClosedRange<Int>,
                                _ feature: ClosedRange<Int>?) throws -> Trace? {
        var tails = [Int](), prev = [Int]()
        for (i, hit) in hits.enumerated() {
            var lo = 0, hi = tails.count
            while lo < hi {
                let mid = (lo + hi) / 2
                let v = hits[tails[mid]].alt
                if reverse ? v > hit.alt : v < hit.alt { lo = mid + 1 } else { hi = mid }
            }
            prev.append(lo == 0 ? -1 : tails[lo - 1])
            if lo == tails.count { tails.append(i) } else { tails[lo] = i }
        }
        var i = tails.last ?? -1
        var chain = [Anchor]()
        while i >= 0 { chain.append(hits[i]); i = prev[i] }
        chain.reverse()
        var best = 0..<0
        let maxJump = max(10_000, 2 * range.count)
        var start = 0
        for j in 1...chain.count {
            if j < chain.count, abs(a.start(chain[j].alt) - a.start(chain[j - 1].alt)) <= maxJump { continue }
            if j - start > best.count, r.start(chain[start].ref) <= range.upperBound,
               r.start(chain[j - 1].ref) + r.length(chain[j - 1].ref) > range.lowerBound { best = start..<j }
            start = j
        }
        guard best.count >= 2, let left = chain[best].first, let right = chain[best].last else { return nil }
        let low = min(left.alt, right.alt), high = max(left.alt, right.alt)
        let covered = r.start(left.ref)...(r.start(right.ref) + r.length(right.ref) - 1)
        var bends = [Range<Int>]()
        var bypass = false
        for (x,y) in zip(chain[best], chain[best].dropFirst()) {
            let n = y.ref - x.ref - 1
            let m = abs(y.alt - x.alt) - 1
            if n == 0 && m == 0 { continue }
            let begin = r.start(x.ref) + r.length(x.ref)
            let end = r.start(y.ref)
            if end < range.lowerBound || begin > range.upperBound + 1 { continue }
            if n == m && (1...n).allSatisfy({ k in
                r.handle(x.ref + k) == (a.handle(x.alt + (reverse ? -k : k)) ^ (reverse ? 1 : 0))
            }) { continue }
            bends.append(begin..<end)
            // A nonmatching allele can also bypass all reference feature steps.
            if let f = feature, begin <= f.lowerBound && end > f.upperBound,
               let first = r.step(at: f.lowerBound), let last = r.step(at: f.upperBound),
               last - first < 100_000, m < 200_000 {
                try Task.checkCancellation()
                let nodes = Set((first...last).map { r.handle($0) >> 1 })
                let interior = (min(x.alt,y.alt) + 1)..<max(x.alt,y.alt)
                bypass = !interior.contains { nodes.contains(a.handle($0) >> 1) }
            }
        }
        return Trace(path: path, reverse: reverse, source: a.start(low)...(a.start(high) + a.length(high) - 1),
                     covered: covered, bends: bends, anchors: best.count, bypass: bypass)
    }
}
