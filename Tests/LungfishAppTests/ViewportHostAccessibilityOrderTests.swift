// ViewportHostAccessibilityOrderTests.swift - The host's container reads the reset line first, the strip next, the
// surface last (HOST-LINE-VOICEOVER-READS-LINE-LAST)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The container's subviews run surface, strip, line, since each view stands above the one before it, so the order an
// assistive reader takes from them is the reverse of the order a person sees from the top. The container now says its
// children in the order they show. That VoiceOver then reads them so stays an owner walk row (HL-5), and this test
// pins only the order the container reports. With nothing above the surface the container still reports the surface
// and what is in it (SMOKEAX).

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
        // The list holds the container's own subviews, and the surface's table, which sits in views that are not
        // elements themselves, stays reachable through it (SMOKEAX item 3).
        XCTAssertTrue(ViewportHostAccessibilityWalk.identifiers(under: container).contains("twelve-s-target-result-table"),
                      "the 12S target table is reachable from the container while the strip stands above the surface")
    }

    /// The viewer's container is an element, the `sequence-viewer-container` group, so what it reports is all that
    /// VoiceOver and an XCUI query find inside the viewer. With nothing above the surface it still reports the surface
    /// and the surface's own elements, after the install and after a line and a strip came and went. In smoke p25-2 on
    /// C2 `71aacfd0d` every viewer showed that group with no children (SMOKEAX).
    func testTheHostContainerStillReportsTheSurfaceWithNothingAboveIt() async throws {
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
        XCTAssertTrue(container.isAccessibilityElement(), "the viewer's container is an element, as in the app")
        XCTAssertNil(host.resetLine, "nothing stands above the surface after the install")
        XCTAssertNil(AffectedResultsStrip.strip(in: container), "nothing stands above the surface after the install")

        func assertReachesTheSurface(_ when: String, file: StaticString = #filePath, line: UInt = #line) {
            let children = container.accessibilityChildren() ?? []
            let reported = children.contains { ($0 as? NSView).map { $0 === surface || $0.isDescendant(of: surface) } ?? false }
            XCTAssertTrue(reported, "\(when): the container reports the surface, found \(children.count) children",
                          file: file, line: line)
            XCTAssertTrue(ViewportHostAccessibilityWalk.identifiers(under: container).contains("twelve-s-target-result-table"),
                          "\(when): the 12S target table is reachable from the container", file: file, line: line)
        }
        assertReachesTheSurface("after the install")

        host.showResetLine("Your view was reset.")
        viewer.affectedResultsWords = "An earlier build made this result wrong."
        viewer.affectedResultsStripFollowSurface(viewer.installedSurface)
        host.removeResetLine()
        viewer.affectedResultsWords = nil
        viewer.affectedResultsStripFollowSurface(viewer.installedSurface)
        XCTAssertNil(host.resetLine, "the line is gone")
        XCTAssertNil(AffectedResultsStrip.strip(in: container), "the strip is gone")
        assertReachesTheSurface("after a line and a strip came and went")
    }
}

/// Walks an element's accessibility children down, as VoiceOver and an XCUI query do.
@MainActor
private enum ViewportHostAccessibilityWalk {
    /// Every identifier under `root`. A control's element is often its cell, and the identifier sits on the control.
    static func identifiers(under root: NSView) -> Set<String> {
        var found: Set<String> = []
        var pending: [Any] = root.accessibilityChildren() ?? []
        var visited = 0
        while let next = pending.popLast(), visited < 20_000 {
            visited += 1
            guard let element = next as? NSAccessibilityProtocol else { continue }
            let own: String? = element.accessibilityIdentifier()
            if let id = own.flatMap({ $0.isEmpty ? nil : $0 }) ?? (element as? NSCell)?.controlView?.accessibilityIdentifier() {
                found.insert(id)
            }
            pending.append(contentsOf: element.accessibilityChildren() ?? [])
        }
        return found
    }
}
