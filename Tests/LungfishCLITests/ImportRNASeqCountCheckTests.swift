// ImportRNASeqCountCheckTests.swift - A table of values that are no counts is refused at import (RNASEQ-IMPORT-TPM-AS-COUNTS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// A TPM table imported as counts reached DESeq2 and edgeR with no word, and at a real depth DESeq2 on round(TPM) found
// 149.8 of 1,000 true genes against 328.2 from the counts (backlog-zero 2026-11-29, rulings/RNASEQ-S1.md Q3 and Q4,
// data-R/DATA-R.md row 2). The import now refuses a negative cell, a fractional cell under reads, pairs or UMIs, and
// columns that each sum to about 1,000,000, as TPM and CPM do. Whole counts rarefied to exactly 1,000,000 still pass.
// The Import Center's count-table sheet runs this same subcommand with `--format json` (`CLIImportRunner.swift:188,196`),
// so the JSON case below holds the words the app shows.

import ArgumentParser
import Foundation
import XCTest
@testable import LungfishCLI

final class ImportRNASeqCountCheckTests: XCTestCase {
    private var scratch: ImportStreamCapture.Scratch!

    override func setUpWithError() throws { scratch = try ImportStreamCapture.Scratch() }
    override func tearDownWithError() throws { scratch.remove() }

    private static let notCounts = "TPM, CPM, FPKM and other normalized values are not counts, and DESeq2 and edgeR need counts. "
        + "Import the table of counts, such as salmon's NumReads."

    /// The smallest failing input: A1 and B1 of DATA-R's `row2/tpm2.tsv` cut to two genes, so each column still sums to
    /// 1,000,000 and almost no cell is whole (`data-R/DATA-R.md:216-233`).
    private static let tpm2 = "feature_id\tA1\tB1\ngene1\t556.478322\t965.378688\ngene2\t999443.521678\t999034.621312\n"

    /// Imports `text`, written as `file`, under `--unit unit` into the scratch project and returns what the run printed.
    private func importTable(_ file: String, _ text: String, unit: String, json: Bool = false) async throws -> ImportStreamCapture.Output {
        let table = try scratch.write("given/\(file)", text)
        var arguments = [table.path, "--project", scratch.project.path, "--name", "table", "--unit", unit]
        if json { arguments += ["--format", "json"] }
        let command = try ImportCommand.RNASeqSubcommand.parse(arguments)
        return try await ImportStreamCapture.capture(in: scratch) { try await command.run() }
    }

    /// The results and stages in the scratch project's Analyses folder.
    private var results: [String] {
        let folder = scratch.project.appendingPathComponent("Analyses", isDirectory: true)
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.contains(".lungfishrnaseq") }
    }

    /// The run exited with the input code, printed `words` whole and wrote no result and no stage.
    private func assertRefused(_ output: ImportStreamCapture.Output, _ words: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(
            (output.thrown as? ExitCode)?.rawValue, CLIExitCode.inputError.exitCode.rawValue,
            "the table was imported: \(String(describing: output.thrown)) \(output.standardError)", file: file, line: line)
        XCTAssertTrue(output.standardError.contains("Error: \(words)"), "\(output.standardError)", file: file, line: line)
        XCTAssertEqual(results, [], "a refused import writes no result and no stage", file: file, line: line)
    }

    // MARK: - Refusal 3, columns that each sum to about 1,000,000

    func testATPMTableImportedAsEstimatedCountsIsRefusedAndWritesNothing() async throws {
        let output = try await importTable("tpm2.tsv", Self.tpm2, unit: "estimated")
        assertRefused(output, "Every sample column of tpm2.tsv sums to about 1,000,000, as TPM and CPM do. " + Self.notCounts)
    }

    /// TPM rounded to whole numbers sums near 1,000,000 and not exactly, so it is refused even though every cell is whole.
    func testWholeNumbersThatSumNearButNotExactlyToAMillionAreRefused() async throws {
        let output = try await importTable("rounded.tsv", "feature_id\tA1\tB1\ngene1\t400001\t599996\ngene2\t599998\t400001\n", unit: "reads")
        assertRefused(output, "Every sample column of rounded.tsv sums to about 1,000,000, as TPM and CPM do. " + Self.notCounts)
    }

    /// The app reads the `failed` event of `--format json`, so the sheet shows these words.
    func testTheRefusalIsTheFailedEventTheAppShows() async throws {
        let output = try await importTable("tpm2.tsv", Self.tpm2, unit: "estimated", json: true)
        XCTAssertEqual((output.thrown as? ExitCode)?.rawValue, CLIExitCode.inputError.exitCode.rawValue, "\(output.standardOutput)")
        let words = "Every sample column of tpm2.tsv sums to about 1,000,000, as TPM and CPM do. " + Self.notCounts
        let events = output.standardOutput.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        XCTAssertTrue(
            events.contains { event in event.values.contains { ($0 as? String) == "failed" } && event.values.contains { ($0 as? String) == words } },
            "\(output.standardOutput)")
        XCTAssertEqual(results, [])
    }

    // MARK: - Refusal 2, a fractional cell under reads, pairs or UMIs

    func testAFractionalCellUnderReadsPairsOrUMIsIsRefusedInTheWordsOfItsUnit() async throws {
        let table = "feature_id\tA1\tB1\ngene1\t3\t10\ngene2\t12.5\t20\n"
        for (unit, words) in [("reads", "reads"), ("pairs", "read pairs"), ("umis", "UMIs")] {
            let output = try await importTable("frac.tsv", table, unit: unit)
            assertRefused(
                output,
                "frac.tsv line 3 holds 12.5 for A1, and a table of \(words) holds whole numbers. "
                    + "salmon's estimated counts are fractional: import them with --unit estimated. " + Self.notCounts)
        }
    }

    /// The first cell that is not whole is named, in row order then column order, at Swift's shortest form.
    func testATPMTableImportedAsReadsNamesItsFirstFractionalCell() async throws {
        let output = try await importTable("tpm2.tsv", Self.tpm2, unit: "reads")
        assertRefused(
            output,
            "tpm2.tsv line 2 holds 556.478322 for A1, and a table of reads holds whole numbers. "
                + "salmon's estimated counts are fractional: import them with --unit estimated. " + Self.notCounts)
    }

    // MARK: - Refusal 1, a negative cell under any unit

    func testANegativeCellIsRefusedUnderAnyUnitBeforeAnyOtherCheck() async throws {
        let table = "feature_id\tA1\tB1\ngene1\t-3\t10\ngene2\t12.5\t20\n"
        for unit in ["estimated", "reads"] {
            let output = try await importTable("neg.tsv", table, unit: unit)
            assertRefused(output, "neg.tsv line 2 holds -3 for A1, and a count is 0 or more.")
        }
    }

    // MARK: - What passes

    /// Whole counts rarefied to exactly 1,000,000 a sample are counts, and they import.
    func testWholeCountsRarefiedToExactlyAMillionImport() async throws {
        let output = try await importTable("rarefied.tsv", "feature_id\tA1\tB1\ngene1\t400000\t600000\ngene2\t600000\t400000\n", unit: "reads")
        XCTAssertNil(output.thrown, "\(output.standardError)")
        XCTAssertEqual(results.filter { !$0.hasPrefix(".") }.count, 1, "\(results)")
    }
}
