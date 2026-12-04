// ViralReconRunRecordCLITests.swift - A failed or refused nf-core viralrecon run leaves a record that says so (W1-8)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishIO
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishWorkflow
import XCTest

final class ViralReconRunRecordCLITests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("viralrecon-run-record-cli-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // The CLI standardizes every path it records (/var -> /private/var).
        root = root.resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// A stand-in engine. When it is given a file it removes it while the run waits for Docker, which is after the
    /// run checked its inputs and before it stages them. It counts the launches of Nextflow.
    private final class StandInRunner: NFCoreWorkflowProcessRunning, @unchecked Sendable {
        private let removing: URL?
        private(set) var launches = 0

        init(removing file: URL? = nil) {
            removing = file
        }

        func waitForDocker(profile: String, progress: (@Sendable (Double, String) -> Void)?) async throws {
            if let removing { try FileManager.default.removeItem(at: removing) }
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

    /// Three reads whose names pair with no other, so the run keeps the row single-end and splits nothing.
    private func writeSingleEndFASTQ(named name: String) throws -> URL {
        let url = root.appendingPathComponent("\(name).fastq")
        let records = (1...3).map { "@read\($0)\nACGTACGTAC\n+\nIIIIIIIIII\n" }.joined()
        try records.write(to: url, atomically: true, encoding: .utf8)
        return url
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

    // NFCORE-STAGE-THROW-NO-FAILED-RECORD (S3). The run marks its bundle running and then copies the inputs the
    // engine's schema needs onto whitespace-free paths. A copy that threw ended the command with the bundle still
    // reading running and no failed record. The samplesheet sits in a folder with a space, so the run stages it, and
    // it is removed after the run checked it.
    func testStagingThatThrowsLeavesTheRunBundleFailedAndNotRunning() async throws {
        let reads = try gzipInPlace(writeSingleEndFASTQ(named: "S1"))
        let sheetFolder = root.appendingPathComponent("Sheets 1", isDirectory: true)
        try FileManager.default.createDirectory(at: sheetFolder, withIntermediateDirectories: true)
        let sheet = sheetFolder.appendingPathComponent("samplesheet.csv")
        try "sample,fastq_1,fastq_2\nS1,\(reads.path),\n".write(to: sheet, atomically: true, encoding: .utf8)
        let runBundleURL = root.appendingPathComponent("viralrecon.lungfishrun", isDirectory: true)
        let runner = StandInRunner(removing: sheet)

        do {
            try await command(input: sheet, runBundleURL: runBundleURL).run(nfCoreRunner: runner)
            XCTFail("expected the staging of the removed samplesheet to throw")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("samplesheet.csv"), "the staging error is rethrown: \(error)")
        }

        XCTAssertEqual(runner.launches, 0, "Nextflow never started")
        let manifest = try NFCoreRunBundleStore.read(from: runBundleURL)
        XCTAssertEqual(manifest.executionStatus, .failed, "a run that never launched must not read running")
        XCTAssertNotNil(manifest.completedAt, "the failed record has an end")
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: runBundleURL.appendingPathComponent(ProvenanceRecorder.provenanceFilename).path
            ),
            "the failed run has its provenance record"
        )
        // What the failed record says (W1-8-BIO should-fix 2): the exit code the command ends with, a start, and the
        // provenance's status and the staging error text, which names the removed samplesheet.
        XCTAssertEqual(manifest.exitCode, 1, "the failed record carries the exit code the command ends with")
        XCTAssertNotNil(manifest.startedAt, "the failed record has a start")
        let provenance = try XCTUnwrap(
            ProvenanceEnvelopeReader.loadCanonical(from: runBundleURL),
            "no provenance for the failed run"
        )
        XCTAssertEqual(provenance.status, .failed, "the provenance reads failed, as the manifest does")
        let stderr = try XCTUnwrap(provenance.steps.first?.stderr, "the failed step keeps the staging error")
        XCTAssertTrue(stderr.contains("samplesheet.csv"), "the failed step's stderr names the removed samplesheet: \(stderr)")
    }

    // VIRALRECON-SPACED-NAME-LATE-REFUSALS (S3). A samplesheet a caller wrote by hand is not read for names, so a
    // spaced name met its check only when the run wrote the paired samplesheet for a split read. That was after the
    // run bundle and the pairing record were written and the bundle was marked running, and it ended in a bare error.
    // The name is refused before anything is written.
    func testHandMadeSheetWithASpacedNameAndAnInterleavedFileIsRefusedBeforeAnyBundleIsWritten() async throws {
        let interleaved = try writeInterleavedIlluminaFile(named: "patient", pairCount: 3)
        let sheet = root.appendingPathComponent("samplesheet.csv")
        try "sample,fastq_1,fastq_2\nmy sample,\(interleaved.path),\n".write(to: sheet, atomically: true, encoding: .utf8)
        let runBundleURL = root.appendingPathComponent("viralrecon.lungfishrun", isDirectory: true)
        let runner = StandInRunner()

        do {
            try await command(input: sheet, runBundleURL: runBundleURL).run(nfCoreRunner: runner)
            XCTFail("expected the sample name to be refused")
        } catch let error as CLIError {
            XCTAssertEqual(
                error.localizedDescription,
                "Validation failed:\n  - The sample name “my sample” holds a space, and viralrecon's samplesheet "
                    + "does not accept one. Rename the sample, for example to “my_sample”, and run again."
            )
            XCTAssertEqual(error.exitCode, .inputError)
        } catch {
            XCTFail("expected the refusal in words as a CLIError, got \(error)")
        }

        XCTAssertEqual(runner.launches, 0, "Nextflow never started")
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: runBundleURL.appendingPathComponent("manifest.json").path),
            "no run bundle was written"
        )
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: runBundleURL.appendingPathComponent("inputs").path),
            "no pairing record was written"
        )
    }
}
