// ExtractReadsSourceHelpTests.swift - the --source help of extract reads says where --bam is allowed with it
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Sweep 2026-11-28, lane M1, row EXTRACT-READS-SOURCE-HELP-MUTEX-BAM. The help of `--source` said it is mutually
// exclusive with `--bam`, while a run with `--index` takes `--by-id --bam` together with `--source`. Both behaviours are
// pinned elsewhere (ExtractReadsByIdBAMCLITests refuses the pair without `--index` and ExtractReadsEvidenceCLITests
// accepts it with `--index`), so this case reads the words. It parses the help for the entry of `--source` and compares
// no bytes.

import XCTest
import ArgumentParser
@testable import LungfishCLI

final class ExtractReadsSourceHelpTests: XCTestCase {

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

    /// Red at the base, where the entry says `--source` is mutually exclusive with `--bam` and names no exception.
    func testSourceHelpNamesIndexAsTheOneRunThatTakesItWithBam() throws {
        let source = try entry(of: "--source", in: ExtractReadsSubcommand.helpMessage(columns: 400))
        XCTAssertTrue(source.contains("--bam"), source)
        XCTAssertTrue(
            source.contains("--index"),
            "the --source help says nothing of --index, the one run that takes --source with --bam: \(source)"
        )
    }
}
