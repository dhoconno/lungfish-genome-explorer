// FASTQDrawerHeaderRowLayoutTests.swift - The FASTQ drawer's top row keeps its tabs and buttons apart
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Sweep 2026-11-28, lane P2 (walk finding S4, WALK-STATE-2.md row 5 M1 and WALK-STATE.md W9). At ordinary window
// widths the drawer's top row crowded: on the Samples tab the tab labels drew over `Preferred Set:`, the kit name and
// `Save to Project Dataset`, and on the Demux tab the Add button's left edge sat under the Dedup segment. The tabs
// were pinned to the left and the buttons to the right with nothing between them.

import AppKit
import XCTest
@testable import LungfishApp

@MainActor
final class FASTQDrawerHeaderRowLayoutTests: XCTestCase {
    private func hostedDrawer(width: CGFloat) -> (FASTQMetadataDrawerView, NSWindow) {
        _ = NSApplication.shared
        let drawer = FASTQMetadataDrawerView()
        drawer.frame = NSRect(x: 0, y: 0, width: width, height: 420)
        let window = NSWindow(contentRect: drawer.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = drawer
        drawer.frame = NSRect(x: 0, y: 0, width: width, height: 420)
        drawer.layoutSubtreeIfNeeded()
        return (drawer, window)
    }

    private func tabControl(in view: NSView) -> NSSegmentedControl? {
        if let control = view as? NSSegmentedControl, control.accessibilityLabel() == "Metadata tab selector" {
            return control
        }
        for subview in view.subviews {
            if let found = tabControl(in: subview) { return found }
        }
        return nil
    }

    private func button(in view: NSView, labelled label: String) -> NSButton? {
        if let button = view as? NSButton, button.accessibilityLabel() == label { return button }
        for subview in view.subviews {
            if let found = button(in: subview, labelled: label) { return found }
        }
        return nil
    }

    private func name(of view: NSView) -> String {
        if let popup = view as? NSPopUpButton { return "popup '\(popup.titleOfSelectedItem ?? "")'" }
        if let button = view as? NSButton { return "button '\(button.title)'" }
        if let field = view as? NSTextField { return "label '\(field.stringValue)'" }
        if view is NSSegmentedControl { return "tabs" }
        return String(describing: type(of: view))
    }

    /// Every pair of visible top-row controls that overlap, the tabs cut below their own width, and any control that
    /// runs past the row's edges, at this drawer width.
    private func crowding(in drawer: NSView, file: StaticString = #filePath, line: UInt = #line) throws -> [String] {
        drawer.layoutSubtreeIfNeeded()
        let tabs = try XCTUnwrap(tabControl(in: drawer), "the drawer has no tab selector", file: file, line: line)
        let row = try XCTUnwrap(tabs.superview, file: file, line: line)
        let visible = row.subviews.filter { !$0.isHidden }
        var problems: [String] = []
        for (index, first) in visible.enumerated() {
            if first.frame.minX < -0.5 || first.frame.maxX > row.bounds.width + 0.5 {
                problems.append("\(name(of: first)) \(first.frame) runs past the row (width \(row.bounds.width))")
            }
            for second in visible.dropFirst(index + 1) where first.frame.intersects(second.frame) {
                let overlap = first.frame.intersection(second.frame)
                if overlap.width > 0.5 {
                    problems.append("\(name(of: first)) \(first.frame) overlaps \(name(of: second)) \(second.frame)")
                }
            }
        }
        if tabs.frame.width < tabs.intrinsicContentSize.width - 0.5 {
            problems.append("tabs cut to \(tabs.frame.width) of \(tabs.intrinsicContentSize.width)")
        }
        return problems
    }

    private func assertNoCrowdingOnEveryTab(width: CGFloat, file: StaticString = #filePath, line: UInt = #line) throws {
        let (drawer, window) = hostedDrawer(width: width)
        defer { window.close() }

        XCTAssertEqual(try crowding(in: drawer, file: file, line: line), [], "Samples tab at \(width) pt", file: file, line: line)

        drawer.selectDemuxTab()
        XCTAssertEqual(try crowding(in: drawer, file: file, line: line), [], "Demux tab at \(width) pt", file: file, line: line)

        let advanced = try XCTUnwrap(
            button(in: drawer, labelled: "Show advanced demultiplexing options"),
            "the Demux tab has no Advanced check box", file: file, line: line
        )
        advanced.state = .off
        advanced.performClick(nil)
        XCTAssertEqual(advanced.state, .on, file: file, line: line)
        XCTAssertEqual(try crowding(in: drawer, file: file, line: line), [], "Demux tab, Advanced, at \(width) pt", file: file, line: line)

        drawer.selectPrimerTrimTab()
        XCTAssertEqual(try crowding(in: drawer, file: file, line: line), [], "Primer Trim tab at \(width) pt", file: file, line: line)

        drawer.selectDedupTab()
        XCTAssertEqual(try crowding(in: drawer, file: file, line: line), [], "Dedup tab at \(width) pt", file: file, line: line)
    }

    /// The window width the walk saw first (walker B, W9).
    func testTheTopRowDoesNotCrowdAt1237Points() throws {
        try assertNoCrowdingOnEveryTab(width: 1237)
    }

    func testTheTopRowDoesNotCrowdAt1000Points() throws {
        try assertNoCrowdingOnEveryTab(width: 1000)
    }
}
