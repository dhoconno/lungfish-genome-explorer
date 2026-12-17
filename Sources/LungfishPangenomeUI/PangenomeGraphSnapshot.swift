// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

/// Everything that depends on a scan is prepared on the cooperative executor.
/// The graph and selection are immutable for the lifetime of a query.
struct PangenomeGraphSnapshot: Sendable {
    struct Edge: Hashable, Sendable {
        let endpoint: GFAStep
        let overlap: String
        let jump: Bool
    }

    let key: PanSelection
    let focus: GFAStep
    let incoming: [Edge]
    let outgoing: [Edge]
    let clippedEdges: Bool
    let subway: SubwayRoutes?
    let branchRecords: [GFAStep: Int]
    /// Each occurrence contributes once. A reverse visit is normalized by
    /// reversing the incoming edge. Unlike records, this retains repeat visits.
    let branchVisits: [GFAStep: Int]
    let matches: [GFAOccurrence]
    let reverseMatches: [GFAOccurrence]
    let evidence: Evidence
    let recordedHere: Int
    let references: [String]
    var matchingRecords: Int { evidence.exact.records }
    var matchingSamples: [String] { evidence.matchingSamples }
    var matchingHaplotypes: [String] { evidence.matchingHaplotypes }
    let comparisons: [Int]
    let centers: [Int: Int]
    let offset: Int64?
    let bases: String?
    let anchorBases: String?

    static func neighborhood(_ graph: GFAGraph, _ key: PanSelection)
        -> (incoming: [Edge], outgoing: [Edge], clipped: Bool) {
        let focus = graph.focus(key)
        let local = graph.localLinks(key)
        var previous = [Edge]()
        var next = [Edge]()
        for link in local.links {
            // Either endpoint can be the focus, including both ends of a self-loop.
            for (source, target) in [(link.from, link.to), (link.to.flipped, link.from.flipped)] {
                if source == focus {
                    let edge = Edge(endpoint: target, overlap: link.overlap, jump: link.isJump)
                    if !next.contains(edge) { next.append(edge) }
                }
                if target == focus {
                    let edge = Edge(endpoint: source, overlap: link.overlap, jump: link.isJump)
                    if !previous.contains(edge) { previous.append(edge) }
                }
            }
        }
        return (previous, next, local.clipped)
    }

