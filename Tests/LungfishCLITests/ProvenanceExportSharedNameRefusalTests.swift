// ProvenanceExportSharedNameRefusalTests.swift - `lungfish provenance export` refuses a Nextflow pipeline whose files share a name
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Decision P6-1 (NEXTFLOW-EXPORT-SAME-NAME-OUTPUTS-COLLAPSE). The full-length ONT MHC genotyping run writes every
// sample's clusters as `samples/<sample>/clusters.fasta`, and its cohort minimap2 step reads all of them. A Nextflow
// pipeline stages files by name alone, so the built command refuses the run in words before anything is written. It
// exits 3, prints the words on stderr and leaves no output folder and no staging folder, with or without
// `--allow-unpinned`. The shell export of the same record keeps each sample's folder and exits 0.

import Foundation
import LungfishCore
import LungfishTestSupport
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

final class ProvenanceExportSharedNameRefusalTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("provenance-export-shared-name-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// The refusal lines, as UX ruled them (P6-UX.md:41-46).
    private let refusal = [
        "LGE did not write the Nextflow pipeline, because this run has 3 files named clusters.fasta, each in its own folder.",
        "Step 1 (savont), step 2 (savont), step 3 (savont) and step 4 (minimap2) write or read them.",
        "LGE's Nextflow export tells files apart by name alone, so it would mix these files up.",
        "Export the run as a shell script, Python script or Snakemake workflow instead, with --format shell, --format python or --format snakemake.",
    ]

    /// A 64-character digest unique to `index` and `kind`.
    private func digest(_ index: Int, _ kind: Character) -> String {
        String(repeating: "\(index + 1)", count: 63) + String(kind)
    }

    /// The record a three-sample genotyping run writes in its result folder outside any project: one savont step
    /// for each sample and the cohort alignment of every sample's clusters.
    private func writeRecord() throws -> URL {
        let output = root.appendingPathComponent("mhc-out", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let sources = root.appendingPathComponent("reads", isDirectory: true).path
        var steps: [StepExecution] = []
        var clusters: [String] = []
        for (index, sample) in ["S1", "S2", "S3"].enumerated() {
            let reads = "\(sources)/\(sample).fastq"
            let fasta = output.appendingPathComponent("samples/\(sample)/clusters.fasta").path
            clusters.append(fasta)
            steps.append(StepExecution(
                toolName: "savont",
                toolVersion: "0.3.0",
                command: ["savont", "--input", reads, "--output", fasta],
                inputs: [FileRecord(path: reads, sha256: digest(index, "a"), format: .fastq, role: .input)],
                outputs: [FileRecord(path: fasta, sha256: digest(index, "c"), format: .fasta, role: .output)],
                exitCode: 0,
                wallTime: 1
            ))
        }
        let reference = "\(sources)/reference.fasta"
        let bam = output.appendingPathComponent("alignments/cohort.bam").path
        steps.append(StepExecution(
            toolName: "minimap2",
            toolVersion: "2.28",
            command: ["minimap2", "-a", "-o", bam, reference] + clusters,
            inputs: [FileRecord(path: reference, sha256: digest(7, "f"), format: .fasta, role: .reference)]
                + clusters.enumerated().map { FileRecord(path: $0.element, sha256: digest($0.offset, "c"), format: .fasta, role: .input) },
            outputs: [FileRecord(path: bam, sha256: digest(8, "b"), format: .bam, role: .output)],
            exitCode: 0,
            wallTime: 1
        ))
        var run = WorkflowRun(
            name: "lungfish fastq full-length-ont-mhc-genotype",
            appVersion: "lungfish-cli 2026.11.24",
            hostOS: "macOS 26.6.2 (arm64)"
        )
        run.steps = steps
        let envelope = ProvenanceEnvelope(
            workflowName: "lungfish fastq full-length-ont-mhc-genotype",
            toolName: "lungfish-cli",
            steps: steps.map { ProvenanceStep(stepExecution: $0) },
            legacyWorkflowRun: run
        )
        let recordURL = output.appendingPathComponent(FullLengthONTMHCGenotypingRunRequest.provenanceFilename)
        try ProvenanceWriter(signingProvider: nil).write(envelope, toSidecar: recordURL)
        return recordURL
    }

    private func runCLI(_ arguments: [String]) throws -> (exitCode: Int32, stdout: String, stderr: String) {
        let binary = try XCTUnwrap(
            CLISIGTERMHarness.cliBinaryURL(for: Self.self),
            "Inject LUNGFISH_CLI with the built lungfish-cli or build it beside the test bundle"
        )
        let process = Process()
        process.executableURL = binary
        process.arguments = arguments
        process.environment = CLISIGTERMHarness.childEnvironment()
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        let out = stdout.fileHandleForReading.readDataToEndOfFile()
        let err = stderr.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: out, as: UTF8.self), String(decoding: err, as: UTF8.self))
    }

    /// The names in `root` the export's staging would leave behind.
    private func stagingLeftovers() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".export.tmp") }
    }

    func testANextflowExportOfSameNamedFilesExitsThreeWithTheWordsAndWritesNothing() throws {
        let recordURL = try writeRecord()
        for override in [[ProvenanceExporter.allowUnpinnedFlag], []] {
            let outputURL = root.appendingPathComponent("export-nextflow", isDirectory: true)
            let result = try runCLI(
                ["provenance", "export", recordURL.path, "--export-format", "nextflow", "--output", outputURL.path] + override
            )
            XCTAssertEqual(result.exitCode, CLIExitCode.inputError.rawValue, "\(override): \(result.stderr)")
            XCTAssertFalse(result.stdout.contains("Exported provenance"), result.stdout)
            if !override.isEmpty {
                // Past the pin gate, the stderr block is the refusal itself, line for line.
                XCTAssertTrue(result.stderr.contains("Validation failed:\n" + refusal.map { "  - \($0)" }.joined(separator: "\n") + "\n"), result.stderr)
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: outputURL.path), "\(override): a refusal writes no output folder")
            XCTAssertEqual(try stagingLeftovers(), [], "\(override): a refusal leaves no staging folder")
        }
    }

    func testAShellExportOfTheSameRecordExitsZeroAndKeepsEachSampleFolder() throws {
        let recordURL = try writeRecord()
        let outputURL = root.appendingPathComponent("export-shell", isDirectory: true)
        let result = try runCLI([
            "provenance", "export", recordURL.path, "--export-format", "shell", "--output", outputURL.path,
            ProvenanceExporter.allowUnpinnedFlag,
        ])
        XCTAssertEqual(result.exitCode, 0, result.stderr)
        let script = try String(contentsOf: outputURL.appendingPathComponent("run.sh"), encoding: .utf8)
        for sample in ["S1", "S2", "S3"] {
            XCTAssertTrue(script.contains("samples/\(sample)/clusters.fasta"), script)
        }
    }
}
