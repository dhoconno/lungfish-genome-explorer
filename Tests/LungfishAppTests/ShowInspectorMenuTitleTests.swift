// ShowInspectorMenuTitleTests.swift - View > Show Inspector reads what the item will do
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W1-4 of backlog-zero 2026-11-29, row SHOW-INSPECTOR-TITLE-NO-FLIP. The test states what the app should do, so it
// is red at base 87fa3319d.

import AppKit
import XCTest
@testable import LungfishApp
import LungfishTestSupport

@MainActor
final class ShowInspectorMenuTitleTests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        // A project window's split view and a change of the Inspector write these keys of the host's own defaults,
        // which have no seam.
        restoreHostDefaultsAfterTest(keys: [
            MainSplitViewController.sidebarCollapsedDefaultsKey, MainSplitViewController.inspectorCollapsedDefaultsKey,
            MainSplitViewController.sidebarWidthDefaultsKey, MainSplitViewController.inspectorWidthDefaultsKey,
            "com.lungfish.splitview.autosave.v2.migrated",
        ])
    }

    /// With a project window in front, the nil-target View > Show Inspector item (tag 1001) reaches the window
    /// controller, which answers `toggleInspector:` before AppDelegate does. So the window controller must title the
    /// item from the Inspector, as AppDelegate's tag 1001 arm does. Before, it answered true and left the title as it
    /// was, so the item could read Hide Inspector while the Inspector was hidden.
    func testTheWindowControllerTitlesTheInspectorItemFromTheInspector() throws {
        let controller = MainWindowController()
        let window = try XCTUnwrap(controller.window, "the project window did not load")
        window.setFrameAutosaveName("")
        addTeardownBlock { @MainActor in controller.close() }
        let split = try XCTUnwrap(controller.mainSplitViewController, "the project window has no split view")
        let item = NSMenuItem(title: "Hide Inspector", action: #selector(ViewMenuActions.toggleInspector(_:)), keyEquivalent: "i")
        item.tag = 1001

        split.setInspectorVisible(false, animated: false, source: "ShowInspectorMenuTitleTests")
        XCTAssertFalse(split.isInspectorVisible, "Precondition: the Inspector did not hide")
        XCTAssertTrue(controller.validateMenuItem(item), "the item is off while the window has an Inspector to show")
        XCTAssertEqual(item.title, "Show Inspector", "the item reads Hide Inspector while the Inspector is hidden")

        split.setInspectorVisible(true, animated: false, source: "ShowInspectorMenuTitleTests")
        XCTAssertTrue(split.isInspectorVisible, "Precondition: the Inspector did not show")
        XCTAssertTrue(controller.validateMenuItem(item), "the item is off while the window has an Inspector to hide")
        XCTAssertEqual(item.title, "Hide Inspector", "the item reads Show Inspector while the Inspector shows")
    }

    /// Why the window controller titles the item: from the viewer, it is the first responder that answers
    /// `toggleInspector:`, so AppKit validates the item there and never reaches AppDelegate's tag 1001 arm. The split
    /// view controller, whose AppKit `toggleInspector:` would title the item itself, does not answer it.
    func testFromTheViewerTheWindowControllerIsTheFirstResponderThatAnswersTheInspectorItem() throws {
        let controller = MainWindowController()
        let window = try XCTUnwrap(controller.window, "the project window did not load")
        window.setFrameAutosaveName("")
        addTeardownBlock { @MainActor in controller.close() }
        let viewer = try XCTUnwrap(controller.mainSplitViewController?.viewerController, "the project window has no viewer")
        let action = #selector(ViewMenuActions.toggleInspector(_:))
        let answering = sequence(first: viewer.view as NSResponder, next: { $0.nextResponder }).first { $0.responds(to: action) }
        XCTAssertTrue(answering === controller, "toggleInspector: reaches \(answering.map { "\(type(of: $0))" } ?? "no responder")")
    }
}
