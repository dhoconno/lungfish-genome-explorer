// AnnotationDrawerResetLineHeightTests.swift - A drawer at full height stays clear of the reset line
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// ANNOTATION-DRAWER-HEIGHT-IGNORES-RESET-LINE (SCR2 rulings/UX-b.md:49, KI-2 of the 2026.11.18 record). The drawer's
// available height subtracted the ruler, the gene tab bar and the status bar, but not a reset line in flow above the
// canvas, so at full height the drawer ran past the canvas by the line's height. The real line shows through the
// viewer's own `showViewMemoryLine`, and the frames are read in the viewer's view.

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishCore
@testable import LungfishKit
import LungfishTestSupport

@MainActor
final class AnnotationDrawerResetLineHeightTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "DrawerResetLineHeight")
    }

    override func tearDown() async throws {
        if let root { TestTempDirectory.cleanup(root) }
        root = nil
        try await super.tearDown()
    }

    func testWithTheResetLineShownTheDrawerAtFullHeightStaysInsideTheCanvas() async throws {
        let defaults = makeTestDefaultsSuite(prefix: "AnnotationDrawerResetLineHeightTests").defaults
        defaults.set(10_000.0, forKey: "annotationDrawerHeight")
        let viewer = ViewerViewController()
        viewer.annotationDrawerDefaults = defaults
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 500), styleMask: [], backing: .buffered, defer: false
        )
        defer { window.contentViewController = nil }
        window.contentViewController = viewer
        window.setContentSize(NSSize(width: 800, height: 500))
        window.contentView?.layoutSubtreeIfNeeded()

        viewer.toggleAnnotationDrawer()
        let bottom = try XCTUnwrap(viewer.annotationDrawerBottomConstraint)
        let opened = await waitUntil(timeout: WaitBudget.standard.duration) {
            viewer.view.layoutSubtreeIfNeeded()
            return bottom.constant == 0
        }
        XCTAssertTrue(opened, "the drawer opens")

        let session = ReferenceViewerMemorySession(
            store: ViewMemoryStore(root: root.appendingPathComponent("view-memory", isDirectory: true)),
            bundleURL: root.appendingPathComponent("a.lungfishref", isDirectory: true),
            opening: viewer.captureViewerMemory()
        )
        viewer.showViewMemoryLine(try XCTUnwrap(ViewMemoryWords.dataChanged([.place, .selection])), in: session)
        for _ in 0..<3 { window.contentView?.layoutSubtreeIfNeeded() }

        let line = try XCTUnwrap(session.line)
        let drawer = try XCTUnwrap(viewer.annotationDrawerView)
        let space: NSView = viewer.view
        let lineFrame = line.convert(line.bounds, to: space)
        let drawerFrame = drawer.convert(drawer.bounds, to: space)
        let statusFrame = viewer.statusBar.convert(viewer.statusBar.bounds, to: space)
        XCTAssertGreaterThan(lineFrame.height, 4, "the line shows")
        XCTAssertFalse(lineFrame.insetBy(dx: 0, dy: 0.5).intersects(drawerFrame),
                       "the drawer \(drawerFrame) runs under the reset line \(lineFrame)")
        let canvasTop = space.isFlipped ? lineFrame.maxY : lineFrame.minY
        let statusTop = space.isFlipped ? statusFrame.minY : statusFrame.maxY
        let drawerTop = space.isFlipped ? drawerFrame.minY : drawerFrame.maxY
        let drawerBottom = space.isFlipped ? drawerFrame.maxY : drawerFrame.minY
        XCTAssertEqual(drawerBottom, statusTop, accuracy: 0.5, "the drawer's bottom sits on the status bar")
        XCTAssertLessThanOrEqual(
            space.isFlipped ? canvasTop - drawerTop : drawerTop - canvasTop, 0.5,
            "the drawer's top \(drawerTop) stays inside the canvas, which starts at \(canvasTop) under the line"
        )
        XCTAssertGreaterThanOrEqual(viewer.viewerView.frame.height, AnnotationDrawerSizing.minimumHostHeight - 0.5,
                                    "the canvas keeps its reachable divider")
    }
}