    @concurrent static func query(
        _ graph: GFAGraph, _ key: PanSelection, inspector: Bool = true, canvas: Bool = true,
        preserving prior: [SubwayRoutes.Route] = []
    ) async throws -> Self {
        let focus = graph.focus(key)
        let (previous, next, clipped) = canvas ? neighborhood(graph, key) : ([], [], false)
        try Task.checkCancellation()
        var matches = [GFAOccurrence]()
        var reverseMatches = [GFAOccurrence]()
        var rows = ComparisonRows()
        var evidence = Evidence()
        var labels = Labels()
        var recordedHere = 0
        var offset: Int64?
        let endpoints = Set(next.filter { !$0.jump }.map(\.endpoint))
        var branchRecords = [GFAStep: Int]()
        var branchVisits = [GFAStep: Int]()
        var lastPath = [GFAStep: Int]()

        if canvas, let anchor = key.pathIndex, let step = key.stepIndex {
            let path = graph.paths[anchor]
            rows.add(anchor, step)
            if let end = continuation(path, at: step, reverse: key.reverse) { rows.represented.insert(end) }
        }

        // The index groups visits by record and orders them by source step.
        // Aggregate each record once before merging labels across its fragments.
        let visits = graph.occurrences(of: focus.id)
        var index = 0
        while index < visits.count {
            let record = visits[index].pathIndex
            let path = graph.paths[record]
            let first = index
            var flags = Membership()
            while index < visits.count && visits[index].pathIndex == record {
                if index.isMultiple(of: 4096) { try Task.checkCancellation() }
                let visit = visits[index]
                index += 1
                let i = visit.stepIndex
                if record == key.pathIndex && i == key.stepIndex { offset = visit.offset }
                let direct = path.steps[i].displayed(reverse: key.reverse) == focus
                // For the opposite orientation, inspect the preceding displayed
                // visit and flip it. A+ → B− is equivalent to B+ → A−.
                let end = continuation(path, at: i, reverse: direct ? key.reverse : !key.reverse)
                if canvas, let end, endpoints.contains(end) { branchVisits[end, default: 0] += 1 }
                if !direct && path.gbzOrigin == nil && (!inspector || key.branch == nil) { continue }
                if !direct {
                    if inspector, path.gbzOrigin != nil, key.branch == nil || end == key.branch {
                        reverseMatches.append(visit)
                        flags.insert(.opposite)
                    }
                    if let end {
                        flags.insert(.reverseEligible)
                        if end == key.branch { flags.insert(.opposite) }
                    }
                    continue
                }
                flags.insert(.here)
                let exact = key.branch == nil || end == key.branch
                if exact {
                    flags.insert(.exact)
                    if inspector { matches.append(visit) }
                }
                if let end {
                    flags.insert(.eligible)
                    if canvas, endpoints.contains(end), lastPath[end] != record {
                        branchRecords[end, default: 0] += 1
                        lastPath[end] = record
                    }
                }
                if canvas {
                    rows.consider(visit, end: end, preferred: key.branch != nil && exact)
                }
            }
            if flags.contains(.here) { recordedHere += 1 }
            if inspector {
                if index - first > 1 { evidence.repeatedRecords += 1 }
                evidence.include(flags, unit: .record, unmapped: path.sample == nil)
                labels.add(path, flags)
            }
        }
        if inspector {
            let names = graph.headerTags.filter { $0.hasPrefix("RS:Z:") }
                .flatMap { $0.dropFirst(5).split(separator: " ").map(String.init) }
            try labels.summarize(into: &evidence, references: Set(names))
        }
        rows.finish()

        var preview: String?
        if inspector, let anchor = key.pathIndex {
            let path = graph.paths[anchor]
            if path.issue == nil, let count = path.length, count <= 2000, path.steps.count <= 2000 {
                if let fasta = try? graph.pathFASTA(key) {
                    preview = fasta.split(separator: "\n").dropFirst().joined()
                }
            }
        }
        let bases = inspector ? try? graph.sequence(for: focus) : nil
        try Task.checkCancellation()
        return Self(
            key: key, focus: focus, incoming: previous, outgoing: next, clippedEdges: clipped,
            subway: canvas ? try SubwayRoutes.make(graph, key, preserving: prior) : nil,
            branchRecords: branchRecords, branchVisits: branchVisits,
            matches: matches, reverseMatches: reverseMatches, evidence: evidence, recordedHere: recordedHere,
            references: inspector ? graph.headerTags.compactMap {
                $0.hasPrefix("RS:Z:") ? String($0.dropFirst(5).prefix(256)) + ($0.utf8.count > 261 ? "…" : "") : nil
            } : [],
            comparisons: rows.order, centers: rows.centers, offset: offset, bases: bases, anchorBases: preview
        )
    }

    private static func continuation(_ path: GFAPath, at step: Int, reverse: Bool) -> GFAStep? {
        let j = step + (reverse ? -1 : 1)
        guard path.steps.indices.contains(j), !path.jumpAfter.contains(min(step, j)) else { return nil }
        return path.steps[j].displayed(reverse: reverse)
    }

    func followingTakesBranch(on path: GFAPath, step: Int) -> Bool {
        guard let branch = key.branch else { return false }
        return Self.continuation(path, at: step, reverse: key.reverse) == branch
    }

    func contigBase(on path: GFAPath) -> UInt64? {
        guard path.isWalk, let start = path.start, let offset else { return nil }
        // Both inputs are nonnegative Int64 values. Use UInt64 before addition.
        return UInt64(start) + UInt64(offset) + 1
    }

    /// Preserve source step ordinals when the drawing runs right to left.
    static func window(count: Int, center: Int, reverse: Bool, limit: Int) -> [Int] {
        let lower = max(0, min(center - (limit - 1) / 2, count - limit))
        let indices = lower..<min(count, lower + limit)
        return reverse ? Array(indices.reversed()) : Array(indices)
    }

    func highlights(_ path: GFAPath, step: Int) -> Bool {
        let current = path.steps[step].displayed(reverse: key.reverse)
        guard let branch = key.branch else { return current == focus }
        let delta = key.reverse ? -1 : 1
        let next = step + delta
        let previous = step - delta
        return (current == focus && path.steps.indices.contains(next)
            && !path.jumpAfter.contains(min(step, next))
            && path.steps[next].displayed(reverse: key.reverse) == branch)
            || (current == branch && path.steps.indices.contains(previous)
                && !path.jumpAfter.contains(min(step, previous))
                && path.steps[previous].displayed(reverse: key.reverse) == focus)
    }
}

