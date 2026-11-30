// GTFPartsNotJoinedTitleTests.swift - The old-track words' sheet title says the copy or extraction worked
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// GTF-WORDS-TITLE-DOES-NOT-SAY-COPY-WORKED (SCR2 rulings/UX-b.md:46). The title was always "Could not <step>", so
// "Could not join the exons of this transcript" could read as nothing copied. `FailureReport` takes an optional title,
// with no change to its default, and the words set "Copied. The exons are not joined" or "Extracted. The parts of this
// CDS are not joined", by route.

import XCTest
import LungfishKit
@testable import LungfishApp

@MainActor
final class GTFPartsNotJoinedTitleTests: XCTestCase {
    func testTheReportsTitleSaysTheCopyOrExtractionWorkedAndWhatIsNotJoined() {
        let titles: [(String, String)] = [
            (GTFPartsNotJoined.transcriptWords(for: .copy), "Copied. The exons are not joined"),
            (GTFPartsNotJoined.transcriptWords(for: .extraction), "Extracted. The exons are not joined"),
            (GTFPartsNotJoined.cdsWords(for: .copy), "Copied. The parts of this CDS are not joined"),
            (GTFPartsNotJoined.cdsWords(for: .translation), "Copied. The parts of this CDS are not joined"),
            (GTFPartsNotJoined.cdsWords(for: .extraction), "Extracted. The parts of this CDS are not joined"),
        ]
        for (words, title) in titles {
            let report = GTFPartsNotJoined.report(words: words)
            XCTAssertEqual(report.title, title, words)
            XCTAssertEqual(report.whatHappened + " " + report.nextStep, words, "the body keeps the two sentences")
            XCTAssertFalse(report.title.hasPrefix("Could not"), "the copy or extraction worked")
        }
    }

    /// The default title of every other report stays "Could not" and the step.
    func testAReportWithNoTitleKeepsTheCouldNotTitle() {
        let report = FailureReport(
            failedStep: "Import the Kraken2 database", whatHappened: "It failed.", nextStep: "Try again.", underlying: nil
        )
        XCTAssertEqual(report.title, "Could not import the Kraken2 database")
        XCTAssertEqual(FailurePresenter.alert(for: report).messageText, "Could not import the Kraken2 database")
    }
}
