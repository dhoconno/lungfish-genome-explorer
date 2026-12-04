// AnnotationRequestNoEmbeddedViewerTests.swift - A request no viewer can do still says so (X9-1 fix round, review B1)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
import LungfishCore
import LungfishIO
import LungfishKit
@testable import LungfishApp

/// A bundle kind that only this test target names.
private let noEmbeddedViewerKind = SurfaceKind.bundle(BundleKindID(rawValue: "test-no-embedded-viewer"))

/// Review B1 of X9-1. The first fix of ANNOT-ROUTE-FALSE-NO-SEQUENCE-ALERT silenced the main viewer under every installed
/// surface, on the reasoning that the viewer a viewport embeds answers. A surface that embeds no viewer, such as the
/// multiple-sequence alignment with a drawer of its own, has no other receiver, so Copy as FASTA from that drawer did nothing
/// and said nothing. The main viewer under such a surface answers, and says what it cannot do.
@MainActor
final class AnnotationRequestNoEmbeddedViewerTests: XCTestCase {
    /// A project-window stand-in that owns the scope the request is posted with.
    @MainActor
    private final class ScopeHost: NSWindowController, WindowStateScopeOwner {
        let windowStateScope = WindowStateScope()

        init() {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: true
            )
            window.isReleasedWhenClosed = false
            super.init(window: window)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("ScopeHost is created in code only") }
    }

    /// Every line of text on a sheet, so a failure shows the alert's own words.
    private static func words(in sheet: NSWindow?) -> String {
        var found: [String] = []
        func walk(_ view: NSView) {
            if let field = view as? NSTextField, !field.stringValue.isEmpty { found.append(field.stringValue) }
            view.subviews.forEach(walk)
        }
        if let content = sheet?.contentView { walk(content) }
        return found.joined(separator: " / ")
    }

    func testARequestNoEmbeddedViewerCanAnswerStillRaisesItsAlert() async throws {
        let host = ScopeHost()
        let window = try XCTUnwrap(host.window)
        let viewer = ViewerViewController()
        window.contentViewController = viewer
        window.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))
        window.orderFrontRegardless()
        defer {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.contentViewController = nil
            window.close()
        }
        viewer.surfaceHost.registry.register(noEmbeddedViewerKind) { NoEmbeddedViewerSurface() }
        _ = try viewer.showSurface(noEmbeddedViewerKind, input: (), as: NoEmbeddedViewerSurface.self)
        XCTAssertTrue(viewer.isNativeBundleViewportInstalled, "a surface that embeds no viewer is installed")
        XCTAssertNil(window.attachedSheet, "no alert before the request")

        let annotation = SequenceAnnotation(type: .gene, name: "G1", chromosome: "chr1", start: 10, end: 40)
        NotificationCenter.default.post(
            name: .copyAnnotationAsFASTARequested,
            object: nil,
            userInfo: ScopedEventFilter.scopedUserInfo(["annotation": annotation], scope: host.windowStateScope)
        )
        await Task.yield()

        XCTAssertNotNil(window.attachedSheet, "a request no viewer can do must still say so")
        XCTAssertTrue(
            Self.words(in: window.attachedSheet).contains("holds no sequence"),
            "the sheet says why nothing was copied: \(Self.words(in: window.attachedSheet))"
        )
    }
}

/// A surface that embeds no `ViewerViewController`, with a drawer of its own, as the multiple-sequence alignment has.
@MainActor
private final class NoEmbeddedViewerSurface: ResultViewport {
    final class Controller: NSViewController {
        override func loadView() {
            view = NSView()
        }
    }

    let controller = Controller()
    private var drawerOpen = false

    var viewController: NSViewController { controller }
    var surfaceKind: SurfaceKind { noEmbeddedViewerKind }
    var isDrawerOpen: Bool { drawerOpen }

    func load(input: Any, token: AsyncRequestToken<SurfaceRequest>) async throws {}

    func toggleDrawer() {
        drawerOpen.toggle()
    }

    func willDeactivate(replacedBy next: SurfaceKind?) {}
}
