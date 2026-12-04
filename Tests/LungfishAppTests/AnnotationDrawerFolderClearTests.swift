// AnnotationDrawerFolderClearTests.swift - A clear of the viewer closes the annotation drawer of the bundle it showed (X9-1)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
@testable import LungfishApp

/// ANNOTATION-DRAWER-STAYS-AFTER-FOLDER-CLEAR (tsv:399). A folder click clears the viewer with
/// `clearViewport(statusMessage:)`, which left an open annotation drawer up over the empty viewer with the old bundle's
/// rows. The only close was the project change's, in `MainSplitViewController+MultiDocument.swift`. The clear now ends an
/// edit in the drawer while its rows are still the old bundle's, and then closes the drawer.
@MainActor
final class AnnotationDrawerFolderClearTests: XCTestCase {
    /// A viewer in a window that is on screen but far outside every display.
    private func makeHost() -> (viewer: ViewerViewController, window: NSWindow) {
        let viewer = ViewerViewController()
        let window = NSWindow(contentViewController: viewer)
        window.isReleasedWhenClosed = false
        window.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))
        window.orderFrontRegardless()
        return (viewer, window)
    }

    private func close(_ window: NSWindow) {
        window.contentViewController = nil
        window.close()
    }

    func testAFolderClearClosesTheOpenAnnotationDrawer() {
        let (viewer, window) = makeHost()
        defer { close(window) }
        viewer.toggleAnnotationDrawer()
        XCTAssertTrue(viewer.isAnnotationDrawerOpen, "the drawer is open before the clear")

        viewer.clearViewport(statusMessage: "No sequence selected")

        XCTAssertFalse(
            viewer.isAnnotationDrawerOpen,
            "the clear left the old bundle's drawer open over the empty viewer"
        )
    }

    /// An edit in a drawer field is committed by the clear, so closing the drawer drops no edit. The field stands in for a
    /// cell of the Samples tab, whose edit `controlTextDidEndEditing` writes to the bundle.
    func testAFolderClearEndsAnEditInTheDrawerBeforeItCloses() throws {
        let (viewer, window) = makeHost()
        defer { close(window) }
        viewer.toggleAnnotationDrawer()
        let drawer = try XCTUnwrap(viewer.annotationDrawerView)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 120, height: 20))
        drawer.addSubview(field)
        _ = window.makeFirstResponder(field)
        try XCTSkipUnless(field.currentEditor() != nil, "this window cannot start a field editor")
        field.currentEditor()?.string = "edited"

        viewer.clearViewport(statusMessage: "No sequence selected")

        XCTAssertNil(field.currentEditor(), "the clear left an edit open in the drawer it then closed")
        XCTAssertEqual(field.stringValue, "edited", "the edit is committed and not dropped")
    }
}
