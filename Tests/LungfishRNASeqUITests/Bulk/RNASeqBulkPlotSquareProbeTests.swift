// RNASeqBulkPlotSquareProbeTests.swift - The bulk Correlation tab starts under the result header in a tall viewer (probe RNASEQ-BULK-PLOT-SQUARE-250)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The Correlation tab holds its plot square at priority 250 (`RNASeqBulkViewController.addTab`), the default hugging of the
// result header's stack above it. In a viewer taller than it is wide the header might take the surplus height and stand as
// a blank band over the tabs, as the single-cell view's header did (SC-VIEW-TOP-PANE-BLANK-BAND). These tests open a bulk
// result as the viewer does, in the shape of lane X1-14's `open(height:)`, choose the Correlation tab, lay out, and read
// where the header's last row, the search field and the plot lie.

import AppKit
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishRNASeqUI

final class RNASeqBulkPlotSquareProbeTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "rnaseq-bulk-plot-square") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    /// Shows the named bulk result as `ViewportHost` shows a surface: its view pinned on four sides of a container, the top to
    /// the container's safe area. The view is read after the quality read and the first layout, on the Correlation tab.
    @MainActor
    private func open(width: CGFloat, height: CGFloat) async throws -> (window: NSWindow, view: RNASeqBulkViewController) {
        let url = try RNASeqBulkFixtures.writeNamed(into: root)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let container = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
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
        let view = try XCTUnwrap(surface.controller.bulk, "a bulk result hosts the bulk view")
        await view.model.qualityRead()
        view.reloadFromModel()
        view.tabView.selectTabViewItem(at: view.countTables.count + 1)
        container.layoutSubtreeIfNeeded()
        addTeardownBlock { @MainActor in window.orderOut(nil) }
        return (window, view)
    }

    /// The frames, as points from the top of the window's content. `numbers` goes into every message.
    @MainActor
    private func frames(_ window: NSWindow, _ view: RNASeqBulkViewController, _ label: String) throws
        -> (gap: CGFloat, plot: NSRect, numbers: String) {
        let content = try XCTUnwrap(window.contentView)
        let all = RNASeqBulkFixtures.allSubviews(of: content)
        func top(_ part: NSView) -> CGFloat { content.bounds.height - part.convert(part.bounds, to: content).maxY }
        func bottom(_ part: NSView) -> CGFloat { content.bounds.height - part.convert(part.bounds, to: content).minY }
        let headerRows = all.filter {
            let id = $0.accessibilityIdentifier()
            return id.hasPrefix("rnaseq-result-") && id != RNASeqResultViewController.accessibilityID
        }
        let lastHeaderRow = try XCTUnwrap(headerRows.max { bottom($0) < bottom($1) }, "the header's rows")
        let plot = view.correlationPlot.convert(view.correlationPlot.bounds, to: content)
        let gap = top(view.searchField) - bottom(lastHeaderRow)
        let numbers = "\(label): content \(content.bounds.size), header's last row \(lastHeaderRow.accessibilityIdentifier()) bottom "
            + "\(bottom(lastHeaderRow)), search field top \(top(view.searchField)), gap \(gap), tab view top \(top(view.tabView)), "
            + "plot top \(top(view.correlationPlot)), plot size \(plot.size), bulk view frame \(view.view.frame)"
        return (gap, plot, numbers)
    }

    /// The row's case: a viewer 500 pt wide and 1,000 pt tall. The header keeps its own height and the tabs start under it.
    @MainActor
    func testTheCorrelationTabStartsUnderTheHeaderInAViewer500By1000() async throws {
        let (window, view) = try await open(width: 500, height: 1000)
        let (gap, plot, numbers) = try frames(window, view, "500 x 1000")
        print("PLOTSQUARE \(numbers)")
        XCTAssertLessThan(gap, 60, "a blank band of \(gap) pt stands between the header and the search field. \(numbers)")
        XCTAssertGreaterThanOrEqual(plot.height, plot.width - 0.5, "the plot is not at least square. \(numbers)")
    }

    /// The viewer's usual shape, wider than tall, where the plot cannot be square and the header keeps its height too. The
    /// frames are the ones read at the base of the lane (`aca14db9d`), so a fix for the tall viewer leaves this open as it was.
    @MainActor
    func testTheCorrelationTabStartsUnderTheHeaderInAViewer1200By700() async throws {
        let (window, view) = try await open(width: 1200, height: 700)
        let (gap, plot, numbers) = try frames(window, view, "1200 x 700")
        print("PLOTSQUARE \(numbers)")
        XCTAssertEqual(gap, 16, accuracy: 0.5, "the search field does not sit where it sat at the base. \(numbers)")
        XCTAssertEqual(plot.width, 1154, accuracy: 0.5, "the plot is not as wide as at the base. \(numbers)")
        XCTAssertEqual(plot.height, 382, accuracy: 0.5, "the plot is not as tall as at the base. \(numbers)")
    }
}
