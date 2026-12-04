// GTFPartsNotJoinedTitleTests.swift - The old-track words' sheet title says the copy or extraction worked
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// GTF-WORDS-TITLE-DOES-NOT-SAY-COPY-WORKED (SCR2 rulings/UX-b.md:46). The title was always "Could not <step>", so
// "Could not join the exons of this transcript" could read as nothing copied. `FailureReport` takes an optional title,
// with no change to its default, and the words set "Copied. The exons are not joined" or "Extracted. The parts of this
// CDS are not joined", by route.

import XCTest
import LungfishCore
import LungfishIO
import LungfishKit
@testable import LungfishApp

@MainActor
final class GTFPartsNotJoinedTitleTests: XCTestCase {
    func testTheReportsTitleSaysTheCopyOrExtractionWorkedAndWhatIsNotJoined() {
        let titles: [(String, AnnotationType, String)] = [
            (GTFPartsNotJoined.transcriptWords(for: .copy), .transcript, "Copied. The exons are not joined"),
            (GTFPartsNotJoined.transcriptWords(for: .extraction), .transcript, "Extracted. The exons are not joined"),
            (GTFPartsNotJoined.cdsWords(for: .copy), .cds, "Copied. The parts of this CDS are not joined"),
            (GTFPartsNotJoined.cdsWords(for: .translation), .cds, "Copied. The parts of this CDS are not joined"),
            (GTFPartsNotJoined.cdsWords(for: .extraction), .cds, "Extracted. The parts of this CDS are not joined"),
        ]
        for (words, type, title) in titles {
            let report = GTFPartsNotJoined.report(words: words, type: type)
            XCTAssertEqual(report.title, title, words)
            XCTAssertEqual(report.whatHappened + " " + report.nextStep, words, "the body keeps the two sentences")
            XCTAssertFalse(report.title.hasPrefix("Could not"), "the copy or extraction worked")
        }
    }

    /// The five GFF3 sentences get the same titles by route. The title comes from `report(words:)`, keyed on the end of the
    /// sentence, so a re-worded GFF3 ending that flipped "Extracted" to "Copied" would otherwise fail no test (W12-1 review
    /// SF-2). A pin, green at the lane head.
    func testTheGFF3WordsGetTheSameTitlesByRoute() {
        let titles: [(String, AnnotationType, String)] = [
            (GTFPartsNotJoined.gff3Words(isCDS: false, for: .copy), .mRNA, "Copied. The exons are not joined"),
            (GTFPartsNotJoined.gff3Words(isCDS: false, for: .extraction), .mRNA, "Extracted. The exons are not joined"),
            (GTFPartsNotJoined.gff3Words(isCDS: true, for: .copy), .cds, "Copied. The parts of this CDS are not joined"),
            (GTFPartsNotJoined.gff3Words(isCDS: true, for: .translation), .cds, "Copied. The parts of this CDS are not joined"),
            (GTFPartsNotJoined.gff3Words(isCDS: true, for: .extraction), .cds, "Extracted. The parts of this CDS are not joined"),
        ]
        for (words, type, title) in titles { XCTAssertEqual(GTFPartsNotJoined.report(words: words, type: type).title, title, words) }
    }

    /// GTF-WORDS-TITLE-KEYED-ON-SENTENCE-PREFIX. The title is keyed on the piece's type, so a CDS sentence worded with no
    /// "This CDS" lead still gets the CDS title, and a misc piece the feature title, whatever its words start with.
    func testTheTitleIsKeyedOnThePiecesTypeAndNotOnTheSentencesFirstWords() {
        let reworded = "A CDS piece of an old track is only part of the protein. Attach the GTF file again, then copy it again."
        XCTAssertEqual(GTFPartsNotJoined.report(words: reworded, type: .cds).title, "Copied. The parts of this CDS are not joined")
        XCTAssertEqual(GTFPartsNotJoined.report(words: reworded, type: .ncRNA).title, "Copied. The parts of this feature are not joined")
        XCTAssertEqual(GTFPartsNotJoined.report(words: reworded, type: .transcript).title, "Copied. The exons are not joined")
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
