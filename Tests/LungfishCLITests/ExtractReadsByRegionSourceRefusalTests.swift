// ExtractReadsByRegionSourceRefusalTests.swift - extract reads --by-region refuses --source
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero wave 2, lane X6-6, row EXTRACT-BY-REGION-SOURCE-IGNORED (S3). `extract reads --by-region` takes its
// reads from `--bam` and never opens `--source`, which belongs to `--by-id`. The command took the option with no word,
// in the plain run and in the run on alignment evidence (`--index`), so a person who named a FASTQ saw reads of the
// BAM and no sign that the file was set aside. Both runs now refuse it and say where the reads come from. The cases
// parse the command, and parsing runs `validate()`, so none needs a tool or a file.

import XCTest
import ArgumentParser
@testable import LungfishCLI

final class ExtractReadsByRegionSourceRefusalTests: XCTestCase {

    private static let words = "--source applies to --by-id. With --by-region the reads come from --bam."

    /// The plain region run. Red at the base, which parses the command and sets the file aside with no word.
    func testAPlainRegionRunRefusesSource() {
        XCTAssertThrowsError(try ExtractReadsSubcommand.parse([
            "--by-region", "--bam", "a.bam", "--region", "c:1-2", "--source", "reads.fastq", "-o", "a.fastq",
        ])) { error in
            XCTAssertTrue(
                ExtractReadsSubcommand.fullMessage(for: error).contains(Self.words),
                "the refusal says where the reads come from: \(ExtractReadsSubcommand.fullMessage(for: error))"
            )
        }
    }

    /// The region run on alignment evidence, which validates in `validateEvidenceRun`. Red at the base.
    func testARegionRunOnEvidenceRefusesSource() {
        XCTAssertThrowsError(try ExtractReadsSubcommand.parse([
            "--by-region", "--bam", "a.bam", "--index", "a.bam.bai", "--region", "c:1-2",
            "--source", "reads.fastq", "-o", "a.lungfishfastq",
        ])) { error in
            XCTAssertTrue(
                ExtractReadsSubcommand.fullMessage(for: error).contains(Self.words),
                "the refusal says where the reads come from: \(ExtractReadsSubcommand.fullMessage(for: error))"
            )
        }
    }

    /// The green pins. A region run with no `--source` is accepted, and `--by-id` keeps taking `--source`, with or
    /// without `--index`.
    func testTheOtherRunsKeepTheirOptions() {
        XCTAssertNoThrow(try ExtractReadsSubcommand.parse([
            "--by-region", "--bam", "a.bam", "--region", "c:1-2", "-o", "a.fastq",
        ]))
        XCTAssertNoThrow(try ExtractReadsSubcommand.parse([
            "--by-region", "--bam", "a.bam", "--index", "a.bam.bai", "--region", "c:1-2", "-o", "a.lungfishfastq",
        ]))
        XCTAssertNoThrow(try ExtractReadsSubcommand.parse([
            "--by-id", "--ids", "n.txt", "--source", "r1.fastq", "-o", "a.fastq",
        ]))
        XCTAssertNoThrow(try ExtractReadsSubcommand.parse([
            "--by-id", "--ids", "n.txt", "--source", "r1.fastq", "--bam", "a.bam", "--index", "a.bam.bai", "-o", "a.lungfishfastq",
        ]))
    }
}