extension PangenomeGraphSnapshot {
    fileprivate struct Membership: OptionSet, Sendable {
        let rawValue: UInt8
        static let here = Self(rawValue: 1 << 0)
        static let eligible = Self(rawValue: 1 << 1)
        static let exact = Self(rawValue: 1 << 2)
        static let reverseEligible = Self(rawValue: 1 << 3)
        static let opposite = Self(rawValue: 1 << 4)
    }

    struct Counts: Sendable {
        var records = 0
        var unnamed = 0
        var samples = 0
        var haplotypes = 0

        var referenceSamples = 0
        var referenceHaplotypes = 0

        fileprivate enum Unit { case record, sample, haplotype, referenceSample, referenceHaplotype }

        fileprivate mutating func add(_ unit: Unit, unmapped: Bool) {
            switch unit {
            case .record:
                records += 1
                if unmapped { unnamed += 1 }
            case .sample: samples += 1
            case .haplotype: haplotypes += 1
            case .referenceSample: referenceSamples += 1
            case .referenceHaplotype: referenceHaplotypes += 1
            }
        }
    }

    struct Evidence: Sendable {
        var exact = Counts()
        var eligible = Counts()
        var opposite = Counts()
        var oppositeEligible = Counts()
        var either = Counts()
        var eitherEligible = Counts()
        var repeatedRecords = 0
        var matchingSamples = [String]()
        var matchingHaplotypes = [String]()
        var oppositeHaplotypes = [String]()
        var nonReferenceMatches = [String]()
        var referenceMatches = [String]()

        fileprivate mutating func include(_ flags: Membership, unit: Counts.Unit, unmapped: Bool = false) {
            if flags.contains(.exact) { exact.add(unit, unmapped: unmapped) }
            if flags.contains(.eligible) { eligible.add(unit, unmapped: unmapped) }
            if flags.contains(.opposite) { opposite.add(unit, unmapped: unmapped) }
            if flags.contains(.reverseEligible) { oppositeEligible.add(unit, unmapped: unmapped) }
            if !flags.isDisjoint(with: [.exact, .opposite]) { either.add(unit, unmapped: unmapped) }
            if !flags.isDisjoint(with: [.eligible, .reverseEligible]) { eitherEligible.add(unit, unmapped: unmapped) }
        }
    }

    /// A single label may span multiple fragments, both directions, and multiple
    /// outgoing routes. Keep one membership mask per label, independent of visits.
    private struct Labels {
        var samples = [String: Membership]()
        var haplotypes = [String: Membership]()

        mutating func add(_ path: GFAPath, _ flags: Membership) {
            guard !flags.isEmpty, let sample = path.sample else { return }
            samples[sample, default: []].formUnion(flags)
            if let phase = path.haplotype {
                // The phase is a nonnegative integer, so the last # is unambiguous.
                haplotypes[sample + "#" + phase, default: []].formUnion(flags)
            }
        }

        func summarize(into result: inout Evidence, references: Set<String>) throws {
            for (i, pair) in samples.enumerated() {
                if i.isMultiple(of: 4096) { try Task.checkCancellation() }
                result.include(pair.value, unit: .sample)
                if references.contains(pair.key) { result.include(pair.value, unit: .referenceSample) }
                if pair.value.contains(.exact) { result.matchingSamples.append(pair.key) }
            }
            for (i, pair) in haplotypes.enumerated() {
                if i.isMultiple(of: 4096) { try Task.checkCancellation() }
                result.include(pair.value, unit: .haplotype)
                let isReference = pair.key.lastIndex(of: "#").map { references.contains(String(pair.key[..<$0])) } ?? false
                if isReference { result.include(pair.value, unit: .referenceHaplotype) }
                if !pair.value.isDisjoint(with: [.exact, .opposite]) {
                    if isReference { result.referenceMatches.append(pair.key) }
                    else { result.nonReferenceMatches.append(pair.key) }
                }
                if pair.value.contains(.exact) { result.matchingHaplotypes.append(pair.key) }
                if pair.value.contains(.opposite) { result.oppositeHaplotypes.append(pair.key) }
            }
            result.nonReferenceMatches.sort()
            result.referenceMatches.sort()
            result.matchingSamples.sort()
            result.matchingHaplotypes.sort()
            result.oppositeHaplotypes.sort()
        }
    }

