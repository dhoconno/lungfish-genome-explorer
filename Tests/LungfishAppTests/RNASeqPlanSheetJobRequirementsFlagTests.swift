// RNASeqPlanSheetJobRequirementsFlagTests.swift - A plan refusal names the sheet's Job requirements field (RNASEQ-PLAN-SHEET-JOB-REQUIREMENTS-FLAG)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The executor-plan writer refuses a blank or long requirements expression with words that name `--job-requirements`
// (`ExecutorPlanBatchWriter.swift`), and the plan sheet showed that flag, though the sheet has a Job requirements field.
// The sheet's words now name the field, as they do for the other flags that have one.

import XCTest
@testable import LungfishApp

@MainActor
final class RNASeqPlanSheetJobRequirementsFlagTests: XCTestCase {
    /// The writer's refusal, as `ExecutorPlanBatchWriter` words it.
    private static let refusal = "The --job-requirements value is blank, longer than 4096 bytes, or holds a line break, a tab or another "
        + "control character, so write it as one line."

    func testTheRefusalNamesTheJobRequirementsFieldAndNotTheFlag() {
        let words = RNASeqPlanWords.sheetWords(forCLIWords: Self.refusal)
        XCTAssertFalse(words.contains("--job-requirements"), "the sheet shows the flag: \(words)")
        XCTAssertEqual(words, "The Job requirements value is blank, longer than 4096 bytes, or holds a line break, a tab or another "
            + "control character, so write it as one line.")
    }
}
