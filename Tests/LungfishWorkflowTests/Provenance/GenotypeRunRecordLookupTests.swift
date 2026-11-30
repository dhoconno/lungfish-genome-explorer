// GenotypeRunRecordLookupTests.swift - A genotyping result's lookup reads its run's record before an import's
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// GENOTYPE-EXPORT-WRITES-IMPORT-RECORD. A sample metadata import into a genotyping result writes
// `.lungfish-provenance.json` in the result folder, and the folder lookup read it before the run's
// `full-length-ont-mhc-genotyping-provenance.json`. Every reader of the shared lookup then got the import's record for
// a result that held both.

import XCTest
@testable import LungfishWorkflow

final class GenotypeRunRecordLookupTests: XCTestCase {
    private var root: URL!
    private let runName = AffectedResults.RecordName.fullLengthONTMHCGenotype
    private let importName = AffectedResults.RecordName.sampleMetadataImport

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("genotype-run-record-lookup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// A genotyping result folder with the run's record and, when asked, the record of a sample metadata import.
    private func makeResult(_ name: String, run: Bool, imported: Bool) throws -> URL {
        let folder = root.appendingPathComponent("\(name).lungfishgenotype", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if run {
            var envelope = ProvenanceEnvelope.fixture()
            envelope.workflowName = runName
            try ProvenanceWriter(signingProvider: nil).write(
                envelope, toSidecar: folder.appendingPathComponent(FullLengthONTMHCGenotypingRunRequest.provenanceFilename)
            )
        }
        if imported {
            var envelope = ProvenanceEnvelope.fixture()
            envelope.workflowName = importName
            try ProvenanceWriter(signingProvider: nil).write(envelope, to: folder)
        }
        return folder
    }

    /// The defect. The import's record sat first among the folder's candidates and was returned.
    func testAResultHoldingBothRecordsFindsTheRunsRecord() throws {
        let folder = try makeResult("both", run: true, imported: true)

        let found = try XCTUnwrap(ProvenanceRecorder.findProvenanceReading(for: folder))

        XCTAssertEqual(found.sidecarURL.lastPathComponent, FullLengthONTMHCGenotypingRunRequest.provenanceFilename)
        XCTAssertEqual(found.reading.envelope.workflowName, runName)
        XCTAssertEqual(ProvenanceRecorder.findProvenanceEnvelope(for: folder)?.envelope.workflowName, runName)
    }

    /// A result with no run record keeps the record the lookup finds there.
    func testAResultWithOnlyAnImportRecordFindsIt() throws {
        let folder = try makeResult("import-only", run: false, imported: true)

        let found = try XCTUnwrap(ProvenanceRecorder.findProvenanceReading(for: folder))

        XCTAssertEqual(found.reading.envelope.workflowName, importName)
    }

    /// A result with no import keeps its run's record.
    func testAResultWithOnlyTheRunsRecordFindsIt() throws {
        let folder = try makeResult("run-only", run: true, imported: false)

        let found = try XCTUnwrap(ProvenanceRecorder.findProvenanceReading(for: folder))

        XCTAssertEqual(found.sidecarURL.lastPathComponent, FullLengthONTMHCGenotypingRunRequest.provenanceFilename)
        XCTAssertEqual(found.reading.envelope.workflowName, runName)
    }

    /// A run record that cannot be read does not hide the record beside it.
    func testAResultWhoseRunRecordCannotBeReadFindsTheImportsRecord() throws {
        let folder = try makeResult("unreadable-run", run: false, imported: true)
        try "this is not a record".write(
            to: folder.appendingPathComponent(FullLengthONTMHCGenotypingRunRequest.provenanceFilename),
            atomically: true, encoding: .utf8
        )

        let found = try XCTUnwrap(ProvenanceRecorder.findProvenanceReading(for: folder))

        XCTAssertEqual(found.reading.envelope.workflowName, importName)
    }
}
