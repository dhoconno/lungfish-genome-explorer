// NoReferenceStepInViewTests.swift - The "No reference" badge draws the TaxTriage step, not only its tooltip (TT-NO-REFERENCE-STEP-IN-VIEW)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row TT-NO-REFERENCE-STEP-IN-VIEW of backlog zero lane X8-5. The step to run TaxTriage again on a result with no
// reference was in the badge's tooltip only, so a keyboard user and a background walk never saw it. Both viewers draw
// `ReadTrackRenderer.noReferenceBadgeMessage` as the badge's line on the read track, so the step is drawn there, and
// both tooltips keep the why and the whole step for a person who hovers.

import XCTest
@testable import LungfishApp
@testable import LungfishWorkflow

final class NoReferenceStepInViewTests: XCTestCase {
    /// The line both viewers draw keeps its first words and ends with the step.
    func testTheDrawnBadgeLineNamesTheStepToRunTaxTriageAgain() {
        let line = ReadTrackRenderer.noReferenceBadgeMessage
        XCTAssertTrue(line.hasPrefix("No reference: all bases shown as mismatches"), line)
        XCTAssertTrue(line.hasSuffix("For a TaxTriage result, run TaxTriage again."), line)
    }

    /// The hover still holds the why and the whole step at both draw sites.
    func testBothTooltipsKeepTheWholeStep() {
        let whole = " For a TaxTriage result, an earlier version of Lungfish may have deleted its references after the run. "
            + "Run TaxTriage again on its samples in this version, which keeps them."
        XCTAssertTrue(ReadTrackRenderer.noReferenceBadgeTooltip.hasSuffix(whole), ReadTrackRenderer.noReferenceBadgeTooltip)
        XCTAssertTrue(
            SequenceViewerView.evidenceNoReferenceBadgeTooltip.hasSuffix(whole), SequenceViewerView.evidenceNoReferenceBadgeTooltip
        )
    }
}
