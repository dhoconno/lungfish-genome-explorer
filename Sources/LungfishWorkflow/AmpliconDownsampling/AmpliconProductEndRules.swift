// AmpliconProductEndRules.swift - The product-end rules of pipeline v3 (A3, A4), ported from group_centroids_v3.py
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// The settings of the product-end rules (SCR sandbox run_pipeline_v3.sh:44-62, group_centroids_v3.py). Every value is a
/// named constant in ``AmpliconDownsamplingDefaults``.
public struct AmpliconProductEndSettings: Sendable, Equatable {
    /// `GF`: one end shared, the least share of a centroid or unit covered from it.
    public var oneEndShare: Double
    /// `GF2`: both ends shared, the least share covered from them.
    public var bothEndsShare: Double
    /// `SAME`: both ends shared and both shares at least this make same-length products.
    public var sameShare: Double
    /// `MARGIN`: a second group within this share of the best makes a tie.
    public var tieMargin: Double
    /// `PEN`: stretch penalty per mismatch or gap run (9 is about 90% identity, 4 about 80%).
    public var stretchPenalty: Double
    /// `ENDTOL`: a terminal gap of at most this many columns still counts as a shared end.
    public var endTolerance: Int
    /// `HALF`: in the read passes, one half of a joined unit covered this far from its product end relates it.
    public var readHalfShare: Double
    /// `HALF_TARGET`: the R1-half fallback, share of a joined target's R1 half covered (0 is off).
    public var r1HalfTargetShare: Double
    /// `SPAN_COVER`: two end stretches from two groups covering this share of a centroid make a span (0 is off).
    public var spanCoveredShare: Double
    /// `SPAN_END`: the least stretch in bases at each end of a span.
    public var spanEndStretch: Int
    /// A joined centroid whose two halves two unrelated whole centroids cover this far is a chimera (0 is off).
    public var chimeraHalfShare: Double = 0
    /// Only a joined centroid can be a span.
    public var spanNeedsJoinedCentroid = false

    public static func defaults(for platform: AmpliconPlatform) -> AmpliconProductEndSettings {
        typealias D = AmpliconDownsamplingDefaults
        return AmpliconProductEndSettings(
            oneEndShare: D.groupOneEndShare, bothEndsShare: D.groupBothEndsShare, sameShare: D.groupSameShare,
            tieMargin: D.groupTieMargin, stretchPenalty: D.groupStretchPenalty(for: platform),
            endTolerance: D.groupEndTolerance(for: platform), readHalfShare: D.readHalfShare,
            r1HalfTargetShare: D.joinedTargetR1HalfShare, spanCoveredShare: D.spanMinCoveredShare,
            spanEndStretch: D.spanMinEndStretch, chimeraHalfShare: D.chimeraHalfShare,
            spanNeedsJoinedCentroid: D.spanNeedsJoinedCentroid
        )
    }

    /// The settings as one line for the record.
    var recordLine: String {
        "oneEnd=\(oneEndShare) bothEnds=\(bothEndsShare) same=\(sameShare) margin=\(tieMargin) penalty=\(stretchPenalty) "
            + "endTolerance=\(endTolerance) readHalf=\(readHalfShare) r1HalfTarget=\(r1HalfTargetShare) "
            + "spanCover=\(spanCoveredShare) spanEnd=\(spanEndStretch) chimeraHalf=\(chimeraHalfShare) "
            + "spanNeedsJoined=\(spanNeedsJoinedCentroid)"
    }
}

/// A sequence split at its spacer: a joined pair gives segment `a` (R1) and `b` (the R2 side), any other sequence one
/// whole segment `w`. Labels are `ID|kind|length|spacer`, the length the whole sequence's.
enum AmpliconSegments {
    struct Label: Equatable {
        let id: String
        let kind: UInt8
        let length: Int
        let spacer: Int
        var holdsStart: Bool { kind != UInt8(ascii: "b") }
        var holdsEnd: Bool { kind != UInt8(ascii: "a") }
    }

