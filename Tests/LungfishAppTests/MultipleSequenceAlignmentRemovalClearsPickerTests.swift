// MultipleSequenceAlignmentRemovalClearsPickerTests.swift - Removing an alignment takes its reference row picker away
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// MSA-DEAD-REFERENCE-ROW-CONTROL (S3). `hasMultipleSequenceAlignmentBundle` and the reference row options stayed in the
// read style model after the alignment's viewer was removed, so the View tab of a kind that keeps the genomics mode
// still listed a Reference picker whose settings reach nothing. The removal hook now clears both.

import XCTest
@testable import LungfishApp

@MainActor
final class MultipleSequenceAlignmentRemovalClearsPickerTests: XCTestCase {
    func testRemovingTheAlignmentClearsTheFlagAndTheReferenceRowOptions() {
        let inspector = InspectorViewController()
        let settings = inspector.viewModel.readStyleSectionViewModel
        settings.hasMultipleSequenceAlignmentBundle = true
        settings.msaReferenceRowOptions = [MSAReferenceRowOption(id: "row-1", name: "Reference")]
        settings.selectedMSAReferenceRowID = "row-1"

        ViewerViewController.multipleSequenceAlignmentBlockReset(inspector)()

        XCTAssertFalse(settings.hasMultipleSequenceAlignmentBundle, "the View tab would still list the alignment's controls")
        XCTAssertTrue(settings.msaReferenceRowOptions.isEmpty, "the Reference picker would still list the rows of a removed alignment")
    }
}
