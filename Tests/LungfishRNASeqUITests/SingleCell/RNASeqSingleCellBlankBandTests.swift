// RNASeqSingleCellBlankBandTests.swift - The single-cell view starts under its header at any window height (SC-VIEW-TOP-PANE-BLANK-BAND)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The STARsolo cut of pbmc_1k_v3 opens under the result's header. In the 2026.11.18 walk, in a window 1,000 pt tall, a
// blank band about 480 pt tall stood between the header and the Cell summary, and the Quality table, the rank plot and
// the histograms were out of reach. These tests open the cut as the viewer does, in windows 1,000 and 700 pt tall and
// after a resize, lay out, and read where each part lies.

import AppKit
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishRNASeqUI

final class RNASeqSingleCellBlankBandTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "rnaseq-single-cell-blank-band") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    private static let width: CGFloat = 1200

    /// Shows the STARsolo cut as `ViewportHost` shows a surface: its view pinned on four sides of a container, the top to
    /// the container's safe area. The cut is read after the first layout, as the viewer reads it.
    @MainActor
    private func open(height: CGFloat) async throws -> (window: NSWindow, view: RNASeqSingleCellViewController) {
        let url = try RNASeqSingleCellFixtures.write(.starsolo, into: root)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: height), styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let container = NSView(frame: NSRect(x: 0, y: 0, width: Self.width, height: height))
        window.contentView = container
        let surface = RNASeqResultSurface()
        let hosted = surface.controller.view
        hosted.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(hosted)
        NSLayoutConstraint.activate([
            hosted.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor),
            hosted.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            hosted.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            hosted.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        window.makeKeyAndOrderFront(nil)
        container.layoutSubtreeIfNeeded()
        surface.present(RNASeqResultSurface.read(url), bundleURL: url)
        let view = try XCTUnwrap(surface.controller.singleCell, "a single-cell result hosts the single-cell view")
        await view.loading?.value
        container.layoutSubtreeIfNeeded()
        addTeardownBlock { @MainActor in
            view.close()
            window.orderOut(nil)
        }
        return (window, view)
    }

    @MainActor
    private func resize(_ window: NSWindow, to height: CGFloat) {
        window.setContentSize(NSSize(width: Self.width, height: height))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    /// Reads the layout and fails for each part that a person cannot read. `numbers` goes into every message.
    @MainActor
    private func assertReadsFromTheTop(_ window: NSWindow, _ view: RNASeqSingleCellViewController, _ label: String,
                                       file: StaticString = #filePath, line: UInt = #line) throws {
        let content = try XCTUnwrap(window.contentView, file: file, line: line)
        let all = RNASeqSingleCellFixtures.allSubviews(of: content)
        let fields = all.compactMap { $0 as? NSTextField }
        func field(_ id: String) -> NSView? { all.first { $0.accessibilityIdentifier() == id } }
        // Points from the top of the window's content to the top or the bottom of a view.
        func top(_ part: NSView) -> CGFloat { content.bounds.height - part.convert(part.bounds, to: content).maxY }
        func bottom(_ part: NSView) -> CGFloat { content.bounds.height - part.convert(part.bounds, to: content).minY }

        let lastHeaderRow = try XCTUnwrap(field("rnaseq-result-samples"), "the header's last row", file: file, line: line)
        let heading = try XCTUnwrap(fields.first { $0.stringValue == "Cell summary" }, "the Cell summary heading", file: file, line: line)
        let pane = try XCTUnwrap(all.compactMap { $0 as? NSScrollView }.first { $0.documentView !== view.cellsTable },
                                 "the top pane", file: file, line: line)
        let clip = pane.contentView
        let document = try XCTUnwrap(pane.documentView, "the top pane's document", file: file, line: line)
        let headingInClip = heading.convert(heading.bounds, to: clip)
        let gap = top(heading) - bottom(lastHeaderRow)
        let cellsPane = all.compactMap { $0 as? NSScrollView }.first { $0.documentView === view.cellsTable }
        let numbers = "\(label): content \(content.bounds.size), header's last row bottom \(bottom(lastHeaderRow)), Cell summary top \(top(heading)), "
            + "gap \(gap), pane frame \(pane.frame), clip bounds \(clip.bounds), document frame \(document.frame), heading in clip \(headingInClip), "
            + "cells table pane height \(cellsPane?.frame.height ?? 0)"
        print("BLANKBAND \(numbers)")

        XCTAssertLessThan(gap, 60, "a blank band of \(gap) pt stands between the header and the Cell summary. \(numbers)", file: file, line: line)
        XCTAssertLessThan(headingInClip.minY - clip.bounds.minY, 12,
                          "the Cell summary does not start at the top of its pane. \(numbers)", file: file, line: line)
        XCTAssertEqual(document.frame.minY, 0, accuracy: 0.5, "the document does not sit at the top of the clip view. \(numbers)", file: file, line: line)

        // The Quality table's first row (or its words) shows in the pane before any scroll, so its numbers are read at once.
        if let quality = field("rnaseq-sc-quality-0-0") ?? field("rnaseq-sc-quality-none") {
            let rect = quality.convert(quality.bounds, to: document)
            XCTAssertTrue(clip.documentVisibleRect.contains(rect),
                          "the Quality table at \(rect) is not in the pane without a scroll, which shows \(clip.documentVisibleRect). \(numbers)", file: file, line: line)
        }

        // The Quality table (or its words), the rank plot and both histograms lie inside the document and can be scrolled to.
        let parts = ["rnaseq-sc-quality-0-0", "rnaseq-sc-rank-plot", "rnaseq-sc-histogram-umis", "rnaseq-sc-histogram-genes"]
        for id in parts {
            guard let part = field(id) ?? (id == "rnaseq-sc-quality-0-0" ? field("rnaseq-sc-quality-none") : nil) else {
                XCTFail("\(id) is not in the view. \(numbers)", file: file, line: line)
                continue
            }
            let inDocument = part.convert(part.bounds, to: document)
            XCTAssertTrue(document.bounds.insetBy(dx: -0.5, dy: -0.5).contains(inDocument),
                          "\(id) at \(inDocument) lies outside the document \(document.bounds). \(numbers)", file: file, line: line)
            part.scrollToVisible(NSRect(x: 0, y: 0, width: part.bounds.width, height: min(part.bounds.height, 20)))
            let reached = part.convert(NSRect(x: 0, y: 0, width: part.bounds.width, height: min(part.bounds.height, 20)), to: document)
            XCTAssertTrue(clip.documentVisibleRect.intersects(reached),
                          "\(id) cannot be scrolled into the pane. Visible \(clip.documentVisibleRect), part \(reached). \(numbers)", file: file, line: line)
        }
        clip.scroll(to: .zero)
        pane.reflectScrolledClipView(clip)
    }

    @MainActor
    func testTheCutReadsFromTheTopInAWindow1000PointsTall() async throws {
        let (window, view) = try await open(height: 1000)
        try assertReadsFromTheTop(window, view, "1000 pt")
    }

    @MainActor
    func testTheCutReadsFromTheTopInAWindow700PointsTall() async throws {
        let (window, view) = try await open(height: 700)
        try assertReadsFromTheTop(window, view, "700 pt")
    }

    @MainActor
    func testTheCutReadsFromTheTopAfterTheWindowGrowsFrom700To1000() async throws {
        let (window, view) = try await open(height: 700)
        resize(window, to: 1000)
        try assertReadsFromTheTop(window, view, "700 pt grown to 1000 pt")
    }

    @MainActor
    func testTheCutReadsFromTheTopAfterTheWindowShrinksFrom1000To700() async throws {
        let (window, view) = try await open(height: 1000)
        resize(window, to: 700)
        try assertReadsFromTheTop(window, view, "1000 pt shrunk to 700 pt")
    }
}
