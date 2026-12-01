// FASTQDatasetStatusLineTooltipTests.swift - The dataset view's status line keeps all its words
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X7-4, row DEMUX-CHANCE-LINE-CUT-IN-STATUS. The status label is one line of 10 pt text that cuts at its
// tail. A demultiplexed sample's chance line has four sentences, so the label showed the first and part of the second, and
// the advice that closes the line was cut with no tooltip to hold it. The label's tooltip holds the whole line.

import AppKit
import XCTest
@testable import LungfishApp

@MainActor
final class FASTQDatasetStatusLineTooltipTests: XCTestCase {
    /// The line the Operations row shows for D703 with 3 reads on random bases (`DemultiplexSampleChanceLineTests`).
    private static let chanceLine = "Could be chance matches: D703 (3 reads). Reads that carry no barcode match a barcode by chance at "
        + "this error rate, and each of these holds no more reads than chance gives. The chance is worked out as if "
        + "A, C, G and T were equally likely, because the Unassigned reads could not measure it. Their files were "
        + "kept, so check them against the samples you expect."

    func testTheStatusLabelsTooltipHoldsAChanceLineTheLabelCuts() throws {
        let controller = FASTQDatasetViewController()
        _ = controller.view

        controller.updateOperationStatus(Self.chanceLine)

        let label = try XCTUnwrap(Self.label(showing: Self.chanceLine, in: controller.view), "the status label shows the line")
        XCTAssertEqual(label.toolTip, Self.chanceLine, "the whole line is one hover away, since the label cuts it at its tail")
    }

    func testALaterStatusLineReplacesTheTooltipOfTheEarlierOne() throws {
        let controller = FASTQDatasetViewController()
        _ = controller.view

        controller.updateOperationStatus(Self.chanceLine)
        controller.updateOperationStatus("Loaded: 3 reads")

        let label = try XCTUnwrap(Self.label(showing: "Loaded: 3 reads", in: controller.view), "the status label shows the new line")
        XCTAssertEqual(label.toolTip, "Loaded: 3 reads", "a short status does not keep the long line's tooltip")
    }

    /// The text field under `view` whose words are `text`, or nil.
    private static func label(showing text: String, in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.stringValue == text { return field }
        for subview in view.subviews {
            if let found = label(showing: text, in: subview) { return found }
        }
        return nil
    }
}
