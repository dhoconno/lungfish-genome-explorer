// AmpliconBinningStageTests.swift - The de novo stages without vsearch: order, parsing, argv and pass-through
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

/// A stand-in for vsearch: it records each argv and makes every output file the argv names, empty.
final class AmpliconRecordingToolRunner: AmpliconToolRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [[String]] = []

    var argvs: [[String]] { lock.lock(); defer { lock.unlock() }; return calls }

    func run(_ tool: NativeTool, arguments: [String], workingDirectory: URL) async throws -> NativeToolResult {
        record(arguments)
        let outputFlags: Set<String> = [
            "--fastaout", "--fastaout_notmerged_fwd", "--fastaout_notmerged_rev", "--output", "--centroids",
            "--userout", "--notmatched",
        ]
        for (index, argument) in arguments.enumerated() where outputFlags.contains(argument) && index + 1 < arguments.count {
            FileManager.default.createFile(atPath: arguments[index + 1], contents: Data())
        }
        return NativeToolResult(exitCode: 0, stdout: "", stderr: "", arguments: ["vsearch"] + arguments)
    }

    func version(of tool: NativeTool) async -> String? { "2.31.0" }

    private func record(_ arguments: [String]) {
        lock.lock()
        calls.append(arguments)
        lock.unlock()
    }
}

final class AmpliconBinningStageTests: XCTestCase {

    func testDiscoveryTakesTheLowestKeysInAscendingOrder() {
        let keys: [UInt64] = [50, 10, 40, 30, 20, 5]
        let eligible = [true, true, true, true, true, false]
        XCTAssertEqual(AmpliconDiscoverStage.lowestKeyUnits(keys: keys, eligible: eligible, limit: 3), [1, 4, 3])
        XCTAssertEqual(AmpliconDiscoverStage.lowestKeyUnits(keys: keys, eligible: eligible, limit: 10), [1, 4, 3, 2, 0])
    }

    /// Discover reads `units.fa` once (SCR D1, fix item 3). Its one-pass sample must be the two-pass sample it replaced,
    /// eligibility from the lengths then `lowestKeyUnits`, in the same order, with each unit's own sequence. Keys repeat,
    /// so the unit-index tie rule is exercised, and some units are too short or missing from the file.
    func testDiscoverySampleInOnePassMatchesTheLowestEligibleKeys() throws {
        let folder = try TestTempDirectory.make(prefix: "amplicon-discovery-sample")
        defer { TestTempDirectory.cleanup(folder) }
        var seed: UInt64 = 0xD15C_0FE2_5A3B_1E01
        func next() -> UInt64 {
            seed ^= seed << 13
            seed ^= seed >> 7
            seed ^= seed << 17
            return seed
        }
        let count = 5_000
        let keys = (0..<count).map { _ in next() % 1_500 }
        var lengths = (0..<count).map { _ in 20 + Int(next() % 40) }
        lengths[7] = AmpliconDownsamplingDefaults.minUnitLength
        lengths[8] = AmpliconDownsamplingDefaults.minUnitLength - 1
        let missing: Set<Int> = [3, 11, 4_999]
        var records: [(label: String, sequence: [UInt8])] = []
        // Out of index order, as vsearch's threads write units in no fixed order (7,919 is prime to 5,000).
        for unit in (0..<count).map({ ($0 * 7_919) % count }) where !missing.contains(unit) {
            let base = Array("ACGT".utf8)[unit % 4]
            records.append((String(unit), [UInt8(ascii: "N")] + Array(repeating: base, count: lengths[unit] - 1)))
        }
        let url = folder.appendingPathComponent("units.fa")
        try AmpliconSequenceFile.writeFASTA(records, to: url)
        let eligible = (0..<count).map { !missing.contains($0) && lengths[$0] >= AmpliconDownsamplingDefaults.minUnitLength }
        for limit in [0, 1, 50, 1_000, count] {
            let expected = AmpliconDiscoverStage.lowestKeyUnits(keys: keys, eligible: eligible, limit: limit)
            let sample = try AmpliconDiscoverStage.lowestKeySample(url, keys: keys, limit: limit)
            XCTAssertEqual(sample.map(\.unit), expected, "limit \(limit)")
            for entry in sample {
                XCTAssertEqual(entry.sequence.count, lengths[entry.unit], "unit \(entry.unit) keeps its own sequence")
                XCTAssertEqual(entry.sequence.last, Array("ACGT".utf8)[entry.unit % 4])
            }
        }
    }

