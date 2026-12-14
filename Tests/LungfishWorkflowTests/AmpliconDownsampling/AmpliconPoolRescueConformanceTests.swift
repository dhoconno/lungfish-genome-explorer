// AmpliconPoolRescueConformanceTests.swift - A rare amplicon is never lost to the capped `unassigned` group (R-BIO-6)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// S1 DENOVO-AMP11-SEED, R-BIO-6 Q1 (b) f. The de novo stages from assignment to the end run on a small state with the
// managed vsearch (2.31.0) through the production runner, as the discovery stage would hand it over. A missing tool is a
// skip, and with LUNGFISH_REQUIRE_TOOLS=1 it is a failure.

import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

final class AmpliconPoolRescueConformanceTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try TestTempDirectory.make(prefix: "amplicon-pool-rescue")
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

    private static let genome = randomBases(3_000, seed: 0x9001_F6F6_0B10_5EED)
    /// B, a common amplicon, and Y, another real group.
    private static let b = Array(genome[0..<400])
    private static let y = Array(genome[1_000..<1_400])
    /// A, the rare amplicon, 394 bases as SARS-CoV-2 amplicon 11 is.
    private static let a = Array(genome[2_000..<2_394])
    /// A's first 300 bases and its last 280: partial products of A, each a real group of its own.
    private static let startPartial = Array(a[0..<300])
    private static let endPartial = Array(a[114...])
    /// B's first 250 bases, 10 N and A's last 250: a B-to-A switch whose mates did not merge, as 21-to-11 is.
    private static let switchUnit = Array(b[0..<250]) + Array(repeating: UInt8(ascii: "N"), count: 10) + Array(a[144...])
    /// B's first 250 bases, 10 N and Y's last 250: a span between two real groups whose mates did not merge. (A merged
    /// span of random bases joins B or Y in the centroid merge, a gapped alignment anchoring both its ends: F6 Findings.)
    private static let span = Array(b[0..<250]) + Array(repeating: UInt8(ascii: "N"), count: 10) + Array(y[150...])

    private struct Fixture {
        var units: [[UInt8]] = []
        var unitsOf: [String: Range<Int>] = [:]

        mutating func add(_ name: String, _ sequence: [UInt8], count: Int) {
            unitsOf[name] = units.count..<(units.count + count)
            units += Array(repeating: sequence, count: count)
        }
    }

    /// Rare A (50 units), B-to-A switches (2,000), B (5,000), Y (3,000) and the span (100), with A's partials when asked.
    private static func fixture(partials: Bool) -> Fixture {
        var fixture = Fixture()
        fixture.add("B", b, count: 5_000)
        fixture.add("Y", y, count: 3_000)
        fixture.add("switch", switchUnit, count: 2_000)
        fixture.add("span", span, count: 100)
        fixture.add("A", a, count: 50)
        if partials {
            fixture.add("startPartial", startPartial, count: 300)
            fixture.add("endPartial", endPartial, count: 200)
        }
        return fixture
    }

    /// A state of single-read units named 0, 1, 2 ... and one group per discovery centroid, as the assign stage starts.
    private func makeState(_ fixture: Fixture, discovery: [(name: String, size: Int, sequence: [UInt8])],
                           in directory: URL? = nil) throws -> AmpliconBinningState {
        let folder = directory ?? self.folder!
        let copy = folder.appendingPathComponent("units.fa")
        try AmpliconSequenceFile.writeFASTA(fixture.units.enumerated().map { (label: String($0.offset), sequence: $0.element) },
                                            to: copy)
        let centroids = folder.appendingPathComponent("discovery.centroids.fa")
        try AmpliconSequenceFile.writeFASTA(discovery.map { (label: "\($0.name);size=\($0.size)", sequence: $0.sequence) },
                                            to: centroids)
        let table = AmpliconUnitTable(layout: .single, idHashes: fixture.units.indices.map { UInt64($0 + 1) },
                                      lengths: fixture.units.map { UInt32($0.count) }, meanQualities: fixture.units.map { _ in 30 },
                                      inputIsGzip: false)
        var state = AmpliconBinningState(table: table, seed: 1, platform: .illumina, relabelledReads: [], clusteringCopy: copy)
        for entry in discovery { _ = state.addGroup(named: entry.name) }
        state.centroids = centroids
        return state
    }

    /// Every de novo stage after discovery, with the route's own settings and one thread.
    private func runStagesAfterDiscovery(_ state: inout AmpliconBinningState) async throws {
        var options = AmpliconDownsampleOptions()
        options.threads = 1
        let context = AmpliconStageContext(scratch: folder, threads: 1, toolRunner: NativeAmpliconToolRunner())
        for stage in AmpliconDeNovoStages.make(options: options, platform: .illumina)
        where stage.isEnabled && !["merge pairs", "discover"].contains(stage.name) {
            try await stage.run(&state, context: context)
        }
    }

    /// The groups the units of `name` end in.
    private func groups(of name: String, _ fixture: Fixture, _ state: AmpliconBinningState) -> Set<Int32> {
        Set(fixture.unitsOf[name, default: 0..<0].map { state.groupOfUnit[$0] })
    }

    /// Checks R-BIO-6 (b) f: A has a group of its own that holds every A unit and nothing else, every switch and every
    /// span unit stays in `unassigned`, and B and Y keep their groups.
    private func assertRareAmpliconFormsItsGroup(_ fixture: Fixture, _ state: AmpliconBinningState,
                                                 file: StaticString = #filePath, line: UInt = #line) throws {
        let groupsOfA = groups(of: "A", fixture, state)
        XCTAssertEqual(groupsOfA.count, 1, "every A unit in one group: \(groupsOfA)", file: file, line: line)
        let groupOfA = try XCTUnwrap(groupsOfA.first, file: file, line: line)
        XCTAssertGreaterThanOrEqual(groupOfA, 0, "A is not left in unassigned", file: file, line: line)
        XCTAssertEqual(state.groupOfUnit.filter { $0 == groupOfA }.count, 50, "A's group holds A alone", file: file, line: line)
        XCTAssertEqual(groups(of: "switch", fixture, state), [-1], "the switches stay pooled", file: file, line: line)
        XCTAssertEqual(groups(of: "span", fixture, state), [-1], "the span between B and Y stays pooled", file: file, line: line)
        for name in ["B", "Y"] {
            let held = groups(of: name, fixture, state)
            XCTAssertEqual(held.count, 1, name, file: file, line: line)
            XCTAssertGreaterThanOrEqual(held.first ?? -1, 0, name, file: file, line: line)
        }
    }

    /// R-BIO-6 (b) f as written: the discovery sample holds B, Y, the switch and the span, never A.
    func testARareAmpliconMissingFromTheSampleFormsItsGroupAndTheSwitchesStayPooled() async throws {
        _ = try await ToolAvailability.require("vsearch", environment: "vsearch")
        let fixture = Self.fixture(partials: false)
        var state = try makeState(fixture, discovery: [("B", 310, Self.b), ("Y", 190, Self.y), ("S", 125, Self.switchUnit),
                                                       ("X", 6, Self.span)])
        try await runStagesAfterDiscovery(&state)
        try assertRareAmpliconFormsItsGroup(fixture, state)
    }

    /// Seeds 1 and 42 on SRR42166022 (G1-2.md:157-161): A's own few units reach the sample, and A's start and end partials
    /// are discovery groups. The centroid merge finds A's whole product tied between its two partials and pools it as a
    /// span, so before the pool rescue every A unit sat in the capped `unassigned` group.
    func testARareAmpliconPooledAsASpanOfItsOwnPartialsFormsItsGroup() async throws {
        _ = try await ToolAvailability.require("vsearch", environment: "vsearch")
        let fixture = Self.fixture(partials: true)
        var state = try makeState(fixture, discovery: [("B", 310, Self.b), ("Y", 190, Self.y), ("S", 125, Self.switchUnit),
                                                       ("P", 19, Self.startPartial), ("E", 12, Self.endPartial),
                                                       ("X", 6, Self.span), ("A", 3, Self.a)])
        try await runStagesAfterDiscovery(&state)
        try assertRareAmpliconFormsItsGroup(fixture, state)
        for name in ["startPartial", "endPartial"] {
            let held = groups(of: name, fixture, state)
            XCTAssertEqual(held.count, 1, name)
            XCTAssertGreaterThanOrEqual(held.first ?? -1, 0, "\(name) keeps its real group")
        }
    }

    /// Z, a fourth product, and its first 300 bases, a real group Q: Q lies inside Z, never Z inside Q.
    private static let z = Array(genome[2_500..<2_894])
    private static let zStart = Array(z[0..<300])

    /// The pool rescue alone, with B and Q real and pooled A's start partial (more common than A), A, Z and a piece of B.
    private func runPoolRescue(clusterPasses: Int, in name: String) async throws -> (Fixture, AmpliconBinningState) {
        let scratch = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        var fixture = Fixture()
        fixture.add("B", Self.b, count: 5_000)
        fixture.add("Q", Self.zStart, count: 300)
        fixture.add("startPartial", Self.startPartial, count: 300)
        fixture.add("A", Self.a, count: 50)
        fixture.add("Z", Self.z, count: 50)
        fixture.add("bPiece", Array(Self.b[50..<350]), count: 40)
        fixture.add("dimer", Array(Self.genome[1_500..<1_560]), count: 100)
        var state = try makeState(fixture, discovery: [("B", 310, Self.b), ("Q", 30, Self.zStart)], in: scratch)
        for unit in fixture.unitsOf["B", default: 0..<0] { state.groupOfUnit[unit] = 0 }
        for unit in fixture.unitsOf["Q", default: 0..<0] { state.groupOfUnit[unit] = 1 }
        let context = AmpliconStageContext(scratch: scratch, threads: 1, toolRunner: NativeAmpliconToolRunner())
        func place(_ group: String, weight: Int, units: Int) -> AmpliconCentroidPlace {
            AmpliconCentroidPlace(group: group, relation: "root", qf: 0, tf: 0, via: "-", eligible: true, weight: weight,
                                  units: units)
        }
        try AmpliconCentroidGrouping(order: ["B", "Q"], places: ["B": place("B", weight: 310, units: 5_000),
                                                                 "Q": place("Q", weight: 30, units: 300)])
            .write(to: AmpliconGroupingFiles.grouping(context))
        try AmpliconSegments.write(try XCTUnwrap(state.centroids), to: AmpliconGroupingFiles.segments(context),
                                   minSpacer: AmpliconDownsamplingDefaults.segmentMinSpacer)
        var rescue = AmpliconPoolRescueSettings.defaults(identity: AmpliconDownsamplingDefaults.identityIllumina,
                                                         minSize: AmpliconDownsamplingDefaults.minCentroidSize)
        rescue.clusterPasses = clusterPasses
        let stage = AmpliconPoolRescueStage(rescue: rescue, product: .defaults(for: .illumina), enabled: true)
        try await stage.run(&state, context: context)
        return (fixture, state)
    }

    /// REV-F6 SF3: R-BIO-6 (b) b and c with real vsearch. The start partial is pooled and more common than A, so the first
    /// pass makes it the centroid and A its member with a 94-column end gap, and only a second pass forms A. A piece
    /// wholly inside the real B stays pooled. Z holds the real Q with 94 bases past Q's end, so Z is not inside Q (an
    /// inside rule that counted terminal gaps as aligned, `qlo` and `qhi`, would call it inside).
    func testAPooledProductAMoreCommonPieceTookFirstFormsItsGroupAndAPieceInsideARealCentroidStaysPooled() async throws {
        _ = try await ToolAvailability.require("vsearch", environment: "vsearch")
        let (fixture, state) = try await runPoolRescue(clusterPasses: AmpliconDownsamplingDefaults.poolRescueClusterPasses,
                                                       in: "passes-default")
        let groupsOfA = groups(of: "A", fixture, state)
        XCTAssertEqual(groupsOfA.count, 1, "every A unit in one group: \(groupsOfA)")
        let groupOfA = try XCTUnwrap(groupsOfA.first)
        XCTAssertGreaterThanOrEqual(groupOfA, 0, "A forms its group although the more common start partial took it first")
        XCTAssertEqual(state.groupOfUnit.filter { $0 == groupOfA }.count, 50, "A's group holds A alone")
        XCTAssertEqual(groups(of: "bPiece", fixture, state), [-1], "a piece wholly inside the real B stays pooled")
        let groupOfZ = try XCTUnwrap(groups(of: "Z", fixture, state).first)
        XCTAssertGreaterThanOrEqual(groupOfZ, 0, "Z holds the real Q, so Z is not inside Q and forms its group")
        XCTAssertEqual(state.groupOfUnit.filter { $0 == groupOfZ }.count, 50, "Z's group holds Z alone")
        XCTAssertEqual(groups(of: "Q", fixture, state), [1], "Q keeps its real group")
        XCTAssertEqual(groups(of: "B", fixture, state), [0], "B keeps its real group")
        let pooled = try XCTUnwrap(state.notes["poolRescuePooled"])
        XCTAssertTrue(pooled.contains("(40 units, 300 bases, first unit 5700): inside B of group B at 1-300 of 300"), pooled)
        XCTAssertEqual(state.notes["poolRescueNotCandidates"], "0 sequences with 0 units off the ends after the last pass, "
                       + "0 clusters under 2 units with 0 units, 1 under 80 bases with 100 units")
        // F8 and R-BIO-8 items 1 and 2: the span partner bound is in the settings line and its note is written.
        XCTAssertEqual(state.notes["poolRescueSettings"].map { $0.contains(" spanPartnerMinUnitRatio=1.0") }, true,
                       state.notes["poolRescueSettings"] ?? "no settings line")
        XCTAssertEqual(state.notes["poolRescueKeptThroughSmallPartners"], "round 1: none")

        let (onePassFixture, onePass) = try await runPoolRescue(clusterPasses: 1, in: "passes-one")
        XCTAssertEqual(groups(of: "A", onePassFixture, onePass), [-1], "with one pass A stays off the start partial's ends")
    }

    /// R-BIO-8 item 6: a pooled product under 80 bases is no candidate and stays pooled, whatever its units. Under the span
    /// partner bound a primer dimer (PC7 at 7 M pairs, seed 1: 47 bases, 1,052 units) whose start partner holds fewer units
    /// than it would otherwise form a group. No tiled-scheme amplicon is under 80 bases.
    func testAPooledProductUnderTheCandidateLengthStaysPooled() async throws {
        _ = try await ToolAvailability.require("vsearch", environment: "vsearch")
        let (fixture, state) = try await runPoolRescue(clusterPasses: AmpliconDownsamplingDefaults.poolRescueClusterPasses,
                                                       in: "short-product")
        XCTAssertEqual(groups(of: "dimer", fixture, state), [-1], "a 60-base product of 100 units stays pooled")
        let groupOfA = try XCTUnwrap(groups(of: "A", fixture, state).first)
        XCTAssertGreaterThanOrEqual(groupOfA, 0, "A still forms its group")
        XCTAssertEqual(state.notes["poolRescueNotCandidates"].map { $0.hasSuffix(", 1 under 80 bases with 100 units") }, true,
                       state.notes["poolRescueNotCandidates"] ?? "no note")
        XCTAssertEqual(state.notes["poolRescueSettings"].map { $0.hasSuffix(" minCandidateLength=80") }, true)
    }
}
