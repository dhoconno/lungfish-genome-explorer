// ViewMemoryLinesAlignTests.swift - The reset line and the filter line share a text start and a text size (VS-LINES-BOTH-UP-TEXT-X-AND-SIZE-DIFFER)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
@testable import LungfishKit

@MainActor
final class ViewMemoryLinesAlignTests: XCTestCase {
    /// Both lines in one container, the reset line first and the filter line right under it, as a result stacks them
    /// when the install drew the reset line and its filter line shows too.
    private func bothLines() throws -> (container: NSView, reset: ViewMemoryResetLineView, filterLabel: NSTextField) {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 200))
        let reset = ViewMemoryResetLineView(words: ViewMemoryWords.viewReset)
        let filter = ViewMemoryFilterLineView(announcer: AccessibilityAnnouncementPoster { _, _ in })
        filter.showRestored(.changesValues)
        container.addSubview(reset)
        container.addSubview(filter)
        NSLayoutConstraint.activate([
            reset.topAnchor.constraint(equalTo: container.topAnchor),
            reset.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            reset.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            filter.topAnchor.constraint(equalTo: reset.bottomAnchor),
            filter.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            filter.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        container.layoutSubtreeIfNeeded()
        let filterLabel = try XCTUnwrap(filter.subviews.compactMap { $0 as? NSTextField }.first)
        return (container, reset, filterLabel)
    }

    func testBothLinesStartTheirTextAtTheSameX() throws {
        let (container, reset, filterLabel) = try bothLines()

        let resetX = reset.label.convert(reset.label.bounds, to: container).minX
        let filterX = filterLabel.convert(filterLabel.bounds, to: container).minX

        XCTAssertEqual(resetX, filterX, accuracy: 0.5,
                       "the reset line's text starts at \(resetX) pt and the filter line's at \(filterX) pt")
    }

    func testTheResetLineUsesTheContentCaptionSizeTheFilterLineUses() throws {
        let (_, reset, filterLabel) = try bothLines()

        XCTAssertEqual(reset.label.font?.pointSize, filterLabel.font?.pointSize,
                       "the reset line's text is \(String(describing: reset.label.font?.pointSize)) pt and the filter line's is \(String(describing: filterLabel.font?.pointSize)) pt")
    }
}
