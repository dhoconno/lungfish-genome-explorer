// FastqDemultiplexDistanceHelpTests.swift - The help of the two Distance options says what they count from
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero wave 2 lane X5-2, row DEMUX-REVERSE-UNEQUAL-FLANKS, option 1 (words only, ruling W10-1-ROW3 section (b)).
// At Both Ends the 5' and 3' Distances apply to each read from its own ends, on either strand. That is right for reads that
// begin with the adapter and barcode on both strands, as untrimmed ONT reads do. A trimmed molecule with different flanks
// reads them swapped on its other strand, so a person who runs reads of both strands sets each Distance to the larger of
// the two. No output byte changes, and the help says it.

import ArgumentParser
import XCTest
@testable import LungfishCLI

final class FastqDemultiplexDistanceHelpTests: XCTestCase {
    /// The help of the option `flag`, from its flag to the next option, with its wrapped lines joined by one space.
    private func entry(of flag: String, in help: String) throws -> String {
        let words = help.split(whereSeparator: \.isWhitespace).map(String.init)
        let start = try XCTUnwrap(words.firstIndex(of: flag), "the help has no \(flag)")
        let rest = words[(start + 1)...]
        let end = rest.firstIndex { $0.hasPrefix("--") } ?? rest.endIndex
        return rest[..<end].joined(separator: " ")
    }

    func testTheDistanceOptionsSayTheyCountFromEachReadsOwnEndAndAdviseTheLargerForReadsOfBothStrands() throws {
        let help = FastqDemultiplexSubcommand.helpMessage(columns: 1000)
        for (flag, end, verb) in [("--max-distance-5prime", "5'", "start"), ("--max-distance-3prime", "3'", "end")] {
            let option = try entry(of: flag, in: help)
            XCTAssertTrue(
                option.contains("max bases from the read's own \(end) end where barcodes may \(verb), on either strand"), option
            )
            XCTAssertTrue(
                option.contains(
                    "When reads come from both strands and the bases before the first barcode and after the last differ in "
                        + "number, set both distances to the larger"
                ),
                option
            )
        }
    }
}
