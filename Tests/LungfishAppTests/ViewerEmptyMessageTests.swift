// ViewerEmptyMessageTests.swift - A refusal shows whole in the empty viewer, not only in the status bar
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// STATUS-BAR-CUTS-WORDS (SCR2 rulings/UX-b.md:36). `clearViewport(statusMessage:)` wrote its message only to the status
// bar, whose position label has a third of the bar and cuts the middle of a long sentence. A message other than the two
// defaults now also shows wrapped and selectable in the empty viewer, and the status bar keeps its cut and tooltip.

import AppKit
import XCTest
@testable import LungfishApp

@MainActor
final class ViewerEmptyMessageTests: XCTestCase {
    /// A refusal of 300 characters, about the length of the repeated tree node id refusal the reviews counted.
    private static let refusal = "Unable to open the tree in sample-with-a-long-name.lungfishtree because the node id "
        + "N-0042 is used by two nodes. Rename either of the two nodes in the source Newick or Nexus file so each id is "
        + "used once, then import the file again and select the new tree file in the sidebar to open it in the viewer."

    private func viewerInWindow() -> (ViewerViewController, NSWindow) {
        let viewer = ViewerViewController()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [], backing: .buffered, defer: false
        )
        window.contentViewController = viewer
        window.setContentSize(NSSize(width: 900, height: 600))
        window.contentView?.layoutSubtreeIfNeeded()
        return (viewer, window)
    }

    /// Every text field inside the canvas that shows `text`, so the status bar's own label is not counted.
    private func canvasLabels(showing text: String, in viewer: ViewerViewController) -> [NSTextField] {
        var found: [NSTextField] = []
        var pending: [NSView] = [viewer.viewerView]
        while let next = pending.popLast() {
            if let field = next as? NSTextField, field.stringValue == text, !field.isHiddenOrHasHiddenAncestor {
                found.append(field)
            }
            pending.append(contentsOf: next.subviews)
        }
        return found
    }

    func testALongRefusalShowsWholeInASelectableWrappedLabelInTheEmptyViewer() throws {
        XCTAssertEqual(Self.refusal.count, 300, "the refusal is 300 characters")
        let (viewer, window) = viewerInWindow()
        defer { window.contentViewController = nil }

        viewer.clearViewport(statusMessage: Self.refusal)
        window.contentView?.layoutSubtreeIfNeeded()

        let label = try XCTUnwrap(
            canvasLabels(showing: Self.refusal, in: viewer).first, "the refusal shows in the empty viewer itself"
        )
        XCTAssertTrue(label.isSelectable, "the refusal can be selected and copied")
        XCTAssertFalse(label.isEditable)
        XCTAssertEqual(label.maximumNumberOfLines, 0, "the refusal wraps onto as many lines as it needs")
        XCTAssertEqual(label.lineBreakMode, .byWordWrapping)
        let canvas = viewer.viewerView.bounds
        let frame = label.convert(label.bounds, to: viewer.viewerView)
        XCTAssertTrue(canvas.contains(frame), "the label \(frame) lies inside the canvas \(canvas)")
        let needed = label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: label.bounds.width, height: 10_000))
        XCTAssertGreaterThanOrEqual(label.bounds.height + 0.5, needed?.height ?? .infinity, "every line of the refusal shows")
        XCTAssertGreaterThan(label.bounds.height, 30, "the refusal takes more than one line")

        XCTAssertEqual(viewer.statusBar.positionLabel.stringValue, Self.refusal, "the status bar keeps the message")
        XCTAssertEqual(viewer.statusBar.positionLabel.toolTip, Self.refusal, "the status bar keeps its tooltip")
    }

    func testTheTwoDefaultsAndAnEmptyMessageShowNoLabelInTheViewer() {
        let (viewer, window) = viewerInWindow()
        defer { window.contentViewController = nil }

        viewer.clearViewport(statusMessage: Self.refusal)
        XCTAssertEqual(canvasLabels(showing: Self.refusal, in: viewer).count, 1)
        for message in ["No sequence selected", "No sequence loaded", ""] {
            viewer.clearViewport(statusMessage: message)
            XCTAssertEqual(canvasLabels(showing: Self.refusal, in: viewer), [], "\(message) leaves no refusal on show")
            if !message.isEmpty {
                XCTAssertEqual(canvasLabels(showing: message, in: viewer), [], "the default \(message) stays in the bar only")
            }
        }
    }

    func testTheRefusalGoesWhenContentShows() {
        let (viewer, window) = viewerInWindow()
        defer { window.contentViewController = nil }

        viewer.clearViewport(statusMessage: Self.refusal)
        XCTAssertEqual(canvasLabels(showing: Self.refusal, in: viewer).count, 1)
        viewer.contentMode = .genomics
        XCTAssertEqual(canvasLabels(showing: Self.refusal, in: viewer), [], "content that shows takes the refusal away")
    }
}
