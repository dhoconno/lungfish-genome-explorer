// ExtractReadsByRegionByIdOptionRefusalTests.swift - extract reads --by-region refuses the options of --by-id
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero wave 3, lane W3B-6, row EXTRACT-READS-BY-REGION-OTHER-OPTIONS-IGNORED (S3). A region run keeps the reads
// in its `--region` and never reads `--ids`, `--keep-read-pairs`, `--no-keep-read-pairs`, `--include-secondary` or
// `--exclude-duplicates`, which belong to `--by-id`. The run on alignment evidence (`--index`) returned before its checks
// of those options, and the plain run never checked them, so both took each with no word. A person who passed a read
// name file saw every read of the region and no sign that the file was set aside. Both runs now refuse each option and
// name it. The cases parse the command, and parsing runs `validate()`, so none needs a tool or a file.

import XCTest
import ArgumentParser
@testable import LungfishCLI

final class ExtractReadsByRegionByIdOptionRefusalTests: XCTestCase {

    /// Each option of `--by-id` a region run never reads, with the arguments that give it.
    private static let byIdOptions: [(name: String, arguments: [String])] = [
        ("--ids", ["--ids", "x"]),
        ("--keep-read-pairs", ["--keep-read-pairs"]),
        ("--no-keep-read-pairs", ["--no-keep-read-pairs"]),
        ("--include-secondary", ["--include-secondary"]),
        ("--exclude-duplicates", ["--exclude-duplicates"]),
    ]

    private static let evidenceRun = ["--by-region", "--bam", "a.bam", "--index", "a.bam.bai", "--region", "c:1-2", "-o", "a.lungfishfastq"]
    private static let plainRun = ["--by-region", "--bam", "a.bam", "--region", "c:1-2", "-o", "a.fastq"]

    private func assertRefused(_ arguments: [String], naming option: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try ExtractReadsSubcommand.parse(arguments), "\(arguments)", file: file, line: line) { error in
            XCTAssertTrue(
                ExtractReadsSubcommand.fullMessage(for: error).contains("\(option) applies to --by-id only."),
                "the refusal names \(option): \(ExtractReadsSubcommand.fullMessage(for: error))",
                file: file, line: line
            )
        }
    }

    /// The region run on alignment evidence, as the row reads it (`--index --by-region ... --ids x`). Red at the base,
    /// where `validateEvidenceRun` returns before the checks of `--by-id`.
    func testARegionRunOnEvidenceRefusesEachOptionOfById() {
        for option in Self.byIdOptions {
            assertRefused(Self.evidenceRun + option.arguments, naming: option.name)
        }
    }

    /// The plain region run, which the triage did not read. It took the same five options with no word. Red at the base.
    func testAPlainRegionRunRefusesEachOptionOfById() {
        for option in Self.byIdOptions {
            assertRefused(Self.plainRun + option.arguments, naming: option.name)
        }
    }

    /// The green pins. Both region runs are accepted with none of the five, and `--by-id` keeps taking them.
    func testTheRunsKeepTheirOptions() {
        XCTAssertNoThrow(try ExtractReadsSubcommand.parse(Self.evidenceRun))
        XCTAssertNoThrow(try ExtractReadsSubcommand.parse(Self.plainRun))
        XCTAssertNoThrow(try ExtractReadsSubcommand.parse(Self.plainRun + ["--exclude-unmapped"]))
        XCTAssertNoThrow(try ExtractReadsSubcommand.parse([
            "--by-id", "--ids", "x", "--bam", "a.bam", "--include-secondary", "--exclude-duplicates", "-o", "a.fastq",
        ]))
        XCTAssertNoThrow(try ExtractReadsSubcommand.parse([
            "--by-id", "--ids", "x", "--source", "r1.fq", "--keep-read-pairs", "-o", "a.fastq",
        ]))
        XCTAssertNoThrow(try ExtractReadsSubcommand.parse([
            "--by-id", "--ids", "x", "--bam", "a.bam", "--index", "a.bam.bai", "--exclude-duplicates", "-o", "a.lungfishfastq",
        ]))
    }
}
