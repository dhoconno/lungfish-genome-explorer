// MetadataImportCLIKeepsRunRecordTests.swift - `lungfish import metadata --bundle` and the run record of the result
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero lane X1-6, IMPORT-METADATA-CLI-OVERWRITES-RUN-RECORD (S2). The CLI import wrote its own `Sample metadata
// import` record over `.lungfish-provenance.json`, so the run that made the result was no longer in its record. The app's
// import joins the record that stands as a later step (TWELVES-IMPORT-REPLACES-RUN-RECORD). The freeze pins hold the facts
// of the run record before the import and of the import's own record in a result that has none, captured on unchanged code
// with `ProvenanceCompatFacts` (RECORDING-PROVENANCE.md, Freeze, then change). No tool runs, so no number changes.

import XCTest
import ArgumentParser
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow

final class MetadataImportCLIKeepsRunRecordTests: XCTestCase {
    private var projectRoot: URL!
    private var bundleURL: URL!

    private let started = Date(timeIntervalSince1970: 1_800_000_000)
    private let runArgv = [
        "lungfish-cli", "fastq", "12s-match", "reads.fastq", "--reference", "ref.fa", "--output", "Run.lungfish12s",
    ]

    override func setUpWithError() throws {
        projectRoot = try TestTempDirectory.make(prefix: "metadata-cli-keeps-record")
        bundleURL = projectRoot.appendingPathComponent("Run.lungfish12s", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        try writeTwelveSBundle()
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(projectRoot)
    }

    private var recordURL: URL { bundleURL.appendingPathComponent(ProvenanceWriter.provenanceFilename) }

    // MARK: - Freeze

    /// Freeze. The facts of the run record the result holds before any import.
    func testFreezeTheRunRecordFactsBeforeTheImport() throws {
        try writeRunRecord()

        let facts = try ProvenanceCompatFacts.project(sidecar: recordURL, projectRoot: projectRoot)

        XCTAssertEqual(facts.workflowName, "lungfish fastq 12s-match")
        XCTAssertEqual(facts.argv, runArgv)
        XCTAssertEqual(facts.exitStatus, 0)
        XCTAssertEqual(facts.steps.map(\.toolName), ["lungfish-cli", "vsearch"])
        XCTAssertEqual(facts.steps.map(\.toolVersion), ["2026.11.16", "2.30.0"])
        XCTAssertEqual(facts.steps.map(\.argv), [runArgv, ["vsearch", "--uchime_denovo", "unresolved.fasta"]])
        XCTAssertEqual(facts.outputs.count, 1)
        XCTAssertTrue(try XCTUnwrap(facts.outputs.first).path.hasSuffix("Run.lungfish12s/samples.tsv"))
    }

    /// Freeze. A result with no record gets the import's own record, and the fix must leave it as it is.
    func testFreezeTheImportsOwnRecordInAResultThatHasNone() throws {
        try runImport()

        let facts = try ProvenanceCompatFacts.project(sidecar: recordURL, projectRoot: projectRoot)

        XCTAssertEqual(facts.workflowName, "Sample metadata import")
        XCTAssertEqual(facts.toolName, CLICommandIdentity.executableName)
        XCTAssertEqual(facts.argv.count, 7)
        XCTAssertEqual(Array(facts.argv.prefix(4)), [CLICommandIdentity.executableName, "import", "metadata", "--quiet"])
        XCTAssertTrue(facts.argv[4].hasSuffix("twelve-s-metadata.csv"))
        XCTAssertEqual(facts.argv[5], "--bundle")
        XCTAssertTrue(facts.argv[6].hasSuffix("Run.lungfish12s"))
        XCTAssertEqual(facts.exitStatus, 0)
        XCTAssertTrue(facts.steps.isEmpty, "the import's own record holds no step")
        XCTAssertEqual(facts.outputs.count, 2, "the sheet and its edits journal (METADATA-CLI-RECORD-MISSES-EDITS-FILE)")
        XCTAssertTrue(try XCTUnwrap(facts.outputs.first).path.hasSuffix("Run.lungfish12s/metadata/sample_metadata.tsv"))
        XCTAssertTrue(
            try XCTUnwrap(facts.outputs.last).path.hasSuffix("Run.lungfish12s/metadata/sample_metadata_edits.json")
        )
        XCTAssertTrue(facts.files.contains { $0.role == "input" && $0.path.hasSuffix("twelve-s-metadata.csv") })
    }

    // MARK: - The defect

    /// The defect. The record keeps the run's name, argv, options, date and steps, and the import is one more step after them.
    func testACLIImportKeepsTheRunRecordAndAddsItselfAsOneStep() throws {
        try writeRunRecord()
        let before = try ProvenanceCompatFacts.project(sidecar: recordURL, projectRoot: projectRoot)
        let beforeEnvelope = try XCTUnwrap(ProvenanceEnvelopeReader.load(from: bundleURL))

        try runImport()

        let after = try ProvenanceCompatFacts.project(sidecar: recordURL, projectRoot: projectRoot)
        XCTAssertEqual(after.workflowName, before.workflowName, "the record is still the run's")
        XCTAssertEqual(after.argv, before.argv)
        XCTAssertEqual(after.toolName, before.toolName)
        XCTAssertEqual(after.toolVersion, before.toolVersion)
        XCTAssertEqual(after.exitStatus, before.exitStatus)
        XCTAssertEqual(after.explicitOptions, before.explicitOptions)
        XCTAssertEqual(after.defaultOptions, before.defaultOptions)
        XCTAssertEqual(after.resolvedDefaultOptions, before.resolvedDefaultOptions)
        XCTAssertEqual(after.recorded["createdAt"], before.recorded["createdAt"])
        XCTAssertEqual(after.steps.count, before.steps.count + 1, "the import is one more step")
        XCTAssertEqual(Array(after.steps.prefix(before.steps.count)), before.steps, "the run's steps stand as they were")
        for output in before.outputs {
            XCTAssertTrue(after.outputs.contains(output), "the run's output \(output.path) is still named")
        }

        let importStep = try XCTUnwrap(after.steps.last)
        XCTAssertEqual(importStep.toolName, "Sample metadata import")
        XCTAssertEqual(importStep.exitStatus, 0)
        XCTAssertEqual(Array(importStep.argv.prefix(3)), [CLICommandIdentity.executableName, "import", "metadata"])
        XCTAssertTrue(importStep.argv.contains("--bundle"))
        XCTAssertTrue(importStep.outputs.contains { $0.path.hasSuffix("Run.lungfish12s/metadata/sample_metadata.tsv") })
        XCTAssertTrue(after.outputs.contains { $0.path.hasSuffix("Run.lungfish12s/metadata/sample_metadata.tsv") })
        XCTAssertTrue(
            importStep.outputs.contains { $0.path.hasSuffix("Run.lungfish12s/metadata/sample_metadata_edits.json") }
        )
        XCTAssertTrue(after.outputs.contains { $0.path.hasSuffix("Run.lungfish12s/metadata/sample_metadata_edits.json") })
        let afterEnvelope = try XCTUnwrap(ProvenanceEnvelopeReader.load(from: bundleURL))
        XCTAssertEqual(afterEnvelope.steps.last?.dependsOn, [try XCTUnwrap(beforeEnvelope.steps.last).id])
    }

    /// A run record that exists and cannot be read stops the import, as in the app, and the result is as it was.
    func testAnUnreadableRunRecordStopsTheCLIImportAndLeavesTheResultAsItWas() throws {
        try Data("{".utf8).write(to: recordURL)

        XCTAssertThrowsError(try runImport())

        XCTAssertEqual(try Data(contentsOf: recordURL), Data("{".utf8), "the record is as it was")
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: bundleURL.appendingPathComponent("metadata/sample_metadata.tsv").path),
            "the metadata the import wrote is gone"
        )
    }

    /// METADATA-CLI-UNCHANGED-WORDS-BEFORE-RESTORE. A run record that cannot be read stops the import, and when the restore
    /// then throws, no line says the result is unchanged and the words name the metadata file left in it. The bundle folder
    /// is read-only, so the restore cannot remove the record it would put back (`ProvenancePublicationSnapshot.restore`).
    func testARestoreThatThrowsAfterAnUnreadableRecordNeverSaysTheResultIsUnchanged() throws {
        try XCTSkipIf(getuid() == 0, "root writes into a read-only folder, so the restore would not throw")
        try FileManager.default.createDirectory(
            at: bundleURL.appendingPathComponent("metadata", isDirectory: true),
            withIntermediateDirectories: true
        )
        try Data("{".utf8).write(to: recordURL)
        let bundlePath = bundleURL.path
        addTeardownBlock {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bundlePath)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: bundlePath)

        let (output, thrown) = capturingStandardOutput { try runImport() }

        XCTAssertNotNil(thrown, "the import stops")
        XCTAssertTrue(output.contains("could not be read"), output)
        XCTAssertFalse(output.contains("unchanged"), output)
        XCTAssertTrue(output.contains("could not be put back"), output)
        XCTAssertTrue(output.contains(bundleURL.appendingPathComponent("metadata/sample_metadata.tsv").path), output)
    }

    // MARK: - Fixtures

    /// A 12S result with its manifest and sample table, and no run record yet.
    private func writeTwelveSBundle() throws {
        let manifest = TwelveSAmpliconResultBundleManifest(
            outputName: "Run",
            analysisName: "Run",
            referencePath: "reference.fa",
            targetTablePath: "targets.tsv",
            countMatrixPath: "sample-target-counts.tsv",
            sampleTablePath: "samples.tsv",
            readFatePath: "read-fate.json",
            provenancePath: ProvenanceWriter.provenanceFilename
        )
        try TwelveSAmpliconResultBundle.writeManifest(manifest, to: bundleURL)
        try """
        sample\tsample_name\tinput_reads\texact_match_reads\tunresolved_reads\tambiguous_exact_reads\tchimera_candidate_reads\texact_match_percent\tunresolved_percent
        SampleA\tSample A\t10\t8\t2\t0\t0\t80.0\t20.0
        """.write(to: bundleURL.appendingPathComponent("samples.tsv"), atomically: true, encoding: .utf8)
    }

    /// The record the 12S run writes: its argv, its times and a matching step and a vsearch step with their versions.
    private func writeRunRecord() throws {
        let matching = ProvenanceStep(
            toolName: "lungfish-cli",
            toolVersion: "2026.11.16",
            argv: runArgv,
            durableReplayArgv: runArgv,
            exitStatus: 0,
            wallTimeSeconds: 42,
            startedAt: started,
            completedAt: started.addingTimeInterval(42)
        )
        let vsearch = ProvenanceStep(
            toolName: "vsearch",
            toolVersion: "2.30.0",
            argv: ["vsearch", "--uchime_denovo", "unresolved.fasta"],
            exitStatus: 0,
            wallTimeSeconds: 5,
            dependsOn: [matching.id],
            startedAt: started.addingTimeInterval(37),
            completedAt: started.addingTimeInterval(42)
        )
        let record = try ProvenanceRunBuilder(
            workflowName: "lungfish fastq 12s-match",
            workflowVersion: "2026.11.16",
            toolName: "lungfish-cli",
            toolVersion: "2026.11.16"
        )
        .argv(runArgv)
        .durableReplayArgv(runArgv)
        .options(explicit: ["reference": .string("ref.fa")], defaults: [:], resolved: ["threads": .integer(4)])
        .runtime(ProvenanceRuntimeIdentity())
        .step(matching)
        .step(vsearch)
        .output(bundleURL.appendingPathComponent("samples.tsv"), format: .text, role: .output)
        .complete(exitStatus: 0, startedAt: started, endedAt: started.addingTimeInterval(42))
        try ProvenanceWriter(signingProvider: nil).write(record, to: bundleURL)
    }

    /// `lungfish import metadata <sheet> --bundle <result> --quiet` with a one-row sheet. Returns the sheet.
    @discardableResult
    private func runImport() throws -> URL {
        let metadataURL = projectRoot.appendingPathComponent("twelve-s-metadata.csv")
        try "sample,site,cohort\nSampleA,Hilo,batch-1\n".write(to: metadataURL, atomically: true, encoding: .utf8)
        let command = try MetadataSubcommand.parse([metadataURL.path, "--bundle", bundleURL.path, "--quiet"])
        try command.run()
        return metadataURL
    }

    /// Runs `body` with standard output in a file and returns what it printed and what it threw.
    private func capturingStandardOutput(_ body: () throws -> Void) -> (String, (any Error)?) {
        let file = projectRoot.appendingPathComponent("stdout-\(UUID().uuidString).txt")
        FileManager.default.createFile(atPath: file.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: file) else { return ("", CocoaError(.fileWriteUnknown)) }
        fflush(stdout)
        let saved = dup(STDOUT_FILENO)
        dup2(handle.fileDescriptor, STDOUT_FILENO)
        var thrown: (any Error)?
        do {
            try body()
        } catch {
            thrown = error
        }
        fflush(stdout)
        dup2(saved, STDOUT_FILENO)
        close(saved)
        try? handle.close()
        return ((try? String(contentsOf: file, encoding: .utf8)) ?? "", thrown)
    }
}
