// DemultiplexOneEndCapWordsTests.swift - The one-end cap is named a limit Lungfish sets, not a measured one
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishIO
@testable import LungfishWorkflow

/// Backlog zero lane W2-8, DEMUX-ONEEND-CAP-UNMEASURED (S4). Only the built-in dual route was timed, 451 s of fixed time
/// at 15,552 lines, so the words of a run at one end call the 6,000 lines a limit Lungfish lets one run search and not one
/// a run can take. The dual words keep their timed figure.
final class DemultiplexOneEndCapWordsTests: XCTestCase {
    /// Base: "That is more than the 6,000 a run can take".
    func testTheOneEndRefusalNamesTheCapAsALimitLungfishSets() {
        let words = DemultiplexError.tooManyOneEndSearchLines(
            kitName: "Pair Kit", barcodes: 96, fromThreePrime: false, distance: 31, lines: 6_144
        ).errorDescription ?? ""
        XCTAssertTrue(words.contains("That is more than the 6,000 lines Lungfish lets one run search, since Cutadapt spends time"), words)
        XCTAssertFalse(words.contains("a run can take"), words)
    }

    func testTheDualRefusalKeepsItsTimedWords() {
        let words = DemultiplexError.tooManySearchLines(
            kitName: "Dual 96", pairs: 96, maxDistanceFrom5Prime: 5, maxDistanceFrom3Prime: 5, lines: 6_912
        ).errorDescription ?? ""
        XCTAssertTrue(words.contains("That is more than the 6,000 a run can take, since Cutadapt spends time"), words)
    }
}