    /// The first run of at least `minSpacer` N (either case). It splits the sequence only when it neither starts nor
    /// ends it.
    static func spacer(in sequence: [UInt8], minSpacer: Int) -> Range<Int>? {
        var index = 0
        while index < sequence.count {
            guard sequence[index] | 0x20 == UInt8(ascii: "n") else { index += 1; continue }
            var end = index
            while end < sequence.count, sequence[end] | 0x20 == UInt8(ascii: "n") { end += 1 }
            if end - index >= minSpacer {
                return index > 0 && end < sequence.count ? index..<end : nil
            }
            index = end
        }
        return nil
    }

    /// The ID of a label: no `;size=N`, and no `/1` or `/2`.
    static func id(_ label: String) -> String {
        var id = AmpliconVsearchOutput.label(label.split(separator: " ", maxSplits: 1).first ?? "")
        if id.hasSuffix("/1") || id.hasSuffix("/2") { id.removeLast(2) }
        return id
    }

    /// Writes the segments of every record of `input` and returns the IDs in file order.
    @discardableResult
    static func write(_ input: URL, to output: URL, minSpacer: Int) throws -> [String] {
        let writer = try AmpliconByteWriter(url: output)
        var ids: [String] = []
        try AmpliconSequenceFile.forEach(input) { label, sequence in
            let id = Self.id(label)
            ids.append(id)
            if let range = spacer(in: sequence, minSpacer: minSpacer) {
                let width = range.count
                try writer.fasta("\(id)|a|\(sequence.count)|\(width)", Array(sequence[..<range.lowerBound]))
                try writer.fasta("\(id)|b|\(sequence.count)|\(width)", Array(sequence[range.upperBound...]))
            } else {
                try writer.fasta("\(id)|w|\(sequence.count)|0", sequence)
            }
        }
        try writer.close()
        return ids
    }

    static func parse<S: StringProtocol>(_ text: S) -> Label? {
        let parts = text.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count >= 4, let kind = parts[parts.count - 3].utf8.first,
              let length = Int(parts[parts.count - 2]), let spacer = Int(parts[parts.count - 1]) else { return nil }
        return Label(id: parts[..<(parts.count - 3)].joined(separator: "|"), kind: kind, length: length, spacer: spacer)
    }
}

/// What every segment alignment of one centroid or unit `C` against one centroid `T` adds up to.
struct AmpliconPairRelation: Equatable {
    var startShared = false, endShared = false
    /// C bases covered by the stretch from C's start and from C's end.
    var startStretch = 0, endStretch = 0
    /// T bases covered from T's start and from T's end.
    var targetStartStretch = 0, targetEndStretch = 0
    let length: Int, spacer: Int, targetLength: Int, targetSpacer: Int
    /// Lengths of the segments of C and of T holding their start and their end.
    var startSegment = 0, endSegment = 0, targetStartSegment = 0, targetEndSegment = 0
    /// C bases covered, and C's segment length, of the part that covers most of T from T's start.
    var halfCovered = 0, halfSegment = 0
    /// The tie order of that part: query segment kind, then line within the query's hits.
    var halfOrder = (Int.max, Int.max)
    /// The same order for the first hit of the pair, which the read passes keep when two centroids of one group tie.
    var firstSeen = (Int.max, Int.max)

    static func == (lhs: AmpliconPairRelation, rhs: AmpliconPairRelation) -> Bool {
        lhs.startShared == rhs.startShared && lhs.endShared == rhs.endShared && lhs.startStretch == rhs.startStretch
            && lhs.endStretch == rhs.endStretch && lhs.targetStartStretch == rhs.targetStartStretch
            && lhs.targetEndStretch == rhs.targetEndStretch && lhs.halfCovered == rhs.halfCovered
    }
}

/// A candidate group for a centroid or unit: `qf`, same-length, the group, the target it came through and `tf`.
struct AmpliconGroupCandidate: Equatable {
    let qf: Double
    let same: Bool
    let group: String
    let via: String
    let tf: Double
}

