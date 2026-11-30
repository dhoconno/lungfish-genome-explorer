// RNASeqPlanTrimWordsTests.swift - The bulk plan sheet says that the step does not trim the reads (lane W11-4, RNASEQ-PLAN-NO-TRIM-WORDS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The help of `rnaseq quant` says that the step does not trim the reads and that an import may have (lane W3-2,
// QUANT-READS-NOT-TRIMMED-WORDS). The sheet carries the first two sentences of those words, and the clause about `--trim` stays
// out, since the sheet has no trim control and the untrimmed route is LGE's checked default (BIO-b ruling, row 12).

import SwiftUI
import ViewInspector
import XCTest
@testable import LungfishApp

@MainActor
final class RNASeqPlanTrimWordsTests: XCTestCase {
    func testTheBulkSheetSaysTheStepDoesNotTrimTheReadsAndNamesNoTrimFlag() throws {
        let words = try RNASeqPlanSheet(model: RNASeqPlanSheetFixtures.bulkModel()).inspect()
            .find(viewWithAccessibilityIdentifier: "rnaseq-plan-trim-words").text().string()
        XCTAssertEqual(words, "This step does not trim the reads. An import may have trimmed them.")
    }

    func testTheSheetAddsNoTrimControlToTheCommand() {
        let model = RNASeqPlanSheetFixtures.bulkModel()
        let plan = RNASeqPlanSheetFixtures.plans
        XCTAssertFalse(model.arguments(planFolder: plan, dryRun: false).contains("--trim"), "no --trim control")
        XCTAssertFalse(model.arguments(planFolder: plan, dryRun: true).contains("--trim"), "no --trim control")
    }
}
