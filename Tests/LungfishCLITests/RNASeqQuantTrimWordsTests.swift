// RNASeqQuantTrimWordsTests.swift - The help of `rnaseq quant` says that this step trims no reads and an import may have
// (backlog-zero 2026-11-29 lane W3-2, QUANT-READS-NOT-TRIMMED-WORDS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCLI

/// "Reads are not trimmed" read as a fact about the data, when the import may have trimmed the reads. The help says what
/// this step does and names the record line that says what the import did.
final class RNASeqQuantTrimWordsTests: XCTestCase {
    func testTheHelpSaysThisStepDoesNotTrimAndThatAnImportMayHave() {
        let words = RNASeqCommand.QuantSubcommand.configuration.discussion
        XCTAssertTrue(words.contains("This step does not trim the reads unless you pass --trim, which runs Trim Galore"), words)
        XCTAssertTrue(
            words.contains("An import may have trimmed them, and the record's line Poly-G trimming at import says what it did."),
            words)
        XCTAssertFalse(words.contains("Reads are not trimmed"), words)
    }
}
