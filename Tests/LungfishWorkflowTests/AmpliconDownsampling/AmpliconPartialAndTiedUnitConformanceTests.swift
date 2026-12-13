// AmpliconPartialAndTiedUnitConformanceTests.swift - The final reassign and tie stages with the real vsearch
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// F4 review should-fix 2. The stand-in vsearch of AmpliconBinningStageTests writes empty hit files, so no test there moves
// a unit, records a tie or sends a tied unit to `unassigned`. These tests hand the stages a small state and run the
// managed vsearch (2.31.0) through the production runner, with the settings the de novo route uses. A missing tool is a
// skip, and with LUNGFISH_REQUIRE_TOOLS=1 it is a failure.

import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

final class AmpliconPartialAndTiedUnitConformanceTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try TestTempDirectory.make(prefix: "amplicon-partial-tied")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(folder)
    }

    /// A random sequence from xorshift64, so the fixtures need no file.
    private static func randomBases(_ count: Int, seed: UInt64) -> [UInt8] {
        var state = seed
        let bases = Array("ACGT".utf8)
        return (0..<count).map { _ in
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return bases[Int((state >> 33) & 3)]
        }
    }

    private static func otherBase(_ base: UInt8) -> UInt8 {
        switch base {
        case UInt8(ascii: "A"): return UInt8(ascii: "C")
        case UInt8(ascii: "C"): return UInt8(ascii: "G")
        case UInt8(ascii: "G"): return UInt8(ascii: "T")
        default: return UInt8(ascii: "A")
        }
    }

    private static let genome = randomBases(1_000, seed: 0x5EED_0F4F_1A2B_3C4D)

    private var search: AmpliconSearchSettings {
        typealias D = AmpliconDownsamplingDefaults
        return AmpliconSearchSettings(identity: D.identityIllumina, queryCoverage: D.queryCoverage,
                                      targetCoverage: D.targetCoverage, maxAccepts: D.assignMaxAccepts, maxRejects: D.maxRejects)
    }

    private var context: AmpliconStageContext {
        AmpliconStageContext(scratch: folder, threads: 1, toolRunner: NativeAmpliconToolRunner())
    }

    /// A state of single-read units named 0, 1, 2 ... and one group per discovery centroid, as the assign stage starts.
    private func makeState(units: [[UInt8]], discovery: [(label: String, sequence: [UInt8])],
                           names: [String]) throws -> AmpliconBinningState {
        let copy = folder.appendingPathComponent("units.fa")
        try AmpliconSequenceFile.writeFASTA(units.enumerated().map { (label: String($0.offset), sequence: $0.element) }, to: copy)
        let centroids = folder.appendingPathComponent("discovery.centroids.fa")
        try AmpliconSequenceFile.writeFASTA(discovery, to: centroids)
        let table = AmpliconUnitTable(layout: .single, idHashes: units.indices.map { UInt64($0 + 1) }, lengths: units.map { UInt32($0.count) },
                                      meanQualities: units.map { _ in 30 }, inputIsGzip: false)
        var state = AmpliconBinningState(table: table, seed: 1, platform: .illumina, relabelledReads: [], clusteringCopy: copy)
        for name in names { _ = state.addGroup(named: name) }
        state.centroids = centroids
        return state
    }

    private func assign(_ state: inout AmpliconBinningState) async throws {
        let query = try XCTUnwrap(state.clusteringCopy), database = try XCTUnwrap(state.centroids)
        _ = try await AmpliconClustering.assign(query, to: database, stem: "assign0", search: search,
                                                groupIndex: AmpliconClustering.groupIndex(state), state: &state, context: context)
    }

    /// Adds the one rescue centroid `R1C1` after assignment, as a rescue round does.
    private func addRescueCentroid(_ sequence: [UInt8], to state: inout AmpliconBinningState) throws {
        let rescue = folder.appendingPathComponent("rescue1.centroids.fa")
        try AmpliconSequenceFile.writeFASTA([(label: "R1C1;size=4", sequence: sequence)], to: rescue)
        let group = state.addGroup(named: "R1C1")
        state.rescueRounds = [AmpliconRescueRound(round: 1, centroids: rescue, firstGroup: group, groupCount: 1)]
    }

    /// R-BIO-4 item 4 with the real search. `C1` is genome[0..<400] with four columns changed inside genome[100..<250].
    /// Unit 0, that 150 base piece, is placed in `C1` by assignment (146 matches, 37.5% of `C1`). A rescue centroid `R1C1`
    /// that equals the piece comes after it, so the final search finds 150 matches there and moves the unit. Unit 1, 80
    /// bases that only `C1` holds, is searched again and stays. Unit 2 is `C1` whole, covers all of it and is not searched.
    func testTheFinalReassignMovesAPartialUnitToTheRescueCentroidThatMatchesIt() async throws {
        _ = try await ToolAvailability.require("vsearch", environment: "vsearch")
        var c1 = Array(Self.genome[0..<400])
        for column in [110, 130, 150, 170] { c1[column] = Self.otherBase(c1[column]) }
        let piece = Array(Self.genome[100..<250])
        var state = try makeState(units: [piece, Array(Self.genome[260..<340]), c1], discovery: [(label: "C1;size=60", sequence: c1)],
                                  names: ["C1"])
        try await assign(&state)
        XCTAssertEqual(state.groupOfUnit, [0, 0, 0])
        XCTAssertEqual(state.hitTargetCover[0], 0.375, accuracy: 1e-6)
        XCTAssertEqual(state.hitTargetCover[1], 0.2, accuracy: 1e-6)
        XCTAssertEqual(state.hitTargetCover[2], 1.0, accuracy: 1e-6)
        XCTAssertTrue(state.tiedGroups.isEmpty)

        try addRescueCentroid(piece, to: &state)
        try await AmpliconFinalReassignStage(search: search, targetShare: AmpliconDownsamplingDefaults.partialHitTargetShare)
            .run(&state, context: context)
        XCTAssertEqual(state.groupOfUnit, [1, 0, 0], "unit 0 moves to R1C1, the other two stay")
        XCTAssertEqual(state.hitTargetCover[0], 1.0, accuracy: 1e-6, "the move takes the cover of the new hit")
        XCTAssertEqual(state.hitTargetCover[1], 0.2, accuracy: 1e-6)
        XCTAssertEqual(state.hitTargetCover[2], 1.0, accuracy: 1e-6)
        XCTAssertTrue(state.tiedGroups.isEmpty)
        XCTAssertEqual(state.notes["finalReassign"], "2 partial units searched again, 1 moved, 0 tied")
    }

    /// A partial unit that fits the discovery centroid and the rescue centroid with the same number of matches ties, and
    /// the final reassign records both groups. `C1` is genome[0..<400] and `R1C1` is genome[100..<250]; unit 0 is
    /// genome[180..<250], 70 bases that both hold exactly. The tie stage then sends it to `unassigned`, where the groups
    /// stay apart, and keeps it in group 0 when the grouping has folded `R1C1` into `C1`.
    func testTheFinalReassignRecordsATieAndTheTieStageSendsTheUnitToUnassigned() async throws {
        _ = try await ToolAvailability.require("vsearch", environment: "vsearch")
        let c1 = Array(Self.genome[0..<400])
        var state = try makeState(units: [Array(Self.genome[180..<250])], discovery: [(label: "C1;size=60", sequence: c1)],
                                  names: ["C1"])
        try await assign(&state)
        XCTAssertEqual(state.groupOfUnit, [0])
        XCTAssertEqual(state.hitTargetCover[0], 0.175, accuracy: 1e-6)

        try addRescueCentroid(Array(Self.genome[100..<250]), to: &state)
        try await AmpliconFinalReassignStage(search: search, targetShare: AmpliconDownsamplingDefaults.partialHitTargetShare)
            .run(&state, context: context)
        XCTAssertEqual(Set(try XCTUnwrap(state.tiedGroups[0])), [0, 1], "both centroids hold the unit with 70 matches")
        let note = try XCTUnwrap(state.notes["finalReassign"])
        XCTAssertTrue(note.hasPrefix("1 partial units searched again, ") && note.hasSuffix(", 1 tied"), note)

        var joined = state
        joined.foldedInto = [1: 0]
        try await AmpliconTiedUnitStage(policy: .poolUnassigned).run(&joined, context: context)
        XCTAssertEqual(joined.groupOfUnit, [0], "two groups folded into one are no tie")
        XCTAssertEqual(joined.notes["tiedUnits"], "1 units tied, 0 into unassigned")

        try await AmpliconTiedUnitStage(policy: .poolUnassigned).run(&state, context: context)
        XCTAssertEqual(state.groupOfUnit, [-1], "two groups apart: the unit goes to unassigned")
        XCTAssertEqual(state.notes["tiedUnits"], "1 units tied, 1 into unassigned")
    }

    /// R-BIO-4 item 5 with the real search. `C1` is genome[0..<400] and `C2` genome[250..<650], 150 bases shared. Unit 0,
    /// genome[270..<380], lies in the shared part and scores 110 matches on both, so assignment records the tie. Unit 1,
    /// genome[10..<300], matches `C1` alone. Unit 2 is unit 1 again, placed in group 1 by an earlier round, and keeps that
    /// group and its cover. The tie stage sends unit 0 to `unassigned` and leaves the other two.
    func testEqualBestHitsOnTwoCentroidsTieAndTheTieStageSendsTheUnitToUnassigned() async throws {
        _ = try await ToolAvailability.require("vsearch", environment: "vsearch")
        let c1 = Array(Self.genome[0..<400]), c2 = Array(Self.genome[250..<650])
        let shared = Array(Self.genome[270..<380]), onlyC1 = Array(Self.genome[10..<300])
        var state = try makeState(units: [shared, onlyC1, onlyC1],
                                  discovery: [(label: "C1;size=60", sequence: c1), (label: "C2;size=60", sequence: c2)],
                                  names: ["C1", "C2"])
        state.groupOfUnit[2] = 1
        try await assign(&state)
        XCTAssertEqual(Set(try XCTUnwrap(state.tiedGroups[0])), [0, 1], "equal best ids on C1 and C2")
        XCTAssertEqual(state.tiedGroups.count, 1, "units 1 and 2 have one best group")
        XCTAssertEqual(state.hitTargetCover[0], 0.275, accuracy: 1e-6)
        XCTAssertEqual(state.groupOfUnit[1], 0)
        XCTAssertEqual(state.hitTargetCover[1], 0.725, accuracy: 1e-6)
        XCTAssertEqual(state.groupOfUnit[2], 1, "assignment keeps an earlier placement")
        XCTAssertEqual(state.hitTargetCover[2], -1, "and its cover")

        var joined = state
        joined.foldedInto = [1: 0]
        try await AmpliconTiedUnitStage(policy: .poolUnassigned).run(&joined, context: context)
        XCTAssertEqual(joined.groupOfUnit[0], 0, "C2 folded into C1: one group, no tie")
        XCTAssertEqual(joined.notes["tiedUnits"], "1 units tied, 0 into unassigned")

        try await AmpliconTiedUnitStage(policy: .poolUnassigned).run(&state, context: context)
        XCTAssertEqual(state.groupOfUnit, [-1, 0, 1], "only the tied unit goes to unassigned")
        XCTAssertEqual(state.notes["tiedUnits"], "1 units tied, 1 into unassigned")
    }
}