/// The rules themselves (group_centroids_v3.py:95-267), with no file and no tool.
enum AmpliconProductEndRules {
    struct PairKey: Hashable {
        let query: String
        let target: String
    }

    /// Leading and trailing terminal gaps of a vsearch `caln`: (columns, op), op `I` for target bases, `D` for query.
    static func terminalGaps(_ caln: Substring) -> (lead: (Int, UInt8), trail: (Int, UInt8)) {
        var ops: [(Int, UInt8)] = []
        var number = 0
        var digits = false
        for byte in caln.utf8 {
            if byte >= 0x30 && byte <= 0x39 {
                number = number * 10 + Int(byte - 0x30)
                digits = true
            } else if byte == UInt8(ascii: "M") || byte == UInt8(ascii: "D") || byte == UInt8(ascii: "I") {
                ops.append((digits ? number : 1, byte))
                number = 0
                digits = false
            }
        }
        let match = UInt8(ascii: "M")
        let lead = ops.first.map { $0.1 != match ? $0 : (0, match) } ?? (0, match)
        let trail = ops.count > 1 && ops[ops.count - 1].1 != match ? ops[ops.count - 1] : (0, match)
        return (lead, trail)
    }

    /// The stretch from one alignment end inward: +1 a match (N matches anything), minus `penalty` a mismatch, minus
    /// `penalty` once per run of gap columns. Returns the query and target bases at the best score.
    static func stretch(_ qrow: [UInt8], _ trow: [UInt8], fromStart: Bool, penalty: Double) -> (query: Int, target: Int) {
        var score = 0.0, best = 0.0
        var queryBases = 0, targetBases = 0, bestQuery = 0, bestTarget = 0
        var inGap = false
        let gap = UInt8(ascii: "-"), n = UInt8(ascii: "N")
        let count = min(qrow.count, trow.count)
        for step in 0..<count {
            let column = fromStart ? step : count - 1 - step
            let x = qrow[column], y = trow[column]
            if x != gap { queryBases += 1 }
            if y != gap { targetBases += 1 }
            if x != gap && y != gap {
                inGap = false
                if x == y || x == n || y == n {
                    score += 1
                    if score > best { best = score; bestQuery = queryBases; bestTarget = targetBases }
                } else {
                    score -= penalty
                }
            } else {
                if !inGap { score -= penalty }
                inGap = true
            }
        }
        return (bestQuery, bestTarget)
    }

    /// One part of a segment alignment: whether it anchors at C's start, at T's start, and the bases it covers.
    struct Part {
        let queryAtStart: Bool
        let targetAtStart: Bool
        let queryBases: Int
        let targetBases: Int
    }

    static func parts(query: AmpliconSegments.Label, target: AmpliconSegments.Label, minusStrand: Bool, caln: Substring,
                      qrow: [UInt8], trow: [UInt8], settings: AmpliconProductEndSettings) -> [Part] {
        guard !qrow.isEmpty else { return [] }
        let gaps = terminalGaps(caln)
        var out: [Part] = []
        for atStart in [true, false] {
            let (gap, op) = atStart ? gaps.lead : gaps.trail
            if gap > settings.endTolerance { continue }
            let queryEndIsStart = minusStrand ? !atStart : atStart
            if queryEndIsStart ? !query.holdsStart : !query.holdsEnd { continue }
            if atStart ? !target.holdsStart : !target.holdsEnd { continue }
            var bases = stretch(qrow, trow, fromStart: atStart, penalty: settings.stretchPenalty)
            if op == UInt8(ascii: "D") { bases.query += gap }
            if op == UInt8(ascii: "I") { bases.target += gap }
            out.append(Part(queryAtStart: queryEndIsStart, targetAtStart: atStart, queryBases: bases.query,
                            targetBases: bases.target))
        }
        return out
    }

