// AmpliconPoolRescueTests.swift - The pool rescue's rules without vsearch (R-BIO-6 Q1 (b), S1 DENOVO-AMP11-SEED)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The stand-in beside AmpliconPoolRescueConformanceTests: the cluster order, the end rule on vsearch's `--uc` lines, the
// inside rule and the rounds of the span and chimera rules, each on text and relations built here.

import XCTest
@testable import LungfishWorkflow

final class AmpliconPoolRescueTests: XCTestCase {
    private let product = AmpliconProductEndSettings.defaults(for: .illumina)
    private let rescue = AmpliconPoolRescueSettings.defaults(identity: AmpliconDownsamplingDefaults.identityIllumina,
                                                             minSize: AmpliconDownsamplingDefaults.minCentroidSize)

    func testTheConstantsAndTheClusteringArgumentsAreR_BIO_6s() {
        typealias D = AmpliconDownsamplingDefaults
        XCTAssertTrue(D.poolRescue)
        XCTAssertEqual(D.poolRescueEndTolerance, 40, "R-BIO-6 (b) b")
        XCTAssertEqual(D.poolRescueMaxRounds, 3, "R-BIO-6 (b) d")
        XCTAssertEqual(rescue.minSize, 2, "R-BIO-6 (b) c")
        let argv = rescue.clusterArguments(URL(fileURLWithPath: "/u.fa"), uc: URL(fileURLWithPath: "/u.uc"), threads: 1)
        for (flag, value) in [("--cluster_size", "/u.fa"), ("--id", "0.9"), ("--iddef", "0"), ("--uc", "/u.uc")] {
            XCTAssertEqual(argv[argv.index(after: argv.firstIndex(of: flag) ?? 0)], value, flag)
        }
        XCTAssertTrue(argv.contains("--sizein"))
        XCTAssertEqual(D.poolRescuePieceMaxGroupRatio, 10, "R-BIO-7 item 1 (c)")
        XCTAssertEqual(D.poolRescueSpanPartnerMinUnitRatio, 1.0, "option A of the F7 report (F8)")
        XCTAssertEqual(rescue.spanPartnerMinUnitRatio, D.poolRescueSpanPartnerMinUnitRatio)
        XCTAssertEqual(D.poolRescueMinCandidateLength, 80, "R-BIO-8 item 6")
        XCTAssertEqual(rescue.minCandidateLength, D.poolRescueMinCandidateLength)
        XCTAssertEqual(rescue.recordLine, "identity=0.9 iddef=0 endTolerance=40 minSize=2 maxRounds=3 clusterPasses=3 "
                       + "partnerPieceShare=0.9 pieceMaxGroupRatio=10 spanPartnerMinUnitRatio=1.0 minCandidateLength=80")
    }

    /// R-BIO-6 (b) e: most units first, then sequence bytes, whatever order the units came in and whatever the seed.
    func testUniquesGoBySizeThenSequenceBytes() {
        let unique = AmpliconPoolRescue.orderedUniques([
            Array("GGGG".utf8): [3], Array("CCCC".utf8): [1, 0], Array("AAAA".utf8): [9], Array("ACGT".utf8): [5, 2],
        ])
        XCTAssertEqual(unique.map { String(decoding: $0.sequence, as: UTF8.self) }, ["ACGT", "CCCC", "AAAA", "GGGG"])
        XCTAssertEqual(unique.map(\.units), [[2, 5], [0, 1], [9], [3]])
        XCTAssertEqual(AmpliconPoolRescue.label(12), "U000000012")
        XCTAssertEqual(AmpliconPoolRescue.rank("U000000012;size=4"), 12)
    }

    /// R-BIO-6 (b) b: each of the four terminal gaps, `I` and `D` at either end, at most 40 columns.
    func testAMemberKeepsOnlyWithFourTerminalGapsWithinTheTolerance() {
        let gaps = AmpliconPoolRescue.terminalGaps("3D2I380M4I")
        XCTAssertEqual(gaps?.leadD, 3)
        XCTAssertEqual(gaps?.leadI, 2)
        XCTAssertEqual(gaps?.trailI, 4)
        XCTAssertEqual(gaps?.trailD, 0)
        for (cigar, keeps) in [("=", true), ("394M", true), ("40D314M40I", true), ("41D353M", false), ("300M94I", false),
                               ("3D2I17M2D300M41D", false), ("", false), ("12I", false)] {
            XCTAssertEqual(AmpliconPoolRescue.endConsistent(cigar, tolerance: 40), keeps, cigar)
        }
    }

