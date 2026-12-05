// FolderRecordSidebarProvenanceRouteTests.swift - A sidebar folder that holds a record loads it into the Inspector
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane AFF4R, AFF4-ROUTE (ruling AFF4R items 2-5). Lane AFF4 named the rows of an old RNA-seq export, but only on an item
// a test built by hand. The sidebar shows an export as a plain folder, and `displayContent(for:)` stopped every folder at
// its container guard, which cleared the viewer and loaded no record. The Inspector then showed Bundle and Selected Item
// and no warning. These tests select a folder like the walk's E-rrep-old the way a single click in the sidebar does.

import AppKit
import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow
@testable import LungfishApp

@MainActor
final class FolderRecordSidebarProvenanceRouteTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "aff4r-folder-route")
    }

    override func tearDown() async throws {
        if let root { TestTempDirectory.cleanup(root) }
        try await super.tearDown()
    }

    /// An export like the walk's E-rrep-old: the record `RNA-seq export` of lungfish-cli 2026.11.23, in the shape
    /// `RNASeqExport.run` writes, a bulk comparison of `cond` with no animal in its design, and animal A1 giving two rows
    /// of trt in `samples.tsv`. That names row D, RNASEQ-BULK-EXPORT-NO-ANIMALS-RULE.
    private func walkExport() throws -> URL {
        let folder = root.appendingPathComponent("E-rrep-old", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let sheet = [["sample_id", "animal", "cond"], ["s1", "A1", "trt"], ["s2", "A1", "trt"], ["s3", "A2", "trt"],
                     ["s4", "A3", "ctl"], ["s5", "A4", "ctl"], ["s6", "A5", "ctl"]]
        try (sheet.map { $0.joined(separator: "\t") }.joined(separator: "\n") + "\n")
            .write(to: folder.appendingPathComponent("samples.tsv"), atomically: true, encoding: .utf8)
        let samples = sheet.dropFirst().map { $0[0] }
        let counts = [(["gene_id"] + samples).joined(separator: "\t")]
            + ["G1", "G2"].map { ([$0] + samples.map { _ in "5" }).joined(separator: "\t") }
        try (counts.joined(separator: "\n") + "\n")
            .write(to: folder.appendingPathComponent("counts.tsv"), atomically: true, encoding: .utf8)
        var envelope = ProvenanceEnvelope.fixture(workflowName: "RNA-seq export")
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "lungfish-cli 2026.11.23")
        envelope.options = ProvenanceOptions(explicit: ["output": .file(folder)], resolvedDefaults: [
            "design": .array([.string("cond")]), "contrasts": .array([.string("cond:trt:ctl")]),
            "batch": .string("none"), "batchCorrection": .string("none"),
        ])
        _ = try ProvenanceWriter().write(envelope, to: folder)
        return folder
    }

    func testSelectingAnExportFolderInTheSidebarLoadsItsRecordAndOffersTheProvenanceTab() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let folder = try walkExport()
        let item = RoutingSafetyNetItems.scanned(folder)
        XCTAssertEqual(item.type, .folder, "the sidebar shows the export as a plain folder")
        let model = harness.split.inspectorController.viewModel
        let provenance = model.provenanceSectionViewModel
        let title = ProvenanceInspectorViewModel.affectedResultsWarningTitle

        // The entry a single click takes (`SidebarViewController+OutlineDelegate.swift:249-250`), then its debounce.
        harness.split.sidebarDidSelectItem(item)
        let found = await waitUntil(budget: .lookup) {
            provenance.currentItem != nil && !provenance.isLoading && provenance.warnings.contains { $0.title == title }
        }
        let current = try XCTUnwrap(provenance.currentItem, "the route left the Inspector's provenance model empty")
        XCTAssertTrue(found, "no Affected result row; warnings: \(provenance.warnings.map(\.title))")
        XCTAssertEqual(current.url?.standardizedFileURL, folder.standardizedFileURL)
        XCTAssertEqual(current.sidebarType, .folder)
        let envelope = try XCTUnwrap(provenance.resolvedEnvelope, "the lookup found the record")
        let kind = try XCTUnwrap(ProvenanceInspectorViewModel.affectedResultKind(for: current, envelope: envelope))
        XCTAssertEqual(kind.rawValue, "rnaSeqExport")
        let rows = AffectedResults.rows(for: envelope, kind: kind, recordFolder: folder)
        XCTAssertEqual(rows.map(\.backlogID), ["RNASEQ-BULK-EXPORT-NO-ANIMALS-RULE"], "row D, animal not in the design")
        XCTAssertEqual(provenance.warnings.filter { $0.title == title }.map(\.message), rows.map(\.words))
        XCTAssertTrue(model.availableTabs.contains(.provenance), "tabs: \(model.availableTabs)")
        // Item 4. The Bundle tab shows the same sentences.
        XCTAssertEqual(model.folderAffectedWords, rows.map(\.words))

        // Ruling item 10. The Inspector alone shows the row, since a folder has no viewer of its own.
        let viewer = harness.split.viewerController!
        XCTAssertEqual(viewer.contentMode, .empty)
        XCTAssertNil(AffectedResultsStrip.strip(in: viewer.view), "the folder shows a strip")
    }

    /// A folder with no record stays as it was, also right after a folder whose record showed: an empty viewer, no strip,
    /// no Provenance tab and none of the other folder's rows.
    func testAFolderWithNoRecordAfterTheExportOffersNoProvenanceTab() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let export = RoutingSafetyNetItems.scanned(try walkExport())
        let plainURL = root.appendingPathComponent("Imports", isDirectory: true)
        try FileManager.default.createDirectory(at: plainURL, withIntermediateDirectories: true)
        let plain = RoutingSafetyNetItems.scanned(plainURL)
        XCTAssertEqual(plain.type, .folder)
        let model = harness.split.inspectorController.viewModel
        let provenance = model.provenanceSectionViewModel
        let title = ProvenanceInspectorViewModel.affectedResultsWarningTitle

        harness.select(export)
        let settled = await waitUntil(budget: .lookup) { !provenance.isLoading }
        XCTAssertTrue(settled, "the export's lookup never ended")
        harness.select(plain)

        let viewer = harness.split.viewerController!
        XCTAssertEqual(viewer.contentMode, .empty)
        XCTAssertNil(AffectedResultsStrip.strip(in: viewer.view), "the plain folder shows a strip")
        XCTAssertEqual(model.availableTabs, [.bundle, .selectedItem])
        XCTAssertFalse(provenance.warnings.contains { $0.title == title }, "the plain folder shows the export's rows")
        XCTAssertEqual(model.folderAffectedWords, [])
        XCTAssertNotEqual(provenance.currentItem?.sidebarType, .folder, "the export's record outlived its row")
    }

    // MARK: - A folder after a bundle (lane STALEBT, ruling STALEBT items 1 and 2)

    /// The Bundle tab tries every document mode, then a bundle's manifest, then FASTQ statistics, and reaches a folder's
    /// Affected rows last. After a FASTQ bundle, a reference bundle or a primer scheme, the export's Bundle tab shows its
    /// own row and none of that item's facts.
    func testTheExportAfterABundleShowsOnlyItsOwnRowInTheBundleTab() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let folder = try walkExport()
        let export = RoutingSafetyNetItems.scanned(folder)
        let model = harness.split.inspectorController.viewModel
        let document = model.documentSectionViewModel
        let provenance = model.provenanceSectionViewModel
        let title = ProvenanceInspectorViewModel.affectedResultsWarningTitle
        let befores: [(name: String, shown: @MainActor () -> Bool)] = [
            ("FASTQ", { document.fastqStatistics != nil }),
            ("Reference", { document.manifest != nil }),
            ("Status only", { document.primerSchemeDocument != nil }),
        ]

        for before in befores {
            harness.select(try await buildRow(of: before.name))
            let shown = await waitUntil(budget: .lookup) { before.shown() }
            XCTAssertTrue(shown, "the \(before.name) row never filled the Bundle tab")

            harness.split.sidebarDidSelectItem(export)
            let found = await waitUntil(budget: .lookup) {
                provenance.currentItem?.url?.standardizedFileURL == folder.standardizedFileURL && !provenance.isLoading
                    && provenance.warnings.contains { $0.title == title }
            }
            XCTAssertTrue(found, "after \(before.name), no Affected result row; warnings: \(provenance.warnings.map(\.title))")
            let current = try XCTUnwrap(provenance.currentItem, "after \(before.name), no record")
            let envelope = try XCTUnwrap(provenance.resolvedEnvelope, "after \(before.name), the lookup found no record")
            let kind = try XCTUnwrap(ProvenanceInspectorViewModel.affectedResultKind(for: current, envelope: envelope))
            let rows = AffectedResults.rows(for: envelope, kind: kind, recordFolder: folder)
            XCTAssertEqual(rows.map(\.backlogID), ["RNASEQ-BULK-EXPORT-NO-ANIMALS-RULE"], "after \(before.name)")
            XCTAssertEqual(bundleFacts(document), [], "after \(before.name), the export's Bundle tab keeps its facts")
            XCTAssertEqual(model.folderAffectedWords, rows.map(\.words), "after \(before.name)")
        }
    }

    /// A plain folder after a bundle shows "No Bundle Loaded": no bundle facts and no Affected row.
    func testAPlainFolderAfterABundleShowsNoBundleLoaded() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let plainURL = root.appendingPathComponent("Imports", isDirectory: true)
        try FileManager.default.createDirectory(at: plainURL, withIntermediateDirectories: true)
        let plain = RoutingSafetyNetItems.scanned(plainURL)
        XCTAssertEqual(plain.type, .folder)
        let model = harness.split.inspectorController.viewModel
        let document = model.documentSectionViewModel
        harness.select(try await buildRow(of: "FASTQ"))
        let shown = await waitUntil(budget: .lookup) { document.fastqStatistics != nil }
        XCTAssertTrue(shown, "the FASTQ row never filled the Bundle tab")

        harness.split.sidebarDidSelectItem(plain)
        let cleared = await waitUntil(budget: .lookup) { harness.split.viewerController.contentMode == .empty }

        XCTAssertTrue(cleared, "the plain folder left the FASTQ bundle on screen")
        XCTAssertEqual(bundleFacts(document), [], "the plain folder's Bundle tab keeps the FASTQ bundle's facts")
        XCTAssertEqual(model.folderAffectedWords, [])
    }

    /// A folder copied in from another project keeps its missing-sources banner after a bundle (STALEBT SF1).
    func testACopiedFolderAfterABundleKeepsItsMissingSourcesBanner() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let copiedURL = root.appendingPathComponent("Copied", isDirectory: true)
        try FileManager.default.createDirectory(at: copiedURL, withIntermediateDirectories: true)
        let link = ProjectItemCopyLink(file: "provenance.json", keyPath: "inputs[0]",
                                       originalPath: "/elsewhere/reads.lungfishfastq", resolvedPath: nil, role: "Input reads")
        try ProjectItemCopyRecord(copiedAt: Date(), sourceItemPath: "/elsewhere/Copied", sourceProjectPath: "/elsewhere/Other.lungfish",
                                  targetProjectPath: root.path, links: [link]).save(to: copiedURL)
        let copied = RoutingSafetyNetItems.scanned(copiedURL)
        XCTAssertEqual(copied.type, .folder)
        let document = harness.split.inspectorController.viewModel.documentSectionViewModel
        harness.select(try await buildRow(of: "FASTQ"))
        let shown = await waitUntil(budget: .lookup) { document.fastqStatistics != nil }
        XCTAssertTrue(shown, "the FASTQ row never filled the Bundle tab")

        // The Inspector's own handler reads the receipt before the debounced display (IN:52), as
        // ContainerRowClearsViewerTests:58 sets the name.
        document.updateProjectCopyRecord(for: copiedURL)
        harness.split.sidebarDidSelectItem(copied)
        let cleared = await waitUntil(budget: .lookup) { harness.split.viewerController.contentMode == .empty }

        XCTAssertTrue(cleared, "the copied folder left the FASTQ bundle on screen")
        XCTAssertEqual(bundleFacts(document), [], "the copied folder's Bundle tab keeps the FASTQ bundle's facts")
        XCTAssertEqual(document.projectCopyRecord?.hasMissingSources, true, "the copied folder lost its missing-sources banner")
    }

    /// Review STALEBT SF1. A result folder copied in from another project keeps its "Source data not in this project"
    /// lines in the Bundle tab after a bundle. The sidebar calls the split view and then posts the notice the Inspector
    /// reads the folder's copy receipt from (`SidebarViewController+OutlineDelegate.swift:249-261`), so the clear of the
    /// display that follows must not drop it.
    func testACopiedFolderAfterABundleKeepsItsMissingSourceLines() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let folder = try walkExport()
        let link = ProjectItemCopyLink(
            file: "samples.tsv", keyPath: "reads", originalPath: "/Users/example/Source.lungfish/Reads/s1.lungfishfastq",
            resolvedPath: nil, role: ProjectItemLinkRewriter.Role.inputReads
        )
        try ProjectItemCopyRecord(
            copiedAt: Date(timeIntervalSince1970: 1_790_000_000),
            sourceItemPath: "/Users/example/Source.lungfish/E-rrep-old",
            sourceProjectPath: "/Users/example/Source.lungfish", targetProjectPath: root.path, links: [link]
        ).save(to: folder)
        let copied = RoutingSafetyNetItems.scanned(folder)
        let inspector = harness.split.inspectorController!
        let document = inspector.viewModel.documentSectionViewModel
        let provenance = inspector.viewModel.provenanceSectionViewModel
        harness.select(try await buildRow(of: "FASTQ"))
        let shown = await waitUntil(budget: .lookup) { document.fastqStatistics != nil }
        XCTAssertTrue(shown, "the FASTQ row never filled the Bundle tab")

        harness.split.sidebarDidSelectItem(copied)
        var notice: [AnyHashable: Any] = ["item": copied, "items": [copied]]
        if let scope = inspector.windowStateScope { notice[NotificationUserInfoKey.windowStateScope] = scope }
        inspector.testingHandleSidebarSelectionChanged(
            Notification(name: .sidebarSelectionChanged, object: nil, userInfo: notice)
        )
        XCTAssertNotNil(document.projectCopyRecord, "the Inspector's notice read no copy receipt")
        let settled = await waitUntil(budget: .lookup) {
            harness.split.viewerController.contentMode == .empty && provenance.currentItem?.sidebarType == .folder
                && !provenance.isLoading
        }

        XCTAssertTrue(settled, "the copied folder's record never loaded")
        let record = try XCTUnwrap(document.projectCopyRecord, "the copied folder lost its copy receipt")
        XCTAssertFalse(record.missingSourceSummaryLines.isEmpty, "the copied folder shows no missing source line")
    }

    // MARK: - Helpers

    /// The Bundle tab branches a folder's row sits behind, in the order the tab tries them, that hold a value.
    private func bundleFacts(_ document: DocumentSectionViewModel) -> [String] {
        let branches: [(String, Bool)] = [
            ("mapping", document.mappingDocument != nil), ("assembly", document.assemblyDocument != nil),
            ("genotype", document.genotypeResultDocument != nil), ("tree", document.phylogeneticTreeDocument != nil),
            ("MSA", document.multipleSequenceAlignmentDocument != nil),
            ("MHC reference", document.mhcReferenceBundleDocument != nil),
            ("primer scheme", document.primerSchemeDocument != nil), ("Viral Recon", document.viralReconDocument != nil),
            ("RNA-seq result", document.rnaseqResultDocument != nil), ("manifest", document.manifest != nil),
            ("FASTQ statistics", document.fastqStatistics != nil),
        ]
        return branches.filter(\.1).map(\.0)
    }

    /// The representative routing row of a view-switch kind, built as ContainerRowClearsViewerTests builds it.
    private func buildRow(of name: String) async throws -> SidebarItem {
        let kind = try XCTUnwrap(ViewSwitchKinds.all.first { $0.name == name }, "the matrix has no kind \(name)")
        let row = try XCTUnwrap(ViewSwitchKinds.row(of: kind), "\(name) names no routing row")
        let kindRoot = try SafetyNetFiles.makeDirectory(
            root.appendingPathComponent(kind.folder + "-" + UUID().uuidString, isDirectory: true)
        )
        return try await row.build(RoutingRowContext(root: kindRoot, paths: SafetyNetPathRenderer(root: kindRoot))).item
    }
}
