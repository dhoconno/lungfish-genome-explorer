// ProgressOverlayViewTests.swift - Where the progress overlay lies, what it takes, and what it draws
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// GitHub issue 38 (lane GH38, row 4). The overlay is one subview of the viewer's container, added in `loadView`
// before any surface, so a surface the host installs later lies above it. The first two tests are the click
// probe the issue left open. They pin which view `hitTest` returns at the middle of the viewport. The third is
// the S4 fault, the 0.85 window-background fill that `layer?.backgroundColor` never drew, because the view was
// never layer-backed.

import XCTest
import AppKit
@testable import LungfishApp
import LungfishKit

@MainActor
final class ProgressOverlayViewTests: XCTestCase {

    private func makeViewer() -> (ViewerViewController, NSWindow) {
        let viewer = ViewerViewController()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700),
            styleMask: [.titled, .resizable, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentViewController = viewer
        window.setContentSize(NSSize(width: 1000, height: 700))
        window.layoutIfNeeded()
        viewer.view.layoutSubtreeIfNeeded()
        return (viewer, window)
    }

    /// The view that takes a click at the middle of the viewer's container.
    private func viewTakingAClick(in viewer: ViewerViewController) -> NSView? {
        let container = viewer.view
        let middle = NSPoint(x: container.bounds.midX, y: container.bounds.midY)
        return container.hitTest(container.convert(middle, to: container.superview))
    }

    private func isOverlayOrPartOfIt(_ view: NSView?, _ viewer: ViewerViewController) -> Bool {
        guard let view else { return false }
        return view === viewer.progressOverlay || view.isDescendant(of: viewer.progressOverlay)
    }

    /// Probe. A surface lies above the overlay, so the overlay takes none of the surface's clicks.
    func testTheOverlayTakesNoClicksFromASurfaceAboveIt() {
        let (viewer, window) = makeViewer()
        defer { window.contentViewController = nil }
        let surface = PlainSurface()
        viewer.surfaceHost.registry.register(.bundle(.twelveSResult)) { surface }
        viewer.surfaceHost.show(kind: .bundle(.twelveSResult), input: ())
        XCTAssertTrue(viewer.surfaceHost.activeViewport === surface, "the stand-in surface was not installed")
        viewer.showProgress("Running Kraken2...")
        viewer.view.layoutSubtreeIfNeeded()

        let hit = viewTakingAClick(in: viewer)

        XCTAssertFalse(isOverlayOrPartOfIt(hit, viewer), "the overlay took a click meant for the surface: \(String(describing: hit))")
        XCTAssertTrue(hit === surface.controller.view || hit?.isDescendant(of: surface.controller.view) == true)
    }

    /// Probe. Over the viewer's own content, which lies below it, the overlay takes the clicks, as a loading
    /// overlay does by design. The classifier gate keeps a run's line from showing it there.
    func testTheOverlayTakesTheClicksOfTheViewerBeneathIt() {
        let (viewer, window) = makeViewer()
        defer { window.contentViewController = nil }
        viewer.showProgress("Running Kraken2...")
        viewer.view.layoutSubtreeIfNeeded()

        XCTAssertTrue(isOverlayOrPartOfIt(viewTakingAClick(in: viewer), viewer))
    }

    /// The overlay draws its 0.85 window-background fill. A corner is clear of the spinner and the words.
    func testTheOverlayDrawsItsBackground() throws {
        let overlay = ProgressOverlayView(frame: NSRect(x: 0, y: 0, width: 240, height: 160))
        overlay.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(overlay.bitmapImageRepForCachingDisplay(in: overlay.bounds))
        overlay.cacheDisplay(in: overlay.bounds, to: bitmap)

        let corner = try XCTUnwrap(bitmap.colorAt(x: 4, y: 4))

        XCTAssertGreaterThan(
            corner.alphaComponent, 0.5,
            "the overlay draws no background, its corner pixel has alpha \(corner.alphaComponent)"
        )
    }
}

/// A result surface whose view is a plain view and whose load reads nothing.
@MainActor
private final class PlainSurface: ResultViewport {
    let controller = NSViewController()

    init() {
        controller.view = NSView()
    }

    var viewController: NSViewController { controller }
    var surfaceKind: SurfaceKind { .bundle(.twelveSResult) }

    func load(input: Any, token: AsyncRequestToken<SurfaceRequest>) async throws {}
}
