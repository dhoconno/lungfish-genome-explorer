// ProvenanceCommandGenotypeRunRecordTests.swift - `lungfish provenance` reads a genotyping result's run record
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// GENOTYPE-EXPORT-WRITES-IMPORT-RECORD (backlog-zero lane X2-6, review W13-4 F1). A genotyping result folder that holds
// its run's record and the record of a sample metadata import resolved to the import's record, so `lungfish provenance`
// exported a file that lacked the run's steps, tool versions and checkpoint reuse.

import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

final class ProvenanceCommandGenotypeRunRecordTests: XCTestCase {
    private var root: URL!
    private let runName = AffectedResults.RecordName.fullLengthONTMHCGenotype
    private let runFilename = FullLengthONTMHCGenotypingRunRequest.provenanceFilename

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("provenance-command-genotype-run-record-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// A genotyping result folder that holds its run's record and the record of a sample metadata import.
    private func makeResult() throws -> URL {
        let folder = root.appendingPathComponent("sample.lungfishgenotype", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var run = ProvenanceEnvelope.fixture()
        run.workflowName = runName
        try ProvenanceWriter(signingProvider: nil).write(run, toSidecar: folder.appendingPathComponent(runFilename))
        var imported = ProvenanceEnvelope.fixture()
        imported.workflowName = AffectedResults.RecordName.sampleMetadataImport
        try ProvenanceWriter(signingProvider: nil).write(imported, to: folder)
        return folder
    }

    func testAGenotypingResultFolderResolvesToItsRunsRecord() throws {
        let folder = try makeResult()

        let resolved = try ProvenanceCommand.resolveProvenanceReading(folder)

        XCTAssertEqual(resolved.sidecarURL.lastPathComponent, runFilename)
        XCTAssertEqual(resolved.reading.envelope.workflowName, runName)
    }

    func testTheSourceTheCommandsExportIsTheRunsRecord() throws {
        let folder = try makeResult()

        let source = try ProvenanceCommand.resolveProvenanceSource(folder)

        XCTAssertEqual(source.sidecarURL.lastPathComponent, runFilename)
        XCTAssertEqual(source.envelope.workflowName, runName)
        XCTAssertEqual(try ProvenanceCommand.resolveProvenanceURL(folder).lastPathComponent, runFilename)
    }
}
