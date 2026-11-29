// FASTQDrawerHeaderRowLayoutTests.swift - The FASTQ drawer's top row keeps its tabs and buttons apart
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Sweep 2026-11-28, lane P2 (walk finding S4, WALK-STATE-2.md row 5 M1 and WALK-STATE.md W9). At ordinary window
// widths the drawer's top row crowded: on the Samples tab the tab labels drew over `Preferred Set:`, the kit name and
// Save, and on the Demux tab the Add button's left edge sat under the Dedup segment. The tabs were pinned to the left
// and the buttons to the right with nothing between them. Backlog-zero lane W2-5 gives the Samples tab a second header
// row for its buttons and titles Save `Save` (review W2-5-UX R4), so every title is whole down to the 400 pt viewer.

import AppKit
import XCTest
@testable import LungfishApp

@MainActor
final class FASTQDrawerHeaderRowLayoutTests: XCTestCase {
    private var hostedWidth: CGFloat = 0

    private func hostedDrawer(width: CGFloat) -> (FASTQMetadataDrawerView, NSWindow) {
        _ = NSApplication.shared
        hostedWidth = width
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
        for control in visible where control.frame.width < 0 {
            problems.append("\(name(of: control)) has a negative width \(control.frame.width)")
        }
        // A row that cannot fit must give way inside the drawer, not push the drawer, the pane or the window wider.
        if abs(drawer.frame.width - hostedWidth) > 0.5 {
            problems.append("the row widened the drawer from \(hostedWidth) to \(drawer.frame.width)")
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

    /// Where the row had room at the base, the fix changes nothing: the kit popup keeps its 230 pt and every button
    /// keeps the width of its title.
    func testARoomyRowKeepsTheKitPopupAndEveryButtonWhole() throws {
        let (drawer, window) = hostedDrawer(width: 1237)
        defer { window.close() }
        let tabs = try XCTUnwrap(tabControl(in: drawer))
        let row = try XCTUnwrap(tabs.superview)
        let popup = try XCTUnwrap(row.subviews.compactMap { $0 as? NSPopUpButton }.first)
        XCTAssertEqual(popup.frame.width, 230, accuracy: 0.5, "the kit popup shrank in a roomy row")
        for case let button as NSButton in row.subviews where !button.isHidden && !(button is NSPopUpButton) {
            XCTAssertGreaterThanOrEqual(
                button.frame.width, button.intrinsicContentSize.width - 0.5,
                "\(name(of: button)) was squeezed in a roomy row"
            )
        }
    }

    func testTheTopRowDoesNotCrowdAt1000Points() throws {
        try assertNoCrowdingOnEveryTab(width: 1000)
    }

    /// The viewer's width in the 1477-px window of walk row 5 M1 with the default sidebar (240) and Inspector (340).
    func testTheTopRowDoesNotCrowdAt895Points() throws {
        try assertNoCrowdingOnEveryTab(width: 895)
    }

    /// The Samples, Primer Trim and Dedup tabs at one width. The Demux tab is left out: its step rows hold the drawer
    /// at 751 pt (see the 655 pt guard below).
    private func assertNoCrowdingOffTheDemuxTab(width: CGFloat, file: StaticString = #filePath, line: UInt = #line) throws {
        let (drawer, window) = hostedDrawer(width: width)
        defer { window.close() }
        XCTAssertEqual(try crowding(in: drawer, file: file, line: line), [], "Samples tab at \(width) pt", file: file, line: line)
        drawer.selectPrimerTrimTab()
        XCTAssertEqual(try crowding(in: drawer, file: file, line: line), [], "Primer Trim tab at \(width) pt", file: file, line: line)
        drawer.selectDedupTab()
        XCTAssertEqual(try crowding(in: drawer, file: file, line: line), [], "Dedup tab at \(width) pt", file: file, line: line)
    }

    /// Walk 2026.11.23 row 3 (WALK-STATE-3.md): a 1477-px window with the sidebar at its saved width and the Inspector
    /// shown left the viewer about 626 pt wide.
    func testTheTopRowDoesNotCrowdAt626Points() throws {
        try assertNoCrowdingOffTheDemuxTab(width: 626)
    }

    /// The same walk row after the toolbar Sidebar button shrank the window: the viewer was about 580 pt, and the
    /// `Dedup` segment drew over `Add`.
    func testTheTopRowDoesNotCrowdAt580Points() throws {
        try assertNoCrowdingOffTheDemuxTab(width: 580)
    }

    /// The narrowest viewer (`MainSplitViewController.swift:557`, 400 pt). On the Samples, Primer Trim and Dedup tabs no
    /// header control overlaps another, in either header row, and every button shows its whole title (UX-a, Q3 layout,
    /// with Save titled `Save` by review W2-5-UX R4).
    func testTheHeaderRowsDoNotCrowdAndKeepEveryTitleWholeAt400Points() throws {
        let (drawer, window) = hostedDrawer(width: 400)
        defer { window.close() }
        let tabSelections: [(String, () -> Void)] = [
            ("Samples", {}), ("Primer Trim", { drawer.selectPrimerTrimTab() }), ("Dedup", { drawer.selectDedupTab() }),
        ]
        for (tab, select) in tabSelections {
            select()
            drawer.layoutSubtreeIfNeeded()
            let tabs = try XCTUnwrap(tabControl(in: drawer))
            // Every visible control of the header rows, in the drawer's coordinates.
            let rows = Set([tabs.superview].compactMap { $0 } + headerRows(in: drawer))
            let controls = rows.flatMap { row in
                row.subviews.filter { !$0.isHidden }.map { (view: $0, frame: row.convert($0.frame, to: drawer)) }
            }
            var problems: [String] = []
            for (index, first) in controls.enumerated() {
                if first.frame.minX < 7.5 || first.frame.maxX > drawer.bounds.width - 7.5 {
                    problems.append("\(name(of: first.view)) \(first.frame) runs past the row")
                }
                for second in controls.dropFirst(index + 1) where first.frame.intersection(second.frame).width > 0.5 {
                    problems.append("\(name(of: first.view)) \(first.frame) overlaps \(name(of: second.view)) \(second.frame)")
                }
                if let button = first.view as? NSButton, !(button is NSPopUpButton),
                   first.frame.width < button.intrinsicContentSize.width - 0.5 {
                    problems.append("\(name(of: button)) shows \(first.frame.width) of its \(button.intrinsicContentSize.width) pt title")
                }
            }
            if tabs.frame.width < tabs.intrinsicContentSize.width - 0.5 { problems.append("tabs cut to \(tabs.frame.width)") }
            if abs(drawer.frame.width - 400) > 0.5 { problems.append("the rows widened the drawer to \(drawer.frame.width)") }
            XCTAssertEqual(problems, [], "\(tab) tab at 400 pt")
            if tab == "Samples" {
                // Under 447 pt the `Preferred Set:` label hides, and the popup's tooltip still names it.
                let popup = try XCTUnwrap(tabs.superview?.subviews.compactMap { $0 as? NSPopUpButton }.first)
                XCTAssertEqual(popup.toolTip, "Preferred Set: \(popup.titleOfSelectedItem ?? "")", "the kit popup's tooltip")
            }
        }
    }

    /// The drawer's header rows: the tabs' row, and any row beside it that holds a header button.
    private func headerRows(in drawer: NSView) -> [NSView] {
        drawer.subviews.filter { row in
            row.subviews.contains { ($0 as? NSButton)?.accessibilityLabel() == "Save metadata" || ($0 as? NSButton)?.title == "Add" }
        }
    }

    /// Below the width every word needs (the viewer of a 1237-px window with default panes), the row must still not
    /// widen the drawer, and no button but Save may shrink below its title. The Demux tab is left out: its step rows
    /// already hold the drawer at 751 pt at the base.
    func testATooShortRowNeitherWidensTheDrawerNorShrinksAButton() throws {
        let (drawer, window) = hostedDrawer(width: 655)
        defer { window.close() }
        let tabs = try XCTUnwrap(tabControl(in: drawer))
        let row = try XCTUnwrap(tabs.superview)
        let tabSelections: [(String, () -> Void)] = [
            ("Samples", {}), ("Primer Trim", { drawer.selectPrimerTrimTab() }), ("Dedup", { drawer.selectDedupTab() }),
        ]
        for (tab, select) in tabSelections {
            select()
            drawer.layoutSubtreeIfNeeded()
            XCTAssertEqual(drawer.frame.width, 655, accuracy: 0.5, "the \(tab) tab widened the drawer")
            // The preferred-set popup and Save, the longest title, are the controls meant to give up width, and
            // Save keeps 60 pt.
            for case let button as NSButton in row.subviews where !button.isHidden && !(button is NSPopUpButton) {
                let floor = button.accessibilityLabel() == "Save metadata" ? 60 : button.intrinsicContentSize.width
                XCTAssertGreaterThanOrEqual(
                    button.frame.width, floor - 0.5, "\(name(of: button)) shrank too far on the \(tab) tab"
                )
            }
        }
    }

    /// The Demux tab's step rows hold the drawer at 751 pt or wider, so this is its narrowest. At the base the
    /// Advanced buttons need 768 pt, and Add ran 7 pt under the Dedup segment.
    func testTheDemuxTabDoesNotCrowdAtItsNarrowest() throws {
        let (drawer, window) = hostedDrawer(width: 751)
        defer { window.close() }
        drawer.selectDemuxTab()
        XCTAssertEqual(try crowding(in: drawer), [], "Demux tab at 751 pt")
        let advanced = try XCTUnwrap(button(in: drawer, labelled: "Show advanced demultiplexing options"))
        advanced.state = .off
        advanced.performClick(nil)
        XCTAssertEqual(try crowding(in: drawer), [], "Demux tab, Advanced, at 751 pt")
    }
}
