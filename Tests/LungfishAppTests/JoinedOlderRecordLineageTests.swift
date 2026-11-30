// JoinedOlderRecordLineageTests.swift - The lineage keeps the older record a metadata import joined
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero lane X3-6, PROVLINEAGE-ORDER-VS-JOINED-CREATEDAT. The lineage resolver keeps a producer found by checksum
// only when its `createdAt` is no later than the consumer's (`ProvenanceLineageResolver.visitDependency`). An import into an
// older record that holds no date now dates the joined record with the import's own run time, so a record made from that
// run's output before the import (X, older, dateless, imported at T3; Y, made from X's output at T2 earlier than T3) found X
// later than itself, and the lineage stopped at Y with no words. The producer is found by checksum here because the
// recorded path of the output is another machine's, as in a project that was copied. No tool runs, so no number changes.

import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow
@testable import LungfishApp

@MainActor
final class JoinedOlderRecordLineageTests: XCTestCase {
    private var root: URL!
    private var project: URL!
    private var bundleURL: URL!

    /// The date of the older record's file, which the reader takes for the record's own when the record holds none.
    private let fileDate = Date(timeIntervalSince1970: 1_000_000_000)
    /// When the consumer was made, after the older record's file and before the import that joins the older record.
    private let consumerStart = Date(timeIntervalSince1970: 1_790_000_000)
    private let outputSHA = String(repeating: "d", count: 64)
    private let recordedOutputPath = "/elsewhere/Original.lungfish/Analyses/run.lungfish12s/counts.tsv"
    private let runArgv = ["lungfish-cli", "fastq", "12s-match", "reads.fastq", "--reference", "ref.fa"]

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "joined-older-record-lineage")
        project = root.appendingPathComponent("Copy.lungfish", isDirectory: true)
        bundleURL = project.appendingPathComponent("Analyses/run.lungfish12s", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: project.appendingPathComponent("Analyses/consumer-1", isDirectory: true),
            withIntermediateDirectories: true
        )
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    func testTheLineageOfARecordMadeBeforeAnImportStillReachesTheOlderRecordTheImportJoined() throws {
        try writeTwelveSBundle()
        try writeOlderRecordThatMadeAFile()
        let consumer = try writeConsumerRecord()
        let expected = ["lungfish fastq 12s-match", "consumer run"]

        XCTAssertEqual(try lineageNames(of: consumer), expected, "before the import the lineage reaches the older record")

        _ = try XCTUnwrap(importMetadataResult().metadataURL)

        XCTAssertEqual(try lineageNames(of: consumer), expected, "after the import the lineage still reaches it")
    }

    func testTheLineageOfARecordMadeBeforeAMetadataEditStillReachesTheOlderRecordTheEditJoined() throws {
        try writeTwelveSBundle()
        let result = try importMetadataResult()
        // This overwrites the record the import wrote, so the edit joins the older record that holds no date.
        try writeOlderRecordThatMadeAFile()
        let consumer = try writeConsumerRecord()
        let expected = ["lungfish fastq 12s-match", "consumer run"]

        XCTAssertEqual(try lineageNames(of: consumer), expected, "before the edit the lineage reaches the older record")

        try result.store.applyEdit(sampleId: "SampleA", column: "site", newValue: "Kona")

        XCTAssertEqual(try lineageNames(of: consumer), expected, "after the edit the lineage still reaches it")
    }

    /// The order still holds: a run after the consumer that made the same bytes, with its own times, is not where the
    /// consumer got them.
    func testALaterRecordThatMadeTheSameBytesWithItsOwnTimesIsStillLeftOut() throws {
        let consumer = try writeConsumerRecord()
        let rerun = project.appendingPathComponent("Analyses/rerun-1", isDirectory: true)
        try FileManager.default.createDirectory(at: rerun, withIntermediateDirectories: true)
        let later = WorkflowRun(
            name: "later run",
            startTime: consumerStart.addingTimeInterval(1_000),
            endTime: consumerStart.addingTimeInterval(1_001),
            status: .completed,
            steps: [
                StepExecution(
                    toolName: "later-tool", toolVersion: "1.0",
                    command: ["later-tool", "run"],
                    inputs: [],
                    outputs: [FileRecord(path: recordedOutputPath, sha256: outputSHA, sizeBytes: 4, format: nil, role: .output)],
                    exitCode: 0, wallTime: 1
                ),
            ]
        )
        try ProvenanceJSON.encoder.encode(later).write(
            to: rerun.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
        )

        XCTAssertEqual(try lineageNames(of: consumer), ["consumer run"], "a later run is not where the consumer got its file")
    }

    // MARK: - Fixtures

    private func lineageNames(of sidecar: URL) throws -> [String] {
        let envelope = try XCTUnwrap(ProvenanceEnvelopeReader.load(fromSidecar: sidecar))
        return ProvenanceLineageResolver().resolve(envelope: envelope, sidecarURL: sidecar).map(\.envelope.workflowName)
    }

    /// The older record: no date at the top, and one step that made a file, which names the checksum of that file.
    private func writeOlderRecordThatMadeAFile() throws {
        let record: [String: Any] = [
            "workflowName": "lungfish fastq 12s-match",
            "toolName": "lungfish-cli",
            "toolVersion": "2026.11.16",
            "argv": runArgv,
            "exitStatus": 0,
            "steps": [[
                "toolName": "lungfish-cli",
                "toolVersion": "2026.11.16",
                "argv": runArgv,
                "exitStatus": 0,
                "wallTimeSeconds": 42,
                "outputs": [["path": recordedOutputPath, "sha256": outputSHA] as [String: Any]],
            ] as [String: Any]],
        ]
        let url = bundleURL.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
        try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: fileDate], ofItemAtPath: url.path)
    }

    /// A record made from the older record's output at `consumerStart`, which names the output by its checksum and by the
    /// path of the machine that made it, so the walk finds its producer by checksum.
    private func writeConsumerRecord() throws -> URL {
        let run = WorkflowRun(
            name: "consumer run",
            startTime: consumerStart,
            endTime: consumerStart.addingTimeInterval(1),
            status: .completed,
            steps: [
                StepExecution(
                    toolName: "consumer-tool", toolVersion: "1.0",
                    command: ["consumer-tool", "run"],
                    inputs: [FileRecord(path: recordedOutputPath, sha256: outputSHA, sizeBytes: 4, format: nil, role: .input)],
                    outputs: [],
                    exitCode: 0, wallTime: 1
                ),
            ]
        )
        let url = project.appendingPathComponent("Analyses/consumer-1").appendingPathComponent(
            ProvenanceRecorder.provenanceFilename
        )
        try ProvenanceJSON.encoder.encode(run).write(to: url)
        return url
    }

    /// A 12S result bundle with its manifest and sample table, and no run record yet.
    private func writeTwelveSBundle() throws {
        let manifest = TwelveSAmpliconResultBundleManifest(
            outputName: "run",
            analysisName: "run",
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

    /// The import the Inspector and the 12S viewer run, with a one-row metadata file.
    private func importMetadataResult() throws -> SampleMetadataBundleImportResult {
        let sourceURL = root.appendingPathComponent("metadata.tsv")
        let metadata = Data("sample\tsite\nSampleA\tHilo\n".utf8)
        try metadata.write(to: sourceURL)
        let knownSampleIds = try ResultBundleSampleMetadataResolver.knownSampleIDs(in: bundleURL)
        let scanResult = try SampleMetadataStore.scanForSampleColumn(csvData: metadata, knownSampleIds: knownSampleIds)
        return try SampleMetadataBundleImportService().importMetadata(
            data: metadata,
            sourceURL: sourceURL,
            scanResult: scanResult,
            sampleColumnIndex: try XCTUnwrap(scanResult.bestColumn).index,
            knownSampleIds: knownSampleIds,
            bundleURL: bundleURL
        )
    }
}
