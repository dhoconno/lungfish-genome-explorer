// FastqToolStopWordsTests.swift - scrub-human and deacon-ribo say which step stopped and quote one line of the tool
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishWorkflow

/// Lane X10-1, row FASTQ-SCRUB-RIBO-STDERR-WORDS. `fastq scrub-human` and `fastq deacon-ribo` failed with the whole
/// standard error of the tool as their words, which for a Java tool is a command line and a stack trace. The words now say
/// which step stopped and quote the one line of the message that says why, as `fastq interleave` does since lane W4-5, and
/// the last lines of the message go to standard error ahead of them, which an app run keeps in its log. The two commands
/// share one function. The stand-in texts are what `reformat.sh` (BBTools 40.02) and `deacon filter` wrote when run by hand
/// on an input and an index that do not exist, with the paths shortened.
final class FastqToolStopWordsTests: XCTestCase {
    private static let reformatStderr = """
    java -ea   -Xmx300m -Xms300m -cp /conda/envs/bbtools/opt/bbmap-40.02-0/current/ jgi.ReformatReads in1=/t/R1.fastq in2=/t/R2.fastq out=/t/o.fastq interleaved=t
    Executing jgi.ReformatReads [in1=/t/R1.fastq, in2=/t/R2.fastq, out=/t/o.fastq, interleaved=t]

    Set INTERLEAVED to true
    Reset INTERLEAVED to false because paired input files were specified.
    Exception in thread "main" java.lang.RuntimeException: Can't read file '/t/R1.fastq'
    \tat shared.Tools.testInputFiles(Tools.java:298)
    \tat jgi.ReformatReads.<init>(ReformatReads.java:399)
    \tat jgi.ReformatReads.main(ReformatReads.java:58)
    """

    private static let deaconStderr = """
    Error: Failed to run filter command

    Caused by:
        Index file does not exist: /t/no-such.idx
    """

    private static let reformatWords = "Exception in thread \"main\" java.lang.RuntimeException: Can't read file '/t/R1.fastq'"

    private func failure(
        step: String, tool: String, stderr: String
    ) async throws -> (reason: String, log: String) {
        let captured = try await StandardErrorCapture.run {
            FastqDeaconRiboSubcommand.toolFailure(step: step, tool: tool, stderr: stderr)
        }
        guard case let .conversionFailed(reason) = captured.value else {
            XCTFail("expected a conversion failure, got \(captured.value)")
            return ("", captured.standardError)
        }
        return (reason, captured.standardError)
    }

    func testAJavaTraceIsQuotedAsOneLineAndItsMessageGoesToStandardError() async throws {
        let (reason, log) = try await failure(
            step: "Joining the filtered mates into one file", tool: "BBTools reformat", stderr: Self.reformatStderr
        )

        XCTAssertEqual(
            reason,
            "Joining the filtered mates into one file stopped before it finished. BBTools reformat said \"\(Self.reformatWords)\"."
        )
        XCTAssertFalse(reason.contains("jgi.ReformatReads"), "the command line of the tool is not the words")
        XCTAssertTrue(log.hasPrefix("BBTools reformat said, last lines:\n"), log)
        XCTAssertTrue(log.contains("Reset INTERLEAVED to false because paired input files were specified.\n"), log)
        XCTAssertFalse(log.contains("at shared.Tools"), "stack frames stay out of the log")
    }

    func testACauseChainIsQuotedByItsRootCause() async throws {
        let (reason, log) = try await failure(step: "The ribosomal RNA filter", tool: "Deacon", stderr: Self.deaconStderr)

        XCTAssertEqual(
            reason,
            "The ribosomal RNA filter stopped before it finished. Deacon said \"Index file does not exist: /t/no-such.idx\"."
        )
        XCTAssertTrue(log.contains("Error: Failed to run filter command\n"), "the whole message is in the log: \(log)")
    }

