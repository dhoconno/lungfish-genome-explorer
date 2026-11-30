// ViewSwitchViewStateDrivers+InspectorVisitPins.swift - Pins for three lines that begin the Inspector's visit
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// INSP-ROUTES-MULTISELECTION-FILEOPEN-RELAUNCH-UNTESTED. The multi-selection
// (`MainSplitViewController+MultiDocument.swift`, `handleMultipleItemsSelected`), File > Open
// (`AppDelegate.openDocument(at:type:in:)`) and relaunch (`restoreActiveContentState`) lines of the Inspector's visit
// had no test, so a later edit could drop any of them with nothing red. Each case fails without its line.

import XCTest
@testable import LungfishApp
import LungfishTestSupport

extension ViewSwitchViewStateTests {
    /// A multi-selection keeps no Inspector view, so a pick made on it is not kept for the item shown before.
    func testInspectorPickOnAMultiSelectionIsNotKeptForTheItemBefore() async throws {
        let driver = ReferenceViewStateDriver(route: .reference)
        let (fixture, other) = try await fixtures(for: driver)
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        harness.keepViews(in: loadedStore())
        try await settledShow(fixture, in: harness, driver: driver)
        pick(.provenance, in: harness)
        harness.split.handleMultipleItemsSelected([fixture.item, other.item])
        pick(.analysis, in: harness)

        try await leave(for: other, in: harness, driver: driver)
        try await settledShow(fixture, in: harness, driver: driver)
        await assertShownTab(.provenance, in: harness, "a pick on a multi-selection is no item's")
    }

    /// File > Open begins the opened item's visit, so a pick on it is kept for it, not for the item shown before.
    func testInspectorPickOnAReferenceOpenedThroughFileOpenIsKeptForIt() async throws {
        let driver = ReferenceViewStateDriver(route: .reference)
        let (fixture, other) = try await fixtures(for: driver)
        let url = try XCTUnwrap(fixture.item.url, "the reference fixture has a URL")
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        harness.keepViews(in: loadedStore())
        let app = AppDelegate()
        app.mainWindowController = harness.controller
        harness.select(other.item)
        XCTAssertTrue(app.openDocument(at: url), "File > Open takes the reference bundle")
        let opened = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) {
            driver.isShown(in: harness) && harness.split.inspectorController.viewMemoryIsSettled
        }
        XCTAssertTrue(opened, "File > Open showed the reference and the Inspector read its entry")
        await driver.settle(in: harness)
        pick(.analysis, in: harness)

        try await leave(for: other, in: harness, driver: driver)
        try await settledShow(fixture, in: harness, driver: driver)
        await assertShownTab(.analysis, in: harness, "a pick on the reference File > Open showed is the reference's")
    }

    /// A relaunch begins the restored item's visit before it shows, so a pick on the restored reference is kept for it.
    /// The reference's kept tab does not show at a relaunch (W3-5 report, Findings), so the pin reads the pick.
    func testInspectorPickOnAReferenceARelaunchRestoredIsKeptForIt() async throws {
        // Applying a snapshot can save the panels' state to the runner's defaults, so those keys go back as they were.
        let panelDefaults = HostDefaultsRestorer(keys: [
            MainSplitViewController.sidebarCollapsedDefaultsKey, MainSplitViewController.inspectorCollapsedDefaultsKey,
            MainSplitViewController.sidebarWidthDefaultsKey, MainSplitViewController.inspectorWidthDefaultsKey,
        ])
        defer { panelDefaults.restore() }
        let driver = ReferenceViewStateDriver(route: .reference)
        let (fixture, other) = try await fixtures(for: driver)
        let url = try XCTUnwrap(fixture.item.url, "the reference fixture has a URL")
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        harness.keepViews(in: loadedStore())
        harness.split.applyProjectWindowSnapshot(
            ProjectWindowSnapshot(
                id: UUID(), projectURL: project, windowOrdinal: 1, windowOrder: 0, windowTitleSuffix: nil, frame: nil,
                isFullScreen: false, selectedSidebarURL: nil, expandedSidebarURLs: [], sidebarSearchText: nil,
                activeContent: RestorableContentState(kind: "referenceBundle", url: url),
                inspectorTab: nil, sidebarCollapsed: false, inspectorCollapsed: false,
                sidebarWidth: nil, inspectorWidth: nil, operationsPanelFilter: nil, operationsPanelVisible: false))
        let shown = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) {
            driver.isShown(in: harness) && harness.split.inspectorController.viewMemoryIsSettled
        }
        XCTAssertTrue(shown, "the relaunch showed the reference and the Inspector read its entry")
        await driver.settle(in: harness)
        pick(.analysis, in: harness)

        try await leave(for: other, in: harness, driver: driver)
        try await settledShow(fixture, in: harness, driver: driver)
        await assertShownTab(.analysis, in: harness, "a pick on the reference a relaunch restored is the reference's")
    }
}
