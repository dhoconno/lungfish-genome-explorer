// FastqIngestCheckSIGTERMTests.swift - A SIGTERM during the input check of `fastq ingest` is a cancel
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero lane W4-6, INGEST-CHECK-SIGTERM-EXIT. `FastqIngestRun.run()` read the inputs before its `do`, so a SIGTERM that
// killed the check's own read of a pair (the app signals the leaf and its tree together) ended the run with the check's error,
// "Validation failed" with exit 3, and no `cancelled` record. The check now sits inside the `do`, where the cancel mapping of the
// rest of the run applies to it. The pins give the run a check that throws and the `signalled` flag that the command's own
// SIGTERM scope passes, so no tool runs and no signal is sent. The built command's SIGTERM is pinned in `FastqIngestSIGTERMTests`.

import Foundation
import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow
@testable import LungfishCLI

final class FastqIngestCheckSIGTERMTests: XCTestCase {

    var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "ingest-check-sigterm").resolvingSymlinksInPath()
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    /// The run `fastq ingest` makes for `input`, with `signalled` standing for the flag of the command's SIGTERM scope.
    func ingestRun(input: URL, signalled: @escaping @Sendable () -> Bool) throws -> FastqIngestRun {
        let command = try FastqIngestSubcommand.parse([input.path, "--binning", "none", "--skip-clumpify"])
        let urls = command.inputURLs()
        return FastqIngestRun(
            inputs: urls,
            options: command.runOptions(),
            command: command.replayArgv(),
            parameters: command.provenanceParameters(inputs: urls),
            defaults: FastqIngestSubcommand.provenanceDefaults,
            events: CLIEventEmitter(enabled: false, emit: { _ in }),
            clock: ProvenanceRunClock(),
            signalled: signalled
        )
    }

    /// The defect. The check refuses the input, and the command was sent SIGTERM, so the run is a cancel. The command turns
    /// a `CancellationError` into the cancel words and exit 125, and writes the `cancelled` record.
    func testASIGTERMDuringTheInputCheckIsACancel() async throws {
        let missing = root.appendingPathComponent("SRR1_1.fastq")
        let run = try ingestRun(input: missing, signalled: { true })
        do {
            _ = try await run.run()
            XCTFail("the check refuses an input that is not there")
        } catch is CancellationError {
            // A cancel, as the rest of the run ends when the command was sent SIGTERM.
        } catch {
            XCTFail("A SIGTERM during the input check is a cancel, and the run threw \(error)")
        }
    }

    /// Guard. A check that refuses the input with no SIGTERM stays a failure, with the check's own words.
    func testACheckThatFailsWithNoSIGTERMStaysAFailure() async throws {
        let missing = root.appendingPathComponent("SRR1_1.fastq")
        let run = try ingestRun(input: missing, signalled: { false })
        do {
            _ = try await run.run()
            XCTFail("the check refuses an input that is not there")
        } catch let error as CLIError {
            XCTAssertEqual(error.errorDescription, "Input file not found: \(missing.path)")
        } catch {
            XCTFail("A check that fails with no SIGTERM keeps its own error, and the run threw \(error)")
        }
    }
}
