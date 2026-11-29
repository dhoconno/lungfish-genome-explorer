// RNASeqCorrelationPlotTooltipTests.swift - A cell of the correlation plot names its pair under the pointer
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// RNASEQ-BULK-CORRELATION-NO-LABELS. The tooltip of a cell names both samples and the CLI's text of their r, the words
// that the line under the plot shows once the cell is chosen, so a person need not click to read a cell.

import AppKit
import LungfishTestSupport
import XCTest
@testable import LungfishRNASeqUI

final class RNASeqCorrelationPlotTooltipTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "rnaseq-correlation-tooltip") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    @MainActor
    func testTheTooltipAtACellsPointNamesBothSamplesAndTheirValue() async throws {
        let controller = try await RNASeqBulkFixtures.show(try RNASeqBulkFixtures.writeNamed(into: root))
        let plot = controller.correlationPlot
        plot.setFrameSize(NSSize(width: 300, height: 300))
        XCTAssertEqual(plot.samples, ["S1", "S2", "S3"])
        let owner = try XCTUnwrap(plot as Any as? NSViewToolTipOwner, "the plot gives no tooltip")
        func tip(row: Int, column: Int) -> String {
            let rect = plot.cellRect(row: row, column: column)
            return owner.view(plot, stringForToolTip: 0, point: NSPoint(x: rect.midX, y: rect.midY), userData: nil)
        }
        XCTAssertEqual(tip(row: 0, column: 2), "S1 and S3: \(plot.cells[0][2])")
        for row in plot.samples.indices {
            for column in plot.samples.indices {
                XCTAssertEqual(tip(row: row, column: column), plot.cellDescription(row: row, column: column), "row \(row), column \(column)")
            }
        }
        XCTAssertEqual(owner.view(plot, stringForToolTip: 0, point: NSPoint(x: 299, y: 299), userData: nil), "S3 and S3: \(plot.cells[2][2])")
        XCTAssertNil(plot.selected, "a tooltip chooses no cell")
    }
}