    /// Adds every hit line of a `query+target+qstrand+ql+tl+caln+qrow+trow` file into one relation per (C, T), C and
    /// T kept by `keep`. A part's tie order is its query segment kind and its line within that query's hits, so the
    /// result does not depend on the order vsearch's threads wrote the queries in.
    static func aggregate(_ hits: URL, settings: AmpliconProductEndSettings,
                          keep: (String, String) -> Bool) throws -> [PairKey: AmpliconPairRelation] {
        var info: [PairKey: AmpliconPairRelation] = [:]
        let reader = try FASTQLineSource(url: hits)
        var lastQuery: [UInt8] = []
        var lineInQuery = 0
        var lines = 0
        while let line = try reader.next() {
            lines &+= 1
            if lines & 0xFFFF == 0 { try Task.checkCancellation() }
            let fields = line.split(separator: 0x09, omittingEmptySubsequences: false)
            guard fields.count >= 8 else { continue }
            if Array(fields[0]) == lastQuery { lineInQuery += 1 } else { lastQuery = Array(fields[0]); lineInQuery = 0 }
            guard let q = AmpliconSegments.parse(String(decoding: fields[0], as: UTF8.self)),
                  let t = AmpliconSegments.parse(String(decoding: fields[1], as: UTF8.self)),
                  q.id != t.id, keep(q.id, t.id),
                  let ql = Int(String(decoding: fields[3], as: UTF8.self)),
                  let tl = Int(String(decoding: fields[4], as: UTF8.self)) else { continue }
            let found = parts(query: q, target: t, minusStrand: fields[2].first == UInt8(ascii: "-"),
                              caln: Substring(String(decoding: fields[5], as: UTF8.self)),
                              qrow: fields[6].map(upper), trow: fields[7].map(upper), settings: settings)
            guard !found.isEmpty else { continue }
            let key = PairKey(query: q.id, target: t.id)
            let order = (q.kind == UInt8(ascii: "b") ? 1 : 0, lineInQuery)
            var r = info[key] ?? AmpliconPairRelation(length: q.length, spacer: q.spacer, targetLength: t.length,
                                                      targetSpacer: t.spacer)
            if order < r.firstSeen { r.firstSeen = order }
            if q.holdsStart { r.startSegment = ql }
            if q.holdsEnd { r.endSegment = ql }
            if t.holdsStart { r.targetStartSegment = tl }
            if t.holdsEnd { r.targetEndSegment = tl }
            for part in found {
                if part.targetAtStart, part.targetBases > r.targetStartStretch
                    || (part.targetBases == r.targetStartStretch && part.targetBases > 0 && order < r.halfOrder) {
                    r.halfCovered = part.queryBases
                    r.halfSegment = ql
                    r.halfOrder = order
                }
                if part.queryAtStart {
                    r.startShared = true
                    r.startStretch = max(r.startStretch, part.queryBases)
                } else {
                    r.endShared = true
                    r.endStretch = max(r.endStretch, part.queryBases)
                }
                if part.targetAtStart {
                    r.targetStartStretch = max(r.targetStartStretch, part.targetBases)
                } else {
                    r.targetEndStretch = max(r.targetEndStretch, part.targetBases)
                }
            }
            info[key] = r
        }
        return info
    }

    private static func upper(_ byte: UInt8) -> UInt8 {
        byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z") ? byte - 0x20 : byte
    }

    /// same, dep, qf and tf of one relation. `half` above 0 (the read passes) also relates a joined unit one of whose
    /// halves is covered that far from its product end.
    static func classify(_ r: AmpliconPairRelation, settings: AmpliconProductEndSettings,
                         half: Double = 0) -> (same: Bool, dep: Bool, qf: Double, tf: Double) {
        let qf = Double(min(r.length - r.spacer, r.startStretch + r.endStretch)) / Double(max(r.length - r.spacer, 1))
        let tf = Double(min(r.targetLength - r.targetSpacer, r.targetStartStretch + r.targetEndStretch))
            / Double(max(r.targetLength - r.targetSpacer, 1))
        let same = r.startShared && r.endShared && qf >= settings.sameShare && tf >= settings.sameShare
        var dep = (r.startShared && r.endShared && qf >= settings.bothEndsShare)
            || ((r.startShared || r.endShared) && qf >= settings.oneEndShare)
        if half > 0, r.spacer > 0, !dep {
            let a = r.startSegment > 0 ? Double(r.startStretch) / Double(r.startSegment) : 0
            let b = r.endSegment > 0 ? Double(r.endStretch) / Double(r.endSegment) : 0
            dep = max(a, b) >= half
        }
        return (same, dep, qf, tf)
    }

