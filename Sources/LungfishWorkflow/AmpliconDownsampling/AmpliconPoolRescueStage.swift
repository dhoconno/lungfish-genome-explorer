// AmpliconPoolRescueStage.swift - Pooled end-consistent products form their own groups (R-BIO-6 Q1 (b))
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// The settings of the pool rescue, each a named constant in ``AmpliconDownsamplingDefaults``.
public struct AmpliconPoolRescueSettings: Sendable, Equatable {
    /// vsearch `--id` of the clustering, with `--iddef 0`.
    public var identity: Double
    /// Each of a member's four terminal gaps is at most this many columns (`poolRescueEndTolerance`).
    public var endTolerance: Int
    /// The fewest units a cluster needs to be a candidate.
    public var minSize: Int
    /// Rounds of the span and chimera rules before a candidate still changing stays pooled (`poolRescueMaxRounds`).
    public var maxRounds: Int
    /// Clusterings of the members that fell off a centroid's ends (`poolRescueClusterPasses`).
    public var clusterPasses: Int
    /// A real centroid the candidate covers at least this share of is a piece of it. A candidate whose every span is two
    /// pieces is no span. Above 1 is off (`poolRescueSpanPartnerPieceShare`).
    public var partnerPieceShare: Double
    /// A real centroid is a piece only when its group holds at most this many times the candidate's units
    /// (`poolRescuePieceMaxGroupRatio`, R-BIO-7 item 1 (c)).
    public var pieceMaxGroupRatio: Int
    /// A real group is a span partner of a candidate only when it holds at least this many times the candidate's units;
    /// 0 is off (`poolRescueSpanPartnerMinUnitRatio`, option A of the F7 report).
    public var spanPartnerMinUnitRatio: Double
    /// A cluster whose centroid is shorter than this many bases is no candidate and stays pooled
    /// (`poolRescueMinCandidateLength`, R-BIO-8 item 6).
    public var minCandidateLength: Int

    public init(identity: Double, endTolerance: Int, minSize: Int, maxRounds: Int, clusterPasses: Int,
                partnerPieceShare: Double,
                pieceMaxGroupRatio: Int = AmpliconDownsamplingDefaults.poolRescuePieceMaxGroupRatio,
                spanPartnerMinUnitRatio: Double = AmpliconDownsamplingDefaults.poolRescueSpanPartnerMinUnitRatio,
                minCandidateLength: Int = AmpliconDownsamplingDefaults.poolRescueMinCandidateLength) {
        self.identity = identity
        self.endTolerance = endTolerance
        self.minSize = minSize
        self.maxRounds = maxRounds
        self.clusterPasses = clusterPasses
        self.partnerPieceShare = partnerPieceShare
        self.pieceMaxGroupRatio = pieceMaxGroupRatio
        self.spanPartnerMinUnitRatio = spanPartnerMinUnitRatio
        self.minCandidateLength = minCandidateLength
    }

    /// The defaults with the run's identity and minimum centroid size.
    public static func defaults(identity: Double, minSize: Int) -> AmpliconPoolRescueSettings {
        typealias D = AmpliconDownsamplingDefaults
        return AmpliconPoolRescueSettings(identity: identity, endTolerance: D.poolRescueEndTolerance, minSize: minSize,
                                          maxRounds: D.poolRescueMaxRounds, clusterPasses: D.poolRescueClusterPasses,
                                          partnerPieceShare: D.poolRescueSpanPartnerPieceShare,
                                          pieceMaxGroupRatio: D.poolRescuePieceMaxGroupRatio,
                                          spanPartnerMinUnitRatio: D.poolRescueSpanPartnerMinUnitRatio,
                                          minCandidateLength: D.poolRescueMinCandidateLength)
    }

    /// The settings as one line for the record.
    var recordLine: String {
        "identity=\(identity) iddef=\(AmpliconDownsamplingDefaults.identityDefinition) endTolerance=\(endTolerance) "
            + "minSize=\(minSize) maxRounds=\(maxRounds) clusterPasses=\(clusterPasses) partnerPieceShare=\(partnerPieceShare) "
            + "pieceMaxGroupRatio=\(pieceMaxGroupRatio) spanPartnerMinUnitRatio=\(spanPartnerMinUnitRatio) "
            + "minCandidateLength=\(minCandidateLength)"
    }

    func clusterArguments(_ input: URL, uc: URL, threads: Int) -> [String] {
        ["--cluster_size", input.path, "--sizein", "--id", AmpliconSearchSettings.number(identity), "--iddef",
         String(AmpliconDownsamplingDefaults.identityDefinition), "--strand", "both", "--qmask", "none", "--minseqlength",
         String(AmpliconDownsamplingDefaults.minUnitLength), "--threads", String(threads), "--uc", uc.path, "--quiet"]
    }

