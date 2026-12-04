// ExtractReadsByDbClassifierSourceRefusalTests.swift - extract reads --by-db and --by-classifier refuse --source
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero wave 3, lane W3B-6, row EXTRACT-READS-SOURCE-IGNORED-BY-DB-CLASSIFIER (S3). `--source` belongs to
// `--by-id`. `--by-db` takes its reads from the `--database` and `--by-classifier` from the result at `--result`, and
// neither opens `--source`. Both took the option with no word, so a person who named a FASTQ saw reads of another
// source and no sign that the file was set aside. `--by-region` refuses it since lane X6-6. The cases parse the command,
// and parsing runs `validate()`, so none needs a tool or a file.

import XCTest
import ArgumentParser
@testable import LungfishCLI

final class ExtractReadsByDbClassifierSourceRefusalTests: XCTestCase {

    private static let dbWords = "--source applies to --by-id. With --by-db the reads come from --database."
    private static let classifierWords = "--source applies to --by-id. With --by-classifier the reads come from --result."

    /// The database run. Red at the base, which parses the command and sets the file aside with no word.
    func testADatabaseRunRefusesSource() {
        XCTAssertThrowsError(try ExtractReadsSubcommand.parse([
            "--by-db", "--database", "nao.sqlite", "--db-taxid", "10239", "--source", "a.fq", "-o", "a.fastq",
        ])) { error in
            XCTAssertTrue(
                ExtractReadsSubcommand.fullMessage(for: error).contains(Self.dbWords),
                "the refusal says where the reads come from: \(ExtractReadsSubcommand.fullMessage(for: error))"
            )
        }
    }

    /// The classifier run, for a tool that takes accessions and for kraken2, which takes taxa. Red at the base.
    func testAClassifierRunRefusesSource() {
        let runs = [
            ["--tool", "esviritu", "--result", "esviritu", "--sample", "S1", "--accession", "NC_045512.2"],
            ["--tool", "kraken2", "--result", "kraken2", "--taxon", "10239"],
        ]
        for run in runs {
            XCTAssertThrowsError(try ExtractReadsSubcommand.parse(
                ["--by-classifier"] + run + ["--source", "a.fq", "-o", "a.fastq"]
            ), "\(run)") { error in
                XCTAssertTrue(
                    ExtractReadsSubcommand.fullMessage(for: error).contains(Self.classifierWords),
                    "the refusal says where the reads come from: \(ExtractReadsSubcommand.fullMessage(for: error))"
                )
            }
        }
    }

    /// The green pins. Both runs are accepted with no `--source`, and `--by-id` keeps taking it.
    func testTheRunsWithoutSourceAreAccepted() {
        XCTAssertNoThrow(try ExtractReadsSubcommand.parse([
            "--by-db", "--database", "nao.sqlite", "--db-taxid", "10239", "-o", "a.fastq",
        ]))
        XCTAssertNoThrow(try ExtractReadsSubcommand.parse([
            "--by-classifier", "--tool", "esviritu", "--result", "esviritu", "--sample", "S1",
            "--accession", "NC_045512.2", "-o", "a.fastq",
        ]))
        XCTAssertNoThrow(try ExtractReadsSubcommand.parse([
            "--by-classifier", "--tool", "kraken2", "--result", "kraken2", "--taxon", "10239", "-o", "a.fastq",
        ]))
        XCTAssertNoThrow(try ExtractReadsSubcommand.parse([
            "--by-id", "--ids", "n.txt", "--source", "a.fq", "-o", "a.fastq",
        ]))
    }
}
