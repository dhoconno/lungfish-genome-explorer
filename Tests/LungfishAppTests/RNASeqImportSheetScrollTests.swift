// RNASeqImportSheetScrollTests.swift - The buttons of the RNA-seq sheets stay inside their panel (lane X9-4, RNASEQ-IMPORT-SHEET-NO-SCROLL)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The single-cell import sheet adds a BAM row of about 34 points for each sample once a reference set is chosen, and the panel
// is a fixed 580 x 560 points with no scroll view, so about five samples pushed Import and Cancel off it. The adopt sheet's
// refusal and notes sit in a fixed 580 x 400 panel in the same way. The rows and the messages scroll, and the buttons sit
// outside what scrolls. Each sheet is hosted at the size its panel gets in AppDelegate+ImportCenterRNASeq.swift and
// AppDelegate+RNASeqLinuxRun.swift, and the frames are read from the accessibility tree, as VoiceOver reads them.

import LungfishTestSupport
import SwiftUI
import XCTest
@testable import LungfishApp

@MainActor
final class RNASeqImportSheetScrollTests: XCTestCase {
    private static let singleCellPanel = CGSize(width: 580, height: 560)
    private static let adoptPanel = CGSize(width: 580, height: 400)

    /// Hosts `content` in a window of `panel` size and checks that every button's frame lies inside the window's content.
    private func assertButtonsInside<Content: View>(
        _ content: Content, panel: CGSize, identifiers: [String], file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let window = AccessibilityTreeProbe.host(content, size: panel)
        defer { window.orderOut(nil) }
        AccessibilityTreeProbe.waitUntil {
            identifiers.allSatisfy { AccessibilityTreeProbe.element(in: window, identifier: $0) != nil }
        }
        window.layoutIfNeeded()
        let inside = window.convertToScreen(window.contentLayoutRect).insetBy(dx: -1, dy: -1)
        for identifier in identifiers {
            let button = try XCTUnwrap(
                AccessibilityTreeProbe.element(in: window, identifier: identifier), "\(identifier) is not in the sheet",
                file: file, line: line
            )
            let frame = AccessibilityTreeProbe.frame(button)
            XCTAssertFalse(frame.isEmpty, "\(identifier) has no frame", file: file, line: line)
            XCTAssertTrue(
                inside.contains(frame), "\(identifier) at \(frame) lies outside the panel \(inside)", file: file, line: line
            )
        }
    }

    func testEightSamplesWithAReferenceSetKeepImportAndCancelInsideTheSingleCellPanel() throws {
        let folders = (1...8).map { URL(fileURLWithPath: "/data/runs/S\($0)", isDirectory: true) }
        let model = RNASeqImportSheetModel(kind: .singleCell, inputs: folders, projectURL: URL(fileURLWithPath: "/data/Project.lungfish"))
        model.referenceSet = URL(fileURLWithPath: "/data/refs/set-1", isDirectory: true)
        XCTAssertEqual(model.sampleIDs.count, 8, "one BAM row for each sample")

        try assertButtonsInside(
            RNASeqSingleCellImportSheet(model: model), panel: Self.singleCellPanel,
            identifiers: ["rnaseq-import-cancel", "rnaseq-import-run"]
        )
    }

    func testALongRefusalKeepsCheckAdoptAndCancelInsideTheAdoptPanel() throws {
        let model = RNASeqAdoptSheetModel(
            folder: URL(fileURLWithPath: "/data/returned/run-1", isDirectory: true),
            projectURL: URL(fileURLWithPath: "/data/Project.lungfish", isDirectory: true)
        )
        let sentence = "The sample S12 of the plan has no counts file in the returned folder, and its job log names no error. "
        model.finish(.refused(String(repeating: sentence, count: 7)))
        XCTAssertNotNil(model.outsideProjectNote, "the folder is outside the project, so its note shows too")

        try assertButtonsInside(
            RNASeqAdoptSheet(model: model), panel: Self.adoptPanel,
            identifiers: ["rnaseq-adopt-cancel", "rnaseq-adopt-check", "rnaseq-adopt-run"]
        )
    }
}
