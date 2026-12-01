// ShowSidebarMenuTitleTests.swift - View > Show Sidebar reads what the item will do
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane X7-5 of backlog-zero 2026-11-29, row SHOW-SIDEBAR-TITLE-NO-FLIP. The test states what the app should do, so it
// is red at base fea0fced5.

import AppKit
import XCTest
@testable import LungfishApp
import LungfishTestSupport

@MainActor
final class ShowSidebarMenuTitleTests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        // A project window's split view and a change of the sidebar write these keys of the host's own defaults,
        // which have no seam.
        restoreHostDefaultsAfterTest(keys: [
            MainSplitViewController.sidebarCollapsedDefaultsKey, MainSplitViewController.inspectorCollapsedDefaultsKey,
            MainSplitViewController.sidebarWidthDefaultsKey, MainSplitViewController.inspectorWidthDefaultsKey,
            "com.lungfish.splitview.autosave.v2.migrated",
        ])
    }

    /// With focus outside the split view, in the window itself or a toolbar field, the nil-target View > Show Sidebar
    /// item (tag 1000) reaches the window controller, which answers `toggleSidebar:` before AppDelegate does. So the
    /// window controller must title the item from the sidebar, as AppDelegate's tag 1000 arm does. Before, it answered
    /// true and left the title as it was, so the item could read Hide Sidebar while the sidebar was hidden.
    func testTheWindowControllerTitlesTheSidebarItemFromTheSidebar() throws {
        let controller = MainWindowController()
        let window = try XCTUnwrap(controller.window, "the project window did not load")
        window.setFrameAutosaveName("")
        addTeardownBlock { @MainActor in controller.close() }
        let split = try XCTUnwrap(controller.mainSplitViewController, "the project window has no split view")
        let item = NSMenuItem(title: "Hide Sidebar", action: #selector(ViewMenuActions.toggleSidebar(_:)), keyEquivalent: "s")
        item.tag = 1000

        split.setSidebarVisible(false, animated: false)
        XCTAssertFalse(split.isSidebarVisible, "Precondition: the sidebar did not hide")
        XCTAssertTrue(controller.validateMenuItem(item), "the item is off while the window has a sidebar to show")
        XCTAssertEqual(item.title, "Show Sidebar", "the item reads Hide Sidebar while the sidebar is hidden")

        item.title = "Show Sidebar"
        split.setSidebarVisible(true, animated: false)
        XCTAssertTrue(split.isSidebarVisible, "Precondition: the sidebar did not show")
        XCTAssertTrue(controller.validateMenuItem(item), "the item is off while the window has a sidebar to hide")
        XCTAssertEqual(item.title, "Hide Sidebar", "the item reads Show Sidebar while the sidebar shows")
    }
}
