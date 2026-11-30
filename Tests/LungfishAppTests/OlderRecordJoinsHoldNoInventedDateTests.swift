// OlderRecordJoinsHoldNoInventedDateTests.swift - A join into an older record writes no time the reader made up
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero lane X3-6, RECORDS-IMPORT-OLD-STEP-TIMES-DERIVED and RECORDS-EDIT-AND-INGEST-JOIN-CARRY-INVENTED-DATE.
// An older record that holds no date at all is dated by the reader (`Reading.createdAtWasInvented`), with the date of its
// file or with 1970. A step of it with no time of its own took that date as `startedAt` and the date plus its wall time as
// `completedAt`, and a join kept those times, so a time nobody measured was written as a fact. The metadata edit and the
// FASTQ sample-sheet ingest also kept the date as the record's `createdAt`. A step with no time now keeps none, and a join
// into a record that holds no date dates it with its own run time. The freeze pins hold the facts of each joined record,
// captured on unchanged code with `ProvenanceCompatFacts` (RECORDING-PROVENANCE.md, Freeze, then change). Step times are not
// facts of that capture, so the fix leaves them green. These pins run no tool, so no number changes.

import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow
@testable import LungfishApp

@MainActor
final class OlderRecordJoinsHoldNoInventedDateTests: XCTestCase {
    private var root: URL!
    private var bundleURL: URL!

    /// The date of the older record's file, which the reader takes for the record's own when the record holds none.
    private let fileDate = Date(timeIntervalSince1970: 1_000_000_000)
    private let runArgv = ["lungfish-cli", "fastq", "12s-match", "reads.fastq", "--reference", "ref.fa"]

