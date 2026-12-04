// EvidenceBadgeWordsTests.swift - The evidence viewer's "No reference" badge names where each step is taken (EVIDENCE-BADGE-STEPS-NOT-TAKEABLE)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishApp
@testable import LungfishWorkflow

/// Row EVIDENCE-BADGE-STEPS-NOT-TAKEABLE (tsv:456). In a classifier's evidence viewer the badge's tooltip told a person
/// to load the mapping's reference bundle or to add MD tags with calmd, and the viewer can do neither. The viewer now
/// says so, and says where each step is taken. The words of the other viewers stay as `ReadTrackRendererTests` pin them.
final class EvidenceBadgeWordsTests: XCTestCase {
    func testTheEvidenceViewerBadgeTooltipNamesWhereEachStepIsTaken() {
        let words = SequenceViewerView.evidenceNoReferenceBadgeTooltip

        XCTAssertTrue(words.contains("This viewer cannot load a reference or add MD tags."), words)
        XCTAssertTrue(words.contains("map them to a reference bundle with Map Reads and open the mapping result"), words)
        XCTAssertTrue(words.contains("run samtools calmd on the alignment file outside Lungfish"), words)
    }

    func testTheEvidenceViewerBadgeTooltipDoesNotTellAPersonToDoWhatTheViewerCannot() {
        let words = SequenceViewerView.evidenceNoReferenceBadgeTooltip

        XCTAssertFalse(words.contains("Load the reference bundle used for mapping"), words)
        XCTAssertFalse(words.contains("re-run alignment with samtools calmd"), words)
    }

    /// The TaxTriage step is one a person can take, so the evidence viewer keeps it as its last words.
    func testTheTaxTriageStepStaysTheLastWordsOfTheEvidenceViewerTooltip() {
        XCTAssertTrue(
            SequenceViewerView.evidenceNoReferenceBadgeTooltip.hasSuffix(
                " For a TaxTriage result, an earlier version of Lungfish may have deleted its references after the run. "
                    + "Run TaxTriage again on its samples in this version, which keeps them."
            ),
            SequenceViewerView.evidenceNoReferenceBadgeTooltip
        )
    }

    /// The badge's line is drawn at both sites. It ends with the TaxTriage step since lane X8-5 (TT-NO-REFERENCE-STEP-IN-VIEW).
    func testTheBadgeLineIsUnchanged() {
        XCTAssertEqual(
            ReadTrackRenderer.noReferenceBadgeMessage,
            "No reference: all bases shown as mismatches. For a TaxTriage result, run TaxTriage again."
        )
    }
}
