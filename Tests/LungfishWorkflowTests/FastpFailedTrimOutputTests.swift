// FastpFailedTrimOutputTests.swift - a failed or cancelled fastp trim leaves no file at the output path
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row FASTP-FAILED-TRIM-PARTIAL-OUTPUT (backlog zero X3-4, probe PR-13 row 2). A single-read trim hands fastp the
// person's output path, so a fastp that wrote part of its output and then failed, or was killed, left a partial FASTQ
// there with no record beside it. The CLI showed the error, but the file stayed and looked like a result. The runner
// now removes what it began to write when the trim does not finish, and removes nothing it never wrote.

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class FastpFailedTrimOutputTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fastp-failed-output-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private static let partialRecord = "@partial\nACGTACGT\n+\nIIIIIIII\n"

    /// A stand-in fastp that writes part of the file named by -o, then does what `ending` says.
    private static func partialWriter(
        ending: @escaping @Sendable () throws -> NativeToolResult
    ) -> FastpPairedRunner.Executor {
        { _, arguments in
            if let flag = arguments.firstIndex(of: "-o"), flag + 1 < arguments.count {
                try partialRecord.write(toFile: arguments[flag + 1], atomically: false, encoding: .utf8)
            }
            return try ending()
        }
    }

    private func run(
        _ input: URL, output: URL, plan: FastpReadLayoutPlan, execute: @escaping FastpPairedRunner.Executor
    ) async throws -> FastpPairedRunOutcome {
        try await FastpPairedRunner.run(
            inputURL: input, outputPath: output.path, plan: plan, options: ["-w", "1"], detectPairedAdapters: false,
            failureLabel: "fastp quality trim", stepNamePrefix: "lungfish fastq quality-trim", execute: execute
        )
    }

    private func writeReads(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try "@r1\nACGTACGTAC\n+\nIIIIIIIIII\n@r2\nTTGGCCAATT\n+\nIIIIIIIIII\n".write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func testAFastpThatWritesPartOfItsOutputAndExitsOneLeavesNothingAtTheOutputPath() async throws {
        let input = try writeReads("reads.fastq")
        let output = root.appendingPathComponent("trimmed.fastq")
        let failing = Self.partialWriter {
            NativeToolResult(exitCode: 1, stdout: "", stderr: "fastp: no space left on device", arguments: ["fastp"])
        }

        do {
            _ = try await run(input, output: output, plan: .singleEnd, execute: failing)
            XCTFail("a fastp that exits 1 must fail the trim")
        } catch let error as FastpPairedRunError {
            XCTAssertTrue(error.message.contains("no space left on device"), error.message)
        }
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: output.path),
            "a failed trim leaves no partial FASTQ at the person's output path"
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: input.path), "the person's input stays")
    }

    func testACancelledTrimLeavesNothingAtTheOutputPath() async throws {
        let input = try writeReads("reads.fastq")
        let output = root.appendingPathComponent("trimmed.fastq")
        let cancelled = Self.partialWriter { throw CancellationError() }

        do {
            _ = try await run(input, output: output, plan: .singleEnd, execute: cancelled)
            XCTFail("a cancelled trim must not return an outcome")
        } catch is CancellationError {
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path), "a killed trim leaves no partial FASTQ")
    }

    /// The paired route writes the person's output only after fastp has finished, so a fastp that fails there never
    /// touched it, and a file the person already had at that path (the CLI's --force) is not removed.
    func testAFailedPairedTrimKeepsAFileItNeverWrote() async throws {
        let input = root.appendingPathComponent("pairs.fastq")
        try InterleavedFASTQFixture.write(pairCount: 6, naming: .casava, to: input)
        let output = root.appendingPathComponent("trimmed.fastq")
        try "an earlier result\n".write(to: output, atomically: true, encoding: .utf8)
        let failing: FastpPairedRunner.Executor = { _, _ in
            NativeToolResult(exitCode: 1, stdout: "", stderr: "fastp: invalid option", arguments: ["fastp"])
        }

        do {
            _ = try await run(input, output: output, plan: .interleaved(pairs: 6), execute: failing)
            XCTFail("a fastp that exits 1 must fail the trim")
        } catch is FastpPairedRunError {
        }
        XCTAssertEqual(try String(contentsOf: output, encoding: .utf8), "an earlier result\n")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix(".fastp-pairs-") }
        XCTAssertEqual(leftovers, [], "the scratch folder goes too")
    }

    /// A file the person already had at the output path (the CLI's --force) is not this run's to remove. A single-end fastp
    /// that fails before it opens its output left it at the base, and the lane's cleanup must leave it too.
    func testAFailedSingleEndTrimKeepsAnOutputThePersonAlreadyHad() async throws {
        let input = try writeReads("reads.fastq")
        let output = root.appendingPathComponent("trimmed.fastq")
        try "an earlier result\n".write(to: output, atomically: true, encoding: .utf8)
        let failing: FastpPairedRunner.Executor = { _, _ in
            NativeToolResult(exitCode: 1, stdout: "", stderr: "fastp: invalid option", arguments: ["fastp"])
        }

        do {
            _ = try await run(input, output: output, plan: .singleEnd, execute: failing)
            XCTFail("a fastp that exits 1 must fail the trim")
        } catch is FastpPairedRunError {
        }
        XCTAssertEqual(try String(contentsOf: output, encoding: .utf8), "an earlier result\n")
    }
}
