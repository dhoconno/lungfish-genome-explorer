// ViewportHostAccessibilityOrderTests.swift - The host's container reads the reset line first, the strip next, the
// surface last (HOST-LINE-VOICEOVER-READS-LINE-LAST)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The container's subviews run surface, strip, line, since each view stands above the one before it, so the order an
// assistive reader takes from them is the reverse of the order a person sees from the top. The container now says its
// children in the order they show. That VoiceOver then reads them so stays an owner walk row (HL-5), and this test
// pins only the order the container reports.

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishKit
@testable import LungfishTwelveSUI
import LungfishTestSupport

extension ViewSwitchViewStateTests {
    func testTheHostContainerReportsTheLineThenTheStripThenTheSurface() async throws {
        let driver = TwelveSViewStateDriver()
        let (fixture, _) = try await fixtures(for: driver)
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        harness.keepViews(in: loadedStore())
        try await show(fixture, in: harness, driver: driver)
        let viewer = harness.split.viewerController!
        let host = viewer.surfaceHost
        let container = try XCTUnwrap(host.containerView)
        let surface = try XCTUnwrap(viewer.installedSurface?.viewController.view)

        host.showResetLine("Your view was reset.")
        viewer.affectedResultsWords = "An earlier build made this result wrong."
        viewer.affectedResultsStripFollowSurface(viewer.installedSurface)
        let line = try XCTUnwrap(container.subviews.compactMap { $0 as? ViewMemoryResetLineView }.first)
        let strip = try XCTUnwrap(AffectedResultsStrip.strip(in: container))

        let children = (container.accessibilityChildren() ?? []).compactMap { $0 as? NSView }
        func position(of view: NSView) -> Int? {
            children.firstIndex { $0 === view || $0.isDescendant(of: view) }
        }
        let positions = [position(of: line), position(of: strip), position(of: surface)]
        XCTAssertFalse(positions.contains { $0 == nil }, "the container reports the line, the strip and the surface: \(positions)")
        XCTAssertEqual(positions.compactMap { $0 }, positions.compactMap { $0 }.sorted(), "line, then strip, then surface: \(positions)")

        // Taking the line away leaves the strip first, and nothing else changes place.
        host.removeResetLine()
        let afterRemoval = (container.accessibilityChildren() ?? []).compactMap { $0 as? NSView }
        let stripAt = afterRemoval.firstIndex { $0 === strip || $0.isDescendant(of: strip) }
        let surfaceAt = afterRemoval.firstIndex { $0 === surface || $0.isDescendant(of: surface) }
        XCTAssertNotNil(stripAt, "the strip is still reported")
        XCTAssertNotNil(surfaceAt, "the surface is still reported")
        if let stripAt, let surfaceAt { XCTAssertLessThan(stripAt, surfaceAt, "the strip is read before the surface") }
    }
}
