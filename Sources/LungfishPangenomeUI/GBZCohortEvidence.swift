// SPDX-License-Identifier: MIT

import LungfishIO

/// Evidence is about recorded traversals. A bypass does not establish gene
/// absence, and matching signed nodes does not establish functional identity.
struct GBZCohortEvidence: Sendable {
    struct Span: Sendable {
        let pathIndex: Int
        /// One-based, inclusive, ascending coordinates on the stored fragment.
        let range: ClosedRange<Int>
        let reverse: Bool
        let bypass: Bool
    }

    let crossings: [Span]
    let copies: [Span]
    let limited: Bool

    static func query(index: GBZCohortIndex, reference: Int, range: ClosedRange<Int>,
                      feature: ClosedRange<Int>?) throws -> Self {
        try Task.checkCancellation()
        guard index.walks.indices.contains(reference) else { throw PanError("Unknown reference path.") }
        let source = index.walks[reference]
        let window = try Pattern(source, range)
        let gene = try feature.map { try Pattern(source, $0) }
        var crossings = [Span]()
        var copies = [Span]()
        var limited = false
        if window.left >> 1 != window.right >> 1 {
            do { try window.crossings(index, gene: gene, into: &crossings) }
            catch is Limit { limited = true }
        }
        if let gene {
            do { try gene.copies(index, into: &copies) }
            catch is Limit { limited = true }
        }
        try Task.checkCancellation()
        return Self(crossings: crossings, copies: copies, limited: limited)
    }

    private struct Limit: Error {}

    /// Independent budgets ensure a highly repetitive window cannot prevent
    /// lookup of a much smaller, uniquely anchored feature, or vice versa.
    private struct Budget {
        var remaining = 24_000_000

        mutating func visit() throws {
            if remaining & 4095 == 0 { try Task.checkCancellation() }
            guard remaining > 0 else { throw Limit() }
            remaining -= 1
        }
    }

    private struct Pattern {
        let source: GBZCohortIndex.Walk
        let steps: ClosedRange<Int>
        let leftTrim: Int
        let rightTrim: Int
        var left: Int { source.handle(steps.lowerBound) }
        var right: Int { source.handle(steps.upperBound) }

        init(_ walk: GBZCohortIndex.Walk, _ range: ClosedRange<Int>) throws {
            guard let lo = walk.step(at: range.lowerBound), let hi = walk.step(at: range.upperBound) else {
                throw PanError("Choose coordinates within a single GBZ reference fragment.")
            }
            source = walk
            steps = lo...hi
            leftTrim = range.lowerBound - walk.start(lo)
            rightTrim = walk.start(hi) + walk.length(hi) - 1 - range.upperBound
        }

        func append(_ index: GBZCohortIndex, _ path: Int, _ lo: Int, _ hi: Int,
                    reverse: Bool, bypass: Bool, into result: inout [Span]) throws {
            guard result.count < 32_768 else { throw Limit() }
            let walk = index.walks[path]
            let start = walk.start(lo) + (reverse ? rightTrim : leftTrim)
            let end = walk.start(hi) + walk.length(hi) - 1 - (reverse ? leftTrim : rightTrim)
            result.append(Span(pathIndex: path, range: start...end, reverse: reverse, bypass: bypass))
        }

        func crossings(_ index: GBZCohortIndex, gene: Pattern?, into result: inout [Span]) throws {
            var budget = Budget()
            var geneIDs = Set<Int>()
            // Both *whole* anchor nodes must lie outside the feature, even
            // when the selected bases on the reference do not touch the ends.
            if let gene, steps.lowerBound < gene.steps.lowerBound, gene.steps.upperBound < steps.upperBound {
                for i in gene.steps {
                    try budget.visit()
                    geneIDs.insert(source.handle(i) >> 1)
                    guard geneIDs.count <= 1_000_000 else { throw Limit() }
                }
            }
            let a = left, b = right
            var leftHits = index.occurrences(of: a >> 1)
            var rightHits = index.occurrences(of: b >> 1)
            var previous: GBZCohortIndex.Hit?
            // Merge in path and step order. Even a wrong-strand occurrence
            // blocks pairing across it. Never zip independent boundary lists.
            while !leftHits.isEmpty || !rightHits.isEmpty {
                try budget.visit()
                let next: GBZCohortIndex.Hit
                if let l = leftHits.first, let r = rightHits.first {
                    if (l.pathIndex, l.stepIndex) < (r.pathIndex, r.stepIndex) {
                        next = leftHits.removeFirst()
                    } else {
                        next = rightHits.removeFirst()
                    }
                } else {
                    next = leftHits.isEmpty ? rightHits.removeFirst() : leftHits.removeFirst()
                }
                let prior = previous
                previous = next
                guard let prior, prior.pathIndex == next.pathIndex else { continue }
                let walk = index.walks[next.pathIndex]
                let lo = prior.stepIndex, hi = next.stepIndex
                let first = walk.handle(lo), last = walk.handle(hi)
                let reverse = first == (b ^ 1) && last == (a ^ 1)
                guard reverse || (first == a && last == b) else { continue }
                var bypass = !geneIDs.isEmpty
                if bypass {
                    for i in lo...hi {
                        try budget.visit()
                        if geneIDs.contains(walk.handle(i) >> 1) {
                            bypass = false
                            break
                        }
                    }
                }
                try append(index, next.pathIndex, lo, hi, reverse: reverse, bypass: bypass, into: &result)
            }
        }

        func copies(_ index: GBZCohortIndex, into result: inout [Span]) throws {
            var budget = Budget()
            // One specific ordinal of the rarest node seeds each match.
            // The full signed sequence must still match, including repeats.
            var anchor = steps.lowerBound
            var best = Int.max
            for i in steps {
                try budget.visit()
                let count = index.occurrences(of: source.handle(i) >> 1).count
                if count < best { anchor = i; best = count }
                if best == 1 { break }
            }
            let handle = source.handle(anchor)
            candidates: for hit in index.occurrences(of: handle >> 1) {
                try budget.visit()
                let walk = index.walks[hit.pathIndex]
                let reverse = walk.handle(hit.stepIndex) != handle
                let offset = reverse ? steps.upperBound - anchor : anchor - steps.lowerBound
                let lo = hit.stepIndex - offset, hi = lo + steps.count - 1
                guard lo >= 0, hi < walk.count else { continue }
                // A self-reverse signed word can match the same physical
                // interval twice. Prefer its stored orientation when trims
                // are symmetric. Different clipped intervals remain distinct.
                var alsoForward = reverse && leftTrim == rightTrim
                for j in 0..<steps.count {
                    try budget.visit()
                    let actual = reverse ? walk.handle(hi - j) ^ 1 : walk.handle(lo + j)
                    let expected = source.handle(steps.lowerBound + j)
                    if actual != expected { continue candidates }
                    if alsoForward && walk.handle(lo + j) != expected { alsoForward = false }
                }
                if alsoForward { continue }
                try append(index, hit.pathIndex, lo, hi, reverse: reverse, bypass: false, into: &result)
            }
        }
    }
}