    /// The best candidate, and whether a second group comes within the margin. With `sizes` (the read passes) a tie
    /// goes to the larger group, then the earlier one.
    static func pick(_ candidates: [AmpliconGroupCandidate], margin: Double, order: [String: Int],
                     sizes: [String: Int]? = nil) -> (top: AmpliconGroupCandidate, tie: Bool) {
        var best: [String: AmpliconGroupCandidate] = [:]
        for candidate in candidates {
            if let held = best[candidate.group],
               !(candidate.qf > held.qf || (candidate.qf == held.qf && candidate.same && !held.same)) { continue }
            best[candidate.group] = candidate
        }
        let ranked = best.values.sorted { lhs, rhs in
            if lhs.qf != rhs.qf { return lhs.qf > rhs.qf }
            if lhs.same != rhs.same { return lhs.same }
            let lo = order[lhs.group] ?? 0, ro = order[rhs.group] ?? 0
            return lo != ro ? lo < ro : lhs.group < rhs.group
        }
        var top = ranked[0]
        var tie = ranked.count > 1 && ranked[1].qf >= top.qf - margin && !top.same
        if tie, let sizes {
            let close = ranked.filter { $0.qf >= top.qf - margin }
            top = close.min { lhs, rhs in
                let ls = sizes[lhs.group] ?? 0, rs = sizes[rhs.group] ?? 0
                if ls != rs { return ls > rs }
                let lo = order[lhs.group] ?? 0, ro = order[rhs.group] ?? 0
                return lo != ro ? lo < ro : lhs.group < rhs.group
            } ?? top
            tie = false
        }
        return (top, tie)
    }

    /// The R1-half fallback (A4 change 3): a joined target is judged by its R1 half. C relates when a shared end meets
    /// T's product start, covers at least the share of that half, and C is covered from that end as far as it reaches.
    static func r1HalfRelates(_ r: AmpliconPairRelation, settings: AmpliconProductEndSettings) -> Bool {
        let share = settings.r1HalfTargetShare
        guard share > 0, r.targetSpacer != 0, r.targetStartSegment != 0 else { return false }
        return Double(r.targetStartStretch) >= share * Double(r.targetStartSegment)
            && Double(r.halfCovered) >= share * Double(min(r.halfSegment, r.targetStartSegment))
    }

    /// The span rule (A4 change 1): C's start is shared with one group and its end with another, each stretch at least
    /// the end stretch, and the two together cover the span share of C. Returns the cover and the two groups.
    static func span(length: Int, spacer: Int, partners: [(group: String, relation: AmpliconPairRelation)],
                     settings: AmpliconProductEndSettings) -> (cover: Double, start: String, end: String)? {
        var starts: [String: Int] = [:], ends: [String: Int] = [:]
        for (group, r) in partners {
            if r.startShared, r.startStretch >= settings.spanEndStretch { starts[group] = max(starts[group] ?? 0, r.startStretch) }
            if r.endShared, r.endStretch >= settings.spanEndStretch { ends[group] = max(ends[group] ?? 0, r.endStretch) }
        }
        var best: (cover: Double, start: String, end: String)?
        for first in starts.keys.sorted() {
            for second in ends.keys.sorted() where first != second {
                let cover = Double(min(length - spacer, starts[first]! + ends[second]!)) / Double(max(length - spacer, 1))
                if cover >= settings.spanCoveredShare, best == nil || cover > best!.cover { best = (cover, first, second) }
            }
        }
        return best
    }
}
