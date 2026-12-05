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
}
