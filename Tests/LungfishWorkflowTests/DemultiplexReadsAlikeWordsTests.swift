// DemultiplexReadsAlikeWordsTests.swift - The closing sentence of the refusal of rows whose reads look alike
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row DEMUX-READS-ALIKE-NO-NEXT-STEP (S3), lane W12-5, ruling UX-a line 38. When the first reads fit rows both ways, the
// refusal ends with what holds if every row is in the pool (BIO-DUAL-FORM Q4), in the ruling's words, for two rows and for
// pairs. At the base both branches ended at "remove it from the definition and run again."

import XCTest
@testable import LungfishWorkflow

final class DemultiplexReadsAlikeWordsTests: XCTestCase {
    func testBothBranchesEndWithTheClosingSentence() {
        let two = DemultiplexError.dualFormUndecided(kitName: "K", rows: ["X", "Y"]).errorDescription ?? ""
        XCTAssertTrue(two.hasSuffix("If one of these rows is not in this pool, remove it from the definition and run again. "
            + "If both are in this pool, this version cannot tell their reads apart."), two)
        let pairs = DemultiplexError.dualFormUndecided(kitName: "K", rows: ["A", "B", "C", "D"]).errorDescription ?? ""
        XCTAssertTrue(pairs.hasSuffix("If one row of a pair is not in this pool, remove it from the definition and run again. "
            + "If both rows of a pair are in this pool, this version cannot tell their reads apart."), pairs)
        for words in [two, pairs] {
            XCTAssertFalse(words.contains("\u{2014}") || words.contains(";"), words)
        }
    }
}