    func testHitsLoseTheirSizeAnnotation() {
        let hits = AmpliconVsearchOutput.parseHits("12\tC3;size=40\n7\tR1C2;size=2\n\n")
        XCTAssertEqual(hits.map(\.unit), [12, 7])
        XCTAssertEqual(hits.map(\.target), ["C3", "R1C2"])
        XCTAssertEqual(AmpliconVsearchOutput.label("C3;size=40"), "C3")
    }

    func testFoldChainsResolveToTheFirstGroup() {
        XCTAssertEqual(AmpliconFoldStage.resolve(5, in: [5: 3, 3: 1]), 1)
        XCTAssertEqual(AmpliconFoldStage.resolve(2, in: [5: 3]), 2)
    }

    func testDeNovoStagesRunInThePlannedOrder() {
        let stages = AmpliconDeNovoStages.make(options: AmpliconDownsampleOptions(), platform: .illumina)
        // Pipeline v3 (A4): the read passes and the centroid merge with its recheck and span pool are on, the identity
        // fold is off (FOLD_ID 0), and L1's identity merge stays an advanced option.
        // R-BIO-4 items 4 and 5: the final reassign follows the fold, and tied units wait for the span pool.
        // R-BIO-6 Q1 (b) a: the pool rescue runs after the tied units and before the late read pass.
        XCTAssertEqual(stages.map(\.name), ["merge pairs", "discover", "assign", "early read pass", "rescue", "fold",
                                            "final reassign", "centroid merge", "empty-root recheck", "span pool",
                                            "tied units", "pool rescue", "late read pass", "identity merge"])
        XCTAssertEqual(stages.map(\.isEnabled),
                       [true, true, true, true, true, false, true, true, true, true, true, true, true, false])
    }

    /// R-BIO-4 items 3 to 6: every hit up to 16 is read with `ids` and `tcov`, and the constants go in the record.
    func testUnitSearchesReadEveryHitWithIdsAndTargetCover() {
        typealias D = AmpliconDownsamplingDefaults
        XCTAssertEqual(D.assignMaxAccepts, 16)
        XCTAssertEqual(D.partialHitTargetShare, 0.5)
        XCTAssertEqual(D.tiedUnitPolicy, .poolUnassigned)
        XCTAssertEqual(D.discoverySampleUnits, 50_000, "R-BIO-4 item 6")
        let search = AmpliconSearchSettings(identity: 0.9, queryCoverage: 0.5, targetCoverage: 0, maxAccepts: D.assignMaxAccepts,
                                            maxRejects: D.maxRejects)
        let argv = AmpliconClustering.searchArguments(URL(fileURLWithPath: "/q.fa"), database: URL(fileURLWithPath: "/d.fa"),
                                                      hits: URL(fileURLWithPath: "/h.tsv"), search: search, threads: 2)
        for (flag, value) in [("--maxaccepts", "16"), ("--maxhits", "16"), ("--userfields", "query+target+ids+tcov")] {
            XCTAssertEqual(argv[argv.index(after: argv.firstIndex(of: flag) ?? 0)], value, flag)
        }
        let stages = AmpliconDeNovoStages.make(options: AmpliconDownsampleOptions(), platform: .illumina)
        XCTAssertEqual((stages.first { $0.name == "final reassign" } as? AmpliconFinalReassignStage)?.targetShare, 0.5)
        let hit = AmpliconVsearchOutput.parseScoredHit("12\tC3;size=40\t388\t97.5")
        XCTAssertEqual(hit?.unit, 12)
        XCTAssertEqual(hit?.target, "C3")
        XCTAssertEqual(hit?.ids, 388)
        XCTAssertEqual(hit?.targetCover ?? 0, 0.975, accuracy: 1e-9)
    }

    /// F4-6 follow-up (SRR42166022 1 M subset, seed 7): 14 of amplicon 22's units, its first 212 to 219 bases, hit C74
    /// (220 bases, 22's group) and C124 (486 bases, a span of 45's end and 22's start that holds C74's sequence) at equal
    /// `ids`. A pooled span is no group, so the groups left decide the tie and the units stay with 22. When the pooled
    /// candidate sent them to `unassigned`, 22 kept 600 of its 613 full units.
    func testATieWithAPooledSpanGoesToTheOneGroupLeft() {
        XCTAssertEqual(AmpliconTiedUnitStage.resolve([0, 1], foldedInto: [:], pooled: [1]), 0)
        XCTAssertEqual(AmpliconTiedUnitStage.resolve([1, 0], foldedInto: [:], pooled: [1]), 0, "whatever the hit order")
        XCTAssertEqual(AmpliconTiedUnitStage.resolve([0, 1, 2], foldedInto: [:], pooled: [2]), -1, "two groups left apart")
        XCTAssertEqual(AmpliconTiedUnitStage.resolve([0, 1, 2], foldedInto: [1: 0], pooled: [2]), 0, "two candidates joined")
        XCTAssertEqual(AmpliconTiedUnitStage.resolve([1, 2], foldedInto: [:], pooled: [1, 2]), -1, "every candidate pooled")
    }

