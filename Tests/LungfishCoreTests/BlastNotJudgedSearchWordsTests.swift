// BlastNotJudgedSearchWordsTests.swift - The not-judged line of a search with no tax ID blames no row
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// BLAST-NOT-JUDGED-THIS-ROW-WORDS (lane X3-5, W8-7 review R5 finding 1). The pane's line for a result judged by names read
// "this row has no tax ID", though a contig, a FASTA selection or a 12S search has no row. The result holds no more than its
// tax ID and basis, so one line must be true of an EsViritu row with no tax ID and of a search that named no species.

import XCTest
@testable import LungfishCore

final class BlastNotJudgedSearchWordsTests: XCTestCase {
    /// The line for a result judged by names reads of the search and never of a row, since each kind of search has a tax ID to
    /// look up or none.
    func testTheNamesLineBlamesNoRowForASearchThatHasNone() {
        let words = BlastTaxonomyContext.Basis.names.judgedAtWords(taxId: 0) ?? ""

        XCTAssertFalse(words.contains("this row"), words)
        XCTAssertEqual(
            words,
            "Not judged: this search has no tax ID for NCBI Taxonomy to look up, so its hits are listed without a verdict. "
                + "Each read's best match is listed below."
        )
    }

    /// A pin, green at the base. A result judged at its own tax ID keeps the install words, since a lookup of that ID is what
    /// would give it a verdict, and a species-level result still has no line.
    func testTheOtherBasesKeepTheirWords() {
        let rowTaxId = BlastTaxonomyContext.Basis.rowTaxId.judgedAtWords(taxId: 10407) ?? ""
        XCTAssertTrue(rowTaxId.hasPrefix("Not judged: without NCBI Taxonomy"), rowTaxId)
        XCTAssertTrue(rowTaxId.contains("if it does not list tax ID 10407"), rowTaxId)
        XCTAssertNil(BlastTaxonomyContext.Basis.species.judgedAtWords(taxId: 10407))
    }
}
