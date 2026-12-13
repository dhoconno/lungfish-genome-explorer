// AmpliconProductEndRulesTests.swift - The pipeline v3 grouping rules without vsearch (A3, A4, R-BIO-1)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

final class AmpliconProductEndRulesTests: XCTestCase {
    private let settings = AmpliconProductEndSettings.defaults(for: .illumina)
    private typealias Key = AmpliconProductEndRules.PairKey

    /// A relation of C to T. Lengths are the whole sequences', spacers 0 for a merged or single product.
    private func relation(ss: Bool = false, se: Bool = false, x1: Int = 0, x2: Int = 0, y1: Int = 0, y2: Int = 0,
                          length: Int = 400, spacer: Int = 0, targetLength: Int = 400, targetSpacer: Int = 0,
                          targetStartSegment: Int = 400, halfCovered: Int = 0, halfSegment: Int = 0) -> AmpliconPairRelation {
        var r = AmpliconPairRelation(length: length, spacer: spacer, targetLength: targetLength, targetSpacer: targetSpacer)
        r.startShared = ss
        r.endShared = se
        r.startStretch = x1
        r.endStretch = x2
        r.targetStartStretch = y1
        r.targetEndStretch = y2
        r.startSegment = spacer == 0 ? length : (length - spacer) / 2
        r.endSegment = r.startSegment
        r.targetStartSegment = targetStartSegment
        r.targetEndSegment = targetStartSegment
        r.halfCovered = halfCovered
        r.halfSegment = halfSegment
        return r
    }

    private func group(_ order: [String], _ info: [Key: AmpliconPairRelation],
                       settings: AmpliconProductEndSettings? = nil) -> AmpliconCentroidGrouping {
        AmpliconCentroidJoin.firstPass(order: order, weights: Dictionary(uniqueKeysWithValues: order.map { ($0, 10) }),
                                       units: [:], info: info, settings: settings ?? self.settings)
    }

    func testTheSettingsCarryTheA4Values() {
        XCTAssertEqual(settings.oneEndShare, 0.65)
        XCTAssertEqual(settings.bothEndsShare, 0.4)
        XCTAssertEqual(settings.sameShare, 0.9)
        XCTAssertEqual(settings.tieMargin, 0.1)
        XCTAssertEqual(settings.stretchPenalty, 9)
        XCTAssertEqual(settings.endTolerance, 40, "R-BIO-4 item 1")
        XCTAssertEqual(settings.readHalfShare, 0.9)
        XCTAssertEqual(settings.r1HalfTargetShare, 0.9)
        XCTAssertEqual(settings.spanCoveredShare, 0.6)
        XCTAssertEqual(settings.spanEndStretch, 20)
        XCTAssertEqual(settings.chimeraHalfShare, 0.9, "SEED-MIXED-BIN")
        XCTAssertEqual(AmpliconProductEndSettings.defaults(for: .ont).stretchPenalty, 4)
        XCTAssertEqual(AmpliconProductEndSettings.defaults(for: .ont).endTolerance, 40, "R-BIO-4 item 2")
        XCTAssertGreaterThanOrEqual(AmpliconDownsamplingDefaults.groupEndToleranceONT, AmpliconDownsamplingDefaults.groupEndToleranceIllumina,
                                    "ONT is never under Illumina (R-BIO-4 item 2)")
        XCTAssertTrue(AmpliconDownsamplingDefaults.productEndGrouping)
        XCTAssertTrue(AmpliconDownsamplingDefaults.poolSpansIntoUnassigned)
        XCTAssertTrue(AmpliconDownsamplingDefaults.revisitMemberlessRoots)
        XCTAssertEqual(AmpliconDownsamplingDefaults.rescueFoldIdentity, 0, "v3 runs no identity fold (FOLD_ID 0)")
    }

    func testTerminalGapsAndStretch() {
        let gaps = AmpliconProductEndRules.terminalGaps("3I120M2D")
        XCTAssertEqual(gaps.lead.0, 3)
        XCTAssertEqual(gaps.lead.1, UInt8(ascii: "I"))
        XCTAssertEqual(gaps.trail.0, 2)
        XCTAssertEqual(AmpliconProductEndRules.terminalGaps("=").lead.0, 0)
        XCTAssertEqual(AmpliconProductEndRules.terminalGaps("I150M").lead.0, 1)
        // Ten matches, then mismatches: the stretch ends at the best score.
        let q = Array("AAAAAAAAAACCCC".utf8), t = Array("AAAAAAAAAAGGGG".utf8)
        XCTAssertEqual(AmpliconProductEndRules.stretch(q, t, fromStart: true, penalty: 9).query, 10)
        XCTAssertEqual(AmpliconProductEndRules.stretch(q, t, fromStart: false, penalty: 9).query, 0)
        // N matches anything.
        XCTAssertEqual(AmpliconProductEndRules.stretch(Array("NNNN".utf8), Array("ACGT".utf8), fromStart: true, penalty: 9).query, 4)
    }

