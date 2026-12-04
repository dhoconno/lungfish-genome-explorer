// ReferenceListRowGuardTests.swift - The reference list guards its selected row as the mapping list does (REF-LIST-ROW-SELECTED-NO-IDENTITY-GUARD)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishKit
@testable import LungfishWorkflow
import LungfishTestSupport

/// After a sort or a filter the reference list sends its selected row again. The mapping list ignores a row it already
/// shows (RM-LIST-VIEWPORT), so the zoomed region stays and the re-send is no person's pick. The reference list showed
/// the sequence again and noted a pick, which refuses the late restore of the kept view (VS A2) with no words.
@MainActor
final class ReferenceListRowGuardTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "ReferenceListRowGuard")
    }

    override func tearDown() async throws {
        if let root { TestTempDirectory.cleanup(root) }
        root = nil
        try await super.tearDown()
    }

    /// chr1 (5,000 bp) and chr2 (3,000 bp) opened directly with a view memory store, so the visit's read is held and
    /// the list's first row is selected by the open itself.
    private func startReference() throws -> ReferenceBundleViewportController {
        let bundle = try MappingRoutingFixture.makeReferenceBundle(
            name: "Row Guard", chromosomes: [.init(name: "chr1", length: 5_000), .init(name: "chr2", length: 3_000)], in: root)
        let viewport = ReferenceBundleViewportController()
        _ = viewport.view
        viewport.testEmbeddedViewerController.viewMemoryStore = ViewMemoryStore(
            root: root.appendingPathComponent("view-memory", isDirectory: true))
        try viewport.configureForTesting(input: .directBundle(bundleURL: bundle, manifest: try BundleManifest.load(from: bundle)))
        XCTAssertFalse(viewport.testEmbeddedViewerController.viewMemoryIsSettled, "the read is held, so a pick now comes before the restore")
        XCTAssertEqual(viewport.testSelectedSequenceName, "chr1", "the open selected the first row by itself")
        XCTAssertEqual(viewport.testEmbeddedViewerController.viewMemory?.pickedBeforeApply, false, "the open's own selection is no pick")
        return viewport
    }

    func testASortThatKeepsTheRowIsNoPickAndKeepsTheZoomedRegion() throws {
        let viewport = try startReference()
        let viewer = viewport.testEmbeddedViewerController
        XCTAssertTrue(viewer.navigateToPosition(chromosome: "chr1", start: 1_000, end: 1_600))

        viewport.testSequenceTableView.tableView.sortDescriptors = [NSSortDescriptor(key: "length", ascending: true)]

        XCTAssertEqual(viewport.testDisplayedSequenceNames, ["chr2", "chr1"], "the sort ran and moved the row")
        XCTAssertEqual(viewport.testSelectedSequenceName, "chr1", "the sort kept the selected row")
        XCTAssertEqual(viewer.viewMemory?.pickedBeforeApply, false, "the list's re-send of the row on show is no pick")
        let frame = try XCTUnwrap(viewer.referenceFrame)
        XCTAssertEqual(Int(frame.start), 1_000, "a sort keeps the zoomed region")
        XCTAssertEqual(Int(frame.end), 1_600, "a sort keeps the zoomed region")
    }

    /// The control. A pick of another sequence still shows that sequence whole and is a pick.
    func testAPickOfAnotherSequenceStillDisplaysItAndNotesAPick() throws {
        let viewport = try startReference()
        let viewer = viewport.testEmbeddedViewerController
        XCTAssertTrue(viewer.navigateToPosition(chromosome: "chr1", start: 1_000, end: 1_600))

        let row = try XCTUnwrap(viewport.testDisplayedSequenceNames.firstIndex(of: "chr2"))
        viewport.testSequenceTableView.tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)

        XCTAssertEqual(viewport.testSelectedSequenceName, "chr2")
        XCTAssertEqual(viewer.viewMemory?.pickedBeforeApply, true, "a pick of another row is a pick")
        let frame = try XCTUnwrap(viewer.referenceFrame)
        XCTAssertEqual(frame.chromosome, "chr2", "the picked sequence shows")
        XCTAssertEqual(Int(frame.start), 0, "the picked sequence shows whole")
        XCTAssertEqual(Int(frame.end), 3_000, "the picked sequence shows whole")
    }
}