    /// Prefer one row per continuation before filling with other visits here.
    /// Each staging list holds at most 12 records even at a very high-degree node.
    private struct ComparisonRows {
        static let limit = 12
        var order = [Int]()
        var centers = [Int: Int]()
        var represented = Set<GFAStep>()
        var alternatives = [GFAOccurrence]()
        var preferred = [GFAOccurrence]()
        var context = [GFAOccurrence]()

        mutating func add(_ record: Int, _ step: Int) {
            guard centers[record] == nil, order.count < Self.limit else { return }
            order.append(record)
            centers[record] = step
        }

        mutating func consider(_ visit: GFAOccurrence, end: GFAStep?, preferred isPreferred: Bool) {
            guard centers[visit.pathIndex] == nil else { return }
            if context.count < Self.limit, context.last?.pathIndex != visit.pathIndex { context.append(visit) }
            if isPreferred, preferred.count < Self.limit, preferred.last?.pathIndex != visit.pathIndex {
                preferred.append(visit)
            }
            if let end, alternatives.count < Self.limit, alternatives.last?.pathIndex != visit.pathIndex,
               represented.insert(end).inserted {
                alternatives.append(visit)
            }
        }

        mutating func finish() {
            if let chosen = preferred.first { add(chosen.pathIndex, chosen.stepIndex) }
            for v in alternatives + preferred + context { add(v.pathIndex, v.stepIndex) }
        }
    }
}

extension GFAStep {
    fileprivate var flipped: GFAStep { GFAStep(id: id, reverse: !reverse) }
    func displayed(reverse: Bool) -> GFAStep { reverse ? flipped : self }
}

struct PangenomeGraphSearch: Equatable, Sendable {
    var paths: Bool
    var text = ""
    var offset = 0
    static let pageSize = 100

    @concurrent func results(_ graph: GFAGraph) async throws -> [Int] {
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var indices = [Int]()
        let count = paths ? graph.paths.count : graph.segments.count
        // Match a literal identifier before substrings. Apply the same ordering on every page.
        var exact: Int?
        if !term.isEmpty, paths || graph.segment(term) != nil {
            for index in 0..<count {
                if index.isMultiple(of: 512) { try Task.checkCancellation() }
                if (paths ? graph.paths[index].id : graph.segments[index].id) == term {
                    exact = index
                    break
                }
            }
        }
        if let exact, offset == 0 { indices.append(exact) }
        var skipped = exact == nil ? 0 : 1
        for index in 0..<count where index != exact {
            if index.isMultiple(of: 512) { try Task.checkCancellation() }
            if !term.isEmpty {
                let name = paths ? graph.paths[index].id : graph.segments[index].id
                let sample = paths ? graph.paths[index].sample : nil
                guard name.localizedCaseInsensitiveContains(term)
                        || sample?.localizedCaseInsensitiveContains(term) == true else { continue }
            }
            if skipped < offset { skipped += 1; continue }
            indices.append(index)
            if indices.count > Self.pageSize { break }
        }
        return indices
    }
}

struct PangenomeGraphTotals: Sendable {
    let walks: Int
    let samples: Int
    let unmapped: Int
    let referenceCount: Int

    var mappedSummary: String {
        if samples == 0 { return "Samples unknown" }
        let n = samples - referenceCount
        var result = [String]()
        if n > 0 { result.append("\(n) mapped sample\(n == 1 ? "" : "s")") }
        if referenceCount > 0 { result.append("\(referenceCount) declared reference\(referenceCount == 1 ? "" : "s")") }
        return result.joined(separator: " · ")
    }

    @concurrent static func query(_ graph: GFAGraph) async throws -> Self {
        var walks = 0
        var samples = Set<String>()
        var unmapped = 0
        for (index, path) in graph.paths.enumerated() {
            if index.isMultiple(of: 4096) { try Task.checkCancellation() }
            if path.isWalk { walks += 1 }
            if let sample = path.sample { samples.insert(sample) } else { unmapped += 1 }
        }
        let declared = graph.headerTags.filter { $0.hasPrefix("RS:Z:") }
            .flatMap { $0.dropFirst(5).split(separator: " ").map(String.init) }
        return Self(walks: walks, samples: samples.count, unmapped: unmapped,
                    referenceCount: samples.intersection(declared).count)
    }
}