    func insideArguments(_ query: URL, database: URL, out: URL, threads: Int) -> [String] {
        ["--usearch_global", query.path, "--db", database.path, "--id", AmpliconSearchSettings.number(identity), "--iddef",
         String(AmpliconDownsamplingDefaults.identityDefinition), "--strand", "both", "--qmask", "none", "--dbmask", "none",
         "--minseqlength", String(AmpliconDownsamplingDefaults.minUnitLength), "--maxaccepts",
         String(AmpliconDownsamplingDefaults.assignMaxAccepts), "--maxrejects", String(AmpliconDownsamplingDefaults.maxRejects),
         "--threads", String(threads), "--userout", out.path, "--userfields", AmpliconPoolRescue.insideFields, "--quiet"]
    }
}

/// The rules of the pool rescue, with no file and no tool.
enum AmpliconPoolRescue {
    typealias Relations = AmpliconCentroidJoin.Relations

    /// One pooled sequence and the units that carry it.
    struct Unique: Equatable {
        let sequence: [UInt8]
        let units: [Int]
    }

    /// One cluster: its centroid and the members that kept, as ranks into the uniques.
    struct Cluster: Equatable {
        let centroid: Int
        var members: [Int]
    }

    /// The uniques in cluster order: most units first, then sequence bytes, so the order never rests on the seed or on
    /// the order the units came in (R-BIO-6 (b) e). Each unique's units are ascending.
    static func orderedUniques(_ bySequence: [[UInt8]: [Int]]) -> [Unique] {
        bySequence.map { Unique(sequence: $0.key, units: $0.value.sorted()) }.sorted { lhs, rhs in
            lhs.units.count != rhs.units.count ? lhs.units.count > rhs.units.count
                : lhs.sequence.lexicographicallyPrecedes(rhs.sequence)
        }
    }

    /// The label of a unique: its rank, zero-padded, so the label order and the file order agree whichever one vsearch
    /// breaks equal sizes by.
    static func label(_ rank: Int) -> String { String(format: "U%09d", rank) }

    static func rank<S: StringProtocol>(_ label: S) -> Int? {
        let id = AmpliconVsearchOutput.label(label)
        guard id.first == "U" else { return nil }
        return Int(id.dropFirst())
    }

    /// The four terminal gaps of a UC CIGAR: the columns before the first `M` and after the last, counted apart for `I`
    /// and `D`. `=` (identical) has none. A CIGAR with no `M` gives nil.
    static func terminalGaps<S: StringProtocol>(_ cigar: S) -> (leadI: Int, leadD: Int, trailI: Int, trailD: Int)? {
        if cigar == "=" { return (0, 0, 0, 0) }
        var ops: [(Int, Character)] = []
        var number = 0
        var digits = false
        for character in cigar {
            if let digit = character.wholeNumberValue, character.isASCII {
                number = number * 10 + digit
                digits = true
            } else if "MID".contains(character) {
                ops.append((digits ? number : 1, character))
                number = 0
                digits = false
            }
        }
        guard let first = ops.firstIndex(where: { $0.1 == "M" }), let last = ops.lastIndex(where: { $0.1 == "M" }) else {
            return nil
        }
        var gaps = (leadI: 0, leadD: 0, trailI: 0, trailD: 0)
        for (count, op) in ops[..<first] { if op == "I" { gaps.leadI += count } else { gaps.leadD += count } }
        for (count, op) in ops[(last + 1)...] { if op == "I" { gaps.trailI += count } else { gaps.trailD += count } }
        return gaps
    }

    /// R-BIO-6 (b) b: a member keeps only when each of its four terminal gaps is at most `tolerance` columns.
    static func endConsistent<S: StringProtocol>(_ cigar: S, tolerance: Int) -> Bool {
        guard let gaps = terminalGaps(cigar) else { return false }
        return max(gaps.leadI, gaps.leadD, gaps.trailI, gaps.trailD) <= tolerance
    }

