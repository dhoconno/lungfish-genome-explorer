// ViewSwitchViewStateDrivers+ResetView12SFilter.swift - A filter typed on the 12S Unresolved tab counts for Reset View
// (VS-RESET-DIM-12S-UNRESOLVED-FILTER)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The Unresolved table has a filter field of its own, beside the header's. Typing in it set the table's text and left
// the view the 12S result keeps unchanged, so View > Reset View stayed dimmed although a filter was set (walk block F2b,
// item 13). The filter now belongs to the kept view, so it enables the item and Reset View clears it.

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishKit
@testable import LungfishTwelveSUI
import LungfishTestSupport

extension ViewSwitchViewStateTests {
    func testResetViewClearsTheFilterTypedOnTheUnresolvedTab() async throws {
        let driver = TwelveSViewStateDriver()
        let (fixture, _) = try await fixtures(for: driver)
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        harness.keepViews(in: loadedStore())
        try await show(fixture, in: harness, driver: driver)
        let inspector = harness.split.inspectorController!
        let viewer = try XCTUnwrap(harness.split.viewerController.twelveSAmpliconResultViewController)
        viewer.showUnresolvedForTesting()
        XCTAssertEqual(viewer.unresolvedTable.currentFilterText, "", "the Unresolved filter starts empty")

        viewer.unresolvedTable.setFilterText("Homo")
        XCTAssertTrue(inspector.openViewDiffersFromItsStart, "a filter typed on the Unresolved tab enables View > Reset View")
        chooseResetView(in: harness)
        XCTAssertEqual(viewer.unresolvedTable.currentFilterText, "", "Reset View clears the Unresolved filter")
        XCTAssertFalse(inspector.openViewDiffersFromItsStart, "Reset View disables the item")
    }

    /// The Unresolved filter is a search text of the kept view, so it returns on equal data and goes, with the filters
    /// line, when the data changed (review SF1, a pin of the restore path).
    func testAnUnresolvedFilterIsKeptOnEqualDataAndDroppedWhenTheDataChanged() async throws {
        let driver = TwelveSViewStateDriver()
        let (fixture, _) = try await fixtures(for: driver)
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        harness.keepViews(in: loadedStore())
        try await show(fixture, in: harness, driver: driver)
        let viewer = try XCTUnwrap(harness.split.viewerController.twelveSAmpliconResultViewController)
        let surface = try XCTUnwrap(harness.split.viewerController.installedSurface as? TwelveSSurface)
        viewer.showUnresolvedForTesting()
        viewer.unresolvedTable.setFilterText("Homo")
        let kept = surface.captureViewMemory()
        XCTAssertEqual(kept.unresolvedFilterText, "Homo", "the Unresolved filter is part of the kept view")

        viewer.unresolvedTable.setFilterText("")
        XCTAssertFalse(surface.restoreViewMemory(kept, dataChanged: false).contains(.filters))
        XCTAssertEqual(viewer.unresolvedTable.currentFilterText, "Homo", "it returns on equal data")
        XCTAssertTrue(surface.restoreViewMemory(kept, dataChanged: true).contains(.filters), "changed data says the filters were dropped")
        XCTAssertEqual(viewer.unresolvedTable.currentFilterText, "", "and the filter is gone")
    }
}
