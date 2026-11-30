// SampleMetadataImportOlderRecordDateTests.swift - A metadata import never writes a date the reader made up
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// RECORDS-IMPORT-OLD-SHAPE-RESHAPED (BIO review of RECORDS, R1). The import joins the record that stands in a bundle as a
// later step. An older record that holds no date at all is dated by the reader, with the date of its file or with 1970
// (`Reading.createdAtWasInvented`), and the join kept that date as the record's `createdAt`, so a date nobody recorded was
// written as a fact. The joined record takes the import's own run time instead, and every time an older record holds stays.
// These pins use no tool run, so no number changes.

import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow
@testable import LungfishApp

@MainActor
final class SampleMetadataImportOlderRecordDateTests: XCTestCase {
    private var root: URL!
    private var bundleURL: URL!

    /// The date of the older record's file, which the reader takes for the record's own when the record holds none.
    private let fileDate = Date(timeIntervalSince1970: 1_000_000_000)
    /// The times an older record's own step holds.
    private let stepStart = Date(timeIntervalSince1970: 1_790_000_000)
    private let stepEnd = Date(timeIntervalSince1970: 1_790_000_042)
    private let runArgv = ["lungfish-cli", "fastq", "12s-match", "reads.fastq", "--reference", "ref.fa"]

