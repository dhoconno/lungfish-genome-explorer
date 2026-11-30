// MappingPickAfterPlaceholderTests.swift - A click that ends in the placeholder is no pick (VS-MAP-RACE-NOTE-PICK-AFTER-PLACEHOLDER)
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

/// A person's pick before the restore lands keeps the view as it stands and refuses the late restore (VS A2). The
/// click's display may end in the placeholder, as it does for a contig that the reference bundle does not hold. The
/// person then sees the placeholder and no row, so the click is no pick, and the restore still runs.
@MainActor
final class MappingPickAfterPlaceholderTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "PickAfterPlaceholder")
    }

    override func tearDown() async throws {
        if let root { TestTempDirectory.cleanup(root) }
        root = nil
        try await super.tearDown()
    }

    func testAClickThatEndsInThePlaceholderNotesNoPick() throws {
        let viewport = try startMapping(contigNames: ["chr1", "chr2", "ghost"], bundleHolds: ["chr1", "chr2"])
        let viewer = viewport.testEmbeddedViewerController
        XCTAssertNotNil(viewer.viewMemory, "the open started its visit")
        XCTAssertFalse(viewer.viewMemoryIsSettled, "the read is held, so a click now comes before the restore")

        pick("ghost", in: viewport)

        XCTAssertEqual(
            viewport.testDetailPlaceholderMessage, "Selected contig is not present in the reference bundle.",
            "the click ends in the placeholder")
        XCTAssertEqual(viewer.viewMemory?.pickedBeforeApply, false, "a click that shows no row is no pick")
    }

    /// The same click on a contig that the bundle holds is a pick, so the fix keeps what it must.
    func testAClickThatShowsItsRowStillNotesAPick() throws {
        let viewport = try startMapping(contigNames: ["chr1", "chr2", "ghost"], bundleHolds: ["chr1", "chr2"])
        let viewer = viewport.testEmbeddedViewerController
        XCTAssertFalse(viewer.viewMemoryIsSettled, "the read is held, so a click now comes before the restore")

        pick("chr2", in: viewport)

        XCTAssertEqual(viewer.viewMemory?.pickedBeforeApply, true, "a click that shows its row is a pick")
    }

    /// A mouse click also sends the table's action, `viewMemoryRowClicked`, after its selection change. The action
    /// notes no pick either when the click's display ended in the placeholder.
    func testAMouseClickThatEndsInThePlaceholderNotesNoPick() throws {
        let viewport = try startMapping(contigNames: ["chr1", "chr2", "ghost"], bundleHolds: ["chr1", "chr2"])
        let viewer = viewport.testEmbeddedViewerController
        XCTAssertFalse(viewer.viewMemoryIsSettled, "the read is held, so a click now comes before the restore")
        let ghostRow = try XCTUnwrap(viewport.contigTableView.displayedRows.firstIndex { $0.contigName == "ghost" })

        pick("ghost", in: viewport)
        viewport.noteRowClick(at: ghostRow, in: viewport.contigTableView.tableView)

        XCTAssertEqual(
            viewport.testDetailPlaceholderMessage, "Selected contig is not present in the reference bundle.",
            "the click ends in the placeholder")
        XCTAssertEqual(viewer.viewMemory?.pickedBeforeApply, false, "the click's action after a placeholder is no pick")
    }

    /// The control. A mouse click on the contig on show sends only the action, and that is a pick.
    func testAMouseClickOnTheContigOnShowNotesAPick() throws {
        let viewport = try startMapping(contigNames: ["chr1", "chr2", "ghost"], bundleHolds: ["chr1", "chr2"])
        let viewer = viewport.testEmbeddedViewerController
        XCTAssertFalse(viewer.viewMemoryIsSettled, "the read is held, so a click now comes before the restore")
        let chr1Row = try XCTUnwrap(viewport.contigTableView.displayedRows.firstIndex { $0.contigName == "chr1" })
        XCTAssertEqual(viewport.contigTableView.tableView.selectedRow, chr1Row, "the open selected chr1 by itself")

        viewport.noteRowClick(at: chr1Row, in: viewport.contigTableView.tableView)

        XCTAssertEqual(viewer.viewMemory?.pickedBeforeApply, true, "a click on the row on show is a pick")
    }

    // MARK: - Fixture

    /// A mapping result whose table lists `contigNames` over a viewer bundle that holds only `bundleHolds`, opened
    /// with a view memory store and not yet settled, so the visit's read is held.
    private func startMapping(contigNames: [String], bundleHolds: [String]) throws -> ReferenceBundleViewportController {
        let bundle = try MappingRoutingFixture.makeReferenceBundle(
            name: "Ghost", chromosomes: bundleHolds.map { .init(name: $0, length: 5_000) }, in: root)
        let resultFolder = root.appendingPathComponent("mapping-ghost", isDirectory: true)
        try FileManager.default.createDirectory(at: resultFolder, withIntermediateDirectories: true)
        // Fewer reads for each later name, so the table lists them in order and the open selects the first by itself.
        let contigs = contigNames.enumerated().map { index, name in
            MappingContigSummary(
                contigName: name, contigLength: 5_000, mappedReads: 90 - index * 30, mappedReadPercent: Double(90 - index * 30),
                meanDepth: 2, coverageBreadth: 0.5, medianMAPQ: 60, meanIdentity: 0.99)
        }
        let viewport = ReferenceBundleViewportController()
        _ = viewport.view
        viewport.testEmbeddedViewerController.viewMemoryStore = ViewMemoryStore(
            root: root.appendingPathComponent("view-memory", isDirectory: true))
        viewport.configureForTesting(
            result: MappingRoutingFixture.makeMappingResult(
                resultDirectory: resultFolder, viewerBundleURL: bundle, contigs: contigs),
            resultDirectoryURL: resultFolder)
        return viewport
    }

    /// A person's pick of the row that names `contig`, through the table's selection as a click makes it.
    private func pick(_ contig: String, in viewport: ReferenceBundleViewportController) {
        guard let row = viewport.contigTableView.displayedRows.firstIndex(where: { $0.contigName == contig }) else {
            return XCTFail("no row names \(contig)")
        }
        viewport.contigTableView.tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    }
}
