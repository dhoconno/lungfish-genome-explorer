// RNASeqResultErrorSurfaceWordsTests.swift - The words a surface shows for an RNA-seq result's file errors (RNASEQ-RESULT-ERRORS-NO-STEP)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishIO
@testable import LungfishApp

@MainActor
final class RNASeqResultErrorSurfaceWordsTests: XCTestCase {
    private let headline = "Unable to open the RNA-seq result."

    /// `surfaceFailureWords` ends with the error's own step, and with "Select the item again." only when the error has none.
    func testTheWordsOfAnUnreadableFileEndWithItsNextStep() {
        let viewer = ViewerViewController()
        let error = RNASeqResultError.unreadableFile(path: "genes.tsv", reason: "the file does not exist")
        XCTAssertEqual(
            viewer.surfaceFailureWords(headline, error),
            "Unable to open the RNA-seq result. The RNA-seq result's file genes.tsv could not be read: the file does not exist. "
                + "Check that the file is in the result's folder and can be read, or import or run the result again.")
    }

    func testTheWordsOfAnInvalidTableEndWithItsNextStep() {
        let viewer = ViewerViewController()
        let error = RNASeqResultError.invalidTable(path: "genes.tsv", reason: "line 2 holds \"yes\" in not_host, which is neither true nor false")
        XCTAssertEqual(
            viewer.surfaceFailureWords(headline, error),
            "Unable to open the RNA-seq result. The RNA-seq result's table genes.tsv is not valid: "
                + "line 2 holds \"yes\" in not_host, which is neither true nor false. "
                + "The file may have changed after LGE wrote it. Import or run the result again.")
    }
}