    private var recordURL: URL {
        bundleURL.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
    }

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "older-record-joins-no-invented-date")
        bundleURL = root.appendingPathComponent("run.lungfish12s", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    // MARK: - Freeze (green before the fix)

    /// Freeze. The facts of the record the sample metadata import writes into an older record.
    func testFreezeTheFactsOfAnImportJoinedIntoAnOlderRecord() throws {
        try writeTwelveSBundle()
        try writeOlderRecord(to: recordURL)
        _ = try importMetadata()

        let facts = try ProvenanceCompatFacts.project(sidecar: recordURL, projectRoot: root)

        XCTAssertEqual(facts.workflowName, "lungfish fastq 12s-match")
        XCTAssertEqual(facts.argv, runArgv)
        XCTAssertEqual(facts.exitStatus, 0)
        XCTAssertEqual(facts.steps.map(\.toolName), ["lungfish-cli", "Sample metadata import"])
        XCTAssertEqual(facts.steps.first?.argv, runArgv)
        XCTAssertTrue(facts.outputs.contains { $0.path.hasSuffix("sample_metadata.tsv") })
    }

    /// Freeze. The facts of the record a metadata edit writes into an older record.
    func testFreezeTheFactsOfAnEditJoinedIntoAnOlderRecord() throws {
        try writeTwelveSBundle()
        let result = try importMetadataResult()
        try writeOlderRecord(to: recordURL)
        try result.store.applyEdit(sampleId: "SampleA", column: "site", newValue: "Kona")

        let facts = try ProvenanceCompatFacts.project(sidecar: recordURL, projectRoot: root)

        XCTAssertEqual(facts.workflowName, "lungfish fastq 12s-match")
        XCTAssertEqual(facts.argv, runArgv)
        XCTAssertEqual(facts.exitStatus, 0)
        XCTAssertEqual(facts.steps.map(\.toolName), ["lungfish-cli", "Sample metadata edit"])
        XCTAssertEqual(facts.steps.first?.argv, runArgv)
        XCTAssertTrue(facts.outputs.contains { $0.path.hasSuffix("sample_metadata_edits.json") })
    }

    /// Freeze. The facts of the record a FASTQ sample-sheet ingest writes into an older record.
    func testFreezeTheFactsOfASampleSheetStepJoinedIntoAnOlderRecord() throws {
        let fastqBundle = try makeFASTQBundle()
        let record = fastqBundle.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
        try writeOlderRecord(to: record)
        try FASTQIngestionService.testingSaveSampleSheetMetadata(pair: try samplePair(in: fastqBundle), bundleURL: fastqBundle)

        let facts = try ProvenanceCompatFacts.project(sidecar: record, projectRoot: root)

        XCTAssertEqual(facts.workflowName, "lungfish fastq 12s-match")
        XCTAssertEqual(facts.argv, runArgv)
        XCTAssertEqual(facts.exitStatus, 0)
        XCTAssertEqual(facts.steps.map(\.toolName), ["lungfish-cli", LungfishAppIdentity.recordedToolName])
        XCTAssertEqual(facts.steps.first?.argv, runArgv)
        XCTAssertTrue(facts.outputs.contains { $0.path.hasSuffix("metadata.csv") })
    }

    // MARK: - RECORDS-IMPORT-OLD-STEP-TIMES-DERIVED

    /// The defect. An older step with no time of its own took the date the reader made up as `startedAt`, and the date plus
    /// its wall time as `completedAt`. The import kept both, so the joined record holds times nobody measured.
    func testAnImportIntoAnOlderRecordWhoseStepHoldsNoTimeWritesNoTimeTheReaderMadeUp() throws {
        try writeTwelveSBundle()
        try writeOlderRecord(to: recordURL)
        try assertTheFixtureIsAnOlderRecordWithNoDate(at: recordURL)

        _ = try importMetadata()

        let after = try XCTUnwrap(ProvenanceEnvelopeReader.read(fromSidecar: recordURL))
        assertNoStepHoldsAMadeUpTime(after.envelope, joinedStepName: "Sample metadata import")
    }

    /// The same for an older record that names only its command, whose one step the reader builds from that command.
    func testAnImportIntoAnOlderRecordThatNamesOnlyItsCommandWritesNoTimeTheReaderMadeUp() throws {
        try writeTwelveSBundle()
        try writeOlderRecord(to: recordURL, shape: .commandOnly)
        try assertTheFixtureIsAnOlderRecordWithNoDate(at: recordURL)

        _ = try importMetadata()

        let after = try XCTUnwrap(ProvenanceEnvelopeReader.read(fromSidecar: recordURL))
        assertNoStepHoldsAMadeUpTime(after.envelope, joinedStepName: "Sample metadata import")
    }

    /// The reader gives the step no time when it dated the record with 1970, which no file on disk can make it do.
    func testTheReaderGivesTheStepsOfARecordItDatedWith1970NoTime() throws {
        let reading = try ProvenanceEnvelopeReader.read(try olderRecordData())

        XCTAssertTrue(reading.createdAtWasInvented, "the record holds no date, so the reader dates it")
        XCTAssertEqual(reading.envelope.createdAt.timeIntervalSince1970, 0, accuracy: 1)
        let step = try XCTUnwrap(reading.envelope.steps.first)
        XCTAssertNil(step.startedAt, "the step holds no time of its own, and 1970 is not one")
        XCTAssertNil(step.completedAt, "1970 plus the wall time is not a time the step holds")
        XCTAssertEqual(step.wallTimeSeconds, 42, "the wall time is the step's own, so it stays")
    }

    /// Guard. A record that holds a date of its own gives a step with no time that date, as before. The date is a fact there.
    func testAnImportIntoAnOlderRecordThatHoldsADateKeepsTheTimeItGaveAStepWithNoTime() throws {
        try writeTwelveSBundle()
        let recorded = Date(timeIntervalSince1970: 1_700_000_000)
        try writeOlderRecord(to: recordURL, rootStartedAt: recorded)
        let before = try XCTUnwrap(ProvenanceEnvelopeReader.read(fromSidecar: recordURL))
        XCTAssertFalse(before.createdAtWasInvented, "the record holds a date, so the reader dates nothing")

        _ = try importMetadata()

        let after = try XCTUnwrap(ProvenanceEnvelopeReader.read(fromSidecar: recordURL)).envelope
        let older = try XCTUnwrap(after.steps.first)
        XCTAssertEqual(try XCTUnwrap(older.startedAt).timeIntervalSince1970, recorded.timeIntervalSince1970, accuracy: 1)
        XCTAssertEqual(after.createdAt.timeIntervalSince1970, recorded.timeIntervalSince1970, accuracy: 1)
    }

    // MARK: - RECORDS-EDIT-AND-INGEST-JOIN-CARRY-INVENTED-DATE

    /// The defect, edit. An edit into an older record that no import joined read it with `load(from:)` and wrote the date the
    /// reader made up as the record's `createdAt`. The joined record takes the edit's own time.
    func testAMetadataEditIntoAnOlderRecordWithNoDateWritesTheEditsTimeAndNoTimeTheReaderMadeUp() throws {
        try writeTwelveSBundle()
        let result = try importMetadataResult()
        try writeOlderRecord(to: recordURL)
        try assertTheFixtureIsAnOlderRecordWithNoDate(at: recordURL)

        let began = Date()
        try result.store.applyEdit(sampleId: "SampleA", column: "site", newValue: "Kona")
        let ended = Date()

        let after = try XCTUnwrap(ProvenanceEnvelopeReader.read(fromSidecar: recordURL))
        assertCreatedAt(of: after.envelope, between: began, and: ended)
        assertNoStepHoldsAMadeUpTime(after.envelope, joinedStepName: "Sample metadata edit")
    }

    /// The defect, ingest. A sample-sheet metadata step joined into an older record that holds no date wrote the date the
    /// reader made up as the record's `createdAt`. The joined record takes the step's own time.
    func testASampleSheetStepJoinedIntoAnOlderRecordWithNoDateWritesItsTimeAndNoTimeTheReaderMadeUp() throws {
        let fastqBundle = try makeFASTQBundle()
        let record = fastqBundle.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
        try writeOlderRecord(to: record)
        try assertTheFixtureIsAnOlderRecordWithNoDate(at: record)

        let began = Date()
        try FASTQIngestionService.testingSaveSampleSheetMetadata(pair: try samplePair(in: fastqBundle), bundleURL: fastqBundle)
        let ended = Date()

        let after = try XCTUnwrap(ProvenanceEnvelopeReader.read(fromSidecar: record))
        assertCreatedAt(of: after.envelope, between: began, and: ended)
        assertNoStepHoldsAMadeUpTime(after.envelope, joinedStepName: LungfishAppIdentity.recordedToolName)
    }

    // MARK: - Assertions

    private func assertTheFixtureIsAnOlderRecordWithNoDate(at url: URL) throws {
        let before = try XCTUnwrap(ProvenanceEnvelopeReader.read(fromSidecar: url))
        XCTAssertEqual(before.shape, .primitive, "the fixture is an older record the reader reshapes")
        XCTAssertTrue(before.createdAtWasInvented, "the fixture holds no date, so the reader dates it")
        XCTAssertEqual(before.envelope.createdAt.timeIntervalSince1970, fileDate.timeIntervalSince1970, accuracy: 1)
    }

    /// The older step holds no time, no step time is the file's date, that date plus the wall time or a 1970 date, and the
    /// joined step keeps the times of its own run.
    private func assertNoStepHoldsAMadeUpTime(
        _ envelope: ProvenanceEnvelope,
        joinedStepName: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(envelope.steps.count, 2, "the older step and the joined one", file: file, line: line)
        guard let older = envelope.steps.first, let joined = envelope.steps.last else { return }
        XCTAssertNil(older.startedAt, "the older step holds no time of its own", file: file, line: line)
        XCTAssertNil(older.completedAt, "the older step holds no time of its own", file: file, line: line)
        XCTAssertEqual(older.wallTimeSeconds, 42, "the wall time is the older step's own, so it stays", file: file, line: line)
        var times: [Date] = []
        for step in envelope.steps {
            if let startedAt = step.startedAt { times.append(startedAt) }
            if let completedAt = step.completedAt { times.append(completedAt) }
        }
        let madeUp: [Date] = times.filter { isATimeTheReaderMadeUp($0) }
        XCTAssertEqual(madeUp, [], "no step holds the file's date, a time derived from it or a 1970 date", file: file, line: line)
        XCTAssertEqual(joined.toolName, joinedStepName, file: file, line: line)
        XCTAssertNotNil(joined.startedAt, "the joined step holds the times of its own run", file: file, line: line)
        XCTAssertNotNil(joined.completedAt, "the joined step holds the times of its own run", file: file, line: line)
    }

    /// The file's date, that date plus the older step's 42 seconds of wall time, or a date in 1970.
    private func isATimeTheReaderMadeUp(_ time: Date) -> Bool {
        let seconds = time.timeIntervalSince1970
        let fromFileDate = abs(seconds - fileDate.timeIntervalSince1970) < 1
        let fromFileDateAndWallTime = abs(seconds - fileDate.timeIntervalSince1970 - 42) < 1
        return fromFileDate || fromFileDateAndWallTime || seconds < 946_684_800
    }

    private func assertCreatedAt(
        of envelope: ProvenanceEnvelope,
        between began: Date,
        and ended: Date,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertNotEqual(envelope.createdAt, fileDate, "the date of the older record's file is not the record's date", file: file, line: line)
        XCTAssertGreaterThanOrEqual(envelope.createdAt.timeIntervalSince1970, began.timeIntervalSince1970 - 2, file: file, line: line)
        XCTAssertLessThanOrEqual(envelope.createdAt.timeIntervalSince1970, ended.timeIntervalSince1970 + 2, file: file, line: line)
    }

    // MARK: - Fixtures

    private enum OlderShape {
        /// One step that names its command and wall time and no time.
        case stepWithNoTime
        /// No steps at all, so the reader builds the one step from the record's command and wall time.
        case commandOnly
    }

    /// An older record the reader reshapes. It holds no date key at the top, and no step holds a time of its own.
    private func olderRecordData(shape: OlderShape = .stepWithNoTime, rootStartedAt: Date? = nil) throws -> Data {
        var record: [String: Any] = [
            "workflowName": "lungfish fastq 12s-match",
            "toolName": "lungfish-cli",
            "toolVersion": "2026.11.16",
            "argv": runArgv,
            "exitStatus": 0,
        ]
        switch shape {
        case .stepWithNoTime:
            record["steps"] = [[
                "toolName": "lungfish-cli",
                "toolVersion": "2026.11.16",
                "argv": runArgv,
                "exitStatus": 0,
                "wallTimeSeconds": 42,
            ] as [String: Any]]
        case .commandOnly:
            record["wallTimeSeconds"] = 42
        }
        if let rootStartedAt {
            record["startedAt"] = ISO8601DateFormatter().string(from: rootStartedAt)
        }
        return try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
    }

    /// Writes the older record and sets the date of its file to a known old date, which the reader takes for the record's.
    private func writeOlderRecord(to url: URL, shape: OlderShape = .stepWithNoTime, rootStartedAt: Date? = nil) throws {
        try olderRecordData(shape: shape, rootStartedAt: rootStartedAt).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: fileDate], ofItemAtPath: url.path)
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

    private func importMetadata() throws -> URL {
        try XCTUnwrap(importMetadataResult().metadataURL)
    }

    /// A FASTQ bundle folder with its reads file, which holds no record yet.
    private func makeFASTQBundle() throws -> URL {
        let fastqBundle = root.appendingPathComponent("SampleA.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: fastqBundle, withIntermediateDirectories: true)
        try Data([0x1f, 0x8b, 0x08, 0x00]).write(to: fastqBundle.appendingPathComponent("SampleA.fastq.gz"))
        return fastqBundle
    }

    private func samplePair(in fastqBundle: URL) throws -> FASTQFilePair {
        let fastqURL = fastqBundle.appendingPathComponent("SampleA.fastq.gz")
        let sampleSheetURL = root.appendingPathComponent("samples.csv")
        try "sample,r1,collection_site\nSampleA,\(fastqURL.path),Site 12\n"
            .write(to: sampleSheetURL, atomically: true, encoding: .utf8)
        return FASTQFilePair(
            r1: fastqURL,
            r2: nil,
            sampleNameOverride: "SampleA",
            metadata: ["collection_site": "Site 12"],
            sampleSheetURL: sampleSheetURL
        )
    }
}
