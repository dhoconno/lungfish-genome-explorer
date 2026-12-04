// NFCoreRunFailureRecordCLITests.swift - Every failure after an nf-core run starts leaves a failed record and words with a next step (X4-5)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishIO
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishWorkflow
import XCTest

final class NFCoreRunFailureRecordCLITests: XCTestCase {
    private var root: URL!
    private var previousTMPDIR: String?

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("nfcore-run-failure-record-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // The CLI standardizes every path it records (/var -> /private/var).
        root = root.resolvingSymlinksInPath()
        previousTMPDIR = ProcessInfo.processInfo.environment["TMPDIR"]
    }

    override func tearDownWithError() throws {
        if let previousTMPDIR { setenv("TMPDIR", previousTMPDIR, 1) } else { unsetenv("TMPDIR") }
        try? FileManager.default.removeItem(at: root)
    }

    /// A stand-in engine. It runs `whileWaiting` while the run waits for Docker, which is after the run checked its
    /// inputs and before it marks the bundle running. It counts the launches of Nextflow.
    private final class StandInRunner: NFCoreWorkflowProcessRunning, @unchecked Sendable {
        private let whileWaiting: () throws -> Void
        private(set) var launches = 0

        init(whileWaiting: @escaping () throws -> Void = {}) {
            self.whileWaiting = whileWaiting
        }

        func waitForDocker(profile: String, progress: (@Sendable (Double, String) -> Void)?) async throws {
            try whileWaiting()
        }

        func runNextflow(_ launch: NFCoreWorkflowLaunch) async throws -> NFCoreWorkflowProcessResult {
            launches += 1
            return NFCoreWorkflowProcessResult(exitCode: 0, standardOutput: "", standardError: "")
        }
    }

    private func command(input: URL, runBundleURL: URL) throws -> RunSubcommand {
        let results = root.appendingPathComponent("results", isDirectory: true)
        return try RunSubcommand.parse([
            "nf-core/viralrecon",
            "--executor", "docker",
            "--input", input.path,
            "--results-dir", results.path,
            "--expected-output", results.path,
            "--bundle-path", runBundleURL.path,
            "--version", "3.0.0",
            "--param", "protocol=amplicon",
            "--quiet",
        ])
    }

    private func runCommand(input: URL, runBundleURL: URL, runner: StandInRunner) async -> Error? {
        do {
            try await command(input: input, runBundleURL: runBundleURL).run(nfCoreRunner: runner)
            return nil
        } catch {
            return error
        }
    }

