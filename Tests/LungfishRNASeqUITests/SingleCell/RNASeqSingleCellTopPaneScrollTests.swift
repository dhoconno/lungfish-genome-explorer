// RNASeqSingleCellTopPaneScrollTests.swift - A summary of many samples scrolls sideways (RNASEQ-SC-TOP-PANE-NO-SCROLL)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The quality table has one column for each sample, so a result of many samples is wider than the view. The top pane
// then scrolls sideways to the last sample, and a summary that fits stays as wide as the pane.

import AppKit
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishRNASeqUI

final class RNASeqSingleCellTopPaneScrollTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "rnaseq-single-cell-top-pane") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    /// The Cell Ranger fixture's summary, its one sample and its quality row repeated for `count` samples.
    private func summary(samples count: Int) throws -> (RNASeqSingleCellSummary, URL) {
        let url = try RNASeqSingleCellFixtures.write(.cellRanger, into: root)
        let result = try RNASeqResultBundle.load(from: url)
        guard case .loaded(var summary, let cellsURL) = RNASeqSingleCellSummary.read(result, bundleURL: url) else {
            throw NSError(domain: "RNASeqSingleCellTopPaneScrollTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "the fixture did not load"])
        }
        let quality = try XCTUnwrap(summary.quality, "the Cell Ranger import keeps metrics_summary.csv's numbers")
        let names = (1...count).map { "pbmc-1k-v3-sample-\($0)" }
        summary.quality = RNASeqQualityTable(columns: quality.columns, rows: names.map { .init(sample: $0, values: quality.rows[0].values) })
        summary.samples = names.enumerated().map { index, name in
            var sample = summary.samples[0]
            sample.sample = index + 1
            sample.name = name
            return sample
        }
        return (summary, cellsURL)
    }

    @MainActor
    private func topPane(of view: RNASeqSingleCellViewController) throws -> NSScrollView {
        try XCTUnwrap(RNASeqSingleCellFixtures.allSubviews(of: view.view).compactMap { $0 as? NSScrollView }
            .first { $0.documentView !== view.cellsTable }, "the view has its top pane")
    }

    @MainActor
    func testTheTopPaneOfManySamplesScrollsSidewaysToTheLastSample() throws {
        let (summary, cellsURL) = try summary(samples: 40)
        let view = RNASeqSingleCellViewController(nibName: nil, bundle: nil)
        view.view.setFrameSize(NSSize(width: 900, height: 700))
        view.show(.loaded(summary, cellsURL: cellsURL))
        defer { view.close() }
        view.view.layoutSubtreeIfNeeded()
        let top = try topPane(of: view)
        let document = try XCTUnwrap(top.documentView)
        XCTAssertTrue(top.hasHorizontalScroller, "the top pane has no horizontal scroller")
        XCTAssertGreaterThan(document.frame.width, top.contentView.bounds.width,
                             "the document is as wide as the pane, so the samples past the edge cannot be reached")

        let last = try XCTUnwrap(RNASeqSingleCellFixtures.allSubviews(of: view.view).compactMap { $0 as? NSTextField }
            .first { $0.accessibilityIdentifier() == "rnaseq-sc-quality-0-40" }, "the quality table has a column for the 40th sample")
        XCTAssertGreaterThanOrEqual(last.frame.width, last.intrinsicContentSize.width - 1, "\(last.stringValue) is cut short")
        last.scrollToVisible(last.bounds)
        XCTAssertGreaterThan(top.contentView.bounds.minX, 0, "the pane did not scroll sideways")
        XCTAssertTrue(top.contentView.documentVisibleRect.contains(last.convert(last.bounds, to: document)),
                      "the 40th sample's value lies outside the pane after the scroll")
    }

    @MainActor
    func testTheTopPaneOfOneSampleIsAsWideAsThePane() throws {
        let (summary, cellsURL) = try summary(samples: 1)
        let view = RNASeqSingleCellViewController(nibName: nil, bundle: nil)
        view.view.setFrameSize(NSSize(width: 1100, height: 900))
        view.show(.loaded(summary, cellsURL: cellsURL))
        defer { view.close() }
        view.view.layoutSubtreeIfNeeded()
        let top = try topPane(of: view)
        XCTAssertEqual(try XCTUnwrap(top.documentView).frame.width, top.contentView.bounds.width, accuracy: 0.5)
    }
}
