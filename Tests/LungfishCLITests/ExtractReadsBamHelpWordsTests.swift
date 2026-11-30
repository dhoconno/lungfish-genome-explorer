// ExtractReadsBamHelpWordsTests.swift - the --bam help and the source-with-bam refusal of extract reads say what combines
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero, lane W12-8, row EXTRACT-READS-BAM-HELP-WORDS (NEW-25). The help of `--bam` read "BAM file path (for
// --by-region)" although `--by-id --bam` takes it, and the refusal of `--source` with `--bam` never said that `--index`
// lets a run take both, and held an em dash. Both are words, so these cases read the words and compare no bytes. The
// behaviours they describe are pinned in ExtractReadsByIdBAMCLITests (the refusal) and ExtractReadsEvidenceCLITests
// (the run with `--index`).

import XCTest
import ArgumentParser
@testable import LungfishCLI

final class ExtractReadsBamHelpWordsTests: XCTestCase {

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

    /// Red at the base, where the entry names `--by-region` and no other strategy.
    func testBamHelpNamesBothStrategiesThatTakeIt() throws {
        let bam = try entry(of: "--bam", in: ExtractReadsSubcommand.helpMessage(columns: 400))
        XCTAssertTrue(bam.contains("--by-region"), bam)
        XCTAssertTrue(bam.contains("--by-id"), "the --bam help does not name --by-id, which takes --bam too: \(bam)")
    }

    /// Red at the base, where the refusal names neither `--index` nor a way to give both, and holds an em dash.
    func testTheSourceWithBamRefusalNamesIndexAndHoldsNoEmDash() {
        XCTAssertThrowsError(
            try ExtractReadsSubcommand.parse([
                "--by-id", "--ids", "/tmp/ids.txt", "--source", "/tmp/reads.fastq", "--bam", "/tmp/aligned.bam",
                "-o", "/tmp/out.fastq",
            ])
        ) { error in
            let message = ExtractReadsSubcommand.fullMessage(for: error)
            XCTAssertTrue(message.contains("--index"), "the refusal does not say that --index lets a run give both: \(message)")
            XCTAssertFalse(message.contains("\u{2014}"), "the refusal holds an em dash: \(message)")
        }
    }
}
