// ProvenanceInspectorGenotypeRunRecordTests.swift - A genotyping result reads its run's record before an import's
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W13-4 row 2 (GENOTYPE-IMPORT-HIDES-TTL-ROW, ruling BIO-a:42). A sample metadata import into a
// genotyping result writes `.lungfish-provenance.json`, which the lookup read before the run's
// `full-length-ont-mhc-genotyping-provenance.json`, so a result that reused a sample showed no TTL-ONT-CHECKPOINT-REUSE row.
// The run's record names the build that made the calls.

import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow
@testable import LungfishApp

@MainActor
final class ProvenanceInspectorGenotypeRunRecordTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("genotype-run-record-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    /// The model after its lookup of the genotyping result `folder` ends, read from the records on disk.
    private func loaded(_ folder: URL) async throws -> ProvenanceInspectorViewModel {
        let model = ProvenanceInspectorViewModel()
        model.load(item: ProvenanceInspectableItem(url: folder, sidebarType: .genotypeResultBundle, contentMode: .genotype,
                                                   displayName: folder.lastPathComponent))
        let finished = await waitUntil(budget: .lookup, pollInterval: .milliseconds(5)) { !model.isLoading }
        XCTAssertTrue(finished, "the lookup ends")
        XCTAssertNotNil(model.resolvedEnvelope, "the lookup finds a record")
        return model
    }

    /// The record of a sample metadata import, as the import writes it in the result folder.
    private func writeImportRecord(to folder: URL) throws {
        var imported = ProvenanceEnvelope.fixture()
        imported.workflowName = AffectedResults.RecordName.sampleMetadataImport
        imported.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.23 (15288)")
        try ProvenanceWriter(signingProvider: nil).write(imported, to: folder)
    }

    func testAGenotypingFolderHoldingAnImportRecordShowsTheRunsCheckpointRow() async throws {
        let folder = root.appendingPathComponent("project.lungfish/Analyses/sample.lungfishgenotype", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var run = ProvenanceEnvelope.fixture()
        run.workflowName = AffectedResults.RecordName.fullLengthONTMHCGenotype
        run.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.16 (14223)")
        run.steps = [
            ProvenanceStep(toolName: "savont", toolVersion: "1.0", argv: ["savont"], exitStatus: 0),
            ProvenanceStep(toolName: "lungfish full-length ONT MHC sample checkpoint reuse", toolVersion: "1.0",
                           argv: ["lungfish-cli", "fastq"], exitStatus: 0),
        ]
        try ProvenanceWriter(signingProvider: nil).write(
            run, toSidecar: folder.appendingPathComponent("full-length-ont-mhc-genotyping-provenance.json")
        )
        try writeImportRecord(to: folder)

        let model = try await loaded(folder)
        XCTAssertEqual(model.summary.workflowName, AffectedResults.RecordName.fullLengthONTMHCGenotype, "the run's record")
        let reuse = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "TTL-ONT-CHECKPOINT-REUSE" }).words
        XCTAssertEqual(
            model.warnings.filter { $0.title == ProvenanceInspectorViewModel.affectedResultsWarningTitle }.map(\.message),
            [reuse]
        )
    }

    /// A run that reused nothing, beside an import's record, shows its own record and no Affected result row, even on the
    /// last build the checkpoint row names (14223).
    func testAGenotypingFolderWhoseRunReusedNothingShowsNoAffectedRow() async throws {
        let folder = root.appendingPathComponent("project.lungfish/Analyses/clean.lungfishgenotype", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var run = ProvenanceEnvelope.fixture()
        run.workflowName = AffectedResults.RecordName.fullLengthONTMHCGenotype
        run.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.16 (14223)")
        run.steps = [ProvenanceStep(toolName: "savont", toolVersion: "1.0", argv: ["savont"], exitStatus: 0)]
        try ProvenanceWriter(signingProvider: nil).write(
            run, toSidecar: folder.appendingPathComponent("full-length-ont-mhc-genotyping-provenance.json")
        )
        try writeImportRecord(to: folder)

        let model = try await loaded(folder)
        XCTAssertEqual(model.summary.workflowName, AffectedResults.RecordName.fullLengthONTMHCGenotype, "the run's record")
        XCTAssertEqual(model.warnings.filter { $0.title == ProvenanceInspectorViewModel.affectedResultsWarningTitle }.count, 0)
    }

    /// A genotyping folder with no run record still shows the record the lookup finds there.
    func testAGenotypingFolderWithOnlyAnImportRecordReadsIt() async throws {
        let folder = root.appendingPathComponent("project.lungfish/Analyses/older.lungfishgenotype", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try writeImportRecord(to: folder)
        let model = try await loaded(folder)
        XCTAssertEqual(model.summary.workflowName, AffectedResults.RecordName.sampleMetadataImport)
    }

    /// Lane AFF4 review SF2: a sample-bundle genotyping folder holding the record the pipeline writes shows the one-read row.
    func testASampleBundleGenotypingFolderShowsTheOneReadRow() async throws {
        let folder = root.appendingPathComponent("project.lungfish/Analyses/fluidigm.lungfishgenotype", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var run = ProvenanceEnvelope.fixture()
        run.workflowName = "ONT Sample Bundle Amplicon Genotyping"
        run.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.27 (18228)")
        try ProvenanceWriter(signingProvider: nil).write(run, to: folder)
        let model = try await loaded(folder)
        let words = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "FLD-CHIMERA-HIGH-ERROR-ONE-READ-CALL" }).words
        XCTAssertEqual(model.warnings.filter { $0.title == ProvenanceInspectorViewModel.affectedResultsWarningTitle }.map(\.message), [words])
    }

    /// Imports `S1`'s sample metadata into the genotyping result `folder` through the service the Inspector's and the
    /// File menu's imports call (`InspectorViewController+MetadataImport.swift:276`, `AppDelegate+ImportCenter.swift:597`).
    private func importSampleMetadata(into folder: URL) throws {
        let source = root.appendingPathComponent("metadata-\(UUID().uuidString).tsv")
        let data = Data("sample\tsite\nS1\tHilo\n".utf8)
        try data.write(to: source)
        let scan = try SampleMetadataStore.scanForSampleColumn(csvData: data, knownSampleIds: ["S1"])
        _ = try SampleMetadataBundleImportService().importMetadata(
            data: data, sourceURL: source, scanResult: scan, sampleColumnIndex: try XCTUnwrap(scan.bestColumn).index,
            knownSampleIds: ["S1"], bundleURL: folder
        )
    }

    /// Review AFF4-2 backlog 1 (lane AFF4E): a sample metadata import into a sample-bundle genotyping result joins the run's
    /// record as a later step, so the record keeps the run's name and build and the result still shows the one-read row.
    func testASampleMetadataImportIntoASampleBundleResultKeepsTheOneReadRow() async throws {
        let folder = root.appendingPathComponent("project.lungfish/Analyses/imported.lungfishgenotype", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var run = ProvenanceEnvelope.fixture()
        run.workflowName = "ONT Sample Bundle Amplicon Genotyping"
        run.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.27 (18228)")
        try ProvenanceWriter(signingProvider: nil).write(run, to: folder)
        try importSampleMetadata(into: folder)

        let model = try await loaded(folder)
        XCTAssertEqual(model.summary.workflowName, "ONT Sample Bundle Amplicon Genotyping", "the run's record")
        let words = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "FLD-CHIMERA-HIGH-ERROR-ONE-READ-CALL" }).words
        XCTAssertEqual(model.warnings.filter { $0.title == ProvenanceInspectorViewModel.affectedResultsWarningTitle }.map(\.message), [words])
    }

    /// The same for an auto-mode paired run on two inputs, whose row reads the run's command, which the joined record keeps.
    func testASampleMetadataImportIntoAnAutoModePairedResultKeepsTheAutoModeRow() async throws {
        let folder = root.appendingPathComponent("project.lungfish/Analyses/paired.lungfishgenotype", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var run = ProvenanceEnvelope.fixture()
        run.workflowName = "Illumina Paired Amplicon Genotyping"
        run.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.27 (18228)")
        run.argv = ["lungfish-cli", "fastq", "genotype", "/p/A01.lungfishfastq", "/p/A02.lungfishfastq",
                    "--mode", "auto", "--read-type", "auto", "--output-dir", "/p/out", "--min-support", "1"]
        try ProvenanceWriter(signingProvider: nil).write(run, to: folder)
        try importSampleMetadata(into: folder)

        let model = try await loaded(folder)
        XCTAssertEqual(model.summary.workflowName, "Illumina Paired Amplicon Genotyping", "the run's record")
        let words = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "FLD-AUTO-MODE-ONT-TAKES-ILLUMINA-ROUTE" }).words
        XCTAssertEqual(model.warnings.filter { $0.title == ProvenanceInspectorViewModel.affectedResultsWarningTitle }.map(\.message), [words])
    }
}