    /// R-BIO-4 item 5 (Q2): a unit inside two neighbors, equal best `ids` on both, ties; a higher `ids` wins whatever the
    /// hit order. The tie goes to `unassigned` unless the grouping joins the two centroids, or a span takes one.
    func testEqualBestIdsTieAndTheGroupingDecidesTheTie() throws {
        let index: [String: Int32] = ["C1": 0, "C2": 1, "C3": 2]
        let tie = try XCTUnwrap(AmpliconVsearchOutput.best([("C1", 300, 1.0), ("C2", 300, 0.6), ("C1", 300, 0.9), ("C3", 290, 1)],
                                                           groupIndex: index))
        XCTAssertEqual(tie.groups, [0, 1])
        XCTAssertEqual(tie.targetCover, 1.0)
        let higher = try XCTUnwrap(AmpliconVsearchOutput.best([("C2", 200, 1.0), ("C1", 300, 0.4)], groupIndex: index))
        XCTAssertEqual(higher.groups, [0])
        XCTAssertEqual(higher.targetCover, 0.4)
        XCTAssertNil(AmpliconVsearchOutput.best([("R9", 300, 1.0)], groupIndex: index))

        XCTAssertEqual(AmpliconTiedUnitStage.resolve([0, 1], foldedInto: [:], pooled: []), -1, "groups left apart")
        XCTAssertEqual(AmpliconTiedUnitStage.resolve([0, 1], foldedInto: [1: 0], pooled: []), 0, "groups joined")
        XCTAssertEqual(AmpliconTiedUnitStage.resolve([0, 1], foldedInto: [1: 0], pooled: [0]), -1, "pooled")
        XCTAssertEqual(AmpliconTiedUnitStage.resolve([2, 1], foldedInto: [:], pooled: [1]), 2, "a pooled candidate is no group")
        XCTAssertEqual(AmpliconTiedUnitStage.resolve([2, 1], foldedInto: [:], pooled: [1], skipPooled: false), -1, "the rule before F4-6")

        // The hit file streams one unit's lines at a time.
        let folder = try TestTempDirectory.make(prefix: "amplicon-hits")
        defer { TestTempDirectory.cleanup(folder) }
        let hits = folder.appendingPathComponent("hits.tsv")
        try Data("4\tC1\t300\t100.0\n4\tC2;size=9\t300\t60.0\n7\tC2\t250\t40.0\n7\tC1\t249\t100.0\n".utf8).write(to: hits)
        var seen: [Int: ([Int32], Double)] = [:]
        try AmpliconClustering.readBestHits(hits, groupIndex: index) { seen[$0] = ($1, $2) }
        XCTAssertEqual(seen[4]?.0, [0, 1])
        XCTAssertEqual(seen[7]?.0, [1])
        XCTAssertEqual(seen[7]?.1 ?? 0, 0.4, accuracy: 1e-9)
    }

    /// R-BIO-4 item 4: only units a hit placed while covering under half its centroid are searched again.
    func testTheFinalReassignTakesUnitsWhoseHitCoveredUnderHalfTheCentroid() async throws {
        let partial = AmpliconFinalReassignStage.partialUnits(groupOfUnit: [0, 0, -1, 1, 2], hitTargetCover: [0.3, 0.5, 0.2, -1, 0.49],
                                                              targetShare: 0.5)
        XCTAssertEqual(partial, [0, 4])
        // A stand-in vsearch: the stage searches the partial units against discovery and rescue centroids in one file.
        let folder = try TestTempDirectory.make(prefix: "amplicon-final")
        defer { TestTempDirectory.cleanup(folder) }
        let copy = folder.appendingPathComponent("units.fa"), discovery = folder.appendingPathComponent("discovery.centroids.fa")
        let rescue = folder.appendingPathComponent("rescue1.centroids.fa")
        try AmpliconSequenceFile.writeFASTA([("0", Array("ACGTACGTAC".utf8)), ("1", Array("ACGTACGTAC".utf8))], to: copy)
        try AmpliconSequenceFile.writeFASTA([("C1;size=5", Array("ACGTACGTACGTACGTACGT".utf8))], to: discovery)
        try AmpliconSequenceFile.writeFASTA([("R1C1;size=2", Array("ACGTACGTAC".utf8))], to: rescue)
        let table = AmpliconUnitTable(layout: .single, idHashes: [1, 2], lengths: [10, 10], meanQualities: [30, 30], inputIsGzip: false)
        var state = AmpliconBinningState(table: table, seed: 1, platform: .illumina, relabelledReads: [], clusteringCopy: copy)
        _ = state.addGroup(named: "C1")
        _ = state.addGroup(named: "R1C1")
        state.centroids = discovery
        state.rescueRounds = [AmpliconRescueRound(round: 1, centroids: rescue, firstGroup: 1, groupCount: 1)]
        state.groupOfUnit = [0, 0]
        state.hitTargetCover = [0.5, 1.0]
        let runner = AmpliconRecordingToolRunner()
        let search = AmpliconSearchSettings(identity: 0.9, queryCoverage: 0.5, targetCoverage: 0, maxAccepts: 16, maxRejects: 32)
        let stage = AmpliconFinalReassignStage(search: search, targetShare: 0.5)
        try await stage.run(&state, context: AmpliconStageContext(scratch: folder, threads: 1, toolRunner: runner))
        XCTAssertTrue(runner.argvs.isEmpty, "no unit covered under half its centroid")
        state.hitTargetCover = [0.49, 1.0]
        try await stage.run(&state, context: AmpliconStageContext(scratch: folder, threads: 1, toolRunner: runner))
        let argv = try XCTUnwrap(runner.argvs.first)
        XCTAssertEqual(argv.first, "--usearch_global")
        XCTAssertEqual(state.notes["finalReassign"], "1 partial units searched again, 0 moved, 0 tied")
    }