    /// A piece that took a whole product first gives the product back: the member off its ends is clustered again.
    func testTheClustersOfAUCFileSendMembersOffTheEndsBack() {
        let uc = """
            S\t0\t394\t*\t*\t*\t*\t*\tU000000001;size=40\t*
            H\t0\t394\t100.0\t+\t0\t0\t=\tU000000003;size=2\tU000000001;size=40
            H\t0\t300\t100.0\t+\t0\t0\t300M94I\tU000000002;size=5\tU000000001;size=40
            H\t0\t380\t98.0\t-\t0\t0\t5D380M9I\tU000000004;size=1\tU000000001;size=40
            S\t1\t500\t*\t*\t*\t*\t*\tU000000000;size=90\t*
            C\t0\t3\t*\t*\t*\t*\t*\tU000000001;size=40\t*
            """
        let found = AmpliconPoolRescue.readClusters(uc, tolerance: 40)
        XCTAssertEqual(found.clusters, [AmpliconPoolRescue.Cluster(centroid: 0, members: []),
                                        AmpliconPoolRescue.Cluster(centroid: 1, members: [3, 4])])
        XCTAssertEqual(found.rejected, [2])
    }

    /// R-BIO-6 (b) c: a candidate that a real centroid holds within 40 bases of each of its ends is inside it.
    func testACandidateWhollyInsideARealCentroidIsFound() {
        let hits = "PC1;size=9\tB\t1\t394\t394\nPC2;size=5\tE\t115\t394\t394\nPC3\tB\t420\t41\t460\n"
        XCTAssertEqual(AmpliconPoolRescue.insideCandidates(hits, tolerance: 40), ["PC1", "PC3"])
    }

    private func relation(_ length: Int, spacer: Int = 0, target: Int, start: Int = 0, end: Int = 0, targetStart: Int = 0,
                          targetEnd: Int = 0) -> AmpliconPairRelation {
        var r = AmpliconPairRelation(length: length, spacer: spacer, targetLength: target, targetSpacer: 0)
        let segment = spacer > 0 ? (length - spacer) / 2 : length
        if start > 0 { r.startShared = true; r.startStretch = start; r.startSegment = segment }
        if end > 0 { r.endShared = true; r.endStretch = end; r.endSegment = segment }
        r.targetStartStretch = targetStart
        r.targetEndStretch = targetEnd
        r.targetStartSegment = target
        r.targetEndSegment = target
        return r
    }

    /// R-BIO-6 (b) f with relations: real B, Y, A's start partial P and end partial E, and a real B-to-A switch R that
    /// no whole A centroid made a chimera. Candidates: the switches S, the span X between B and Y, and A.
    private var fixture: (real: [String], groups: [String: String], candidates: [String],
                          info: [AmpliconProductEndRules.PairKey: AmpliconPairRelation]) {
        typealias Key = AmpliconProductEndRules.PairKey
        var info: [Key: AmpliconPairRelation] = [:]
        for joined in ["S", "R"] {
            info[Key(query: joined, target: "B")] = relation(510, spacer: 10, target: 400, start: 250, targetStart: 250)
            info[Key(query: joined, target: "A")] = relation(510, spacer: 10, target: 394, end: 250, targetEnd: 250)
        }
        info[Key(query: "X", target: "B")] = relation(400, target: 400, start: 200, targetStart: 200)
        info[Key(query: "X", target: "Y")] = relation(400, target: 400, end: 200, targetEnd: 200)
        info[Key(query: "A", target: "P")] = relation(394, target: 300, start: 300, targetStart: 300)
        info[Key(query: "A", target: "E")] = relation(394, target: 280, end: 280, targetEnd: 280)
        let real = ["B", "Y", "P", "E", "R"]
        return (real, Dictionary(uniqueKeysWithValues: real.map { ($0, $0) }), ["S", "X", "A"], info)
    }