    /// The clusters of a `--uc` file, centroids in rank order, and the members that fell off their centroid's ends.
    static func readClusters(_ text: String, tolerance: Int) -> (clusters: [Cluster], rejected: [Int]) {
        var members: [Int: [Int]] = [:], centroids: [Int] = [], rejected: [Int] = []
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count >= 10, let query = rank(fields[8]) else { continue }
            switch fields[0] {
            case "S":
                centroids.append(query)
            case "H":
                guard let target = rank(fields[9]) else { continue }
                if endConsistent(fields[7], tolerance: tolerance) {
                    members[target, default: []].append(query)
                } else {
                    rejected.append(query)
                }
            default:
                continue
            }
        }
        let clusters = centroids.sorted().map { Cluster(centroid: $0, members: (members[$0] ?? []).sorted()) }
        return (clusters, rejected.sorted())
    }

    /// The fields of the inside search.
    static let insideFields = "query+target+qilo+qihi+ql"

    /// R-BIO-6 (b) c: candidates lying wholly inside a real centroid, a hit that leaves at most `tolerance` of the
    /// candidate unaligned at each end.
    static func insideCandidates(_ text: String, tolerance: Int) -> Set<String> {
        Set(insideHits(text, tolerance: tolerance).keys)
    }

    /// The first inside hit of each candidate: the real centroid and the candidate's aligned stretch, for the record.
    static func insideHits(_ text: String, tolerance: Int) -> [String: (target: String, qlo: Int, qhi: Int, length: Int)] {
        var inside: [String: (target: String, qlo: Int, qhi: Int, length: Int)] = [:]
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: "\t")
            guard fields.count >= 5, let qlo = Int(fields[2]), let qhi = Int(fields[3]), let length = Int(fields[4]) else { continue }
            let label = AmpliconVsearchOutput.label(fields[0])
            if inside[label] == nil, min(qlo, qhi) - 1 <= tolerance && length - max(qlo, qhi) <= tolerance {
                inside[label] = (AmpliconSegments.id(AmpliconVsearchOutput.label(fields[1])), min(qlo, qhi), max(qlo, qhi), length)
            }
        }
        return inside
    }

    /// One round of the span and chimera rules, as counts for the record.
    struct Round: Equatable {
        let accepted: Int
        let spans: Int
        let chimeras: Int
        let realGroupsPooled: Int

        var line: String {
            "\(accepted) accepted, \(spans) spans, \(chimeras) chimeras, \(realGroupsPooled) real groups pooled as chimeras"
        }
    }

    /// What the rounds decided.
    struct Outcome: Equatable {
        /// Candidates that form their own groups.
        var accepted: Set<String>
        /// Real groups every centroid of which is a chimera once the candidates are partners.
        var pooledGroups: Set<String>
        var rounds: [Round]
        var settled: Bool
        /// Candidates and real groups whose verdict still changed in the last round, kept as they were before the stage.
        var changing: Int
        /// Accepted candidates of the last round that the span rule would pool if pieces were partners.
        var keptFromPieces: Int
        /// For each round, every accepted candidate whose every span is two pieces, with those piece groups.
        var keptThroughPieces: [[PieceKeep]] = []
        /// Why each candidate that stays pooled does: `chimera of X and Y`, `span of X and Y` (groups, or candidate
        /// labels) or `still changing`, from the last round.
        var pooledWhy: [String: String] = [:]
        /// For each round, every accepted candidate that the round would have pooled as a span if real groups holding
        /// fewer units than the span partner bound were partners, with those smaller groups (R-BIO-8 item 2).
        var keptThroughSmallPartners: [[PieceKeep]] = []
    }

    /// An accepted candidate and the real groups it was kept through: its pieces, or the groups too small to be span
    /// partners.
    struct PieceKeep: Equatable {
        let candidate: String
        let pieces: [String]
    }

    /// The `poolRescueKeptThroughPieces` note (R-BIO-7 item 1 (d)): each round, every candidate kept through pieces with
    /// its units and each piece group with its units. The `poolRescueKeptThroughSmallPartners` note (R-BIO-8 item 2)
    /// has the same form, with the groups under the span partner bound in place of the pieces.
    static func keptThroughPiecesNote(_ rounds: [[PieceKeep]], candidateUnits: [String: Int],
                                      groupUnits: [String: Int]) -> String {
        rounds.enumerated().map { offset, kept in
            let words = kept.isEmpty ? "none" : kept.map { keep in
                "\(keep.candidate) (\(candidateUnits[keep.candidate] ?? 0) units) through "
                    + keep.pieces.map { "\($0) (\(groupUnits[$0] ?? 0) units)" }.joined(separator: ", ")
            }.joined(separator: ", ")
            return "round \(offset + 1): \(words)"
        }.joined(separator: "; ")
    }

    /// R-BIO-6 (b) d: the span and chimera rules on the real centroids plus the candidates, repeated until nothing
    /// changes, at most `maxRounds` times. A candidate that is a chimera, or whose ends sit on two real groups that stay
    /// real, stays pooled. A real group pools when each of its centroids is a chimera one of whose two partners is a real
    /// centroid that stays real (R-BIO-7 item 3): two candidates alone never pool a real group. What still changes after
    /// the last round stays as it was: a candidate pooled, a real group real. `candidateUnits` and `groupUnits` give the
    /// units of each candidate and real group for the piece bound (R-BIO-7 item 1 (c)) and the span partner bound
    /// (option A of the F7 report); a missing name counts 0.
    static func settle(real: [String], realGroup: [String: String], candidates: [String], info: Relations,
                       product: AmpliconProductEndSettings, rescue: AmpliconPoolRescueSettings,
                       candidateUnits: [String: Int] = [:], groupUnits: [String: Int] = [:]) -> Outcome {
        let order = real + candidates
        var members: [String: [String]] = [:]
        for label in real { if let group = realGroup[label] { members[group, default: []].append(label) } }
        var accepted = Set(candidates), pooled = Set<String>()
        var rounds: [Round] = []
        var keptByRound: [[PieceKeep]] = [], smallByRound: [[PieceKeep]] = []
        for _ in 0..<max(1, rescue.maxRounds) {
            let staying = Set(real.filter { !pooled.contains(realGroup[$0] ?? "") })
            let found = AmpliconCentroidJoin.chimeras(order: order, info: info, settings: product,
                                                      partners: staying.union(accepted))
            let chimeric = Set(found.keys)
            let anchored = Set(found.filter { staying.contains($0.value.start) || staying.contains($0.value.end) }.keys)
            let nextPooled = Set(members.filter { $0.value.allSatisfy(anchored.contains) }.keys)
            let live = real.filter { !chimeric.contains($0) && !nextPooled.contains(realGroup[$0] ?? "") }
            var nextAccepted = Set<String>(), spans = 0
            var kept: [PieceKeep] = [], small: [PieceKeep] = []
            var why: [String: String] = [:]
            for candidate in candidates {
                if let pair = found[candidate] {
                    why[candidate] = "chimera of \(realGroup[pair.start] ?? pair.start) and \(realGroup[pair.end] ?? pair.end)"
                    continue
                }
                let units = candidateUnits[candidate] ?? 0
                let verdict = spanVerdict(candidate, live: live, realGroup: realGroup, info: info, product: product,
                                          pieceShare: rescue.partnerPieceShare,
                                          pieceMaxGroupUnits: pieceMaxGroupUnits(rescue, units), groupUnits: groupUnits,
                                          partnerMinUnits: spanPartnerMinUnits(rescue, units))
                if verdict.span {
                    spans += 1
                    why[candidate] = "span of \(verdict.pair.start) and \(verdict.pair.end)"
                } else {
                    nextAccepted.insert(candidate)
                    if verdict.spanThroughPieces { kept.append(PieceKeep(candidate: candidate, pieces: verdict.pieces)) }
                    if !verdict.small.isEmpty { small.append(PieceKeep(candidate: candidate, pieces: verdict.small)) }
                }
            }
            keptByRound.append(kept)
            smallByRound.append(small)
            rounds.append(Round(accepted: nextAccepted.count, spans: spans,
                                chimeras: chimeric.intersection(candidates).count, realGroupsPooled: nextPooled.count))
            if nextAccepted == accepted && nextPooled == pooled {
                return Outcome(accepted: accepted, pooledGroups: pooled, rounds: rounds, settled: true, changing: 0,
                               keptFromPieces: kept.count, keptThroughPieces: keptByRound, pooledWhy: why,
                               keptThroughSmallPartners: smallByRound)
            }
            if rounds.count == max(1, rescue.maxRounds) {
                let changing = nextAccepted.symmetricDifference(accepted).count + nextPooled.symmetricDifference(pooled).count
                for candidate in nextAccepted.subtracting(accepted) { why[candidate] = "still changing" }
                return Outcome(accepted: nextAccepted.intersection(accepted), pooledGroups: nextPooled.intersection(pooled),
                               rounds: rounds, settled: false, changing: changing, keptFromPieces: kept.count,
                               keptThroughPieces: keptByRound, pooledWhy: why, keptThroughSmallPartners: smallByRound)
            }
            accepted = nextAccepted
            pooled = nextPooled
        }
        return Outcome(accepted: [], pooledGroups: [], rounds: rounds, settled: false, changing: 0, keptFromPieces: 0,
                       keptThroughPieces: keptByRound, keptThroughSmallPartners: smallByRound)
    }

    /// The most units a piece's group may hold for a candidate of `units` units, never past `Int.max`.
    static func pieceMaxGroupUnits(_ rescue: AmpliconPoolRescueSettings, _ units: Int) -> Int {
        let (product, overflow) = max(0, rescue.pieceMaxGroupRatio).multipliedReportingOverflow(by: max(0, units))
        return overflow ? .max : product
    }

    /// The fewest units a span partner's group must hold for a candidate of `units` units (option A of the F7 report).
    static func spanPartnerMinUnits(_ rescue: AmpliconPoolRescueSettings, _ units: Int) -> Double {
        max(0, rescue.spanPartnerMinUnitRatio) * Double(max(0, units))
    }

    /// The span rule for one candidate over every real centroid that stays real, as R-BIO-6 (b) d writes it. A real
    /// centroid is a span partner only when its group holds at least `partnerMinUnits` units (option A of the F7 report):
    /// a template switch joins two products and is rarer than both, so a group smaller than the candidate is no second
    /// product of it. A real centroid is a piece of the candidate when the candidate covers at least `pieceShare` of it
    /// from its product ends and its group holds at most `pieceMaxGroupUnits` units. The candidate escapes the rule only
    /// when every start and end pair that makes a span is two pieces (R-BIO-7 item 1 (b)): a span with one partner that
    /// is no piece stays a span. `pieces` lists the piece groups of an escape, sorted. `small` lists, sorted, the groups
    /// under `partnerMinUnits` that would have made a span with a partner that is no piece.
    static func spanVerdict(_ candidate: String, live: [String], realGroup: [String: String], info: Relations,
                            product: AmpliconProductEndSettings, pieceShare: Double, pieceMaxGroupUnits: Int = .max,
                            groupUnits: [String: Int] = [:], partnerMinUnits: Double = 0)
        -> (span: Bool, spanThroughPieces: Bool, pieces: [String], pair: (start: String, end: String), small: [String]) {
        guard product.spanCoveredShare > 0 else { return (false, false, [], ("", ""), []) }
        typealias End = (group: String, stretch: Int, piece: Bool, small: Bool, words: String)
        var starts: [End] = [], ends: [End] = []
        var whole = 0
        for target in live {
            guard let r = info[AmpliconProductEndRules.PairKey(query: candidate, target: target)],
                  let group = realGroup[target] else { continue }
            whole = r.length - r.spacer
            let tf = AmpliconProductEndRules.classify(r, settings: product).tf
            let units = groupUnits[group] ?? 0
            let piece = tf >= pieceShare && units <= pieceMaxGroupUnits
            let small = Double(units) < partnerMinUnits
            func words(_ stretch: Int) -> String {
                "\(group) (centroid \(target), \(r.targetLength) bases, spacer \(r.targetSpacer), stretch \(stretch), "
                    + "covered \(String(format: "%.3f", tf)), \(units) units\(piece ? ", a piece" : ""))"
            }
            if r.startShared, r.startStretch >= product.spanEndStretch {
                starts.append((group, r.startStretch, piece, small, words(r.startStretch)))
            }
            if r.endShared, r.endStretch >= product.spanEndStretch {
                ends.append((group, r.endStretch, piece, small, words(r.endStretch)))
            }
        }
        // The cover of each pair as `AmpliconProductEndRules.span` counts it, the two stretches over the candidate.
        var pieces = Set<String>(), small = Set<String>()
        for start in starts {
            for end in ends where start.group != end.group
                && Double(min(whole, start.stretch + end.stretch)) / Double(max(whole, 1)) >= product.spanCoveredShare {
                if start.small || end.small {
                    if !(start.piece && end.piece) { small.formUnion([start, end].filter(\.small).map(\.group)) }
                    continue
                }
                guard start.piece && end.piece else { return (true, false, [], (start.words, end.words), []) }
                pieces.formUnion([start.group, end.group])
            }
        }
        return (false, !pieces.isEmpty, pieces.sorted(), ("", ""), small.sorted())
    }
}

