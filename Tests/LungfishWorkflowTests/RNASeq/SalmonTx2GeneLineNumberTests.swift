// SalmonTx2GeneLineNumberTests.swift - a tx2gene refusal names the file's own line (backlog-zero lane W3A-13, SALMON-TX2GENE-LINE-NUMBER-SKIPS-BLANKS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

/// SALMON-TX2GENE-LINE-NUMBER-SKIPS-BLANKS: the reader leaves empty lines out, and the `line N` of a refusal counted only
/// the lines it kept, so a table with a blank line named a line above the one at fault.
final class SalmonTx2GeneLineNumberTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "salmon-tx2gene-line") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    private func refusal(_ text: String) throws -> String {
        let url = root.appendingPathComponent("tx2gene.tsv")
        try text.write(to: url, atomically: true, encoding: .utf8)
        do {
            _ = try SalmonTx2Gene.read(url, refusingNAGenes: true)
        } catch {
            return error.localizedDescription
        }
        XCTFail("the table was read")
        return ""
    }

    /// Line 2 is blank and the NA gene is on line 4 of the file, with `\n` and with `\r\n` line breaks.
    func testANAGeneAfterABlankLineIsNamedAtItsLineInTheFile() throws {
        for text in ["transcript_id\tgene_id\n\nT1\tG1\nT2\tNA\n", "transcript_id\tgene_id\r\n\r\nT1\tG1\r\nT2\tNA\r\n"] {
            let words = try refusal(text)
            XCTAssertTrue(words.hasPrefix("tx2gene.tsv could not be read, because line 4 has NA or no gene_id."), words)
        }
    }

    /// Two NA genes after blank lines: the count and the first line are the file's.
    func testTheFirstOfManyNAGenesIsNamedAtItsLineInTheFile() throws {
        let words = try refusal("transcript_id\tgene_id\nT1\tG1\n\n\nT2\tNA\nT3\tG3\n\nT4\tNA\n")
        XCTAssertTrue(words.hasPrefix("tx2gene.tsv could not be read, because 2 lines have NA or no gene_id, the first on line 5."), words)
    }

    /// A line that names no gene, after a blank line, is named at its line in the file.
    func testALineWithNoGeneColumnIsNamedAtItsLineInTheFile() throws {
        let words = try refusal("transcript_id\tgene_id\nT1\tG1\n\nT2\n")
        XCTAssertEqual(words, "tx2gene.tsv could not be read, because line 4 names no transcript and gene.")
    }
}
