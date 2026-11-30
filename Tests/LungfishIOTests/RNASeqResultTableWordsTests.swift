// RNASeqResultTableWordsTests.swift - The words of a count-row error of an RNA-seq result table (RNASEQ-TABLE-ERROR-WORDS (a))
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishIO

final class RNASeqResultTableWordsTests: XCTestCase {
    /// The error named the row's id where it should name the table's file, so a short row of G2 read as "The RNA-seq
    /// result's table G2 is not valid".
    func testACountRowOfTheWrongLengthNamesTheTableFileAndPutsTheRowIDInTheReason() {
        let short = RNASeqCountTable(sampleIDs: ["B1", "B2"], rows: [.init(id: "G1", counts: [1, 2]), .init(id: "G2", counts: [3])])
        XCTAssertThrowsError(try short.tsvData(path: "counts/genes.counts.tsv")) { error in
            XCTAssertEqual(
                error as? RNASeqResultError,
                .invalidTable(path: "counts/genes.counts.tsv", reason: "the row of G2 holds 1 count for 2 samples"))
            XCTAssertEqual(
                error.localizedDescription,
                "The RNA-seq result's table counts/genes.counts.tsv is not valid: the row of G2 holds 1 count for 2 samples")
        }
        let long = RNASeqCountTable(sampleIDs: ["B1"], rows: [.init(id: "G3", counts: [1, 2, 3])])
        XCTAssertThrowsError(try long.tsvData(path: "counts/genes.masked.tsv")) { error in
            XCTAssertEqual(
                error as? RNASeqResultError,
                .invalidTable(path: "counts/genes.masked.tsv", reason: "the row of G3 holds 3 counts for 1 sample"))
        }
    }

    /// A table whose rows all fit prints as before, with or without a path.
    func testATableWhoseRowsFitPrintsAsBefore() throws {
        let table = RNASeqCountTable(sampleIDs: ["B1", "B2"], rows: [.init(id: "G1", counts: [1, 2.5])])
        let expected = Data("feature_id\tB1\tB2\nG1\t1\t2.5\n".utf8)
        XCTAssertEqual(try table.tsvData(path: "counts/genes.counts.tsv"), expected)
        XCTAssertEqual(try table.tsvData(), expected)
    }
}