/// R-BIO-6 Q1 (b), S1 DENOVO-AMP11-SEED: after the tied units, before the late read pass, the units in `unassigned` are
/// clustered, and a cluster of end-consistent members, at least `minCandidateLength` bases long, that is not wholly
/// inside a real centroid, not a chimera and not a
/// span between two groups that stay real, each holding at least `spanPartnerMinUnitRatio` times its units, forms its
/// own group. So a pooled product of its own never stays in the capped
/// `unassigned` group, whichever centroids the seed's discovery sample made.
public struct AmpliconPoolRescueStage: AmpliconBinningStage {
    public let rescue: AmpliconPoolRescueSettings
    public let product: AmpliconProductEndSettings
    public let enabled: Bool

    public init(rescue: AmpliconPoolRescueSettings, product: AmpliconProductEndSettings, enabled: Bool) {
        self.rescue = rescue
        self.product = product
        self.enabled = enabled
    }

    public var name: String { "pool rescue" }
    public var isEnabled: Bool { enabled }

    /// The most candidates the `poolRescuePooled` note names, the largest first, so the record stays small.
    static let pooledNoteLimit = 50

    /// The words when the rounds did not settle.
    static func unsettledMessage(rounds: Int, changing: Int) -> String {
        let groups = changing == 1 ? "1 possible amplicon group was left as it was, so reads that may belong to it"
            : "\(changing) possible amplicon groups were left as they were, so reads that may belong to them"
        return "The grouping of the unassigned reads did not settle after \(rounds) \(rounds == 1 ? "round" : "rounds"). "
            + "\(groups) can stay in the unassigned group. Giving the primer scheme of the amplicons avoids this."
    }