    func testARareAmpliconFormsItsGroupWhileSwitchesAndSpansStayPooled() {
        let f = fixture
        let outcome = AmpliconPoolRescue.settle(real: f.real, realGroup: f.groups, candidates: f.candidates, info: f.info,
                                                product: product, rescue: rescue)
        XCTAssertEqual(outcome.accepted, ["A"], "A forms its group; the switches are chimeras and X a span of B and Y")
        XCTAssertEqual(outcome.pooledGroups, ["R"], "with A a partner, the real switch R is a chimera and no longer real")
        XCTAssertTrue(outcome.settled)
        XCTAssertEqual(outcome.rounds.count, 2, "one round decides, the next finds nothing changed")
        XCTAssertEqual(outcome.rounds.last, AmpliconPoolRescue.Round(accepted: 1, spans: 1, chimeras: 1, realGroupsPooled: 1))
        XCTAssertEqual(outcome.keptFromPieces, 1, "A's ends sit on its own partials P and E, which are pieces of A")
        XCTAssertEqual(outcome.rounds.last?.line, "1 accepted, 1 spans, 1 chimeras, 1 real groups pooled as chimeras")

        var literal = rescue
        literal.partnerPieceShare = 2
        let asWritten = AmpliconPoolRescue.settle(real: f.real, realGroup: f.groups, candidates: f.candidates, info: f.info,
                                                  product: product, rescue: literal)
        XCTAssertFalse(asWritten.accepted.contains("A"), "with pieces as partners, A stays pooled as a span of P and E")
    }

    /// A span verdict that rests on a candidate's own partials is no span; one on two products it only partly holds is.
    func testAPieceOfTheCandidateIsNoSpanPartner() {
        let f = fixture
        let a = AmpliconPoolRescue.spanVerdict("A", live: ["B", "Y", "P", "E"], realGroup: f.groups, info: f.info,
                                               product: product, pieceShare: 0.9)
        XCTAssertFalse(a.span)
        XCTAssertTrue(a.spanThroughPieces)
        let x = AmpliconPoolRescue.spanVerdict("X", live: ["B", "Y", "P", "E"], realGroup: f.groups, info: f.info,
                                               product: product, pieceShare: 0.9)
        XCTAssertTrue(x.span)
        let gone = AmpliconPoolRescue.spanVerdict("X", live: ["B", "P", "E"], realGroup: f.groups, info: f.info,
                                                  product: product, pieceShare: 0.9)
        XCTAssertFalse(gone.span, "a span needs both groups to stay real")
    }

    /// Rounds that do not settle keep what still changes as it was before the stage, with words.
    func testRoundsThatDoNotSettleKeepChangingCandidatesPooledWithWords() {
        let f = fixture
        var oneRound = rescue
        oneRound.maxRounds = 1
        let outcome = AmpliconPoolRescue.settle(real: f.real, realGroup: f.groups, candidates: f.candidates, info: f.info,
                                                product: product, rescue: oneRound)
        XCTAssertFalse(outcome.settled)
        XCTAssertEqual(outcome.accepted, ["A"], "A was accepted before the round and after it")
        XCTAssertEqual(outcome.pooledGroups, [], "R changed in the last round, so it stays real")
        XCTAssertEqual(outcome.changing, 3, "S and X left the candidates and R left the real groups")
        XCTAssertEqual(AmpliconPoolRescueStage.unsettledMessage(rounds: 1, changing: 3),
                       "The grouping of the unassigned reads did not settle after 1 round. 3 possible amplicon groups were "
                       + "left as they were, so reads that may belong to them can stay in the unassigned group. Giving the "
                       + "primer scheme of the amplicons avoids this.")
    }

    /// R-BIO-7 item 2 (i): S is 95% of A from A's start plus a 60-base tail of B, merged, with A and B real. A is a piece
    /// of S by cover, B is not, so the pair (A, B) makes a span with a partner that is no piece and S stays pooled.
    func testASwitchHoldingMostOfOneProductAndATailOfAnotherIsPooledAsASpan() {
        typealias Key = AmpliconProductEndRules.PairKey
        let info: [Key: AmpliconPairRelation] = [
            Key(query: "S", target: "A"): relation(434, target: 394, start: 374, targetStart: 374),
            Key(query: "S", target: "B"): relation(434, target: 400, end: 60, targetEnd: 60),
        ]
        let outcome = AmpliconPoolRescue.settle(real: ["A", "B"], realGroup: ["A": "A", "B": "B"], candidates: ["S"],
                                                info: info, product: product, rescue: rescue)
        XCTAssertEqual(outcome.accepted, [], "S sits on A and on B, and B is no piece of S")
        XCTAssertEqual(outcome.rounds.last?.spans, 1)
        XCTAssertEqual(outcome.keptFromPieces, 0)
    }