    /// Three reads whose names pair with no other, so the run keeps the row single-end and splits nothing.
    private func writeSingleEndFASTQ(named name: String) throws -> URL {
        let url = root.appendingPathComponent("\(name).fastq")
        let records = (1...3).map { "@read\($0)\nACGTACGTAC\n+\nIIIIIIIIII\n" }.joined()
        try records.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func writeSheet(named name: String = "samplesheet.csv", in folder: URL? = nil, row: String) throws -> URL {
        let directory = folder ?? root!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let sheet = directory.appendingPathComponent(name)
        try "sample,fastq_1,fastq_2\n\(row)\n".write(to: sheet, atomically: true, encoding: .utf8)
        return sheet
    }

    private func makeProject(named name: String) throws -> URL {
        let project = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        return project
    }

    private func gzipInPlace(_ url: URL) throws -> URL {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        process.arguments = ["-f", url.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return URL(fileURLWithPath: url.path + ".gz")
    }

    /// One gzip interleaved FASTQ file whose metadata names the platform, as an import leaves it. A samplesheet row
    /// that names it alone is split into R1 and R2 inside the run.
    private func writeInterleavedIlluminaFile(named name: String, pairCount: Int) throws -> URL {
        let bundle = try InterleavedFASTQFixture.writeBundle(named: name, in: root, pairCount: pairCount, naming: .casava)
        var metadata = try XCTUnwrap(FASTQMetadataStore.load(for: bundle.fastqURL))
        metadata.sequencingPlatform = .illumina
        let compressed = try gzipInPlace(bundle.fastqURL)
        try? FileManager.default.removeItem(at: FASTQMetadataStore.metadataURL(for: bundle.fastqURL))
        FASTQMetadataStore.save(metadata, for: compressed)
        return compressed
    }

    /// What a run that stopped before Nextflow started leaves in its bundle and says to the person who ran it. The
    /// bundle's record is checked first, since a bundle that still reads running is the fault of the row.
    private func assertStoppedBeforeLaunch(
        _ error: Error?,
        runBundleURL: URL,
        runner: StandInRunner,
        cause: String? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        XCTAssertNotNil(error, "the run was expected to stop", file: file, line: line)
        XCTAssertEqual(runner.launches, 0, "Nextflow never started", file: file, line: line)
        let manifest = try NFCoreRunBundleStore.read(from: runBundleURL)
        XCTAssertEqual(
            manifest.executionStatus, .failed, "a run that never launched must not read running", file: file, line: line)
        XCTAssertNotNil(manifest.completedAt, "the failed record has an end", file: file, line: line)
        XCTAssertEqual(manifest.exitCode, 1, "the failed record carries an exit code", file: file, line: line)
        XCTAssertEqual(
            manifest.stderrLogPath, "logs/stderr.log", "the failed manifest names the log that holds the error",
            file: file, line: line)
        let log = (try? String(contentsOf: runBundleURL.appendingPathComponent("logs/stderr.log"), encoding: .utf8)) ?? ""
        XCTAssertFalse(log.isEmpty, "logs/stderr.log holds the error", file: file, line: line)
        let provenance = try XCTUnwrap(
            ProvenanceEnvelopeReader.loadCanonical(from: runBundleURL), "no provenance for the failed run",
            file: file, line: line)
        XCTAssertEqual(provenance.status, .failed, "the provenance reads failed, as the manifest does", file: file, line: line)

        guard let cliError = error as? CLIError else {
            return XCTFail("the command ends with the CLI's own words, got \(String(describing: error))", file: file, line: line)
        }
        XCTAssertEqual(cliError.exitCode, .workflowError, file: file, line: line)
        let words = cliError.localizedDescription
        XCTAssertTrue(
            words.hasPrefix("Workflow execution failed: The run stopped while it was being set up, before Nextflow started, "
                + "so nothing was launched."),
            words, file: file, line: line)
        XCTAssertTrue(words.contains("Fix the cause below, then run the command again."), words, file: file, line: line)
        XCTAssertTrue(words.contains(runBundleURL.path), "the words say where the failed run is recorded: \(words)", file: file, line: line)
        if let cause {
            XCTAssertTrue(words.contains(cause), "the words keep the cause: \(words)", file: file, line: line)
            XCTAssertTrue(log.contains(cause), "logs/stderr.log keeps the cause: \(log)", file: file, line: line)
        }
    }

    // NFCORE-LATE-ERRORS-NO-FAILED-RECORD (S3). The scratch is made after the run bundle is marked running. A file where
    // the project's temporary folder belongs stops it, and the bundle kept reading running.
    func testScratchThatCannotBeMadeLeavesTheRunBundleFailedAndNotRunning() async throws {
        let project = try makeProject(named: "Project.lungfish")
        try "not a folder".write(to: project.appendingPathComponent(".tmp"), atomically: true, encoding: .utf8)
        let reads = try gzipInPlace(writeSingleEndFASTQ(named: "S1"))
        let sheet = try writeSheet(row: "S1,\(reads.path),")
        let runBundleURL = project.appendingPathComponent("viralrecon.lungfishrun", isDirectory: true)
        let runner = StandInRunner()

        let error = await runCommand(input: sheet, runBundleURL: runBundleURL, runner: runner)

        try assertStoppedBeforeLaunch(error, runBundleURL: runBundleURL, runner: runner)
    }

    // NFCORE-LATE-ERRORS-NO-FAILED-RECORD (S3). A project folder with a space puts the scratch on a path with one, so
    // the work folder goes to the system temp folder. A temp folder with a space of its own cannot hold it, and the
    // run stopped there with the bundle reading running.
    func testWorkFolderThatCannotBeMadeLeavesTheRunBundleFailedAndNotRunning() async throws {
        let project = try makeProject(named: "My Project.lungfish")
        let spacedTemp = try makeProject(named: "temp with space")
        setenv("TMPDIR", spacedTemp.path, 1)
        let reads = try gzipInPlace(writeSingleEndFASTQ(named: "S1"))
        let sheet = try writeSheet(row: "S1,\(reads.path),")
        let runBundleURL = project.appendingPathComponent("viralrecon.lungfishrun", isDirectory: true)
        let runner = StandInRunner()

        let error = await runCommand(input: sheet, runBundleURL: runBundleURL, runner: runner)

        try assertStoppedBeforeLaunch(
            error, runBundleURL: runBundleURL, runner: runner, cause: "the staging directory itself contains whitespace")
    }

    // NFCORE-LATE-ERRORS-NO-FAILED-RECORD (S3). After a read file is split, the run writes the paired samplesheet into
    // the bundle. A write that throws there is after the bundle is marked running and outside every catch. A folder
    // stands where the file belongs, as the stand-in puts it while the run waits for Docker.
    func testPairedSamplesheetThatCannotBeWrittenLeavesTheRunBundleFailedAndNotRunning() async throws {
        let interleaved = try writeInterleavedIlluminaFile(named: "patient", pairCount: 3)
        let sheet = try writeSheet(row: "patient,\(interleaved.path),")
        let runBundleURL = root.appendingPathComponent("viralrecon.lungfishrun", isDirectory: true)
        let pairedSheet = runBundleURL
            .appendingPathComponent("inputs", isDirectory: true)
            .appendingPathComponent(ViralReconReadPairing.pairedSamplesheetFilename, isDirectory: true)
        let runner = StandInRunner {
            try FileManager.default.createDirectory(at: pairedSheet, withIntermediateDirectories: true)
        }

        let error = await runCommand(input: sheet, runBundleURL: runBundleURL, runner: runner)

        try assertStoppedBeforeLaunch(error, runBundleURL: runBundleURL, runner: runner)
    }

    // VIRALRECON-STAGING-RAW-ERROR (S3). The run copies the samplesheet onto a path without a space. A copy that threw
    // recorded the failed run and then ended the command with the file system's own words, with no `Workflow execution
    // failed` prefix and no next step, and the failed manifest named no logs/stderr.log. The samplesheet sits in a folder
    // with a space and is removed while the run waits for Docker.
    func testStagingThatThrowsEndsWithTheCLIsWordsAndNamesItsLog() async throws {
        let reads = try gzipInPlace(writeSingleEndFASTQ(named: "S1"))
        let sheet = try writeSheet(in: root.appendingPathComponent("Sheets 1", isDirectory: true), row: "S1,\(reads.path),")
        let runBundleURL = root.appendingPathComponent("viralrecon.lungfishrun", isDirectory: true)
        let runner = StandInRunner { try FileManager.default.removeItem(at: sheet) }

        let error = await runCommand(input: sheet, runBundleURL: runBundleURL, runner: runner)

        try assertStoppedBeforeLaunch(error, runBundleURL: runBundleURL, runner: runner, cause: "samplesheet.csv")
    }
}