    func testAHitLineAddsUpToASharedStart() throws {
        let folder = try TestTempDirectory.make(prefix: "amplicon-rules")
        defer { TestTempDirectory.cleanup(folder) }
        let row = String(repeating: "ACGT", count: 75)
        let hits = folder.appendingPathComponent("hits.tsv")
        try Data("B|w|400|0\tA|w|400|0\t+\t400\t400\t300M100D\t\(row)\t\(row)\n".utf8).write(to: hits)
        let info = try AmpliconProductEndRules.aggregate(hits, settings: settings) { _, _ in true }
        let r = try XCTUnwrap(info[Key(query: "B", target: "A")])
        XCTAssertTrue(r.startShared)
        XCTAssertFalse(r.endShared, "a 100-column terminal gap is over the end tolerance")
        XCTAssertEqual(r.startStretch, 300)
        let c = AmpliconProductEndRules.classify(r, settings: settings)
        XCTAssertTrue(c.dep)
        XCTAssertEqual(c.qf, 0.75)
    }

    /// SF2 of reviews/L1b.md: the relation of a query to a target is the same for any order of the query's blocks in
    /// vsearch's output, so the grouping does not follow vsearch's thread order. Both blocks reach T's start over 152
    /// bases, the tie rule decides, and the `a` block wins in either order.
    func testTheRelationDoesNotDependOnTheOrderOfTheQueryBlocks() throws {
        let folder = try TestTempDirectory.make(prefix: "amplicon-rules-order")
        defer { TestTempDirectory.cleanup(folder) }
        let row = String(repeating: "ACGT", count: 38)
        let lines = ["C|a|400|10\tT|a|300|10\t+\t190\t150\t152M\t\(row)\t\(row)",
                     "C|b|400|10\tT|a|300|10\t-\t180\t150\t152M\t\(row)\t\(row)"]
        let ab = folder.appendingPathComponent("ab.tsv"), ba = folder.appendingPathComponent("ba.tsv")
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: ab)
        try Data((lines.reversed().joined(separator: "\n") + "\n").utf8).write(to: ba)
        let first = try XCTUnwrap(try AmpliconProductEndRules.aggregate(ab, settings: settings) { _, _ in true }[Key(query: "C", target: "T")])
        let second = try XCTUnwrap(try AmpliconProductEndRules.aggregate(ba, settings: settings) { _, _ in true }[Key(query: "C", target: "T")])
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.halfSegment, 190)
        XCTAssertEqual(second.halfSegment, 190)
    }

    /// R-BIO-4 item 1: a primer-trimmed copy of a 388 bp product (33 bases off one end, 22 off the other, as SRA reads
    /// with V5.3.2's primers removed) shares both ends with the untrimmed copy, so it joins that group. At the old
    /// tolerance of 10 both terminal gaps were over it and the copy stayed a root (set 5a, completeness 0.70, D1 section 1).
    func testAPrimerTrimmedCopyJoinsItsAmpliconsGroup() throws {
        let folder = try TestTempDirectory.make(prefix: "amplicon-rules-trimmed")
        defer { TestTempDirectory.cleanup(folder) }
        let row = String(repeating: "ACGTTGCA", count: 41) + "ACGTT"
        XCTAssertEqual(row.count, 333)
        let hits = folder.appendingPathComponent("hits.tsv")
        try Data("B|w|333|0\tA|w|388|0\t+\t333\t388\t33I333M22I\t\(row)\t\(row)\n".utf8).write(to: hits)
        let info = try AmpliconProductEndRules.aggregate(hits, settings: settings) { _, _ in true }
        let r = try XCTUnwrap(info[Key(query: "B", target: "A")], "the 33 and 22 column end gaps are within the tolerance")
        XCTAssertTrue(r.startShared)
        XCTAssertTrue(r.endShared)
        let grouping = group(["A", "B"], info)
        XCTAssertEqual(grouping.places["B"]?.group, "A")
    }

    /// R-BIO-4 item 1, the ceiling: the closest distinct amplicon ends in the A2 sets are 59 bases apart (sets 1c and 1d,
    /// 2 x 300). Two 500 bp products offset by 59 share no end at the tolerance of 40, so they stay two groups.
    func testAmpliconsWithEndsFiftyNineBasesApartStayTwoGroups() throws {
        let folder = try TestTempDirectory.make(prefix: "amplicon-rules-offset")
        defer { TestTempDirectory.cleanup(folder) }
        let row = String(repeating: "ACGTTGCA", count: 55) + "A"
        XCTAssertEqual(row.count, 441)
        let hits = folder.appendingPathComponent("hits.tsv")
        let lines = "B|w|500|0\tA|w|500|0\t+\t500\t500\t59I441M59D\t\(row)\t\(row)\n"
            + "A|w|500|0\tB|w|500|0\t+\t500\t500\t59D441M59I\t\(row)\t\(row)\n"
        try Data(lines.utf8).write(to: hits)
        let info = try AmpliconProductEndRules.aggregate(hits, settings: settings) { _, _ in true }
        XCTAssertTrue(info.isEmpty, "59 column end gaps are over the tolerance, so no end is shared")
        let grouping = group(["A", "B"], info)
        XCTAssertEqual(grouping.places["B"]?.relation, "root")
        XCTAssertLessThan(AmpliconDownsamplingDefaults.groupEndToleranceIllumina, 59)
        XCTAssertLessThan(AmpliconDownsamplingDefaults.groupEndToleranceONT, 59)
    }

    func testAShorterProductOfOneAmpliconJoinsItsGroup() {
        let grouping = group(["A", "B"], [Key(query: "B", target: "A"): relation(ss: true, x1: 300, y1: 300)])
        XCTAssertEqual(grouping.places["B"]?.group, "A")
        XCTAssertEqual(grouping.places["B"]?.relation, "dep")
    }

    func testNeighboringTilesWithOffsetEndsStayApart() {
        // Tiles overlap in the middle, so no product end is shared.
        let grouping = group(["A", "B"], [Key(query: "B", target: "A"): relation(x1: 0, x2: 0)])
        XCTAssertEqual(grouping.places["B"]?.relation, "root")
    }

    func testAJoinedPairsR2HalfNeverJoinsTheOtherAmplicon() {
        // 11/21: C is a joined pair whose R2 half meets the end of T's product over half its length. One end at 0.48
        // is no dep, and the R1-half fallback reads only a target's R1 half.
        let r = relation(se: true, x2: 145, y2: 145, length: 310, spacer: 10, targetLength: 310, targetSpacer: 10,
                         targetStartSegment: 150)
        let grouping = group(["T", "C"], [Key(query: "C", target: "T"): r])
        XCTAssertEqual(grouping.places["C"]?.relation, "root")
    }

    func testAWholeProductJoinsAJoinedTargetByItsR1Half() {
        // R0C123 and R0C52: C (whole) covers T's R1 half (150 of a joined 310) from the shared start, qf 0.36.
        let r = relation(ss: true, x1: 145, y1: 145, length: 400, targetLength: 310, targetSpacer: 10, targetStartSegment: 150,
                         halfCovered: 145, halfSegment: 400)
        let on = group(["T", "C"], [Key(query: "C", target: "T"): r])
        XCTAssertEqual(on.places["C"]?.group, "T")
        XCTAssertEqual(on.places["C"]?.relation, "half")
        XCTAssertEqual(on.places["C"]?.eligible, true, "a whole product that joined by half becomes a target")
        var off = settings
        off.r1HalfTargetShare = 0
        XCTAssertEqual(group(["T", "C"], [Key(query: "C", target: "T"): r], settings: off).places["C"]?.relation, "root")
    }

    func testAProductBetweenTwoGroupsIsASpanAndPoolsIntoUnassigned() {
        // S is a joined pair (2 x 200 and 10 N) whose halves A and B, two joined products, share; the chimera rule needs
        // whole partners, so this verdict is the span rule's.
        let info = [Key(query: "S", target: "A"): relation(ss: true, x1: 200, y1: 200, length: 410, spacer: 10, targetSpacer: 10),
                    Key(query: "S", target: "B"): relation(se: true, x2: 200, y2: 200, length: 410, spacer: 10, targetSpacer: 10)]
        let grouping = group(["A", "B", "S"], info)
        XCTAssertEqual(grouping.places["S"]?.relation, "span")
        XCTAssertEqual(grouping.places["S"]?.via, "A+B")
        XCTAssertEqual(grouping.places["S"]?.eligible, false, "a span is never a target")
        var off = settings
        off.spanCoveredShare = 0
        XCTAssertEqual(group(["A", "B", "S"], info, settings: off).places["S"]?.relation, "root")
    }

    /// SEED-MIXED-BIN, seed 42: amplicon 11's whole product S shared its start with a 47-base fragment A and its end with
    /// B, a joined 21-to-11 template switch, and the span rule sent S to `unassigned`. B's start half is 21's whole
    /// product D and its end half S, so B is a chimera, never a span partner, and S stays its own root.
    func testAWholeProductWhoseOnlyEndPartnerIsAChimeraStaysARoot() {
        let b = { (ss: Bool, x1: Int, x2: Int) in self.relation(ss: ss, se: !ss, x1: x1, x2: x2, length: 511, spacer: 10, targetLength: 391) }
        let info = [Key(query: "S", target: "A"): relation(ss: true, x1: 47, y1: 47, length: 391, targetLength: 47),
                    Key(query: "S", target: "B"): relation(se: true, x2: 244, y2: 244, length: 391, targetLength: 511, targetSpacer: 10),
                    Key(query: "B", target: "D"): b(true, 250, 0), Key(query: "B", target: "S"): b(false, 0, 244)]
        let grouping = group(["D", "B", "A", "S"], info)
        XCTAssertEqual(grouping.places["B"]?.relation, "chimera")
        XCTAssertEqual(grouping.places["S"]?.relation, "root")
        var off = settings
        off.chimeraHalfShare = 0
        XCTAssertEqual(group(["D", "B", "A", "S"], info, settings: off).places["S"]?.relation, "span", "the rule before the chimera rule")
    }

    /// F4-6, the SEED-MIXED-BIN regression (1 M subset, seed 1): C50 is a whole 478-base template switch, merged from its
    /// pair. Its start is amplicon 49's last 161 bases (B, C22, 400 bases) and its end amplicon 21's first 308 (A, C37,
    /// 391 bases), 0.98 of it covered. A 2 x 251 pair merges such a switch, so a whole centroid can be a span. When it
    /// could not, S became a root, A, a root with no member, joined it on the recheck (dep, 308 of 391), and 21's 9,904
    /// full units shared one capped group with the switch and 49's products (301 to 315 kept).
    func testAWholeTemplateSwitchIsASpanAndNoAmpliconJoinsIt() {
        let info = [Key(query: "S", target: "B"): relation(ss: true, x1: 161, y2: 161, length: 478, targetLength: 400),
                    Key(query: "S", target: "A"): relation(se: true, x2: 308, y1: 308, length: 478, targetLength: 391),
                    Key(query: "B", target: "S"): relation(se: true, x2: 161, y1: 161, length: 400, targetLength: 478),
                    Key(query: "A", target: "S"): relation(ss: true, x1: 308, y2: 308, length: 391, targetLength: 478)]
        var grouping = group(["B", "A", "S"], info)
        XCTAssertEqual(grouping.places["S"]?.relation, "span")
        XCTAssertEqual(grouping.places["S"]?.via, "B+A")
        XCTAssertEqual(grouping.places["S"]?.isSpan, true, "the switch pools into unassigned")
        AmpliconCentroidJoin.recheckEmptyRoots(&grouping, info: info, settings: settings)
        XCTAssertEqual(grouping.places["A"]?.group, "A", "amplicon 21 keeps its own group")
        XCTAssertEqual(grouping.places["B"]?.group, "B", "amplicon 49 keeps its own group")
        XCTAssertEqual(grouping.places["S"]?.isSpan, true)
    }

    /// SEED-MIXED-BIN: T is a joined pair whose start half amplicon 21's whole centroid covers and whose end half
    /// amplicon 11's covers, the two sharing no end. It is a chimera whichever comes first, never a target, and 11's
    /// product, which the R1-half fallback joined into T at seed 1, stays its own root.
    func testAJoinedCentroidCoveredByTwoUnrelatedWholeCentroidsIsAChimera() {
        XCTAssertEqual(settings.chimeraHalfShare, 0.9)
        let t = { (ss: Bool, x1: Int, x2: Int) in self.relation(ss: ss, se: !ss, x1: x1, x2: x2, length: 510, spacer: 10, targetLength: 391) }
        var info = [Key(query: "T", target: "D"): t(true, 250, 0), Key(query: "T", target: "S"): t(false, 0, 244),
                    // S covers T's start half from the shared start (T read back from S's end), as at seed 1.
                    Key(query: "S", target: "T"): relation(ss: true, x1: 244, y1: 244, length: 391, targetLength: 510,
                                                           targetSpacer: 10, targetStartSegment: 250, halfCovered: 244, halfSegment: 391)]
        let found = AmpliconCentroidJoin.chimeras(order: ["D", "T", "S"], info: info, settings: settings)
        XCTAssertEqual(found["T"]?.start, "D")
        XCTAssertEqual(found["T"]?.end, "S")
        XCTAssertEqual(found["T"]?.cover ?? 0, 494.0 / 500.0, accuracy: 1e-9)
        let grouping = group(["D", "T", "S"], info)
        XCTAssertEqual(grouping.places["T"]?.relation, "chimera")
        XCTAssertEqual(grouping.places["T"]?.isSpan, true, "a chimera pools into unassigned")
        XCTAssertEqual(grouping.places["T"]?.eligible, false)
        XCTAssertEqual(grouping.places["S"]?.relation, "root", "11's product never joins the chimera")
        var off = settings
        off.chimeraHalfShare = 0
        XCTAssertEqual(group(["D", "T", "S"], info, settings: off).places["S"]?.relation, "half", "the rule before the fix")
        // Two whole centroids that share an end are one amplicon's products, so T is no chimera.
        info[Key(query: "D", target: "S")] = relation(se: true, x2: 380, y2: 380)
        XCTAssertNil(AmpliconCentroidJoin.chimeras(order: ["D", "T", "S"], info: info, settings: settings)["T"])
        // A half covered under 0.9 is no evidence.
        info[Key(query: "D", target: "S")] = nil
        info[Key(query: "T", target: "S")] = t(false, 0, 200)
        XCTAssertNil(AmpliconCentroidJoin.chimeras(order: ["D", "T", "S"], info: info, settings: settings)["T"])
    }

    func testTwoGroupsWithinTheMarginMakeASpan() {
        let info = [Key(query: "C", target: "A"): relation(ss: true, x1: 280, y1: 280),
                    Key(query: "C", target: "B"): relation(se: true, x2: 272, y2: 272)]
        XCTAssertEqual(group(["A", "B", "C"], info).places["C"]?.relation, "span")
    }

    func testAnEmptyRootJoinsALaterGroupOnRecheck() {
        // R has no earlier partner, so pass 1 leaves it a root with no members; L comes later and shares R's start.
        let info = [Key(query: "R", target: "L"): relation(ss: true, x1: 300, y1: 300)]
        var grouping = group(["A", "R", "L"], info)
        XCTAssertEqual(grouping.places["R"]?.relation, "root")
        XCTAssertEqual(AmpliconCentroidJoin.recheckEmptyRoots(&grouping, info: info, settings: settings), 1)
        XCTAssertEqual(grouping.places["R"]?.group, "L")
        XCTAssertEqual(grouping.places["R"]?.relation, "dep2")
        XCTAssertEqual(grouping.places["A"]?.relation, "root")
    }

    func testAReadTieGoesToTheLargerGroup() {
        let info = [Key(query: "7", target: "A"): relation(ss: true, x1: 280, y1: 280),
                    Key(query: "7", target: "B"): relation(se: true, x2: 280, y2: 280)]
        let placed = AmpliconCentroidJoin.placeUnits(info: info, groupOf: ["A": "A", "B": "B"], groupOrder: ["A": 0, "B": 1],
                                                     sizes: ["A": 5, "B": 50], settings: settings)
        XCTAssertEqual(placed.map(\.group), ["B"])
    }

    func testTheSpanPoolMovesASpansUnitsToUnassigned() async throws {
        let folder = try TestTempDirectory.make(prefix: "amplicon-pool")
        defer { TestTempDirectory.cleanup(folder) }
        let table = AmpliconUnitTable(layout: .single, idHashes: [1, 2, 3], lengths: [400, 400, 400],
                                      meanQualities: [30, 30, 30], inputIsGzip: false)
        var state = AmpliconBinningState(table: table, seed: 1, platform: .illumina, relabelledReads: [], clusteringCopy: nil)
        _ = state.addGroup(named: "A")
        _ = state.addGroup(named: "S")
        state.groupOfUnit = [0, 1, 1]
        let context = AmpliconStageContext(scratch: folder, threads: 1, toolRunner: AmpliconRecordingToolRunner())
        let place = { (relation: String) in
            AmpliconCentroidPlace(group: relation == "root" ? "A" : "S", relation: relation, qf: 0, tf: 0, via: "-",
                                  eligible: false, weight: 1, units: 1)
        }
        try AmpliconCentroidGrouping(order: ["A", "S"], places: ["A": place("root"), "S": place("span")])
            .write(to: AmpliconGroupingFiles.grouping(context))
        try await AmpliconSpanPoolStage(enabled: true).run(&state, context: context)
        XCTAssertEqual(state.groupOfUnit, [0, -1, -1])
        XCTAssertEqual(try AmpliconCentroidGrouping.read(AmpliconGroupingFiles.grouping(context)).places["S"]?.group, "unassigned")
    }
}
