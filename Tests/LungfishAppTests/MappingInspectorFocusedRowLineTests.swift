// MappingInspectorFocusedRowLineTests.swift - The Visible Alignment line names the track of the row the viewer shows
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// MAPPING-INSPECTOR-SAYS-ALL-WHILE-ROW-FOCUSED (S3). After a click on a row of a multi-track or multi-sample mapping
// result, the viewer shows that row's track while the picker still reads All Alignments, and the line under it said
// "Showing reads from every alignment track in this bundle." The viewport now tells the model the row's track, and the
// line names it.

import XCTest
@testable import LungfishApp

@MainActor
final class MappingInspectorFocusedRowLineTests: XCTestCase {
    private func makeModel() -> ReadStyleSectionViewModel {
        let model = ReadStyleSectionViewModel()
        model.configureVisibleAlignmentTracks([
            AlignmentFilterTrackOption(id: "aln-a", name: "Sample A"),
            AlignmentFilterTrackOption(id: "aln-b", name: "Sample B"),
        ])
        return model
    }

    func testTheLineReadsEveryTrackWhileNoRowIsFocused() {
        XCTAssertEqual(makeModel().visibleAlignmentSummary, "Showing reads from every alignment track in this bundle.")
    }

    func testTheLineNamesTheTrackOfTheFocusedRowWhileThePickerReadsAllAlignments() {
        let model = makeModel()
        model.focusedRowTrackID = "aln-b"
        XCTAssertNil(model.selectedVisibleAlignmentTrackID, "the picker still reads All Alignments")
        XCTAssertEqual(
            model.visibleAlignmentSummary,
            "Showing only Sample B, the track of the selected row. Choose All Alignments to return to the aggregate view."
        )
    }

    func testAPickedTrackWinsOverTheFocusedRow() {
        let model = makeModel()
        model.focusedRowTrackID = "aln-b"
        model.selectedVisibleAlignmentTrackID = "aln-a"
        XCTAssertEqual(
            model.visibleAlignmentSummary,
            "Showing only Sample A. Choose All Alignments to return to the aggregate view."
        )
    }

    func testClearingTheModelForgetsTheFocusedRow() {
        let model = makeModel()
        model.focusedRowTrackID = "aln-b"
        model.clear()
        XCTAssertNil(model.focusedRowTrackID)
    }
}