    private var recordURL: URL {
        bundleURL.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
    }

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "metadata-import-older-record-date")
        bundleURL = root.appendingPathComponent("run.lungfish12s", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// The defect. An older record with no date of its own, whose step holds its own times, read as the date of its file,
    /// and the import wrote that date as the joined record's `createdAt`.
    func testAnImportIntoAnOlderRecordWithNoDateWritesNoDateTheReaderMadeUp() throws {
        try writeTwelveSBundle()
        try writeOlderRecordWithNoDate()
        let before = try XCTUnwrap(ProvenanceEnvelopeReader.read(fromSidecar: recordURL))
        XCTAssertEqual(before.shape, .primitive, "the fixture is an older record the reader reshapes")
        XCTAssertTrue(before.createdAtWasInvented, "the fixture holds no date, so the reader dates it")
        XCTAssertEqual(before.envelope.createdAt.timeIntervalSince1970, fileDate.timeIntervalSince1970, accuracy: 1)

        let importBegan = Date()
        _ = try importMetadata()
        let importEnded = Date()

        let after = try XCTUnwrap(ProvenanceEnvelopeReader.read(fromSidecar: recordURL))
        let createdAt = after.envelope.createdAt
        XCTAssertNotEqual(createdAt, fileDate, "the date of the older record's file is not the record's date")
        XCTAssertGreaterThanOrEqual(createdAt.timeIntervalSince1970, importBegan.timeIntervalSince1970 - 2)
        XCTAssertLessThanOrEqual(createdAt.timeIntervalSince1970, importEnded.timeIntervalSince1970 + 2)
        XCTAssertEqual(after.shape, .envelope)
        XCTAssertFalse(after.createdAtWasInvented, "the joined record holds a date, the one of the import")

        let written = [createdAt] + after.envelope.steps.flatMap { [$0.startedAt, $0.completedAt] }.compactMap { $0 }
        XCTAssertFalse(written.contains(fileDate), "no date of the older record's file is written")
        XCTAssertFalse(written.contains(Date(timeIntervalSince1970: 0)), "no 1970 date is written")
    }

    /// The older record's own times stay, and the import is one later step with its own times.
    func testTheOlderRecordsOwnStepTimesStayAndTheImportIsALaterStep() throws {
        try writeTwelveSBundle()
        try writeOlderRecordWithNoDate()
        _ = try importMetadata()

        let after = try XCTUnwrap(ProvenanceEnvelopeReader.read(fromSidecar: recordURL)).envelope
        XCTAssertEqual(after.steps.count, 2)
        XCTAssertEqual(
            try XCTUnwrap(after.steps.first?.startedAt).timeIntervalSince1970, stepStart.timeIntervalSince1970, accuracy: 1
        )
        XCTAssertEqual(
            try XCTUnwrap(after.steps.first?.completedAt).timeIntervalSince1970, stepEnd.timeIntervalSince1970, accuracy: 1
        )
        let importStep = try XCTUnwrap(after.steps.last)
        XCTAssertEqual(importStep.toolName, "Sample metadata import")
        XCTAssertNotNil(importStep.startedAt)
        XCTAssertNotNil(importStep.completedAt)
    }

    /// Guard. An older record that holds a date of its own under one of the reader's date keys keeps it. The reader dated
    /// nothing, so `createdAtWasInvented` is false and the import takes no date of its own for the record.
    func testAnImportIntoAnOlderRecordThatHoldsItsOwnDateKeepsThatDate() throws {
        try writeTwelveSBundle()
        let recorded = Date(timeIntervalSince1970: 1_700_000_000)
        try writeOlderRecordWithNoDate(startedAt: recorded)
        let before = try XCTUnwrap(ProvenanceEnvelopeReader.read(fromSidecar: recordURL))
        XCTAssertEqual(before.shape, .primitive, "the fixture is an older record the reader reshapes")
        XCTAssertFalse(before.createdAtWasInvented, "the record holds a date, so the reader dates nothing")
        XCTAssertEqual(before.envelope.createdAt.timeIntervalSince1970, recorded.timeIntervalSince1970, accuracy: 1)

        _ = try importMetadata()

        let after = try XCTUnwrap(ProvenanceEnvelopeReader.read(fromSidecar: recordURL))
        XCTAssertEqual(after.envelope.createdAt.timeIntervalSince1970, recorded.timeIntervalSince1970, accuracy: 1)
        XCTAssertFalse(after.createdAtWasInvented)
    }

    /// Guard. A bare run holds the start it recorded, so that start stays the record's date after the import.
    func testAnImportIntoABareRunKeepsTheStartTheRunRecorded() throws {
        try writeTwelveSBundle()
        let run = WorkflowRun(
            name: "lungfish fastq 12s-match",
            startTime: stepStart,
            endTime: stepEnd,
            status: .completed,
            appVersion: "Lungfish 2026.11.16 (14224)",
            hostOS: "macOS 26.1 (arm64)"
        )
        try ProvenanceJSON.encoder.encode(run).write(to: recordURL)
        let before = try XCTUnwrap(ProvenanceEnvelopeReader.read(fromSidecar: recordURL))
        XCTAssertEqual(before.shape, .workflowRun)
        XCTAssertFalse(before.createdAtWasInvented)

        _ = try importMetadata()

        let after = try XCTUnwrap(ProvenanceEnvelopeReader.read(fromSidecar: recordURL))
        XCTAssertEqual(after.envelope.createdAt.timeIntervalSince1970, stepStart.timeIntervalSince1970, accuracy: 1)
        XCTAssertFalse(after.createdAtWasInvented)
    }

    // MARK: - Fixtures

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

    /// An older record the reader reshapes: it names a run and one step with that step's own times, and it holds no date at
    /// the top, so the reader dates it with the date of its file, which this sets to a known old date.
    private func writeOlderRecordWithNoDate(startedAt recordedStart: Date? = nil) throws {
        let formatter = ISO8601DateFormatter()
        var record: [String: Any] = [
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
                "startedAt": formatter.string(from: stepStart),
                "completedAt": formatter.string(from: stepEnd),
                "wallTimeSeconds": 42,
            ]],
        ]
        if let recordedStart {
            record["startedAt"] = formatter.string(from: recordedStart)
        }
        try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]).write(to: recordURL)
        try FileManager.default.setAttributes([.modificationDate: fileDate], ofItemAtPath: recordURL.path)
    }

    /// The import the Inspector and the 12S viewer run, with a one-row metadata file. Returns the metadata the bundle keeps.
    private func importMetadata() throws -> URL {
        let sourceURL = root.appendingPathComponent("metadata.tsv")
        let metadata = Data("sample\tsite\nSampleA\tHilo\n".utf8)
        try metadata.write(to: sourceURL)
        let knownSampleIds = try ResultBundleSampleMetadataResolver.knownSampleIDs(in: bundleURL)
        let scanResult = try SampleMetadataStore.scanForSampleColumn(csvData: metadata, knownSampleIds: knownSampleIds)
        let result = try SampleMetadataBundleImportService().importMetadata(
            data: metadata,
            sourceURL: sourceURL,
            scanResult: scanResult,
            sampleColumnIndex: try XCTUnwrap(scanResult.bestColumn).index,
            knownSampleIds: knownSampleIds,
            bundleURL: bundleURL
        )
        return try XCTUnwrap(result.metadataURL)
    }
}
