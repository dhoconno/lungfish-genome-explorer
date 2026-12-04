// SampleMetadataImportRecordJoinTests.swift - A join states no exit status that the standing record left out
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero lane W3B-4, RECORD-JOIN-INVENTS-EXIT-0. A standing record of the older format may state no exit status.
// Both joins, the sample metadata import's (`appending`) and the annotation import's (`joiningTheStandingRecord`), wrote
// `existing.exitStatus ?? 0`, so the joined record claimed an exit status of 0 for a run that nobody recorded ending.

import XCTest
@testable import LungfishWorkflow

final class SampleMetadataImportRecordJoinTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("record-join-exit-status-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root {
            try? FileManager.default.removeItem(at: root)
        }
        root = nil
    }

    /// A record of the older format, read as the joins read it. Its step states no exit status, and its root states the one
    /// given or, by default, none.
    private func olderRecord(exitStatus: Int? = nil) throws -> ProvenanceEnvelopeReader.Reading {
        let argv = ["lungfish-cli", "fastq", "12s-match", "reads.fastq"]
        var record: [String: Any] = [
            "workflowName": "lungfish fastq 12s-match",
            "toolName": "lungfish-cli",
            "toolVersion": "2026.11.16",
            "argv": argv,
            "steps": [
                ["toolName": "lungfish-cli", "toolVersion": "2026.11.16", "argv": argv, "wallTimeSeconds": 42] as [String: Any]
            ],
        ]
        if let exitStatus {
            record["exitStatus"] = exitStatus
        }
        let url = root.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
        try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]).write(to: url)
        let reading = try XCTUnwrap(ProvenanceEnvelopeReader.read(fromSidecar: url))
        XCTAssertEqual(reading.envelope.exitStatus, exitStatus, "the reader keeps what the record states")
        return reading
    }

    private func appendedToTheRecord(_ reading: ProvenanceEnvelopeReader.Reading) -> ProvenanceEnvelope {
        appending(
            ProvenanceEnvelope.fixture(), to: reading,
            startedAt: Date(timeIntervalSince1970: 100), endedAt: Date(timeIntervalSince1970: 101)
        )
    }

    func testTheAnnotationImportJoinStatesNoExitStatusThatTheStandingRecordLeftOut() throws {
        let reading = try olderRecord()

        let joined = joiningTheStandingRecord(ProvenanceEnvelope.fixture(), standing: reading)

        XCTAssertNil(joined.exitStatus, "the standing record stated no exit status, so the joined record states none")
        XCTAssertEqual(joined.status, reading.envelope.status, "the status is its own field and does not move")
    }

    func testTheSampleMetadataImportJoinStatesNoExitStatusThatTheStandingRecordLeftOut() throws {
        let reading = try olderRecord()

        let joined = appendedToTheRecord(reading)

        XCTAssertNil(joined.exitStatus, "the standing record stated no exit status, so the joined record states none")
        XCTAssertEqual(joined.status, reading.envelope.status, "the status is its own field and does not move")
    }

    /// Pin. A record that states its exit status keeps it through both joins.
    func testBothJoinsKeepTheExitStatusThatTheStandingRecordStated() throws {
        let reading = try olderRecord(exitStatus: 1)

        XCTAssertEqual(joiningTheStandingRecord(ProvenanceEnvelope.fixture(), standing: reading).exitStatus, 1)
        XCTAssertEqual(appendedToTheRecord(reading).exitStatus, 1)
    }
}
