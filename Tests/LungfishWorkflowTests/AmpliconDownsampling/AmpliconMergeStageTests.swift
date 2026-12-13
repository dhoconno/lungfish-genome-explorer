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

    /// Interleaved pairs merge as the same pairs in two files do, so the kept set does not depend on the layout (L2
    /// continuation finding, S2). Before, the stage skipped them and nothing was clustered.
    func testInterleavedPairsAreMergedLikeTwoFiles() async throws {
        let copy = folder.appendingPathComponent("units.fastq")
        try AmpliconFixtures.writeFASTQ([("0", r1Of0, nil), ("0", r2Of0, nil), ("1", r1Of1, nil), ("1", r2Of1, nil)], to: copy)
        let table = AmpliconUnitTable(layout: .interleaved, idHashes: [1, 2], lengths: [72, 72], meanQualities: [40, 40],
                                      inputIsGzip: false)
        var state = AmpliconBinningState(table: table, seed: 1, platform: .illumina, relabelledReads: [copy],
                                         clusteringCopy: nil)
        let runner = AmpliconScriptedToolRunner(outputs: [
            "--fastaout_notmerged_fwd": ">0\n\(r1Of0)\n>1\n\(r1Of1)\n", "--fastaout_notmerged_rev": ">0\n\(r2Of0)\n>1\n\(r2Of1)\n",
        ])
        let stage = AmpliconMergePairsStage(allowStagger: true, unmerged: .join, joinSpacer: 10, minUnitLength: 32)
        try await stage.run(&state, context: AmpliconStageContext(scratch: folder, threads: 1, toolRunner: runner))
        let argv = try XCTUnwrap(runner.argvs.first)
        let forward = try XCTUnwrap(argv.firstIndex(of: "--fastq_mergepairs")), reverse = try XCTUnwrap(argv.firstIndex(of: "--reverse"))
        XCTAssertNotEqual(argv[forward + 1], argv[reverse + 1], "vsearch reads R1 and R2 from two files")
        let records = try AmpliconSequenceFile.read(try XCTUnwrap(state.clusteringCopy))
        XCTAssertEqual(records.map(\.label), ["0", "1"])
    }

    /// Repeated ONT read IDs are refused with words about the repeated ID, not about mixed pairs (L2 continuation, S3).
    func testRepeatedSingleReadIDsAreRefusedAsRepeats() throws {
        let reads = folder.appendingPathComponent("reads.fastq")
        let sequence = String(repeating: "ACGT", count: 20)
        try AmpliconFixtures.writeFASTQ([("read7", sequence, nil), ("read7", sequence, nil), ("read8", sequence, nil),
                                         ("read9", sequence, nil)], to: reads)
        XCTAssertThrowsError(try AmpliconUnitReader(reads: .single(reads)).scan(copiesTo: nil)) { error in
            let words = (error as? AmpliconInputRefusal)?.message ?? "\(error)"
            XCTAssertTrue(words.contains("read7") && words.contains("more than once"), words)
            XCTAssertFalse(words.contains("mixes pairs"), words)
        }
    }

    /// SF1 of reviews/L1b.md: the mates of an interleaved Illumina pair share the bare read ID, so a missing mate keeps
    /// the mate words and never reads as a repeated ID.
    func testAnInterleavedIlluminaFileWithAMissingMateKeepsItsOwnWords() throws {
        let reads = folder.appendingPathComponent("interleaved.fastq")
        let sequence = String(repeating: "ACGT", count: 20)
        try AmpliconFixtures.writeFASTQ([("A2SIM:1:HSIMF1B:1:1101:9000:0 1:N:0:ATCACG", sequence, nil),
                                         ("A2SIM:1:HSIMF1B:1:1101:9000:0 2:N:0:ATCACG", sequence, nil),
                                         ("A2SIM:1:HSIMF1B:1:1101:9000:1 1:N:0:ATCACG", sequence, nil)], to: reads)
        XCTAssertThrowsError(try AmpliconUnitReader(reads: .single(reads)).scan(copiesTo: nil)) { error in
            let words = (error as? AmpliconInputRefusal)?.message ?? "\(error)"
            XCTAssertTrue(words.contains("has no mate after it"), words)
            XCTAssertFalse(words.contains("more than once"), words)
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