    /// R-BIO-7 item 2 (i) with units: A and B hold 5,000 units each and S 600, so A's group is within 10 times S and A is a
    /// piece of S by cover and by size. B is still no piece, so S stays pooled.
    func testASwitchIsPooledAsASpanWhenItsOnePieceIsWithinTheGroupBound() {
        typealias Key = AmpliconProductEndRules.PairKey
        let info: [Key: AmpliconPairRelation] = [
            Key(query: "S", target: "A"): relation(434, target: 394, start: 374, targetStart: 374),
            Key(query: "S", target: "B"): relation(434, target: 400, end: 60, targetEnd: 60),
        ]
        let outcome = AmpliconPoolRescue.settle(real: ["A", "B"], realGroup: ["A": "A", "B": "B"], candidates: ["S"],
                                                info: info, product: product, rescue: rescue, candidateUnits: ["S": 600],
                                                groupUnits: ["A": 5_000, "B": 5_000])
        XCTAssertEqual(outcome.accepted, [])
        XCTAssertEqual(outcome.keptThroughPieces, [[], []], "pooled in round 1, nothing changed in round 2")
    }

    /// R-BIO-7 item 2 (ii): a whole join of A and B, each covered 1.0 from its ends, with A and B at 5,000 units each and
    /// the join at 20. Neither group is within 10 times 20, so neither is a piece and the join is pooled as a span.
    func testAJoinOfTwoWholeProductsFarCommonerThanItIsPooled() {
        typealias Key = AmpliconProductEndRules.PairKey
        let info: [Key: AmpliconPairRelation] = [
            Key(query: "S", target: "A"): relation(794, target: 394, start: 394, targetStart: 394),
            Key(query: "S", target: "B"): relation(794, target: 400, end: 400, targetEnd: 400),
        ]
        let units = ["A": 5_000, "B": 5_000]
        let outcome = AmpliconPoolRescue.settle(real: ["A", "B"], realGroup: ["A": "A", "B": "B"], candidates: ["S"],
                                                info: info, product: product, rescue: rescue, candidateUnits: ["S": 20],
                                                groupUnits: units)
        XCTAssertEqual(outcome.accepted, [], "A and B hold 250 times the join's units, so they are products, not pieces")
        XCTAssertEqual(outcome.rounds.last?.spans, 1)

        var unbounded = rescue
        unbounded.pieceMaxGroupRatio = 1_000
        let withoutBound = AmpliconPoolRescue.settle(real: ["A", "B"], realGroup: ["A": "A", "B": "B"], candidates: ["S"],
                                                     info: info, product: product, rescue: unbounded,
                                                     candidateUnits: ["S": 20], groupUnits: units)
        XCTAssertEqual(withoutBound.accepted, ["S"], "with no size bound both products are pieces and the join escapes")
        XCTAssertEqual(withoutBound.keptThroughPieces.first, [AmpliconPoolRescue.PieceKeep(candidate: "S", pieces: ["A", "B"])])
        XCTAssertEqual(AmpliconPoolRescue.pieceMaxGroupUnits(unbounded, Int.max), Int.max, "the bound never overflows")
    }

