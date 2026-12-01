// RNASeqTableErrorWordsTests.swift - A gene length that is not whole and a bad cell in an imported table (RNASEQ-TABLE-ERROR-WORDS (b) and (c))
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class RNASeqTableErrorWordsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "rnaseq-table-words") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    private func write(_ text: String, _ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// (b) `Int("12.5")` gave nil, so a length that is there but not whole showed as Not recorded. The not_host cell of the
    /// same table is refused, and the length is now refused in the same words.
    func testAGeneLengthThatIsThereButNotWholeIsRefusedAsTheNotHostWordIs() throws {
        let tsv = Data("gene_id\tlength\nG1\t100\nG2\t12.5\n".utf8)
        XCTAssertThrowsError(try RNASeqGeneRecord.records(tsv: tsv, path: "genes.tsv")) { error in
            XCTAssertEqual(
                error as? RNASeqResultError,
                .invalidTable(path: "genes.tsv", reason: "line 3 holds \"12.5\" in length, which is not a whole number"))
            XCTAssertEqual(
                error.localizedDescription,
                "The RNA-seq result's table genes.tsv is not valid: line 3 holds \"12.5\" in length, which is not a whole number")
        }
        let words = Data("gene_id\tlength\nG1\tlong\n".utf8)
        XCTAssertThrowsError(try RNASeqGeneRecord.records(tsv: words, path: "genes.tsv"), "a word is no length either")
    }

    /// A whole length, an empty cell and a table with no length column read as before.
    func testAWholeOrEmptyOrMissingGeneLengthReadsAsBefore() throws {
        let whole = try RNASeqGeneRecord.records(tsv: Data("gene_id\tlength\nG1\t100\nG2\t\nG3\t0\n".utf8), path: "genes.tsv")
        XCTAssertEqual(whole.map(\.length), [100, nil, 0])
        let none = try RNASeqGeneRecord.records(tsv: Data("gene_id\nG1\n".utf8), path: "genes.tsv")
        XCTAssertEqual(none.map(\.length), [nil])
    }

    /// RNASEQ-GENES-LENGTH-WHOLE-NUMBER-WORDS (backlog zero lane X5-7). A table that a script or a spreadsheet wrote gives a
    /// whole length as 12.0 or 1e3, and the words "which is not a whole number" were false for those. A value that is whole
    /// however it is written reads as that number, and any other text is refused in the same words as before.
    func testAGeneLengthThatIsWholeHoweverItIsWrittenIsRead() throws {
        let tsv = Data("gene_id\tlength\nG1\t12.0\nG2\t1e3\nG3\t1.5E3\nG4\t+7\nG5\t0.0\nG6\t100\n".utf8)
        XCTAssertEqual(try RNASeqGeneRecord.records(tsv: tsv, path: "genes.tsv").map(\.length), [12, 1000, 1500, 7, 0, 100])
        for text in ["12.5", "1e-1", "1e400", "nan", "inf", "0x10", "12 kb"] {
            XCTAssertThrowsError(try RNASeqGeneRecord.records(tsv: Data("gene_id\tlength\nG1\t\(text)\n".utf8), path: "genes.tsv"), text) { error in
                XCTAssertEqual(error as? RNASeqResultError,
                               .invalidTable(path: "genes.tsv", reason: "line 2 holds \"\(text)\" in length, which is not a whole number"), text)
            }
        }
    }

    /// (c) A bad cell of the table the person gave read as "The RNA-seq result's table counts.tsv is not valid", though no
    /// result exists yet. It now reads as an input file that could not be read, as a sample sheet's bad line does.
    func testABadCellOfAnImportedTableNamesTheFileThePersonGave() throws {
        let bad = try write("gene_id\tB1\nG1\tx\n", "counts.tsv")
        XCTAssertThrowsError(try RNASeqCountTableReader.read(bad)) { error in
            XCTAssertEqual(error as? RNASeqImportError, .invalidFile(path: "counts.tsv", reason: "line 2 holds \"x\", which is no count"))
            XCTAssertEqual(error.localizedDescription, "counts.tsv could not be read, because line 2 holds \"x\", which is no count.")
        }
        let short = try write("gene_id\tB1\tB2\nG1\t1\n", "short.tsv")
        XCTAssertThrowsError(try RNASeqCountTableReader.read(short)) { error in
            XCTAssertEqual(error.localizedDescription, "short.tsv could not be read, because line 2 holds 2 cells and the header 3.")
        }
        let empty = try write("", "empty.tsv")
        XCTAssertThrowsError(try RNASeqCountTableReader.read(empty)) { error in
            XCTAssertTrue(error is RNASeqImportError, "\(error)")
            XCTAssertTrue(error.localizedDescription.hasPrefix("empty.tsv could not be read, because"), error.localizedDescription)
        }
    }
}