    public func run(_ state: inout AmpliconBinningState, context: AmpliconStageContext) async throws {
        let groupingFile = AmpliconGroupingFiles.grouping(context)
        guard isEnabled, let copy = state.clusteringCopy, FileManager.default.fileExists(atPath: groupingFile.path) else { return }
        state.notes["poolRescueSettings"] = rescue.recordLine
        // a. The units in `unassigned`, one record per sequence.
        var bySequence: [[UInt8]: [Int]] = [:]
        var pooledUnits = 0
        let groupOfUnit = state.groupOfUnit
        try AmpliconSequenceFile.forEach(copy) { label, sequence in
            guard let unit = Int(label), unit >= 0, unit < groupOfUnit.count, groupOfUnit[unit] < 0,
                  sequence.count >= AmpliconDownsamplingDefaults.minUnitLength else { return }
            bySequence[sequence, default: []].append(unit)
            pooledUnits += 1
        }
        let uniques = AmpliconPoolRescue.orderedUniques(bySequence)
        bySequence = [:]
        state.notes["poolRescue"] = "\(pooledUnits) pooled units, no candidate"
        guard pooledUnits >= rescue.minSize else { return }

        // b. Clusters at the identity with `--iddef 0`. A member keeps only when its four terminal gaps are within the
        // tolerance; the members that fell off a centroid's ends are clustered again, so a whole product a shorter piece
        // took first still meets its own kind.
        var clusters: [AmpliconPoolRescue.Cluster] = []
        var input = Array(uniques.indices)
        var passes: [String] = []
        for pass in 1...max(1, rescue.clusterPasses) where !input.isEmpty {
            let fasta = context.scratch.appendingPathComponent("pool\(pass).uniq.fa")
            let writer = try AmpliconByteWriter(url: fasta)
            for rank in input {
                try writer.fasta("\(AmpliconPoolRescue.label(rank));size=\(uniques[rank].units.count)", uniques[rank].sequence)
            }
            try writer.close()
            let uc = context.scratch.appendingPathComponent("pool\(pass).uc")
            try await context.runTool(.vsearch, rescue.clusterArguments(fasta, uc: uc, threads: context.threads), state: &state)
            let found = AmpliconPoolRescue.readClusters(try String(contentsOf: uc, encoding: .utf8), tolerance: rescue.endTolerance)
            clusters += found.clusters
            passes.append("pass \(pass): \(input.count) sequences, \(found.clusters.count) clusters, "
                          + "\(found.rejected.count) off the ends")
            input = found.rejected
            for url in [fasta, uc] { try? FileManager.default.removeItem(at: url) }
        }
        state.notes["poolRescueClustering"] = passes.joined(separator: "; ")
        let offTheEnds = (sequences: input.count, units: input.reduce(0) { $0 + uniques[$1].units.count })

        // Candidates: clusters of at least the minimum size whose centroid holds at least the minimum candidate length
        // (R-BIO-8 item 6), by size and then centroid bytes, never the seed (e).
        let everyCluster = clusters.map { cluster in
            (centroid: cluster.centroid, units: ([cluster.centroid] + cluster.members).flatMap { uniques[$0].units })
        }
        let sized = everyCluster.filter { $0.units.count >= rescue.minSize }
        var candidates = sized.filter { uniques[$0.centroid].sequence.count >= rescue.minCandidateLength }
        let small = (clusters: everyCluster.count - sized.count,
                     units: everyCluster.reduce(0) { $0 + $1.units.count } - sized.reduce(0) { $0 + $1.units.count })
        let short = (clusters: sized.count - candidates.count,
                     units: sized.reduce(0) { $0 + $1.units.count } - candidates.reduce(0) { $0 + $1.units.count })
        state.notes["poolRescueNotCandidates"] = "\(offTheEnds.sequences) sequences with \(offTheEnds.units) units off the "
            + "ends after the last pass, \(small.clusters) clusters under \(rescue.minSize) units with \(small.units) units, "
            + "\(short.clusters) under \(rescue.minCandidateLength) bases with \(short.units) units"
        candidates.sort { lhs, rhs in
            lhs.units.count != rhs.units.count ? lhs.units.count > rhs.units.count
                : uniques[lhs.centroid].sequence.lexicographicallyPrecedes(uniques[rhs.centroid].sequence)
        }
        guard !candidates.isEmpty else {
            state.notes["poolRescue"] = "\(pooledUnits) pooled units in \(uniques.count) sequences, no candidate"
            return
        }
        let labels = candidates.indices.map { "PC\($0 + 1)" }
        let candidateFile = context.scratch.appendingPathComponent("pool.candidates.fa")
        try AmpliconSequenceFile.writeFASTA(candidates.indices.map {
            (label: "\(labels[$0]);size=\(candidates[$0].units.count)", sequence: uniques[candidates[$0].centroid].sequence)
        }, to: candidateFile)

        // Real centroids: those the span pool left in a group.
        var grouping = try AmpliconCentroidGrouping.read(groupingFile)
        let real = grouping.order.filter { grouping.places[$0].map { $0.group != AmpliconCentroidGrouping.unassigned } ?? false }
        var realGroup: [String: String] = [:]
        for label in real { realGroup[label] = grouping.places[label]?.group }
        let realFile = context.scratch.appendingPathComponent("pool.real.fa")
        let allFile = context.scratch.appendingPathComponent("pool.all.fa")
        let realWriter = try AmpliconByteWriter(url: realFile), allWriter = try AmpliconByteWriter(url: allFile)
        for file in [state.centroids].compactMap({ $0 }) + state.rescueRounds.map(\.centroids) {
            try AmpliconSequenceFile.forEach(file) { label, sequence in
                guard realGroup[AmpliconSegments.id(label)] != nil else { return }
                try realWriter.fasta(label, sequence)
                try allWriter.fasta(label, sequence)
            }
        }
        try AmpliconSequenceFile.forEach(candidateFile) { label, sequence in try allWriter.fasta(label, sequence) }
        try realWriter.close()
        try allWriter.close()

        // c. A candidate lying wholly inside a real centroid stays pooled.
        var insideHits: [String: (target: String, qlo: Int, qhi: Int, length: Int)] = [:]
        if !real.isEmpty {
            let hits = context.scratch.appendingPathComponent("pool.inside.tsv")
            try await context.runTool(.vsearch, rescue.insideArguments(candidateFile, database: realFile, out: hits,
                                                                       threads: context.threads), state: &state)
            insideHits = AmpliconPoolRescue.insideHits(try String(contentsOf: hits, encoding: .utf8), tolerance: rescue.endTolerance)
            try? FileManager.default.removeItem(at: hits)
        }
        let inside = Set(insideHits.keys)

        // d. The span and chimera rules on the real centroids plus the candidates, until stable.
        let info = try await AmpliconGroupingFiles.relate(
            allFile, order: real + labels, segments: context.scratch.appendingPathComponent("pool.cseg.fa"),
            hits: context.scratch.appendingPathComponent("pool.cc_hits.tsv"), settings: product, state: &state, context: context
        )
        // The units of each candidate and of each real group, for the piece bound (R-BIO-7 item 1 (c)).
        var candidateUnits: [String: Int] = [:]
        for (offset, label) in labels.enumerated() { candidateUnits[label] = candidates[offset].units.count }
        let index = AmpliconClustering.groupIndex(state)
        var unitsOfGroup: [Int32: Int] = [:], unitsOfRoot: [Int32: Int] = [:]
        for group in state.groupOfUnit where group >= 0 { unitsOfGroup[group, default: 0] += 1 }
        for (group, count) in unitsOfGroup { unitsOfRoot[AmpliconFoldStage.resolve(group, in: state.foldedInto), default: 0] += count }
        var groupUnits: [String: Int] = [:]
        for name in Set(realGroup.values) {
            groupUnits[name] = index[name].map { unitsOfRoot[AmpliconFoldStage.resolve($0, in: state.foldedInto)] ?? 0 } ?? 0
        }
        let outcome = AmpliconPoolRescue.settle(real: real, realGroup: realGroup, candidates: labels.filter { !inside.contains($0) },
                                                info: info, product: product, rescue: rescue, candidateUnits: candidateUnits,
                                                groupUnits: groupUnits)
        for (offset, round) in outcome.rounds.enumerated() { state.notes["poolRescueRound\(offset + 1)"] = round.line }
        state.notes["poolRescueKeptThroughPieces"] = AmpliconPoolRescue.keptThroughPiecesNote(
            outcome.keptThroughPieces, candidateUnits: candidateUnits, groupUnits: groupUnits)
        state.notes["poolRescueKeptThroughSmallPartners"] = AmpliconPoolRescue.keptThroughPiecesNote(
            outcome.keptThroughSmallPartners, candidateUnits: candidateUnits, groupUnits: groupUnits)
        // Why each candidate stays pooled, the largest first, at most `poolRescuePooledNoteLimit` of them.
        var why = outcome.pooledWhy
        for (label, hit) in insideHits {
            why[label] = "inside \(hit.target) of group \(realGroup[hit.target] ?? "?") at \(hit.qlo)-\(hit.qhi) of \(hit.length)"
        }
        let pooledCandidates = labels.indices.filter { !outcome.accepted.contains(labels[$0]) }
        let shown = pooledCandidates.prefix(Self.pooledNoteLimit).map { offset in
            "\(labels[offset]) (\(candidates[offset].units.count) units, \(uniques[candidates[offset].centroid].sequence.count) "
                + "bases, first unit \(candidates[offset].units.min() ?? -1)): \(why[labels[offset]] ?? "pooled")"
        }
        state.notes["poolRescuePooled"] = (shown + (pooledCandidates.count > shown.count
            ? ["and \(pooledCandidates.count - shown.count) smaller candidates"] : [])).joined(separator: "; ")
        if !outcome.settled {
            let words = Self.unsettledMessage(rounds: outcome.rounds.count, changing: outcome.changing)
            state.notes["poolRescueUnsettled"] = words
            state.messages.append(words)
        }

        // Real groups that are chimeras now go to `unassigned`, as the span pool sends its spans.
        var pooledIndices = Set<Int32>()
        for group in outcome.pooledGroups {
            if let found = index[group] { pooledIndices.insert(AmpliconFoldStage.resolve(found, in: state.foldedInto)) }
        }
        var unitsFromReal = 0
        if !pooledIndices.isEmpty {
            state.groupOfUnit = state.groupOfUnit.map { group in
                guard group >= 0, pooledIndices.contains(group) else { return group }
                unitsFromReal += 1
                return -1
            }
            state.pooledGroups.formUnion(pooledIndices)
            for label in real where outcome.pooledGroups.contains(realGroup[label] ?? "") {
                grouping.places[label]?.group = AmpliconCentroidGrouping.unassigned
                grouping.places[label]?.relation = "chimera"
            }
        }

        // Accepted candidates form their groups and join the grouping the late read pass places leftover units by.
        var rescued = Set<Int>()
        var acceptedRecords: [(label: String, sequence: [UInt8])] = []
        for (offset, label) in labels.enumerated() where outcome.accepted.contains(label) {
            let group = state.addGroup(named: label)
            for unit in candidates[offset].units {
                state.groupOfUnit[unit] = group
                rescued.insert(unit)
            }
            let size = candidates[offset].units.count
            grouping.order.append(label)
            grouping.places[label] = AmpliconCentroidPlace(group: label, relation: "pool", qf: 0, tf: 0, via: "-",
                                                           eligible: true, weight: size, units: size)
            acceptedRecords.append((label: "\(label);size=\(size)", sequence: uniques[candidates[offset].centroid].sequence))
        }
        try grouping.write(to: groupingFile)
        try appendSegments(acceptedRecords, context: context)
        try dropRescued(rescued, from: &state, context: context)
        for name in ["pool.real.fa", "pool.all.fa", "pool.candidates.fa", "pool.cseg.fa", "pool.cc_hits.tsv"] {
            try? FileManager.default.removeItem(at: context.scratch.appendingPathComponent(name))
        }
        state.notes["poolRescue"] = "\(pooledUnits) pooled units in \(uniques.count) sequences, \(candidates.count) candidates of "
            + "at least \(rescue.minSize) units, \(inside.count) inside a real centroid, \(outcome.accepted.count) groups formed "
            + "with \(rescued.count) units, \(outcome.pooledGroups.count) real groups pooled as chimeras with \(unitsFromReal) "
            + "units, \(outcome.keptFromPieces) kept from spans through pieces they hold"
    }

