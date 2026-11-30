// RNASeqBulkMaskedCountsWordsTests.swift - The tab and the line over a masked count table (W7-6, RNASEQ-BULK-MASKED-COUNTS-WORDS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// A masked table holds the counts that the mask moves out of the default count (`docs/formats/rnaseq-bundle.md:45`). Its tab
// reads Masked genes or Masked transcripts, and the line over it says what the table is and where each gene's mask is
// named. A default table keeps its words. The writer keeps no masked table of transcripts, so the transcript case is
// built here from the table's own fields.

import LungfishIO
import XCTest
@testable import LungfishRNASeqUI

final class RNASeqBulkMaskedCountsWordsTests: XCTestCase {
    private typealias Entry = RNASeqResultManifest.CountEntry

    /// A table of 2 features by 3 samples, as the model builds one from a result's count entry.
    private func table(_ rows: Entry.Rows, _ column: Entry.Column, unit: Entry.Unit = .reads) -> RNASeqBulkTable {
        let what = rows == .gene ? "genes" : "transcripts"
        let counts = RNASeqCountTable(sampleIDs: ["S1", "S2", "S3"], rows: [
            .init(id: "A", counts: [1, 2, 3]), .init(id: "B", counts: [0, 0, 0]),
        ])
        return RNASeqBulkTable(
            path: "counts/\(what).\(column == .masked ? "masked" : "counts").tsv", rows: rows, column: column, unit: unit,
            table: counts, visibleRows: [0, 1], geneLine: [-1, -1], searchKeys: ["a\t", "b\t"])
    }

    func testATabNamesWhatItHoldsBeforeWhetherItIsMasked() {
        XCTAssertEqual(table(.gene, .default).title, "Genes")
        XCTAssertEqual(table(.transcript, .default).title, "Transcripts")
        XCTAssertEqual(table(.gene, .masked).title, "Masked genes")
        XCTAssertEqual(table(.transcript, .masked).title, "Masked transcripts")
    }

    func testTheLineOverAMaskedTableSaysWhatTheMaskMovedAndWhereItIsNamed() {
        XCTAssertEqual(table(.gene, .masked).caption,
                       "Counts the mask moves out of the default count, in reads from counts/genes.masked.tsv, 2 genes by 3 samples. "
                       + "The mask column of genes.tsv names each gene's mask.")
        XCTAssertEqual(table(.gene, .masked, unit: .estimated).caption,
                       "Counts the mask moves out of the default count, in estimated counts from counts/genes.masked.tsv, "
                       + "2 genes by 3 samples. The mask column of genes.tsv names each gene's mask.")
        XCTAssertEqual(table(.transcript, .masked, unit: .pairs).caption,
                       "Counts the mask moves out of the default count, in read pairs from counts/transcripts.masked.tsv, "
                       + "2 transcripts by 3 samples. The mask column of genes.tsv names each gene's mask.")
    }

    /// The default table keeps the line it had, which names the gene columns the table shows.
    func testTheLineOverADefaultTableIsAsItWas() {
        XCTAssertEqual(table(.gene, .default).caption,
                       "Counts in reads from counts/genes.counts.tsv, 2 genes by 3 samples. "
                       + "Name, biotype and extra sequence are as genes.tsv lists them.")
        XCTAssertEqual(table(.transcript, .default, unit: .umis).caption,
                       "Counts in UMIs from counts/transcripts.counts.tsv, 2 transcripts by 3 samples. "
                       + "Name, biotype and extra sequence are as genes.tsv lists them.")
    }
}
