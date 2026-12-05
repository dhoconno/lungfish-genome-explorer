// WorkflowRunMissingOutputRecordTests.swift - A local run whose engine exits 0 without an expected output is recorded failed
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero wave 3, lane W3A-7, row WORKFLOW-RUN-RECORD-COMPLETED-WITHOUT-OUTPUT (review X1-11, R3).

import Foundation
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishWorkflow
import XCTest

/// When the engine exits 0 but an `--expected-output` was not written, `lungfish-cli workflow run` exits non-zero. The
/// run bundle's `manifest.json` and `.lungfish-provenance.json` must then read failed, not completed, and give the reason.
final class WorkflowRunMissingOutputRecordTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "workflow-run-missing-output")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    func testARunThatExitsZeroWithAMissingExpectedOutputIsRecordedFailed() async throws {
        let workflow = root.appendingPathComponent("main.nf")
        try "workflow {\n}\n".write(to: workflow, atomically: true, encoding: .utf8)
        let results = root.appendingPathComponent("results", isDirectory: true)
        // The stand-in engine makes the results folder and exits 0, but never writes this file.
        let expected = results.appendingPathComponent("result.txt")
        // A second expected output that does exist. A failed run gives no output a completed sidecar.
        let present = root.appendingPathComponent("present.txt")
        try "kept\n".write(to: present, atomically: true, encoding: .utf8)
        let bundle = root.appendingPathComponent("local.lungfishrun", isDirectory: true)
        let arguments = [
            workflow.path,
            "--results-dir", results.path,
            "--expected-output", present.path,
            "--expected-output", expected.path,
            "--bundle-path", bundle.path,
            "--quiet",
        ]

        var thrown: Error?
        do {
            try await RunSubcommand.parse(arguments).run(localRunner: LocalWorkflowStandInRunner(results: results))
        } catch {
            thrown = error
        }

        // The CLI's outcome is today's: the missing-output error, which exits 4.
        let cliError = try XCTUnwrap(thrown as? CLIError, "\(String(describing: thrown))")
        XCTAssertEqual(cliError.exitCode, .outputError)
        let reason = try XCTUnwrap(cliError.errorDescription)
        XCTAssertTrue(reason.contains("Expected workflow output was not created"), reason)

        // The run bundle says failed. The exit code stays the engine's own.
        let manifest = try LocalWorkflowRunBundleStore.read(from: bundle)
        XCTAssertEqual(manifest.executionStatus, .failed)
        XCTAssertEqual(manifest.exitCode, 0)
        XCTAssertEqual(manifest.statusHistory.last?.status, .failed)
        let envelope = try XCTUnwrap(try ProvenanceEnvelopeReader.loadCanonical(from: bundle))
        XCTAssertEqual(envelope.status, .failed)

        // The reason is in the log the manifest names, and no sidecar claims the missing output.
        let stderrLog = try String(contentsOf: bundle.appendingPathComponent("logs/stderr.log"), encoding: .utf8)
        XCTAssertTrue(stderrLog.contains("Expected workflow output was not created"), stderrLog)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ProvenanceRecorder.fileSidecarURL(for: expected).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: ProvenanceRecorder.fileSidecarURL(for: present).path))
    }
}
