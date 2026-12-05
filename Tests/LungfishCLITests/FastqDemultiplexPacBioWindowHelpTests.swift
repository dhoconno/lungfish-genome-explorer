// FastqDemultiplexPacBioWindowHelpTests.swift - The --max-distance-5prime help names the window of a PacBio single-end kit
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane HIFI, row HIFI-PACBIO-SINGLE-END-ANYWHERE (ruling HIFI-R item 6). A PacBio single-end kit now searches at least the
// first 20 bases of each read on either strand, so a typed 0 runs at 20, and the help of `--max-distance-5prime` says so.
// The golden help file `cli-help/lungfish-cli.fastq.demultiplex.txt` holds the bytes.

import ArgumentParser
import XCTest
@testable import LungfishCLI

final class FastqDemultiplexPacBioWindowHelpTests: XCTestCase {
    /// Red at the base, whose help did not name the window.
    func testTheFivePrimeDistanceHelpSaysAPacBioSingleEndKitSearchesAtLeastTheFirst20Bases() throws {
        let words = FastqDemultiplexSubcommand.helpMessage(columns: 1000).split(whereSeparator: \.isWhitespace).map(String.init)
        let start = try XCTUnwrap(words.firstIndex(of: "--max-distance-5prime"), "the help has no --max-distance-5prime")
        let rest = words[(start + 1)...]
        let option = rest[..<(rest.firstIndex { $0.hasPrefix("--") } ?? rest.endIndex)].joined(separator: " ")
        XCTAssertTrue(option.contains("set both distances to the larger. A PacBio single-end kit searches at least the first 20 bases."), option)
    }
}
