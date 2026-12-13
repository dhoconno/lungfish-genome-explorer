// AmpliconMergeStageTests.swift - The merge stage streams the unmerged mates and pairs them by label (review L1, SF3)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

/// A stand-in for vsearch that writes the text it is given to the file after each named output flag, and an empty file
/// after every other output flag.
final class AmpliconScriptedToolRunner: AmpliconToolRunning, @unchecked Sendable {
    private let outputs: [String: String]
    private let lock = NSLock()
    private var calls: [[String]] = []

    init(outputs: [String: String]) {
        self.outputs = outputs
    }

    var argvs: [[String]] { lock.lock(); defer { lock.unlock() }; return calls }

    func run(_ tool: NativeTool, arguments: [String], workingDirectory: URL) async throws -> NativeToolResult {
        record(arguments)
        let outputFlags: Set<String> = [
            "--fastaout", "--fastaout_notmerged_fwd", "--fastaout_notmerged_rev", "--output", "--centroids",
            "--userout", "--notmatched", "--uc",
        ]
        for (index, argument) in arguments.enumerated() where outputFlags.contains(argument) && index + 1 < arguments.count {
            FileManager.default.createFile(atPath: arguments[index + 1], contents: Data((outputs[argument] ?? "").utf8))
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

final class AmpliconMergeStageTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try TestTempDirectory.make(prefix: "amplicon-merge-stream")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(folder)
    }

    private let r1Of0 = "ACGTACGTACGTACGTACGTACGTACGTACGTAAAA"
    private let r2Of0 = "GGGGCCCCGGGGCCCCGGGGCCCCGGGGCCCCTTTT"
    private let r1Of1 = "TTTTACGTACGTACGTACGTACGTACGTACGTACGT"
    private let r2Of1 = "CCCCGGGGCCCCGGGGCCCCGGGGCCCCGGGGAAAA"

    /// Runs the merge stage on two units whose mates vsearch writes as `forward` and `reverse` FASTA.
    private func merge(forward: String, reverse: String) async throws -> AmpliconBinningState {
        let r1 = folder.appendingPathComponent("units_R1.fastq")
        let r2 = folder.appendingPathComponent("units_R2.fastq")
        try AmpliconFixtures.writeFASTQ([("0", r1Of0, nil), ("1", r1Of1, nil)], to: r1)
        try AmpliconFixtures.writeFASTQ([("0", r2Of0, nil), ("1", r2Of1, nil)], to: r2)
        let table = AmpliconUnitTable(layout: .splitPaired, idHashes: [1, 2], lengths: [72, 72], meanQualities: [40, 40],
                                      inputIsGzip: false)
        var state = AmpliconBinningState(table: table, seed: 1, platform: .illumina, relabelledReads: [r1, r2],
                                         clusteringCopy: nil)
        let runner = AmpliconScriptedToolRunner(outputs: [
            "--fastaout_notmerged_fwd": forward, "--fastaout_notmerged_rev": reverse,
        ])
        let context = AmpliconStageContext(scratch: folder, threads: 1, toolRunner: runner)
        let stage = AmpliconMergePairsStage(allowStagger: true, unmerged: .join, joinSpacer: 10, minUnitLength: 32)
        try await stage.run(&state, context: context)
        return state
    }

    func testUnmergedMatesJoinByLabel() async throws {
        let state = try await merge(forward: ">0\n\(r1Of0)\n>1\n\(r1Of1)\n", reverse: ">0\n\(r2Of0)\n>1\n\(r2Of1)\n")
        let records = try AmpliconSequenceFile.read(try XCTUnwrap(state.clusteringCopy))
        XCTAssertEqual(records.map(\.label), ["0", "1"])
        let joined = String(decoding: AmpliconMergePairsStage.join(Array(r1Of0.utf8), Array(r2Of0.utf8), spacer: 10), as: UTF8.self)
        XCTAssertEqual(records.first.map { String(decoding: $0.sequence, as: UTF8.self) }, joined)
    }

    func testWrappedUnmergedMatesStillJoinWhole() async throws {
        let wrap = { (text: String) in String(text.prefix(20)) + "\n" + String(text.dropFirst(20)) }
        let state = try await merge(forward: ">0\n\(wrap(r1Of0))\n>1\n\(wrap(r1Of1))\n",
                                    reverse: ">0\n\(wrap(r2Of0))\n>1\n\(wrap(r2Of1))\n")
        let records = try AmpliconSequenceFile.read(try XCTUnwrap(state.clusteringCopy))
        XCTAssertEqual(records.map { $0.sequence.count }, [82, 82])
    }

    func testUnmergedMatesOutOfStepFailInsteadOfJoiningStrangers() async throws {
        do {
            _ = try await merge(forward: ">0\n\(r1Of0)\n>1\n\(r1Of1)\n", reverse: ">1\n\(r2Of1)\n>0\n\(r2Of0)\n")
            XCTFail("a forward mate joined to another unit's reverse mate must fail the stage")
        } catch let error as AmpliconDownsampleError {
            XCTAssertEqual(error.exitCode, 1)
            XCTAssertTrue(error.localizedDescription.contains("out of step"), error.localizedDescription)
        }
    }

    func testAReverseFileThatEndsFirstFails() async throws {
        do {
            _ = try await merge(forward: ">0\n\(r1Of0)\n>1\n\(r1Of1)\n", reverse: ">0\n\(r2Of0)\n")
            XCTFail("a forward mate without its reverse mate must fail the stage")
        } catch let error as AmpliconDownsampleError {
            XCTAssertEqual(error.exitCode, 1)
        }
    }

    func testAForwardFileThatEndsFirstFails() async throws {
        do {
            _ = try await merge(forward: ">0\n\(r1Of0)\n", reverse: ">0\n\(r2Of0)\n>1\n\(r2Of1)\n")
            XCTFail("a reverse mate without its forward mate must fail the stage")
        } catch let error as AmpliconDownsampleError {
            XCTAssertEqual(error.exitCode, 1)
        }
    }
}
