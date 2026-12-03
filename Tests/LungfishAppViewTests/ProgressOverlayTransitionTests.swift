// ProgressOverlayTransitionTests.swift - A display transition takes the overlay of the item before it down
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// GitHub issue 38 (lane GH38, row 2). The viewer's progress overlay belongs to one displayed item. A selection
// that is not a non-FASTQ item (a FASTQ item, a surface install, a cleared selection) left it showing, so a
// classifier's "Running Kraken2..." stayed up over the next item. The shared transition path, the display
// request, hides it for every transition, before the new item's own load shows the overlay it needs.

import XCTest
import AppKit
@testable import LungfishApp

@MainActor
final class ProgressOverlayTransitionTests: XCTestCase {

    private func makeController() -> (MainSplitViewController, NSWindow) {
        let controller = MainSplitViewController()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
            styleMask: [.titled, .resizable, .closable],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = controller
        window.layoutIfNeeded()
        controller.view.layoutSubtreeIfNeeded()
        return (controller, window)
    }

    private func fastqIdentity(_ controller: MainSplitViewController, _ name: String) -> ContentSelectionIdentity {
        controller.contentSelectionIdentity(
            url: URL(fileURLWithPath: "/tmp/gh38-\(name).lungfishfastq"),
            kind: "fastqBundle"
        )
    }

    func testSelectingAFASTQItemHidesTheOverlayTheItemBeforeShowed() {
        let (controller, window) = makeController()
        defer { window.contentViewController = nil }
        let viewer: ViewerViewController = controller.viewerController
        controller.beginDisplayRequest(identity: fastqIdentity(controller, "first"))
        viewer.showProgress("Running Kraken2...")
        XCTAssertFalse(viewer.progressOverlay.isHidden)

        controller.beginDisplayRequest(identity: fastqIdentity(controller, "second"))

        XCTAssertTrue(
            viewer.progressOverlay.isHidden,
            "a FASTQ selection left '\(viewer.progressOverlay.message)' over the new item"
        )
    }

    func testClearingTheSelectionHidesTheOverlay() {
        let (controller, window) = makeController()
        defer { window.contentViewController = nil }
        let viewer: ViewerViewController = controller.viewerController
        controller.beginDisplayRequest(identity: fastqIdentity(controller, "first"))
        viewer.showProgress("Running Kraken2...")

        controller.invalidateDisplayRequest()

        XCTAssertTrue(viewer.progressOverlay.isHidden, "a cleared selection left the overlay showing")
    }

    /// The hide comes before the new item's own load, so a load that shows its overlay after the transition
    /// keeps it (FASTQMeasuringBehindTests holds the FASTQ load's own overlay).
    func testTheNewItemsOwnOverlayShowsAfterTheTransition() {
        let (controller, window) = makeController()
        defer { window.contentViewController = nil }
        let viewer: ViewerViewController = controller.viewerController
        controller.beginDisplayRequest(identity: fastqIdentity(controller, "first"))
        viewer.showProgress("Running Kraken2...")

        controller.beginDisplayRequest(identity: fastqIdentity(controller, "second"))
        viewer.showProgress("Computing FASTQ statistics...")

        XCTAssertFalse(viewer.progressOverlay.isHidden)
        XCTAssertEqual(viewer.progressOverlay.message, "Computing FASTQ statistics...")
    }

    /// A display request for the item the viewport already shows is not a transition. Selection churn from a
    /// file system refresh must not take down the overlay of that item's own load.
    func testARedisplayOfTheSameItemKeepsItsOverlay() {
        let (controller, window) = makeController()
        defer { window.contentViewController = nil }
        let viewer: ViewerViewController = controller.viewerController
        controller.beginDisplayRequest(identity: fastqIdentity(controller, "first"))
        viewer.showProgress("Computing FASTQ statistics...")

        controller.beginDisplayRequest(identity: fastqIdentity(controller, "first"))

        XCTAssertFalse(viewer.progressOverlay.isHidden, "the same item's own overlay went with a redisplay")
    }
}
