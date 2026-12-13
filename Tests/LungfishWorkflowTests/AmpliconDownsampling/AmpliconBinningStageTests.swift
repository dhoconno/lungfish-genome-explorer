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
        XCTAssertEqual(stages.map(\.name), ["merge pairs", "discover", "assign", "early read pass", "rescue", "fold",
                                            "centroid merge", "empty-root recheck", "span pool", "late read pass",
                                            "identity merge"])
        XCTAssertEqual(stages.map(\.isEnabled), [true, true, true, true, true, false, true, true, true, true, false])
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
