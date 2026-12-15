// ViralReconCLISchemeCheckTests.swift - `workflow run nf-core/viralrecon` refuses a primer BED on another genome before any run bundle exists
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// L6 SCHEME-CAPS item 2 (claude/CHAIR.md Q2). Viral Recon in Lungfish maps reads to MN908947.3, and the wizard lists only
// schemes on that genome, but a CLI run was never checked. A primer BED on another genome went to Nextflow, and the
// pipeline stopped after launch in its own words (`checkContigsInBED`). The run now asks `PrimerSchemeCapabilities`
// about the BED's sequences first and refuses with exit 3, as the file refuses a samplesheet row.

import CryptoKit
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
            "Viral Recon did not run. The primer BED names MT903344.1. Viral Recon in Lungfish maps reads to "
                + "SARS-CoV-2 (MN908947.3) only. Choose a SARS-CoV-2 primer scheme on MN908947.3."
        )
    }

    /// A BED of several sequences names each of them, MN908947.3 among them, in BED order.
    func testABEDOfSeveralSequencesIsRefusedNamingEachOne() async throws {
        try await assertRefused(
            bedLines: ["MN908947.3\t30\t54\tnCoV-2019_1_LEFT\t1\t+", "MT903344.1\t400\t424\tmpox_1_RIGHT\t1\t-"],
            "Viral Recon did not run. The primer BED names MN908947.3, MT903344.1. Viral Recon in Lungfish maps "
                + "reads to SARS-CoV-2 (MN908947.3) only. Choose a SARS-CoV-2 primer scheme on MN908947.3."
        )
    }

    /// The run renames no sequence, so a BED on NC_045512.2, the RefSeq name of the same genome, is refused here rather
    /// than by the pipeline's own contig check after launch, and the words say how to rename it (L6 review UX SF2). The
    /// wizard stages such a scheme with column 1 renamed.
    func testABEDOnNC045512IsRefusedBecauseTheRunRenamesNoSequence() async throws {
        try await assertRefused(
            bedLines: ["NC_045512.2\t30\t54\tnCoV-2019_1_LEFT\t1\t+", "NC_045512.2\t400\t424\tnCoV-2019_1_RIGHT\t1\t-"],
            "Viral Recon did not run. The primer BED names NC_045512.2, and this command does not rename sequences. "
                + "Write MN908947.3, the same genome, in column 1 of the BED and run again."
        )
    }

    /// L6 review BIO SF2. A primer line with no strand whose name ends in no direction is refused before anything is
    /// written, since no strand can be staged for it.
    func testABEDWithAPrimerOfNoStrandAndNoDirectionIsRefusedBeforeAnyRunBundleExists() async throws {
        try await assertRefused(
            bedLines: ["MN908947.3\t30\t54\tnCoV-2019_1_LEFT\t1\t+", "MN908947.3\t400\t424\tamplicon7\t1"],
            "Viral Recon did not run. Primer amplicon7 on line 2 of the primer BED has no strand, and its name ends in "
                + "no direction such as _LEFT. Add + or - as column 6 and run again."
        )
    }

    /// L6 review BIO SF1. A run that names its own reference, `fasta` or a `genome` other than MN908947.3, is checked
    /// against that reference by the pipeline, so a BED on NC_045512.2 is not refused here. The documented
    /// `genome=MN908947.3` and a run that names neither keep the refusal.
    func testABEDOnNC045512IsNotRefusedWhenTheRunNamesItsOwnReference() throws {
        let bed = root.appendingPathComponent("own-reference.bed")
        try "NC_045512.2\t30\t54\tnCoV-2019_1_LEFT\t1\t+\nNC_045512.2\t400\t424\tnCoV-2019_1_RIGHT\t1\t-\n"
            .write(to: bed, atomically: true, encoding: .utf8)
        XCTAssertNoThrow(try RunSubcommand.requireViralReconPrimerBED(
            params: ["primer_bed": bed.path, "fasta": "/tmp/own-reference.fa"]))
        XCTAssertNoThrow(try RunSubcommand.requireViralReconPrimerBED(params: ["primer_bed": bed.path, "genome": "NC_045512.2"]))
        XCTAssertThrowsError(try RunSubcommand.requireViralReconPrimerBED(params: ["primer_bed": bed.path, "genome": "MN908947.3"]))
        XCTAssertThrowsError(try RunSubcommand.requireViralReconPrimerBED(params: ["primer_bed": bed.path]))
    }

    /// L6 review BIO SF1, the positive control. A BED on MN908947.3 with a track line and Windows line ends is taken.
    func testABEDOnMN908947WithATrackLineAndWindowsLineEndsIsAccepted() throws {
        let bed = root.appendingPathComponent("windows.bed")
        try "track name=primers\r\nMN908947.3\t30\t54\tnCoV-2019_1_LEFT\t1\t+\r\nMN908947.3\t400\t424\tnCoV-2019_1_RIGHT\t1\t-\r\n"
            .write(to: bed, atomically: true, encoding: .utf8)
        XCTAssertNoThrow(try RunSubcommand.requireViralReconPrimerBED(params: ["primer_bed": bed.path]))
    }

    /// A stand-in engine that keeps the primer BED it was handed, read at launch, before the scratch it sits in goes.
    private final class BEDKeepingRunner: NFCoreWorkflowProcessRunning, @unchecked Sendable {
        private(set) var launches = 0
        private(set) var primerBEDPath: String?
        private(set) var primerBEDText: String?

        func waitForDocker(profile: String, progress: (@Sendable (Double, String) -> Void)?) async throws {}

        func runNextflow(_ launch: NFCoreWorkflowLaunch) async throws -> NFCoreWorkflowProcessResult {
            launches += 1
            if let index = launch.arguments.firstIndex(of: "--primer_bed"), index + 1 < launch.arguments.count {
                primerBEDPath = launch.arguments[index + 1]
                primerBEDText = try? String(contentsOfFile: launch.arguments[index + 1], encoding: .utf8)
            }
            if let index = launch.arguments.firstIndex(of: "--outdir"), index + 1 < launch.arguments.count {
                try FileManager.default.createDirectory(
                    at: URL(fileURLWithPath: launch.arguments[index + 1]), withIntermediateDirectories: true)
            }
            return NFCoreWorkflowProcessResult(exitCode: 0, standardOutput: "done\n", standardError: "")
        }
    }

    /// One paired Illumina amplicon run of `workflow run nf-core/viralrecon` whose `primer_bed` is a file of `text`, on a
    /// stand-in engine that keeps the primer BED it was handed. Returns the engine, the caller's BED and the run bundle.
    /// A run given a `folder` keeps its files there, so one test can make several runs.
    private func runWithBED(_ text: String, in folder: String = "") async throws -> (runner: BEDKeepingRunner, primerBED: URL, bundle: URL) {
        let root: URL = folder.isEmpty ? self.root : self.root.appendingPathComponent(folder, isDirectory: true)
        let reads = ["S1_R1.fastq.gz", "S1_R2.fastq.gz"].map { root.appendingPathComponent("reads/\($0)") }
        try FileManager.default.createDirectory(at: reads[0].deletingLastPathComponent(), withIntermediateDirectories: true)
        for (index, url) in reads.enumerated() {
            let plain = url.deletingPathExtension()
            try "@r1/\(index + 1)\nACGT\n+\nIIII\n".write(to: plain, atomically: true, encoding: .utf8)
            try await SystemToolProbe.gzip(plain, to: url)
            try FileManager.default.removeItem(at: plain)
        }
        let primerBED = root.appendingPathComponent("primers/scheme.bed")
        try FileManager.default.createDirectory(at: primerBED.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: primerBED)
        let samplesheet = root.appendingPathComponent("samplesheet.csv")
        try "sample,fastq_1,fastq_2\nS1,\(reads[0].path),\(reads[1].path)\n".write(to: samplesheet, atomically: true, encoding: .utf8)
        let results = root.appendingPathComponent("results", isDirectory: true)
        let bundle = root.appendingPathComponent("viralrecon.lungfishrun", isDirectory: true)
        let runner = BEDKeepingRunner()

        try await RunSubcommand.parse([
            "nf-core/viralrecon", "--executor", "docker", "--input", samplesheet.path,
            "--results-dir", results.path, "--expected-output", results.path, "--bundle-path", bundle.path,
            "--version", "3.0.0", "--param", "platform=illumina", "--param", "protocol=amplicon",
            "--param", "genome=MN908947.3", "--param", "primer_bed=\(primerBED.path)",
            "--param", "max_cpus=2", "--param", "max_memory=4.GB", "--quiet",
        ]).run(nfCoreRunner: runner)
        return (runner, primerBED, bundle)
    }

    private static let strandlessBED =
        "MN908947.3\t30\t54\tnCoV-2019_1_LEFT\tnCoV-2019_1\nMN908947.3\t385\t410\tnCoV-2019_1_RIGHT\tnCoV-2019_1\n"

    private func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// L6 review BIO backlog 5 (PRIMER-BED-NO-STRAND-WRONG-TRIM on this command's path). iVar matches a primer of no
    /// strand at either end of a read. A BED with no strand column whose primer names end in a direction reaches the
    /// engine as a copy with the strand each name gives, as the wizard stages it, and the caller's file is left as it was.
    func testABEDWithNoStrandColumnReachesTheEngineWithTheStrandsItsNamesGive() async throws {
        let run = try await runWithBED(Self.strandlessBED)

        XCTAssertEqual(run.runner.launches, 1)
        XCTAssertNotEqual(run.runner.primerBEDPath, run.primerBED.path, "the engine reads a staged copy")
        XCTAssertEqual(run.runner.primerBEDText,
                       "MN908947.3\t30\t54\tnCoV-2019_1_LEFT\t1\t+\nMN908947.3\t385\t410\tnCoV-2019_1_RIGHT\t1\t-\n")
        XCTAssertEqual(try String(contentsOf: run.primerBED, encoding: .utf8), Self.strandlessBED,
                       "the caller's file is left as it was")
    }

    /// L6 fix review BIO SF2 (PRIMER-BED-CR-IVAR on this command's path). iVar reads a BED with lone carriage returns
    /// as one primer and trims only that one. Such a BED, with a strand on every line, reaches the engine as a copy
    /// with newline ends, as the wizard stages it.
    func testAStrandedBEDWithLoneCarriageReturnsReachesTheEngineWithNewlines() async throws {
        let run = try await runWithBED(
            "MN908947.3\t30\t54\tnCoV-2019_1_LEFT\t1\t+\rMN908947.3\t385\t410\tnCoV-2019_1_RIGHT\t1\t-\r")

        XCTAssertEqual(run.runner.launches, 1)
        XCTAssertEqual(run.runner.primerBEDText,
                       "MN908947.3\t30\t54\tnCoV-2019_1_LEFT\t1\t+\nMN908947.3\t385\t410\tnCoV-2019_1_RIGHT\t1\t-\n")
        XCTAssertNotEqual(run.runner.primerBEDPath, run.primerBED.path, "the engine reads a staged copy")
        let record = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(from: run.bundle))
        XCTAssertNil(record.options.resolvedDefaults["primer_directions"], "no strand came from a name")
    }

    /// L6 fix review BIO SF1. The record names the copy iVar read, with its digest, beside the caller's file, and the
    /// copy stays in the run bundle at the place the wizard stages its own, so the effective `primer_bed` outlives the run.
    func testTheRecordNamesTheStagedPrimerBEDWithItsDigest() async throws {
        let run = try await runWithBED(Self.strandlessBED)
        let engineText = try XCTUnwrap(run.runner.primerBEDText, "the engine got a primer BED")

        let record = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(from: run.bundle))
        let beds = record.files.filter { $0.role == .input && $0.format == .bed }
        let staged = run.bundle.appendingPathComponent("inputs/primers/primers.bed").standardizedFileURL.path
        XCTAssertEqual(beds.map(\.path), [run.primerBED.standardizedFileURL.path, staged],
                       "the caller's BED and then the staged copy")
        XCTAssertEqual(beds.last?.checksumSHA256, sha256(Data(engineText.utf8)), "the digest of the bytes iVar read")
        XCTAssertEqual(beds.first?.checksumSHA256, sha256(Data(Self.strandlessBED.utf8)), "the caller's own digest")
        XCTAssertEqual(try String(contentsOfFile: staged, encoding: .utf8), engineText, "the copy outlives the run")
        XCTAssertEqual(record.options.explicit["primer_bed"], .string(run.primerBED.path), "the option as the caller gave it")
        XCTAssertEqual(record.options.resolvedDefaults["primer_directions"], .string(PrimerSchemeResolver.strandsFromNamesNote))
    }

    // MARK: - The primer lines cut to six columns (F-BED6, KNOWN-ISSUES-BIO.md section G)

    // nf-core/viralrecon's COLLAPSE_PRIMERS (`bin/collapse_primer_bed.py:58`) unpacks exactly six tab columns from every
    // line, and its checks read column 4 of every line (`WorkflowCommons.checkPrimerSuffixes`), so a BED of 7 or 8
    // columns, or with a `track`, `browser` or `#` line or a blank line, stopped a command run in the pipeline. The wizard
    // stages such a BED as its primer lines cut to six columns (`ViralReconPrimerStager.stageBED`), and the command now
    // hands the engine that same copy.

    /// The primer BED the wizard stages (`ViralReconPrimerStager.stageBEDOnly`) from a scheme whose `primers.bed` holds
    /// `text`, bytes as given.
    private func wizardStagedBED(_ text: String, in folder: String) throws -> Data {
        let scheme = root.appendingPathComponent("\(folder)/wizard/CLIParity.lungfishprimers", isDirectory: true)
        try FileManager.default.createDirectory(at: scheme, withIntermediateDirectories: true)
        let manifest = """
            {"schema_version": 1, "name": "cli-parity", "display_name": "CLI Parity", "description": "F-BED6 parity",
             "organism": "SARS-CoV-2", "reference_accessions": [{"accession": "MN908947.3", "canonical": true}],
             "primer_count": 2, "amplicon_count": 1}
            """
        try manifest.write(to: scheme.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        try Data(text.utf8).write(to: scheme.appendingPathComponent("primers.bed"))
        try "Test fixture.\n".write(to: scheme.appendingPathComponent("PROVENANCE.md"), atomically: true, encoding: .utf8)
        let selection = try ViralReconPrimerStager.stageBEDOnly(
            primerBundleURL: scheme, referenceName: "MN908947.3",
            destinationDirectory: scheme.deletingLastPathComponent().appendingPathComponent("staged", isDirectory: true))
        return try Data(contentsOf: selection.bedURL)
    }

    private static let eightColumnBEDWithHeaderLines = "track name=\"primers\" description=\"ARTIC\"\n"
        + "# artic-bed-version v3.0\n"
        + "MN908947.3\t30\t54\tnCoV-2019_1_LEFT\t1\t+\tACCAACCAACTTTCGATCTCTTGT\tpw=1.0\n"
        + "\n"
        + "MN908947.3\t385\t410\tnCoV-2019_1_RIGHT\t1\t-\tCATCTTTAAGATGTTGACGTGCCTC\tpw=1.0\n"

    /// F-BED6. A BED of 8 columns with a `track` line, a `#` line and a blank line reaches the engine as its two primer
    /// lines of six columns, byte for byte the BED the wizard stages from the same file. The record names that copy with
    /// its digest beside the caller's file, and the caller's file is left as it was.
    func testAnEightColumnBEDWithTrackCommentAndBlankLinesReachesTheEngineAsTheWizardStagesIt() async throws {
        let run = try await runWithBED(Self.eightColumnBEDWithHeaderLines)
        let wizard = try wizardStagedBED(Self.eightColumnBEDWithHeaderLines, in: "wizard-eight")

        XCTAssertEqual(run.runner.launches, 1)
        XCTAssertNotEqual(run.runner.primerBEDPath, run.primerBED.path, "the engine reads a staged copy")
        XCTAssertEqual(run.runner.primerBEDText,
                       "MN908947.3\t30\t54\tnCoV-2019_1_LEFT\t1\t+\nMN908947.3\t385\t410\tnCoV-2019_1_RIGHT\t1\t-\n")
        XCTAssertEqual(run.runner.primerBEDText.map { Data($0.utf8) }, wizard, "the wizard's staging of the same file")
        XCTAssertEqual(try String(contentsOf: run.primerBED, encoding: .utf8), Self.eightColumnBEDWithHeaderLines,
                       "the caller's file is left as it was")

        let record = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(from: run.bundle))
        let beds = record.files.filter { $0.role == .input && $0.format == .bed }
        let staged = run.bundle.appendingPathComponent("inputs/primers/primers.bed").standardizedFileURL.path
        XCTAssertEqual(beds.map(\.path), [run.primerBED.standardizedFileURL.path, staged],
                       "the caller's BED and then the staged copy")
        XCTAssertEqual(beds.last?.checksumSHA256, sha256(wizard), "the digest of the bytes iVar read")
        XCTAssertEqual(beds.first?.checksumSHA256, sha256(Data(Self.eightColumnBEDWithHeaderLines.utf8)))
        XCTAssertEqual(FileManager.default.contents(atPath: staged), wizard, "the copy outlives the run")
        XCTAssertNil(record.options.resolvedDefaults["primer_directions"], "no strand came from a name")
    }

    /// F-BED6, one path. For each shape of BED the engine gets the bytes the wizard stages from the same file: strands
    /// from names, line ends and the cut to primer lines of six columns together, and a clean BED as the caller gave it.
    func testEveryShapeOfBEDReachesTheEngineAsTheWizardStagesIt() async throws {
        let shapes: [(name: String, bed: String)] = [
            ("seven columns, Windows line ends, a browser line",
             "browser position MN908947.3:1-500\r\nMN908947.3\t30\t54\tnCoV-2019_1_LEFT\t1\t+\tACCAACCAACTTTCGATCTCTTGT\r\n"
                + "MN908947.3\t385\t410\tnCoV-2019_1_RIGHT\t1\t-\tCATCTTTAAGATGTTGACGTGCCTC\r\n"),
            ("no strand column and a # line", "# scheme.bed\n" + Self.strandlessBED),
            ("lone carriage returns and a track line",
             "track name=primers\rMN908947.3\t30\t54\tnCoV-2019_1_LEFT\t1\t+\rMN908947.3\t385\t410\tnCoV-2019_1_RIGHT\t1\t-\r"),
            ("six columns and nothing else",
             "MN908947.3\t30\t54\tnCoV-2019_1_LEFT\t1\t+\nMN908947.3\t385\t410\tnCoV-2019_1_RIGHT\t1\t-\n"),
        ]
        for (index, shape) in shapes.enumerated() {
            let run = try await runWithBED(shape.bed, in: "shape-\(index)")
            let wizard = try wizardStagedBED(shape.bed, in: "wizard-\(index)")
            XCTAssertEqual(run.runner.launches, 1, shape.name)
            XCTAssertEqual(run.runner.primerBEDText.map { Data($0.utf8) }, wizard, shape.name)
        }
    }

    /// F-BED6. A clean BED of six columns with a strand on every line goes to the engine as the caller's own file: no
    /// copy in the run bundle, and the record lists that one BED.
    func testACleanSixColumnBEDReachesTheEngineAsTheCallersOwnFile() async throws {
        let clean = "MN908947.3\t30\t54\tnCoV-2019_1_LEFT\t1\t+\nMN908947.3\t385\t410\tnCoV-2019_1_RIGHT\t1\t-\n"
        let run = try await runWithBED(clean)
        XCTAssertEqual(run.runner.launches, 1)
        XCTAssertEqual(run.runner.primerBEDPath.map { URL(fileURLWithPath: $0).standardizedFileURL.path },
                       run.primerBED.standardizedFileURL.path, "the engine reads the caller's file")
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: run.bundle.appendingPathComponent("inputs/primers/primers.bed").path), "no copy of a clean BED")
        let record = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(from: run.bundle))
        let beds = record.files.filter { $0.role == .input && $0.format == .bed }
        XCTAssertEqual(beds.map(\.path), [run.primerBED.standardizedFileURL.path], "one BED, the caller's")
        XCTAssertNil(record.options.resolvedDefaults["primer_directions"])
    }
}
