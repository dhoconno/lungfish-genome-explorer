// ImportFastqClumpingToolHelpTests.swift - the --clumping-tool help says Trim Galore may cut poly-G tails
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero wave 2, lane X6-8, row IMPORT-POLYG-AUTO (BIO-POLYG item 5, ruling R1-BIO of 2026-11-16). Trim Galore at
// import cuts the poly-G tails its own check finds, and its report's `poly_g` says so. Lane W1-2 put that into the import
// sheet and the Inspector. The help of `--clumping-tool` was left out, so a person who reads only the help is not told
// that choosing trim-galore may cut poly-G tails. This case reads the words of the option's help entry. The golden help
// files (`cli-help`) hold the bytes.

import XCTest
import ArgumentParser
@testable import LungfishCLI

final class ImportFastqClumpingToolHelpTests: XCTestCase {

    /// The help entry of one option as a person reads it, with the lines it wraps over joined by single spaces. A
    /// continuation line is one indented far under the help column.
    private func entry(of option: String, in help: String) throws -> String {
        let lines = help.components(separatedBy: "\n")
        let start = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("  \(option) ") }, "the help has no entry for \(option)")
        var words = lines[start].trimmingCharacters(in: .whitespaces)
        for line in lines[(start + 1)...] {
            guard line.hasPrefix("          ") else { break }
            words += " " + line.trimmingCharacters(in: .whitespaces)
        }
        return words
    }

    /// Red at the base, where the entry names the four tools and says nothing of what trim-galore does to the reads.
    func testClumpingToolHelpSaysTrimGaloreMayCutPolyGTails() throws {
        let words = try entry(of: "--clumping-tool", in: ImportFastqCommand.helpMessage(columns: 1000))

        XCTAssertTrue(words.contains("auto, bbtools, trim-galore, none"), words)
        XCTAssertTrue(
            words.contains("may remove short reads and poly-G tails when its own check finds them"),
            "the --clumping-tool help leaves out that Trim Galore may cut poly-G tails: \(words)"
        )
    }
}