    /// R-BIO-7 item 2 (iii) and item 1 (d): the (b) f fixture with the conformance units (A 50, P 300, E 200) still keeps
    /// A through its pieces, and the note names A and each piece group with its units. With P at 600 units, more than 10
    /// times A, P is no piece and A stays pooled as a span of P and E.
    func testTheRareAmpliconKeepsThroughItsPartialsWithinTheBoundAndTheNoteNamesThem() {
        let f = fixture
        let candidateUnits = ["S": 2_000, "X": 100, "A": 50]
        var groupUnits = ["B": 5_000, "Y": 3_000, "P": 300, "E": 200, "R": 125]
        let outcome = AmpliconPoolRescue.settle(real: f.real, realGroup: f.groups, candidates: f.candidates, info: f.info,
                                                product: product, rescue: rescue, candidateUnits: candidateUnits,
                                                groupUnits: groupUnits)
        XCTAssertEqual(outcome.accepted, ["A"])
        XCTAssertEqual(outcome.pooledGroups, ["R"], "R's partners are the real B and the candidate A")
        XCTAssertEqual(outcome.keptFromPieces, 1)
        XCTAssertEqual(outcome.pooledWhy, [
            "S": "chimera of B and A",
            "X": "span of B (centroid B, 400 bases, spacer 0, stretch 200, covered 0.500, 5000 units) and "
                + "Y (centroid Y, 400 bases, spacer 0, stretch 200, covered 0.500, 3000 units)",
        ], "the record says why, with each span partner's cover and units")
        XCTAssertEqual(AmpliconPoolRescue.keptThroughPiecesNote(outcome.keptThroughPieces, candidateUnits: candidateUnits,
                                                                groupUnits: groupUnits),
                       "round 1: A (50 units) through E (200 units), P (300 units); "
                       + "round 2: A (50 units) through E (200 units), P (300 units)")
        XCTAssertEqual(AmpliconPoolRescue.keptThroughPiecesNote([[], []], candidateUnits: [:], groupUnits: [:]),
                       "round 1: none; round 2: none")

        groupUnits["P"] = 600
        let large = AmpliconPoolRescue.settle(real: f.real, realGroup: f.groups, candidates: f.candidates, info: f.info,
                                              product: product, rescue: rescue, candidateUnits: candidateUnits,
                                              groupUnits: groupUnits)
        XCTAssertFalse(large.accepted.contains("A"), "P holds 12 times A's units, so it is a second product, not a piece")
    }

    /// R-BIO-7 item 3: a joined real centroid J whose start half one candidate covers and whose end half another covers
    /// stays real. Two candidates alone never pool a real group.
    func testARealJoinedCentroidCoveredOnlyByTwoCandidatesStaysReal() {
        typealias Key = AmpliconProductEndRules.PairKey
        let info: [Key: AmpliconPairRelation] = [
            Key(query: "J", target: "C1"): relation(510, spacer: 10, target: 400, start: 250, targetStart: 250),
            Key(query: "J", target: "C2"): relation(510, spacer: 10, target: 394, end: 250, targetEnd: 250),
        ]
        let outcome = AmpliconPoolRescue.settle(real: ["J"], realGroup: ["J": "J"], candidates: ["C1", "C2"], info: info,
                                                product: product, rescue: rescue)
        XCTAssertEqual(outcome.pooledGroups, [], "neither partner of J is a real centroid, so J's group stays real")
        XCTAssertEqual(outcome.accepted, ["C1", "C2"])
        XCTAssertTrue(outcome.settled)
        XCTAssertEqual(outcome.rounds.last?.realGroupsPooled, 0)
    }

    /// PC22 at 7 M pairs, seed 1 (F7 report, Cause): amplicon 11's whole product, 281 units and 394 bases, merged. Its
    /// start sits on C117 (406 units, an 11-to-19 switch of 211 bases by R-BIO-8 Q2, cover 0.609, stretch 130) and its
    /// end on R1C46 (25 units, a merged 21-to-11 switch of 448 bases, cover 0.558, stretch 250).
    private var pc22: (real: [String], groups: [String: String], info: [AmpliconProductEndRules.PairKey: AmpliconPairRelation],
                       candidateUnits: [String: Int], groupUnits: [String: Int]) {
        typealias Key = AmpliconProductEndRules.PairKey
        let info: [Key: AmpliconPairRelation] = [
            Key(query: "PC22", target: "C117"): relation(394, target: 207, start: 130, targetStart: 126),
            Key(query: "PC22", target: "R1C46"): relation(394, target: 448, end: 250, targetEnd: 250),
        ]
        return (["C117", "R1C46"], ["C117": "C117", "R1C46": "R1C46"], info, ["PC22": 281],
                ["C117": 406, "R1C46": 25])
    }

