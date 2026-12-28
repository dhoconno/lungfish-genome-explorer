// ImportNvdCancellationRecordTests.swift - Recording an early NVD cancellation
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishIO
import LungfishWorkflow
import XCTest
@testable import LungfishCLI

final class ImportNvdCancellationRecordTests: XCTestCase {
    /// Exercise the real option parser, emitter and cancellation finish. No worker or process signal.
    private func finish(
        _ scratch: ImportStreamCapture.Scratch, output: URL, expected: URL, options: [String]
    ) async throws -> ImportStreamCapture.Output {
        let input = scratch.root.appendingPathComponent("input", isDirectory: true)
        let command = try ImportCommand.NvdSubcommand.parse([input.path, "--output-dir", output.path] + options)
        let requested = URL(fileURLWithPath: try XCTUnwrap(command.outputDir))
        let record = ProjectTempDirectory.findProjectRoot(requested) ?? requested
        guard record.standardizedFileURL.path == expected.standardizedFileURL.path else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let captured = try await ImportStreamCapture.capture(in: scratch) {
            let run = ClassifierResultImportRun(kind: .nvd, globalOptions: command.globalOptions)
            throw await ImportCancellation.finish(
                emitter: run.emitter, command: "import nvd",
                parameters: ["input": .file(input), "outputDirectory": .file(requested)],
                recordDirectory: record, startedAt: Date()
            )
        }
        XCTAssertEqual((captured.thrown as? ExitCode)?.rawValue, 125)
        return captured
    }

    func testMissingStandaloneDirectoryReportsLostCancellationRecordWithoutCreatingIt() async throws {
        let warning = "The import was cancelled, but its record could not be saved."
        let modes: [[String]] = [[], ["--quiet"], ["--format", "json", "--quiet"]]
        for options in modes {
            let scratch = try ImportStreamCapture.Scratch()
            defer { scratch.remove() }
            let missing = scratch.root.appendingPathComponent("not-created", isDirectory: true)
            let result = try await finish(scratch, output: missing, expected: missing, options: options)
            XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
            XCTAssertNil(ProvenanceRecorder.loadEnvelope(from: scratch.root))
            if options.contains("--format") {
                let events = try result.standardOutput.map { line in
                    try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], line)
                }
                let names = try events.map { try XCTUnwrap($0["event"] as? String) }
                XCTAssertEqual(names, ["start", "log", "failed"])
                let log = try XCTUnwrap(events.first { $0["event"] as? String == "log" })
                XCTAssertEqual(log["level"] as? String, "warning")
                XCTAssertEqual(log["message"] as? String, warning)
                XCTAssertEqual(events.last?["error"] as? String, ImportCancellation.message)
            } else {
                let warnings = options.isEmpty ? ["Warning: " + warning] : []
                XCTAssertEqual(result.standardError, warnings + ["Error: " + ImportCancellation.message])
                XCTAssertTrue(result.standardOutput.isEmpty)
            }
        }
    }

    func testExistingOutputOrEnclosingProjectCanRecordBeforeStaging() async throws {
        for inProject in [false, true] {
            let scratch = try ImportStreamCapture.Scratch()
            defer { scratch.remove() }
            let root = scratch.root.appendingPathComponent(inProject ? "P.lungfish" : "plain", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            let output = inProject ? root.appendingPathComponent("Analyses", isDirectory: true) : root
            let result = try await finish(scratch, output: output, expected: root, options: [])
            XCTAssertEqual(result.standardError, ["Error: " + ImportCancellation.message])
            let saved = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(from: root))
            XCTAssertEqual(saved.workflowName, "lungfish import nvd")
            XCTAssertEqual(saved.status, .cancelled)
            XCTAssertEqual(saved.exitStatus, 125)
            XCTAssertTrue(saved.outputs.isEmpty)
            if inProject { XCTAssertFalse(FileManager.default.fileExists(atPath: output.path)) }
        }
    }
}
