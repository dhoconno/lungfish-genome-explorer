// BundleCreateFallbackWarningTests.swift - bundle create says when it fell back to the basic builder
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

/// Lane W1-1, row BUNDLE-CREATE-FALLBACK-EXITS-0. With no tools found, `bundle create` builds by basic file
/// copying, and with `--quiet` or `--format json` it said nothing, so a bundle with no annotation database
/// looked like a full build. The warning now goes to standard error in every mode and into the JSON result.
/// A tool runner over an empty home stands in for a machine with no tools.
final class BundleCreateFallbackWarningTests: XCTestCase {
    private static let warningWords = "The bundle was built by plain file copying, with no format conversion and no "
        + "annotation database, because bgzip and samtools could not be found. Check that the app's managed tools "
        + "are installed, then create the bundle again."

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BundleCreateFallbackWarningTests-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    func testJSONResultAndStandardErrorCarryTheFallbackWarning() async throws {
        let output = try await runCreate(extraArguments: ["--format", "json"])

        let result = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(output.standardOutput.utf8)) as? [String: String],
            output.standardOutput
        )
        XCTAssertEqual(result["warning"], Self.warningWords)
        XCTAssertEqual(result["name"], "Fallback Bundle")
        XCTAssertTrue(output.standardError.contains("warning: \(Self.warningWords)\n"), output.standardError)
    }

    /// X10-1, row BUNDLE-CREATE-FALLBACK-RECORD-SILENT. The record said `completed` and no more, so a later reader of the
    /// bundle was not told that it has no annotation database. The step of `bundle create` keeps the standard error the
    /// run wrote, which is the warning.
    func testTheRecordOfTheFallbackBuildCarriesTheWarning() async throws {
        let output = try await runCreate(extraArguments: ["--format", "json"])
        let result = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(output.standardOutput.utf8)) as? [String: String],
            output.standardOutput
        )
        let bundleURL = URL(fileURLWithPath: try XCTUnwrap(result["path"]))

        let envelope = try XCTUnwrap(ProvenanceEnvelopeReader.load(from: bundleURL))
        let create = try XCTUnwrap(envelope.steps.first { $0.toolName == "lungfish bundle create" })
        XCTAssertEqual(create.stderr, "warning: \(Self.warningWords)", "the step keeps what the run wrote on standard error")
    }

    func testQuietTextRunWritesTheFallbackWarningToStandardError() async throws {
        let output = try await runCreate(extraArguments: ["--quiet"])

        XCTAssertTrue(output.standardError.contains("warning: \(Self.warningWords)\n"), output.standardError)
    }

    private func runCreate(extraArguments: [String]) async throws -> (standardOutput: String, standardError: String) {
        let fastaURL = root.appendingPathComponent("genome.fa")
        try ">chr1\nACGTACGTACGT\n".write(to: fastaURL, atomically: true, encoding: .utf8)
        let emptyHome = root.appendingPathComponent("home", isDirectory: true)
        try FileManager.default.createDirectory(at: emptyHome, withIntermediateDirectories: true)
        let runner = NativeToolRunner(toolsDirectory: nil, homeDirectory: emptyHome, appIdentity: .preview)
        let command = try BundleCreateSubcommand.parse([
            "--fasta", fastaURL.path,
            "--name", "Fallback Bundle",
            "--output-dir", root.path,
        ] + extraArguments)
        return try await capturingOutput {
            try await BundleCreateSubcommand.$toolRunner.withValue(runner) {
                try await command.run()
            }
        }
    }

    /// Runs `operation` with standard output and standard error written to files, and returns what each received.
    private func capturingOutput(
        _ operation: () async throws -> Void
    ) async throws -> (standardOutput: String, standardError: String) {
        let outURL = root.appendingPathComponent("stdout.txt")
        let errURL = root.appendingPathComponent("stderr.txt")
        FileManager.default.createFile(atPath: outURL.path, contents: nil)
        FileManager.default.createFile(atPath: errURL.path, contents: nil)
        let outFile = try FileHandle(forWritingTo: outURL)
        let errFile = try FileHandle(forWritingTo: errURL)
        fflush(stdout)
        fflush(stderr)
        let savedOut = dup(STDOUT_FILENO)
        let savedErr = dup(STDERR_FILENO)
        dup2(outFile.fileDescriptor, STDOUT_FILENO)
        dup2(errFile.fileDescriptor, STDERR_FILENO)
        var thrown: Error?
        do {
            try await operation()
        } catch {
            thrown = error
        }
        fflush(stdout)
        fflush(stderr)
        dup2(savedOut, STDOUT_FILENO)
        dup2(savedErr, STDERR_FILENO)
        close(savedOut)
        close(savedErr)
        try outFile.close()
        try errFile.close()
        if let thrown {
            throw thrown
        }
        return (
            try String(contentsOf: outURL, encoding: .utf8),
            try String(contentsOf: errURL, encoding: .utf8)
        )
    }
}
