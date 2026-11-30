// ImportNBaseQualityWordsTests.swift - Every place that names the import's Q0/Q1 to Q2 rule also says N bases are stored at Q0
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// VIRALRECON-MULTIQC-MAPPED-AND-N-QUALITY (ruling BIO-c, item L8), the N-base half. The storage pass stores a called Q0
// or Q1 as Q2 and an N base at Q0, and the words that named only the first change left a scientist to think N bases
// keep the score the sequencer gave them. The words change and no flag does.

import LungfishKit
import XCTest
@testable import LungfishCLI

final class ImportNBaseQualityWordsTests: XCTestCase {

    private let nBases = "N bases are stored at Q0"

    /// One line of words, so a phrase the help text wraps still reads as one phrase.
    private func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    func testFastqIngestHelpSaysNBasesAreStoredAtQ0() {
        let help = oneLine(FastqIngestSubcommand.helpMessage(columns: 10_000))
        XCTAssertTrue(help.contains("a called Q0 or Q1 is stored as Q2"), help)
        XCTAssertTrue(help.contains(nBases), help)
    }

    func testImportFastqHelpSaysNBasesAreStoredAtQ0() {
        let help = oneLine(ImportCommand.FastqSubcommand.helpMessage(columns: 10_000))
        XCTAssertTrue(help.contains("a called Q0 or Q1 is stored as Q2"), help)
        XCTAssertTrue(help.contains(nBases), help)
    }

    @MainActor
    func testTheQualityBinningHelpItemSaysNBasesAreStoredAtQ0() {
        let detail = oneLine(LungfishHelpContent.fastqImportQualityBinning.detail ?? "")
        XCTAssertTrue(detail.contains("BBTools stores a called base at Q0 or Q1 as Q2"), detail)
        XCTAssertTrue(detail.contains(nBases), detail)
    }
}
