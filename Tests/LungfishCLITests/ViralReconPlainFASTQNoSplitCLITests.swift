// ViralReconPlainFASTQNoSplitCLITests.swift - A plain FASTQ pair with no split is refused before the run bundle (W3D-8F)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero wave 3, lanes W3D-8 and W3D-8F, row VIRALRECON-PLAIN-FASTQ-NO-SPLIT-LATE-REFUSAL (S3). A hand-made
// samplesheet of one paired row of plain .fastq files splits nothing, so the early row check let it through. The run
// bundle was written, Nextflow started, and viralrecon refused the row after launch. A refusal before anything is
// written exits 3 (ADDING-AN-OPERATION.md:185), as the two-barcode refusal of VIRALRECON-METADATA-BARCODE-COLUMN-IGNORED
// does too.

import ArgumentParser
import Foundation
@testable import LungfishCLI
@testable import LungfishWorkflow
import XCTest

final class ViralReconPlainFASTQNoSplitCLITests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("viralrecon-plain-fastq-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // The CLI standardizes every path it records (/var -> /private/var).
        root = root.resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// A stand-in engine that counts the launches of Nextflow.
    private final class StandInRunner: NFCoreWorkflowProcessRunning, @unchecked Sendable {
        private(set) var launches = 0

        func waitForDocker(profile: String, progress: (@Sendable (Double, String) -> Void)?) async throws {}

        func runNextflow(_ launch: NFCoreWorkflowLaunch) async throws -> NFCoreWorkflowProcessResult {
            launches += 1
            return NFCoreWorkflowProcessResult(exitCode: 0, standardOutput: "", standardError: "")
        }
    }

    /// Three reads a mate, named so that the two files pair read for read.
    private func writeMate(_ mate: Int) throws -> URL {
        let url = root.appendingPathComponent("S1_R\(mate).fastq")
        let records = (1...3).map { "@read\($0) \(mate):N:0:1\nACGTACGTAC\n+\nIIIIIIIIII\n" }.joined()
        try records.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// `workflow run nf-core/viralrecon` on `input`, with `extra` parameters, writing its run bundle to `runBundleURL`.
    private func command(input: URL, runBundleURL: URL, extra: [String]) throws -> RunSubcommand {
        let results = root.appendingPathComponent("results", isDirectory: true)
        return try RunSubcommand.parse([
            "nf-core/viralrecon",
            "--executor", "docker",
            "--input", input.path,
            "--results-dir", results.path,
            "--expected-output", results.path,
            "--bundle-path", runBundleURL.path,
            "--version", "3.0.0",
        ] + extra + ["--quiet"])
    }

    func testOnePlainFASTQPairWithNoSplitIsRefusedBeforeAnyBundleIsWritten() async throws {
        let mate1 = try writeMate(1)
        let mate2 = try writeMate(2)
        let sheet = root.appendingPathComponent("samplesheet.csv")
        try "sample,fastq_1,fastq_2\nS1,\(mate1.path),\(mate2.path)\n".write(to: sheet, atomically: true, encoding: .utf8)
        let runBundleURL = root.appendingPathComponent("viralrecon.lungfishrun", isDirectory: true)
        let runner = StandInRunner()
        let command = try command(input: sheet, runBundleURL: runBundleURL, extra: ["--param", "protocol=amplicon"])

        do {
            try await command.run(nfCoreRunner: runner)
            XCTFail("expected the plain FASTQ pair to be refused")
        } catch let error as CLIError {
            XCTAssertEqual(
                error.localizedDescription,
                "Validation failed:\n  - The read file “S1_R1.fastq” does not end in .fastq.gz or .fq.gz, "
                    + "which viralrecon's samplesheet requires. Compress a plain FASTQ file with gzip, "
                    + "or rename a gzip file to end in .fastq.gz, and run again."
            )
            // A refusal before anything is written exits 3 (ADDING-AN-OPERATION.md:185).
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
        XCTAssertFalse(FileManager.default.fileExists(atPath: runBundleURL.path), "no run bundle folder was made")
    }

    // VIRALRECON-METADATA-BARCODE-COLUMN-IGNORED, review R1. The data rows of a Nanopore bundle's metadata.csv give two
    // barcodes, so the bundle's folder is not known. The refusal comes before any folder exists and exits 3.
    func testABundleWhoseMetadataGivesTwoBarcodesExitsThreeBeforeAnyBundleIsWritten() async throws {
        let bundle = root.appendingPathComponent("Pooled.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let fastq = bundle.appendingPathComponent("Pooled.fastq")
        try "@read1\nACGT\n+\n!!!!\n".write(to: fastq, atomically: true, encoding: .utf8)
        try "sample,barcode\nS1,barcode07\nS1,barcode08\n"
            .write(to: bundle.appendingPathComponent("metadata.csv"), atomically: true, encoding: .utf8)
        try #"{"sequencingPlatform":"oxfordNanopore"}"#
            .write(to: fastq.appendingPathExtension("lungfish-meta.json"), atomically: true, encoding: .utf8)
        let runBundleURL = root.appendingPathComponent("viralrecon.lungfishrun", isDirectory: true)
        let runner = StandInRunner()
        let command = try command(input: bundle, runBundleURL: runBundleURL, extra: ["--param", "platform=nanopore"])

        do {
            try await command.run(nfCoreRunner: runner)
            XCTFail("expected the bundle's two barcodes to be refused")
        } catch let error as CLIError {
            XCTAssertEqual(error.exitCode, .inputError)
            XCTAssertTrue(
                error.localizedDescription.contains("gives more than one barcode (barcode07, barcode08)"),
                error.localizedDescription
            )
        } catch {
            XCTFail("expected the refusal in words as a CLIError, got \(error)")
        }

        XCTAssertEqual(runner.launches, 0, "Nextflow never started")
        XCTAssertFalse(FileManager.default.fileExists(atPath: runBundleURL.path), "no run bundle folder was made")
    }
}