    /// Option A of F7 (F8): a real group is a span partner of a candidate only when it holds at least as many units as
    /// the candidate. R1C46 holds 25 units against PC22's 281, so it is no partner, no span pair is left and 11's whole
    /// product forms its own group.
    func testARareWholeProductWhoseEndPartnerIsASmallSwitchGroupFormsItsGroup() {
        let f = pc22
        let outcome = AmpliconPoolRescue.settle(real: f.real, realGroup: f.groups, candidates: ["PC22"], info: f.info,
                                                product: product, rescue: rescue, candidateUnits: f.candidateUnits,
                                                groupUnits: f.groupUnits)
        XCTAssertEqual(outcome.accepted, ["PC22"], "R1C46 holds 25 units against PC22's 281, so it is no span partner")
        XCTAssertEqual(outcome.rounds.last?.spans, 0)
        XCTAssertEqual(outcome.keptFromPieces, 0, "neither C117 nor R1C46 is a piece of PC22")
        XCTAssertTrue(outcome.settled)
        XCTAssertEqual(outcome.keptThroughSmallPartners,
                       [[AmpliconPoolRescue.PieceKeep(candidate: "PC22", pieces: ["R1C46"])]],
                       "accepted before round 1 and after it, so one round settles")
        XCTAssertEqual(AmpliconPoolRescue.keptThroughPiecesNote(outcome.keptThroughSmallPartners,
                                                                candidateUnits: f.candidateUnits, groupUnits: f.groupUnits),
                       "round 1: PC22 (281 units) through R1C46 (25 units)",
                       "R-BIO-8 item 2: the poolRescueKeptThroughSmallPartners note in the form of R-BIO-7 (d)")

        var off = rescue
        off.spanPartnerMinUnitRatio = 0
        let f7 = AmpliconPoolRescue.settle(real: f.real, realGroup: f.groups, candidates: ["PC22"], info: f.info,
                                           product: product, rescue: off, candidateUnits: f.candidateUnits,
                                           groupUnits: f.groupUnits)
        XCTAssertEqual(f7.accepted, [], "with the bound off, PC22 stays pooled as F7 kept it")
        XCTAssertEqual(f7.pooledWhy["PC22"],
                       "span of C117 (centroid C117, 207 bases, spacer 0, stretch 130, covered 0.609, 406 units) and "
                       + "R1C46 (centroid R1C46, 448 bases, spacer 0, stretch 250, covered 0.558, 25 units)",
                       "the words of the F7 run's poolRescuePooled note")
        XCTAssertEqual(f7.keptThroughSmallPartners, [[], []])
    }

    /// R-BIO-8 item 3 (ii): PC22 with its end partner at 300 units stays pooled. A group exactly at the bound is a partner,
    /// one unit under it is not.
    func testASpanPartnerHoldingAtLeastTheCandidatesUnitsIsAPartner() {
        let f = pc22
        var units = f.groupUnits
        units["R1C46"] = 300
        let over = AmpliconPoolRescue.settle(real: f.real, realGroup: f.groups, candidates: ["PC22"], info: f.info,
                                             product: product, rescue: rescue, candidateUnits: f.candidateUnits,
                                             groupUnits: units)
        XCTAssertEqual(over.accepted, [], "R1C46 at 300 units outnumbers PC22's 281, so PC22 is a span of C117 and R1C46")
        XCTAssertEqual(over.rounds.last?.spans, 1)
        XCTAssertEqual(over.keptThroughSmallPartners, [[], []])
        units["R1C46"] = 281
        let at = AmpliconPoolRescue.settle(real: f.real, realGroup: f.groups, candidates: ["PC22"], info: f.info,
                                           product: product, rescue: rescue, candidateUnits: f.candidateUnits,
                                           groupUnits: units)
        XCTAssertEqual(at.accepted, [], "R1C46 at 281 units holds 1.0 times PC22's units")
        units["R1C46"] = 280
        let under = AmpliconPoolRescue.settle(real: f.real, realGroup: f.groups, candidates: ["PC22"], info: f.info,
                                              product: product, rescue: rescue, candidateUnits: f.candidateUnits,
                                              groupUnits: units)
        XCTAssertEqual(under.accepted, ["PC22"])
        XCTAssertEqual(AmpliconPoolRescue.spanPartnerMinUnits(rescue, 281), 281)
        var half = rescue
        half.spanPartnerMinUnitRatio = 0.5
        XCTAssertEqual(AmpliconPoolRescue.spanPartnerMinUnits(half, 281), 140.5)
        XCTAssertEqual(AmpliconPoolRescue.spanPartnerMinUnits(half, -3), 0, "a missing candidate counts 0")
    }

