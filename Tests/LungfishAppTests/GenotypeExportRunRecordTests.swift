// GenotypeExportRunRecordTests.swift - A genotyping result's export and audit read its run's record
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// GENOTYPE-EXPORT-WRITES-IMPORT-RECORD (backlog-zero lane X2-6, review W13-4 F1). A genotyping result that holds its
// run's record and the record of a sample metadata import gave the import's record to the menu's provenance export, to its
// pin gate and to the audit-only lookup, so a file handed on lacked the run's steps, tool versions and checkpoint reuse.
// The window route is the walk line. These tests drive the same lookup each route calls, with the same closure the menu
// passes to the export resolver.

import XCTest
import LungfishCore
@testable import LungfishApp
@testable import LungfishWorkflow

@MainActor
final class GenotypeExportRunRecordTests: XCTestCase {
    private var root: URL!
    private let runName = AffectedResults.RecordName.fullLengthONTMHCGenotype
    private let runFilename = FullLengthONTMHCGenotypingRunRequest.provenanceFilename

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("genotype-export-run-record-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private enum ImportRecord {
        case envelope
        case olderFormat
    }

    /// A genotyping result folder that holds its run's record and the record of a sample metadata import.
    private func makeResult(importRecord: ImportRecord) throws -> URL {
        let folder = root.appendingPathComponent("project.lungfish/Analyses/sample.lungfishgenotype", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var run = ProvenanceEnvelope.fixture()
        run.workflowName = runName
        try ProvenanceWriter(signingProvider: nil).write(run, toSidecar: folder.appendingPathComponent(runFilename))
        switch importRecord {
        case .envelope:
            var imported = ProvenanceEnvelope.fixture()
            imported.workflowName = AffectedResults.RecordName.sampleMetadataImport
            try ProvenanceWriter(signingProvider: nil).write(imported, to: folder)
        case .olderFormat:
            let legacy = WorkflowRun(
                name: "legacy import", startTime: Date(timeIntervalSince1970: 100), endTime: Date(timeIntervalSince1970: 108),
                status: .completed, steps: []
            )
            try ProvenanceJSON.encoder.encode(legacy).write(
                to: folder.appendingPathComponent(ProvenanceRecorder.provenanceFilename), options: .atomic
            )
        }
        return folder
    }

    /// The menu route. The sidebar selection is the result, and the resolver asks the lookup for its record.
    func testTheMenuExportOfAResultHoldingBothRecordsIsTheRunsRecord() throws {
        let folder = try makeResult(importRecord: .envelope)

        let resolution = AppProvenanceExportSourceResolver.resolve(
            viewerCandidates: [],
            sidebarSelection: folder,
            findRecord: { url in
                guard let found = ProvenanceRecorder.findProvenanceReading(for: url) else { return nil }
                return (sidecarURL: found.sidecarURL, envelope: found.reading.envelope)
            }
        )

        guard case .resolved(let source) = resolution else { return XCTFail("the selected result has a record") }
        XCTAssertEqual(source.sourceSidecarURL.lastPathComponent, runFilename)
        XCTAssertEqual(source.envelope.workflowName, runName)
    }

    /// The pin gate route. The shape it reads is the shape of the run's record, not of the import's older record.
    func testThePinGateReadsTheShapeOfTheRunsRecord() throws {
        let folder = try makeResult(importRecord: .olderFormat)

        XCTAssertEqual(ProvenanceExportRequest.recordShape(selectedURL: folder, sidecarURL: nil), .envelope)
    }

    /// The audit-only route. The audit reports the sidecar it read, and it is the run's.
    func testTheAuditOfAResultHoldingBothRecordsReadsTheRunsRecord() throws {
        let folder = try makeResult(importRecord: .envelope)
        let item = ProvenanceInspectableItem(
            url: folder, sidebarType: .genotypeResultBundle, contentMode: .genotype, displayName: folder.lastPathComponent
        )

        let audit = ProvenanceCoverageMonitor().audit(item)

        XCTAssertEqual(audit.sidecarURL?.lastPathComponent, runFilename)
    }
}