    func testMergePairsAllowsStaggerAndJoinsWhatDoesNotMerge() async throws {
        let folder = try TestTempDirectory.make(prefix: "amplicon-merge")
        defer { TestTempDirectory.cleanup(folder) }
        let r1 = folder.appendingPathComponent("units_R1.fastq")
        let r2 = folder.appendingPathComponent("units_R2.fastq")
        try AmpliconFixtures.writeFASTQ([("0", "ACGTACGTACGTACGTACGTACGTACGTACGTAAAA", nil)], to: r1)
        try AmpliconFixtures.writeFASTQ([("0", "GGGGCCCCGGGGCCCCGGGGCCCCGGGGCCCCTTTT", nil)], to: r2)
        let table = AmpliconUnitTable(layout: .splitPaired, idHashes: [1], lengths: [72], meanQualities: [40], inputIsGzip: false)
        var state = AmpliconBinningState(table: table, seed: 1, platform: .illumina, relabelledReads: [r1, r2], clusteringCopy: nil)
        let runner = AmpliconRecordingToolRunner()
        let context = AmpliconStageContext(scratch: folder, threads: 1, toolRunner: runner)
        let stage = AmpliconMergePairsStage(allowStagger: true, unmerged: .join, joinSpacer: 10, minUnitLength: 32)
        try await stage.run(&state, context: context)
        let argv = try XCTUnwrap(runner.argvs.first)
        XCTAssertTrue(argv.contains("--fastq_mergepairs"))
        XCTAssertTrue(argv.contains("--fastq_allowmergestagger"))
        XCTAssertEqual(argv[argv.index(after: try XCTUnwrap(argv.firstIndex(of: "--threads")))], "1")
        XCTAssertEqual(state.toolSteps.count, 1)
        XCTAssertNotNil(state.clusteringCopy)
    }

    func testJoiningAPairPutsTenNsBeforeTheReverseComplementOfR2() {
        XCTAssertEqual(
            String(decoding: AmpliconMergePairsStage.join(Array("AACC".utf8), Array("GGTA".utf8), spacer: 10), as: UTF8.self),
            "AACCNNNNNNNNNNTACC"
        )
    }

    func testAnOffStagePassesItsInputThrough() async throws {
        let folder = try TestTempDirectory.make(prefix: "amplicon-off")
        defer { TestTempDirectory.cleanup(folder) }
        let table = AmpliconUnitTable(layout: .single, idHashes: [1, 2], lengths: [50, 50], meanQualities: [30, 30], inputIsGzip: false)
        var state = AmpliconBinningState(table: table, seed: 1, platform: .ont, relabelledReads: [], clusteringCopy: nil)
        _ = state.addGroup(named: "C1")
        state.groupOfUnit = [0, -1]
        let before = state.groupOfUnit
        let runner = AmpliconRecordingToolRunner()
        try await AmpliconCentroidMergeStage(identity: nil).run(&state, context: AmpliconStageContext(scratch: folder, threads: 1, toolRunner: runner))
        XCTAssertEqual(state.groupOfUnit, before)
        XCTAssertEqual(state.groupNames, ["C1"])
        XCTAssertTrue(runner.argvs.isEmpty)
    }
}
