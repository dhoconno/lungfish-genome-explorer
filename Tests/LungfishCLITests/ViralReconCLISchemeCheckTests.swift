// ViralReconCLISchemeCheckTests.swift - `workflow run nf-core/viralrecon` refuses a primer BED on another genome before any run bundle exists
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// L6 SCHEME-CAPS item 2 (claude/CHAIR.md Q2). Viral Recon in Lungfish maps reads to MN908947.3, and the wizard lists only
// schemes on that genome, but a CLI run was never checked. A primer BED on another genome went to Nextflow, and the
// pipeline stopped after launch in its own words (`checkContigsInBED`). The run now asks `PrimerSchemeCapabilities`
// about the BED's sequences first and refuses with exit 3, as the file refuses a samplesheet row.

import Foundation
import LungfishCore
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

final class ViralReconCLISchemeCheckTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("viralrecon-cli-scheme-check-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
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

    /// Runs one single-end amplicon sample with a primer BED of `bedLines` and expects the refusal in `words`, with
    /// nothing written for the run and Nextflow never started.
    private func assertRefused(
        bedLines: [String],
        _ words: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        let plain = root.appendingPathComponent("reads/S1.fastq")
        try FileManager.default.createDirectory(at: plain.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "@a\nACGT\n+\nIIII\n@b\nACGT\n+\nIIII\n".write(to: plain, atomically: true, encoding: .utf8)
        let reads = plain.appendingPathExtension("gz")
        try await SystemToolProbe.gzip(plain, to: reads)
        let primerBED = root.appendingPathComponent("primers/primers.bed")
        try FileManager.default.createDirectory(at: primerBED.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (bedLines.joined(separator: "\n") + "\n").write(to: primerBED, atomically: true, encoding: .utf8)
        let samplesheet = root.appendingPathComponent("samplesheet.csv")
        try "sample,fastq_1,fastq_2\nS1,\(reads.path),\n".write(to: samplesheet, atomically: true, encoding: .utf8)
        let runBundleURL = root.appendingPathComponent("viralrecon.lungfishrun", isDirectory: true)
        let results = root.appendingPathComponent("results", isDirectory: true)
        let runner = StandInRunner()

        do {
            try await RunSubcommand.parse([
                "nf-core/viralrecon", "--executor", "docker", "--input", samplesheet.path,
                "--results-dir", results.path, "--expected-output", results.path, "--bundle-path", runBundleURL.path,
                "--version", "3.0.0", "--param", "platform=illumina", "--param", "protocol=amplicon",
                "--param", "primer_bed=\(primerBED.path)", "--quiet",
            ]).run(nfCoreRunner: runner)
            XCTFail("expected the primer BED to be refused", file: file, line: line)
        } catch let error as CLIError {
            XCTAssertEqual(error.localizedDescription, "Validation failed:\n  - " + words, file: file, line: line)
            // A refusal before anything is written exits 3, as a refused samplesheet row does (ADDING-AN-OPERATION.md:185).
            XCTAssertEqual(error.exitCode, .inputError, file: file, line: line)
        } catch {
            XCTFail("expected the refusal in words as a CLIError, got \(error)", file: file, line: line)
        }

        XCTAssertEqual(runner.launches, 0, "Nextflow never started", file: file, line: line)
        XCTAssertFalse(FileManager.default.fileExists(atPath: runBundleURL.path), "no run bundle exists", file: file, line: line)
    }

    func testABEDOnAnotherGenomeIsRefusedBeforeAnyRunBundleExists() async throws {
        try await assertRefused(
            bedLines: ["MT903344.1\t30\t54\tmpox_1_LEFT\t1\t+", "MT903344.1\t400\t424\tmpox_1_RIGHT\t1\t-"],
            "Viral Recon did not run. The primer BED names MT903344.1, and Viral Recon in Lungfish maps reads to "
                + "SARS-CoV-2 (MN908947.3) only. Choose a SARS-CoV-2 primer scheme on MN908947.3."
        )
    }

    /// A BED of several sequences names each of them, MN908947.3 among them, in BED order.
    func testABEDOfSeveralSequencesIsRefusedNamingEachOne() async throws {
        try await assertRefused(
            bedLines: ["MN908947.3\t30\t54\tnCoV-2019_1_LEFT\t1\t+", "MT903344.1\t400\t424\tmpox_1_RIGHT\t1\t-"],
            "Viral Recon did not run. The primer BED names MN908947.3, MT903344.1, and Viral Recon in Lungfish maps "
                + "reads to SARS-CoV-2 (MN908947.3) only. Choose a SARS-CoV-2 primer scheme on MN908947.3."
        )
    }

    /// The run renames no sequence, so a BED on NC_045512.2, the RefSeq name of the same genome, is refused here rather
    /// than by the pipeline's own contig check after launch. The wizard stages such a scheme with column 1 renamed.
    func testABEDOnNC045512IsRefusedBecauseTheRunRenamesNoSequence() async throws {
        try await assertRefused(
            bedLines: ["NC_045512.2\t30\t54\tnCoV-2019_1_LEFT\t1\t+", "NC_045512.2\t400\t424\tnCoV-2019_1_RIGHT\t1\t-"],
            "Viral Recon did not run. The primer BED names NC_045512.2, and Viral Recon in Lungfish maps reads to "
                + "SARS-CoV-2 (MN908947.3) only. Choose a SARS-CoV-2 primer scheme on MN908947.3."
        )
    }
}