extension GFAPath {
    /// Keep the haplotype visible when long W identifiers share a prefix and suffix.
    var comparisonLabel: String {
        guard isWalk, let haplotype else { return id }
        return (sample ?? "*") + "#" + haplotype
    }

    var comparisonDetail: String {
        var detail = length.map { "\($0) bp" } ?? "Length unknown"
        if isWalk, let contig {
            detail += " · " + contig
            if let start, start > 0 { detail += " @ " + String(UInt64(start) + 1) }
        }
        return detail
    }
}

extension PangenomeGraphSnapshot {
    struct Alternative: Identifiable, Sendable {
        let id: Int
        let start: Int
        let via: GFAStep
        let rejoin: GFAStep?
        let anchorDistance: Int64?
        let otherDistance: Int64?
        let explanation: String
    }

    /// Compare the exact visits represented by the ribbons. Stop at scaffold gaps.
    /// A shared ID in a repeat or a different order is not a unique rejoin.
    func alternatives(in graph: GFAGraph) -> [Alternative] {
        guard let anchor = key.pathIndex, let origin = key.stepIndex else { return [] }
        typealias Visit = (step: GFAStep, ordinal: Int)
        func suffix(_ record: Int, _ start: Int) -> [Visit] {
            let path = graph.paths[record]
            var result = [Visit]()
            var i = start
            for _ in 0..<64 {
                let j = i + (key.reverse ? -1 : 1)
                guard path.steps.indices.contains(j), !path.jumpAfter.contains(min(i,j)) else { break }
                result.append((path.steps[j].displayed(reverse: key.reverse), j))
                i = j
            }
            return result
        }
        let reference = suffix(anchor, origin)
        guard let first = reference.first else { return [] }
        let anchorSteps = Set(reference.map(\.step))

        func offset(_ record: Int, _ step: Int) -> Int64? {
            let hits = graph.occurrences(of: graph.paths[record].steps[step].id)
            var low = 0, high = hits.count
            while low < high {
                let mid = low + (high - low) / 2
                if (hits[mid].pathIndex, hits[mid].stepIndex) < (record, step) { low = mid + 1 }
                else { high = mid }
            }
            guard low < hits.count, hits[low].pathIndex == record, hits[low].stepIndex == step else { return nil }
            return hits[low].offset
        }

        func distance(_ record: Int, _ start: Int, _ end: Int) -> Int64? {
            let left = min(start,end), right = max(start,end)
            guard let a = offset(record, left), let b = offset(record, right),
                  let length = graph.segment(graph.paths[record].steps[left].id)?.length,
                  b >= a, b - a >= length else { return nil }
            return b - a - length
        }

        var alternatives = [Alternative]()
        for other in comparisons where other != anchor {
            guard let start = centers[other],
                  graph.paths[other].steps[start].displayed(reverse: key.reverse) == focus else { continue }
            let candidate = suffix(other, start)
            guard let via = candidate.first?.step, via != first.step else { continue }
            let shared = Set(candidate.map(\.step)).intersection(anchorSteps)
            func unresolved(_ reason: String) -> Alternative {
                Alternative(id: other, start: start, via: via, rejoin: nil,
                            anchorDistance: nil, otherDistance: nil, explanation: reason)
            }
            guard let a = reference.first(where: { shared.contains($0.step) }),
                  let b = candidate.first(where: { shared.contains($0.step) }) else {
                alternatives.append(unresolved("No shared step before the limit, gap or end."))
                continue
            }
            guard a.step == b.step, a.step != focus,
                  reference.filter({ $0.step == a.step }).count == 1,
                  candidate.filter({ $0.step == b.step }).count == 1 else {
                alternatives.append(unresolved("Repeated or reordered steps. Rejoin ambiguous."))
                continue
            }
            let x = distance(anchor, origin, a.ordinal)
            let y = distance(other, start, b.ordinal)
            let note: String
            if let x, let y { note = "Anchor \(x) bp · alternative \(y) bp" }
            else { note = "Flanks overlap or distance is unknown." }
            alternatives.append(Alternative(id: other, start: start, via: via, rejoin: a.step,
                                             anchorDistance: x, otherDistance: y, explanation: note))
        }
        return alternatives
    }
}
