// CzIdImportWorkflowTests.swift - App-side CZ-ID import workflow coverage
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishWorkflow
@testable import LungfishApp
import LungfishKit
import LungfishTestSupport
@testable import LungfishTaxonomyUI

final class CzIdImportWorkflowTests: XCTestCase {
    func testProjectImportWorkflowWritesClassificationBundleWithFirstClassProvenance() async throws {
        let tempDir = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let projectURL = tempDir.appendingPathComponent("Project.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
        let sourceURL = tempDir.appendingPathComponent("source report.tsv")
        try czIdReportText().write(to: sourceURL, atomically: true, encoding: .utf8)

        let imported = try await CzIdProjectImportWorkflow.importFromURL(
            sourceURL,
            projectURL: projectURL,
            sampleName: "GUI Sample 01"
        )

        let bundleURL = projectURL
            .appendingPathComponent("Classifications", isDirectory: true)
            .appendingPathComponent("GUI-Sample-01.lungfishtax", isDirectory: true)
        XCTAssertEqual(imported.bundleURL.standardizedFileURL, bundleURL.standardizedFileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: bundleURL.appendingPathComponent("classification.czid.tsv").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: bundleURL.appendingPathComponent("classification-result.json").path))

        let provenance = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(from: bundleURL))
        let step = try XCTUnwrap(provenance.steps.first)
        XCTAssertEqual(step.toolName, "lungfish import cz-id")
        XCTAssertEqual(step.argv, [
            "lungfish-cli",
            "import",
            "cz-id",
            sourceURL.path,
            "--project",
            projectURL.standardizedFileURL.path,
            "--sample-name",
            "GUI Sample 01",
        ])
        XCTAssertFalse(step.argv.joined(separator: " ").contains("cz-id import"))
        XCTAssertFalse(step.argv.contains("--output-dir"))
        XCTAssertEqual(provenance.options.resolvedDefaults["outputBundle"]?.fileValue?.standardizedFileURL, bundleURL.standardizedFileURL)
        XCTAssertEqual(provenance.options.resolvedDefaults["reportPayload"]?.fileValue?.standardizedFileURL, bundleURL.appendingPathComponent("classification.czid.tsv").standardizedFileURL)
    }

    func testProjectImportWorkflowUsesPreviewSampleNameWhenNotProvided() async throws {
        let tempDir = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let projectURL = tempDir.appendingPathComponent("Project.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
        let sourceURL = tempDir.appendingPathComponent("taxon_report.tsv")
        try czIdReportText().write(to: sourceURL, atomically: true, encoding: .utf8)

        let imported = try await CzIdProjectImportWorkflow.importFromURL(sourceURL, projectURL: projectURL)

        XCTAssertEqual(imported.sampleName, "Sample-CZ-001")
        XCTAssertEqual(imported.bundleURL.lastPathComponent, "Sample-CZ-001.lungfishtax")
    }

    func testPreviewDetectsExtractedFolderReportAndSummarizesSample() async throws {
        let tempDir = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let exportDir = tempDir.appendingPathComponent("czid-export", isDirectory: true)
        let reportsDir = exportDir.appendingPathComponent("reports", isDirectory: true)
        try FileManager.default.createDirectory(at: reportsDir, withIntermediateDirectories: true)
        let reportURL = reportsDir.appendingPathComponent("taxon_report.tsv")
        try czIdReportText().write(to: reportURL, atomically: true, encoding: .utf8)

        let preview = try await CzIdImportPreview.scan(exportDir)

        XCTAssertEqual(preview.sourceKind, .extractedFolder)
        XCTAssertEqual(preview.sampleName, "Sample-CZ-001")
        XCTAssertEqual(preview.projectId, "Project-42")
        XCTAssertEqual(preview.pipelineVersion, "8.4")
        XCTAssertEqual(preview.ntDatabaseVersion, "nt_2025_12_01")
        XCTAssertEqual(preview.nrDatabaseVersion, "nr_2025_12_01")
        XCTAssertEqual(preview.rowCount, 3)
        XCTAssertEqual(preview.reportURL.standardizedFileURL, reportURL.standardizedFileURL)
    }

    func testPublicReportResolutionKeepsCancellationOptIn() async throws {
        let directory = try TestTempDirectory.make(prefix: "czid-resolution")
        defer { TestTempDirectory.cleanup(directory) }
        let report = directory.appendingPathComponent("report.tsv")
        try "tax_id\tname\tnt_count\n2\tExample\t1\n".write(to: report, atomically: true, encoding: .utf8)

        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            XCTAssertTrue(Task.isCancelled)
            return try await CzIdImportPreview.withResolvedReport(from: report) { $0.reportURL }
        }
        let selected = try await task.value
        XCTAssertEqual(selected, report)
    }

    func testCancellationInsideReportValidationStopsBeforeConversion() async throws {
        let directory = try TestTempDirectory.make(prefix: "czid-discovery")
        defer { TestTempDirectory.cleanup(directory) }
        let folder = directory.appendingPathComponent("reports", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let preferred = folder.appendingPathComponent("taxon_report.tsv")
        let fallback = folder.appendingPathComponent("report.tsv")
        let report = "tax_id\tname\tnt_count\n" + String(repeating: "2\tExample\t1\n", count: 16)
        for file in [preferred, fallback] {
            try report.write(to: file, atomically: true, encoding: .utf8)
        }
        let archive = directory.appendingPathComponent("reports.zip")
        try makeZipArchive(from: folder, to: archive)

        for input in [preferred, folder, archive] {
            // Both candidates are valid. Whichever appears first, check eight is within its rows.
            // Throw once so that swallowing the cancellation would let the second candidate win.
            var checks = 0
            do {
                try await CzIdImportPreview.withResolvedReport(from: input, checkCancellation: {
                    checks += 1
                    if checks == 8 { throw CancellationError() }
                }) { _ in
                    XCTFail("The conversion body must not run")
                }
                XCTFail("Expected cancellation")
            } catch is CancellationError {
                XCTAssertEqual(checks, 8)
            }

            let selected = try await CzIdImportPreview.withResolvedReport(from: input, checkCancellation: {}) {
                $0.reportURL.lastPathComponent
            }
            XCTAssertEqual(selected, preferred.lastPathComponent)
        }

        try "invalid\n".write(to: preferred, atomically: true, encoding: .utf8)
        let selected = try await CzIdImportPreview.withResolvedReport(from: folder) { $0.reportURL }
        XCTAssertEqual(selected.standardizedFileURL, fallback.standardizedFileURL)
    }

    func testPreviewDetectsZipArchiveReport() async throws {
        let tempDir = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let payloadDir = tempDir.appendingPathComponent("payload", isDirectory: true)
        let nestedDir = payloadDir.appendingPathComponent("czid/results", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        try czIdReportText().write(
            to: nestedDir.appendingPathComponent("taxon_report.tsv"),
            atomically: true,
            encoding: .utf8
        )
        let archiveURL = tempDir.appendingPathComponent("czid-export.zip")
        try makeZipArchive(from: payloadDir, to: archiveURL)

        let preview = try await CzIdImportPreview.scan(archiveURL)

        XCTAssertEqual(preview.sourceKind, .zipArchive)
        XCTAssertEqual(preview.sourceArchiveURL?.standardizedFileURL, archiveURL.standardizedFileURL)
        XCTAssertEqual(preview.sampleName, "Sample-CZ-001")
        XCTAssertEqual(preview.rowCount, 3)
        XCTAssertEqual(preview.reportFileName, "taxon_report.tsv")
    }

    /// CZID-REAL-EXPORT-FORMAT (S1). The import window scans with `CzIdImportPreview`, which accepts CZ-ID's own
    /// Report Table CSV and shows its true counts.
    func testPreviewReadsTheReportTableCSVWithItsCounts() async throws {
        let reportURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/czid/sample_report.csv")

        let preview = try await CzIdImportPreview.scan(reportURL)

        XCTAssertEqual(preview.sourceKind, .taxonReportFile)
        XCTAssertEqual(preview.sampleName, "sample_report")
        XCTAssertEqual(preview.rowCount, 5)
        XCTAssertEqual(preview.topTaxa.map(\.name), [
            "Staphylococcus",
            "Staphylococcus aureus",
            "Betacoronavirus",
            "Severe acute respiratory syndrome coronavirus 2",
            "Staphylococcus epidermidis",
        ])
        XCTAssertEqual(preview.topTaxa.map(\.ntReadCount), [1790, 1520, 845, 840, 210])
        XCTAssertEqual(preview.topTaxa.map(\.rank), ["genus", "species", "genus", "species", "species"])
    }

    /// The import window refuses a report with no count column in Sol's words (FIX-CZID Z2) instead of showing 0.
    func testPreviewRefusesAReportWithNoCountColumn() async throws {
        let tempDir = try TestTempDirectory.make(prefix: "czid-preview-no-counts")
        defer { TestTempDirectory.cleanup(tempDir) }
        let reportURL = tempDir.appendingPathComponent("no-counts.csv")
        try "tax_id,tax_level,genus_tax_id,name,nt_rpm\n1279,2,1279,Staphylococcus,895.0\n"
            .write(to: reportURL, atomically: true, encoding: .utf8)

        var refusal: String?
        do {
            _ = try await CzIdImportPreview.scan(reportURL)
        } catch {
            refusal = error.localizedDescription
        }

        XCTAssertEqual(
            refusal,
            "no-counts.csv has no read count column (nt_count or nr_count), so counts cannot be assigned to taxa. Nothing was imported."
        )
    }

    func testAppConversionRecordsArchiveChecksumAndFinalPayloadInProvenance() throws {
        let tempDir = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let reportURL = tempDir.appendingPathComponent("taxon_report.tsv")
        try czIdReportText().write(to: reportURL, atomically: true, encoding: .utf8)
        let archiveURL = tempDir.appendingPathComponent("czid-export.zip")
        try Data("archive bytes".utf8).write(to: archiveURL)
        let outputDirectory = tempDir.appendingPathComponent("cz-id-imported", isDirectory: true)

        let converted = try CzIdDataConverter.convertTaxonReport(
            at: reportURL,
            outputDirectory: outputDirectory,
            command: ["lungfish-cli", "cz-id", "import", archiveURL.path, "--output-dir", outputDirectory.path],
            sourceInputURL: archiveURL
        )

        let finalPayloadURL = outputDirectory.appendingPathComponent("classification.czid.tsv")
        XCTAssertEqual(converted.manifest?.sourceFiles.map(\.standardizedFileURL), [finalPayloadURL.standardizedFileURL])

        let provenance = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(from: outputDirectory))
        let firstStep = try XCTUnwrap(provenance.steps.first)
        let archiveRecord = try XCTUnwrap(firstStep.inputs.first { $0.path == archiveURL.path })
        XCTAssertEqual(archiveRecord.fileSize, 13)
        XCTAssertFalse(archiveRecord.checksumSHA256?.isEmpty ?? true)

        XCTAssertTrue(firstStep.outputs.contains { $0.path == finalPayloadURL.path })
    }

    func testZipConversionProvenanceParametersDoNotRecordTemporaryExtractionPath() throws {
        let tempDir = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let extractedDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("czid-preview-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: extractedDir, withIntermediateDirectories: true)
        let reportURL = extractedDir.appendingPathComponent("taxon_report.tsv")
        try czIdReportText().write(to: reportURL, atomically: true, encoding: .utf8)
        let archiveURL = tempDir.appendingPathComponent("czid-export.zip")
        try Data("archive bytes".utf8).write(to: archiveURL)
        let outputDirectory = tempDir.appendingPathComponent("zip-import.lungfishtax", isDirectory: true)

        _ = try CzIdDataConverter.convertTaxonReport(
            at: reportURL,
            outputDirectory: outputDirectory,
            command: ["lungfish-cli", "import", "cz-id", archiveURL.path, "--project", tempDir.path, "--sample-name", "Zip Sample"],
            sourceInputURL: archiveURL,
            sampleNameOverride: "Zip Sample",
            provenanceToolName: "lungfish import cz-id"
        )

        let provenance = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(from: outputDirectory))
        let parameterPaths = provenance.options.resolvedDefaults.values.compactMap(\.fileValue).map(\.path)
        XCTAssertFalse(parameterPaths.contains { $0.contains("/czid-preview-") }, parameterPaths.joined(separator: "\n"))
        XCTAssertEqual(
            provenance.options.resolvedDefaults["reportPayload"]?.fileValue?.standardizedFileURL,
            outputDirectory.appendingPathComponent("classification.czid.tsv").standardizedFileURL
        )
        XCTAssertEqual(provenance.options.resolvedDefaults["sourcePath"]?.fileValue?.standardizedFileURL, archiveURL.standardizedFileURL)
    }

    @MainActor
    func testCzIdResultControllerEmbedsTaxonomyView() throws {
        let tempDir = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let reportURL = tempDir.appendingPathComponent("taxon_report.tsv")
        try czIdReportText().write(to: reportURL, atomically: true, encoding: .utf8)
        let outputDirectory = tempDir.appendingPathComponent("cz-id-imported", isDirectory: true)
        let converted = try CzIdDataConverter.convertTaxonReport(
            at: reportURL,
            outputDirectory: outputDirectory
        )

        let controller = CzIdResultViewController()
        controller.configure(
            result: converted.result,
            manifest: try XCTUnwrap(converted.manifest),
            bundleURL: outputDirectory
        )
        _ = controller.view

        XCTAssertEqual(controller.view.accessibilityIdentifier(), "czid-result-view")
        XCTAssertNotNil(controller.taxonomyViewControllerForTesting)
    }

    /// Capture on 9.64: the action bar under an imported CZ-ID result read
    /// "Select a taxon to view details" instead of naming the import, because
    /// turning off read-level actions refreshed the bar after the name was set.
    @MainActor
    func testCzIdActionBarNamesTheImportedResult() throws {
        let tempDir = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let reportURL = tempDir.appendingPathComponent("taxon_report.tsv")
        try czIdReportText().write(to: reportURL, atomically: true, encoding: .utf8)
        let outputDirectory = tempDir.appendingPathComponent("cz-id-imported", isDirectory: true)
        let converted = try CzIdDataConverter.convertTaxonReport(
            at: reportURL,
            outputDirectory: outputDirectory
        )
        let manifest = try XCTUnwrap(converted.manifest)

        let controller = CzIdResultViewController()
        controller.configure(result: converted.result, manifest: manifest, bundleURL: outputDirectory)
        _ = controller.view

        let taxonomyViewController = try XCTUnwrap(controller.taxonomyViewControllerForTesting)
        XCTAssertEqual(
            taxonomyViewController.actionBar.infoLabel.stringValue,
            "Imported CZ-ID result · \(manifest.sampleName) · \(manifest.rowCount) taxa"
        )
    }

    // The action bar already
    // disables Extract for CZ-ID (no per-read source IDs), but the embedded
    // Kraken2 table's own context menu still offered "Extract Reads..." and
    // "BLAST Matching Reads..." regardless, leading the user into a dialog
    // that could not succeed. Both surfaces must now agree.
    @MainActor
    func testCzIdTableContextMenuHonoursSameCapabilityFlagAsActionBar() throws {
        let tempDir = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let reportURL = tempDir.appendingPathComponent("taxon_report.tsv")
        try czIdReportText().write(to: reportURL, atomically: true, encoding: .utf8)
        let outputDirectory = tempDir.appendingPathComponent("cz-id-imported", isDirectory: true)
        let converted = try CzIdDataConverter.convertTaxonReport(
            at: reportURL,
            outputDirectory: outputDirectory
        )

        let controller = CzIdResultViewController()
        controller.configure(
            result: converted.result,
            manifest: try XCTUnwrap(converted.manifest),
            bundleURL: outputDirectory
        )
        _ = controller.view

        let taxonomyViewController = try XCTUnwrap(controller.taxonomyViewControllerForTesting)

        // The action bar already disables Extract (unchanged behavior).
        XCTAssertFalse(taxonomyViewController.actionBar.extractButton.isEnabled)

        // The table's context menu must now agree: both Extract Reads... and
        // BLAST Matching Reads... are disabled by validateMenuItem,
        // regardless of selection.
        let tableView = taxonomyViewController.testTableView
        XCTAssertFalse(tableView.readLevelActionsAvailable)

        // `contextExtractReads(_:)` / `contextBlastReads(_:)` are private to
        // `TaxonomyTableView`; build the selectors by name (as
        // `validateMenuItem` only compares `Selector`s, never invokes them
        // here) so this test does not need to poke at private API.
        let extractItem = NSMenuItem(title: "Extract Reads\u{2026}", action: nil, keyEquivalent: "")
        extractItem.action = NSSelectorFromString("contextExtractReads:")
        let blastItem = NSMenuItem(title: "BLAST Matching Reads\u{2026}", action: nil, keyEquivalent: "")
        blastItem.action = NSSelectorFromString("contextBlastReads:")

        XCTAssertFalse(tableView.validateMenuItem(extractItem))
        XCTAssertFalse(tableView.validateMenuItem(blastItem))
    }

    /// UX-3E-LABELS R8 (approved as O86). A CZ-ID import holds no read IDs, so the greyed Extract and BLAST buttons say
    /// so in the ruled words, before a taxon is picked and after. Picking a taxon refreshed the bar with the Kraken2
    /// fallback, which replaced the two tooltips the CZ-ID host had written.
    @MainActor
    func testCzIdReasonSurvivesSelection() throws {
        let tempDir = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let reportURL = tempDir.appendingPathComponent("taxon_report.tsv")
        try czIdReportText().write(to: reportURL, atomically: true, encoding: .utf8)
        let outputDirectory = tempDir.appendingPathComponent("cz-id-imported", isDirectory: true)
        let converted = try CzIdDataConverter.convertTaxonReport(
            at: reportURL,
            outputDirectory: outputDirectory
        )

        let controller = CzIdResultViewController()
        controller.configure(
            result: converted.result,
            manifest: try XCTUnwrap(converted.manifest),
            bundleURL: outputDirectory
        )
        _ = controller.view

        let taxonomyViewController = try XCTUnwrap(controller.taxonomyViewControllerForTesting)
        let bar = taxonomyViewController.actionBar
        let reason = ClassifierActionWords.czIdHasNoReadIDs + " "
        XCTAssertEqual(bar.extractButton.toolTip?.hasPrefix(reason), true, "Extract, before a taxon is picked")
        XCTAssertEqual(bar.blastButton.toolTip?.hasPrefix(reason), true, "BLAST, before a taxon is picked")

        let species = try XCTUnwrap(converted.result.tree.node(taxId: 2_697_049))
        taxonomyViewController.testSunburstView.onNodeSelected?(species)

        XCTAssertFalse(bar.extractButton.isEnabled)
        XCTAssertFalse(bar.blastButton.isEnabled)
        XCTAssertEqual(bar.extractButton.toolTip?.hasPrefix(reason), true, "Extract, after a taxon is picked")
        XCTAssertEqual(bar.blastButton.toolTip?.hasPrefix(reason), true, "BLAST, after a taxon is picked")
        XCTAssertEqual(bar.extractButton.accessibilityHelp()?.hasPrefix(reason), true)
        XCTAssertEqual(bar.blastButton.accessibilityHelp()?.hasPrefix(reason), true)
    }

    private func czIdReportText() -> String {
        """
        sample_name\tproject_id\tpipeline_version\tnt_db_version\tnr_db_version\ttax_id\ttaxon_name\trank\tnt_read_count\tnt_rpm\tnr_read_count\tnr_rpm
        Sample-CZ-001\tProject-42\t8.4\tnt_2025_12_01\tnr_2025_12_01\t1\troot\troot\t1200\t1000000\t1200\t1000000
        Sample-CZ-001\tProject-42\t8.4\tnt_2025_12_01\tnr_2025_12_01\t10239\tViruses\tsuperkingdom\t88\t73333\t12\t10000
        Sample-CZ-001\tProject-42\t8.4\tnt_2025_12_01\tnr_2025_12_01\t2697049\tSevere acute respiratory syndrome coronavirus 2\tspecies\t42\t35000\t5\t4166.7
        """
    }

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("czid-import-workflow-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeZipArchive(from directory: URL, to archiveURL: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = directory
        process.arguments = ["-qry", archiveURL.path, "."]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

}
