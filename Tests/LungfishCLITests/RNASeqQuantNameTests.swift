// RNASeqQuantNameTests.swift - What `rnaseq quant` does with an empty or blank `--name`
// (backlog-zero wave 2 lane X5-6, RNASEQ-QUANT-EMPTY-NAME)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import XCTest
@testable import LungfishCLI

/// A script that passed `--name ""` or `--name " "` made a result with no name. The command now refuses it before it opens a
/// bundle or reads a set, in words that say what to do, and a real name and the default name still parse.
final class RNASeqQuantNameTests: XCTestCase {
    private func parse(_ extra: [String]) throws -> RNASeqCommand.QuantSubcommand {
        try RNASeqCommand.QuantSubcommand.parse(
            ["sample.lungfishfastq", "--project", "project.lungfish", "--set", "a-set-0123456789ab"] + extra)
    }

    private func assertRefused(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try parse(["--name", name]), "--name \(name.debugDescription) is refused", file: file, line: line) { error in
            let words = RNASeqCommand.QuantSubcommand.message(for: error)
            XCTAssertTrue(
                words.contains("--name cannot be empty or only spaces"), "the words name the option: \(words)", file: file, line: line)
            XCTAssertTrue(
                words.contains("\"RNA-seq counts\""), "the words give the way out, the default name: \(words)", file: file, line: line)
        }
    }

    func testAnEmptyNameIsRefusedInWords() {
        assertRefused("")
    }

    func testANameOfOnlySpacesIsRefusedInWords() {
        assertRefused("   ")
    }

    func testANameOfOnlyWhitespaceCharactersIsRefusedInWords() {
        assertRefused(" \t\n ")
    }

    func testARealNameAndTheDefaultNameStillParse() throws {
        XCTAssertEqual(try parse(["--name", "Counts of run 7"]).name, "Counts of run 7")
        XCTAssertEqual(try parse([]).name, "RNA-seq counts", "leaving --name out keeps the default")
    }
}