    /// Adds the accepted candidates' segments to the centroid segments, the late read pass's database.
    private func appendSegments(_ records: [(label: String, sequence: [UInt8])], context: AmpliconStageContext) throws {
        let segments = AmpliconGroupingFiles.segments(context)
        guard !records.isEmpty, FileManager.default.fileExists(atPath: segments.path) else { return }
        let accepted = context.scratch.appendingPathComponent("pool.accepted.fa")
        let acceptedSegments = context.scratch.appendingPathComponent("pool.accepted.seg.fa")
        try AmpliconSequenceFile.writeFASTA(records, to: accepted)
        try AmpliconSegments.write(accepted, to: acceptedSegments, minSpacer: AmpliconDownsamplingDefaults.segmentMinSpacer)
        let handle = try FileHandle(forWritingTo: segments)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: try Data(contentsOf: acceptedSegments))
        for url in [accepted, acceptedSegments] { try? FileManager.default.removeItem(at: url) }
    }

    /// Takes the rescued units out of the leftover file the late read pass reads.
    private func dropRescued(_ rescued: Set<Int>, from state: inout AmpliconBinningState, context: AmpliconStageContext) throws {
        guard !rescued.isEmpty, let left = state.unassignedCopy, FileManager.default.fileExists(atPath: left.path) else { return }
        let remaining = context.scratch.appendingPathComponent("pool.unassigned.fa")
        let writer = try AmpliconByteWriter(url: remaining)
        try AmpliconSequenceFile.forEach(left) { label, sequence in
            if let unit = Int(AmpliconSegments.id(label)), rescued.contains(unit) { return }
            try writer.fasta(label, sequence)
        }
        try writer.close()
        state.unassignedCopy = remaining
    }
}
