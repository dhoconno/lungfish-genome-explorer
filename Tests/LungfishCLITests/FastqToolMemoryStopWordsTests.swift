// FastqToolMemoryStopWordsTests.swift - A scrub-human or deacon-ribo step the Mac stopped for memory says so
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
import LungfishCore
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishWorkflow

/// Lane W3C-5, row DEACON-RIBO-STOP-NO-REASON. A step of `fastq scrub-human` or `fastq deacon-ribo` whose tool ended by
/// exit 137 or SIGKILL with nothing on standard error read "<step> stopped before it finished." and gave no reason. The
/// shared `toolFailure` took the standard error only. It now takes the exit code too, and when the message has no line and
/// the end is a memory stop, the words say so in the words of `ToolProcessMemoryStop` and give its next step.
final class FastqToolMemoryStopWordsTests: XCTestCase {
    private static let memoryWords = "Deacon stopped before it finished, most likely because the Mac ran out of memory."

    /// The filter step of `fastq scrub-human` (`FastqScrubHumanSubcommand.runDeaconFilter`), with a stand-in `deacon` that
    /// runs `script`, and the reason of the failure it throws.
    private func filterStepReason(script: String) async throws -> String {
        let standIn = try ManagedTestStandIn(prefix: "scrub-memory-stop")
        defer { standIn.remove() }
        try standIn.install("deacon", environment: nil, script: script)
        let runner = NativeToolRunner(toolsDirectory: nil, homeDirectory: standIn.home, appIdentity: .preview)
        do {
            _ = try await FastqScrubHumanSubcommand.runDeaconFilter(
                inputFASTQ: standIn.home.appendingPathComponent("reads.fastq"),
                outputFASTQ: standIn.home.appendingPathComponent("out.fastq"),
                databasePath: standIn.home.appendingPathComponent("no-such.idx"), threads: 1, runner: runner
            )
            return "the step did not stop"
        } catch CLIError.conversionFailed(let reason) {
            return reason
        }
    }

    func testAFilterStepThatExits137WithNoMessageSaysTheMacRanOutOfMemory() async throws {
        let reason = try await filterStepReason(script: "#!/bin/sh\nexit 137\n")

        XCTAssertTrue(
            reason.hasPrefix("The human read filter stopped before it finished. \(Self.memoryWords)"), reason
        )
        XCTAssertTrue(reason.hasSuffix(ToolProcessMemoryStop.defaultNextStep), reason)
    }

    func testAFilterStepEndedBySIGKILLWithNoMessageSaysTheMacRanOutOfMemory() async throws {
        let reason = try await filterStepReason(script: "#!/bin/sh\nkill -KILL $$\n")

        XCTAssertTrue(
            reason.hasPrefix("The human read filter stopped before it finished. \(Self.memoryWords)"), reason
        )
        XCTAssertTrue(reason.hasSuffix(ToolProcessMemoryStop.defaultNextStep), reason)
    }

    /// The shared function itself, as the four deacon-ribo steps call it.
    func testToolFailureWithExit137AndNoMessageGivesTheMemoryReason() {
        guard case let .conversionFailed(reason) = FastqDeaconRiboSubcommand.toolFailure(
            step: "The ribosomal RNA filter", tool: "Deacon", stderr: "", exitCode: 137
        ) else {
            return XCTFail("expected a conversion failure")
        }

        XCTAssertTrue(reason.hasPrefix("The ribosomal RNA filter stopped before it finished. \(Self.memoryWords)"), reason)
        XCTAssertTrue(reason.hasSuffix(ToolProcessMemoryStop.defaultNextStep), reason)
    }

    /// Any other end with no message keeps the bare words, since nothing says why it stopped.
    func testAFilterStepThatExits1WithNoMessageKeepsTheBareWords() async throws {
        let reason = try await filterStepReason(script: "#!/bin/sh\nexit 1\n")

        XCTAssertEqual(reason, "The human read filter stopped before it finished.")
    }
}