    /// Partials smaller than the candidate are no span partners, so the candidate is kept with neither a piece nor a small
    /// partner listed: two pieces never made it a span.
    func testPiecesSmallerThanTheCandidateAreNeitherPiecesNorSmallPartnersInTheNotes() {
        let f = fixture
        let outcome = AmpliconPoolRescue.settle(real: f.real, realGroup: f.groups, candidates: ["A"], info: f.info,
                                                product: product, rescue: rescue, candidateUnits: ["A": 500],
                                                groupUnits: ["B": 5_000, "Y": 3_000, "P": 300, "E": 200, "R": 125])
        XCTAssertEqual(outcome.accepted, ["A"])
        XCTAssertEqual(outcome.keptFromPieces, 0, "P and E hold fewer units than A, so they are no span partners")
        XCTAssertEqual(outcome.keptThroughSmallPartners, [[], []], "P and E are both pieces of A, so they would never pool it")
    }

    /// The cost of the bound, for BIO: a span between a common product B and a rare real product R that holds fewer units
    /// than the span forms its own group (over-retention, S3), and the note names it.
    func testASpanOntoARealGroupSmallerThanItFormsItsGroupAndTheNoteNamesIt() {
        typealias Key = AmpliconProductEndRules.PairKey
        let info: [Key: AmpliconPairRelation] = [
            Key(query: "S", target: "B"): relation(448, target: 400, start: 198, targetStart: 198),
            Key(query: "S", target: "R"): relation(448, target: 400, end: 250, targetEnd: 250),
        ]
        let outcome = AmpliconPoolRescue.settle(real: ["B", "R"], realGroup: ["B": "B", "R": "R"], candidates: ["S"],
                                                info: info, product: product, rescue: rescue, candidateUnits: ["S": 100],
                                                groupUnits: ["B": 5_000, "R": 30])
        XCTAssertEqual(outcome.accepted, ["S"])
        XCTAssertEqual(outcome.keptThroughSmallPartners, [[AmpliconPoolRescue.PieceKeep(candidate: "S", pieces: ["R"])]])
    }

    /// A merged switch of 40 units whose start sits on B (5,000 units) and whose end sits on Y (3,000 units). Both groups
    /// hold more units than the switch, so both are span partners and the switch stays pooled.
    func testASwitchBetweenTwoLargeRealGroupsStaysPooled() {
        typealias Key = AmpliconProductEndRules.PairKey
        let info: [Key: AmpliconPairRelation] = [
            Key(query: "S", target: "B"): relation(448, target: 400, start: 198, targetStart: 198),
            Key(query: "S", target: "Y"): relation(448, target: 400, end: 250, targetEnd: 250),
        ]
        let outcome = AmpliconPoolRescue.settle(real: ["B", "Y"], realGroup: ["B": "B", "Y": "Y"], candidates: ["S"],
                                                info: info, product: product, rescue: rescue, candidateUnits: ["S": 40],
                                                groupUnits: ["B": 5_000, "Y": 3_000])
        XCTAssertEqual(outcome.accepted, [], "B and Y each hold more units than S, so S is a span of the two")
        XCTAssertEqual(outcome.rounds.last?.spans, 1)
        XCTAssertEqual(outcome.pooledWhy["S"].map { $0.hasPrefix("span of B (centroid B") }, true)
        XCTAssertEqual(outcome.keptThroughSmallPartners, [[], []])

        var strict = rescue
        strict.spanPartnerMinUnitRatio = 100
        let large = AmpliconPoolRescue.settle(real: ["B", "Y"], realGroup: ["B": "B", "Y": "Y"], candidates: ["S"],
                                              info: info, product: product, rescue: strict, candidateUnits: ["S": 40],
                                              groupUnits: ["B": 5_000, "Y": 3_000])
        XCTAssertEqual(large.accepted, ["S"], "at 100 times, Y's 3,000 units are under S's 4,000, so Y is no partner")
        XCTAssertEqual(large.keptThroughSmallPartners, [[AmpliconPoolRescue.PieceKeep(candidate: "S", pieces: ["Y"])]])
    }
}