    func testAnEmptyMessageQuotesNothingAndWritesNothing() async throws {
        let (reason, log) = try await failure(step: "The human read filter", tool: "Deacon", stderr: " \n\n")

        XCTAssertEqual(reason, "The human read filter stopped before it finished.")
        XCTAssertEqual(log, "")
    }

    func testTheLogHoldsTheLastTwentyLinesEachCutAtFourHundredCharacters() async throws {
        let stderr = (1...30).map { "line \($0)" }.joined(separator: "\n") + "\n" + String(repeating: "x", count: 500)
        let (_, log) = try await failure(step: "Decompressing the input", tool: "pigz", stderr: stderr)

        let lines = log.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.first, "pigz said, last lines:")
        XCTAssertEqual(lines.count, 21, "the heading and twenty lines")
        XCTAssertEqual(lines[1], "line 12")
        XCTAssertEqual(lines.last, String(repeating: "x", count: 400))
    }

    // MARK: - The steps of scrub-human, with a stand-in for the tool that stops

    /// A managed home whose `tool` writes `stderr` and exits 1, and the runner that reads it.
    private func stoppingTool(
        _ tool: String, environment: String? = nil, stderr: String
    ) throws -> (standIn: ManagedTestStandIn, runner: NativeToolRunner) {
        let standIn = try ManagedTestStandIn(prefix: "scrub-tool-stop")
        let text = standIn.home.appendingPathComponent("stderr.txt")
        try stderr.write(to: text, atomically: true, encoding: .utf8)
        try standIn.install(tool, environment: environment, script: "#!/bin/sh\n/bin/cat '\(text.path)' >&2\nexit 1\n")
        return (standIn, NativeToolRunner(toolsDirectory: nil, homeDirectory: standIn.home, appIdentity: .preview))
    }

    /// The join step, `FastqScrubHumanSubcommand.swift:448` at the base, where `reformat.sh` stops.
    func testScrubHumanJoinStepStopsWithTheShortWordsAndKeepsTheMessageInTheLog() async throws {
        let (standIn, runner) = try stoppingTool("reformat.sh", environment: "bbtools", stderr: Self.reformatStderr)
        defer { standIn.remove() }
        let reads = standIn.home.appendingPathComponent("reads.fastq")

        let captured = try await StandardErrorCapture.run { () async throws -> String in
            do {
                _ = try await FastqScrubHumanSubcommand.interleaveFASTQ(
                    inputR1: reads, inputR2: reads, outputFASTQ: standIn.home.appendingPathComponent("out.fastq"), runner: runner
                )
                return "the step did not stop"
            } catch CLIError.conversionFailed(let reason) {
                return reason
            }
        }

        XCTAssertEqual(
            captured.value,
            "Joining the filtered mates into one file stopped before it finished. BBTools reformat said \"\(Self.reformatWords)\"."
        )
        XCTAssertTrue(captured.standardError.hasPrefix("BBTools reformat said, last lines:\n"), captured.standardError)
    }

    /// The filter step, `:484` at the base, where Deacon stops.
    func testScrubHumanFilterStepStopsWithTheShortWordsAndKeepsTheMessageInTheLog() async throws {
        let (standIn, runner) = try stoppingTool("deacon", stderr: Self.deaconStderr)
        defer { standIn.remove() }
        let reads = standIn.home.appendingPathComponent("reads.fastq")

        let captured = try await StandardErrorCapture.run { () async throws -> String in
            do {
                _ = try await FastqScrubHumanSubcommand.runDeaconFilter(
                    inputFASTQ: reads, outputFASTQ: standIn.home.appendingPathComponent("out.fastq"),
                    databasePath: standIn.home.appendingPathComponent("no-such.idx"), threads: 1, runner: runner
                )
                return "the step did not stop"
            } catch CLIError.conversionFailed(let reason) {
                return reason
            }
        }

        XCTAssertEqual(
            captured.value,
            "The human read filter stopped before it finished. Deacon said \"Index file does not exist: /t/no-such.idx\"."
        )
        XCTAssertTrue(captured.standardError.contains("Error: Failed to run filter command\n"), captured.standardError)
    }
}
