// BlastSavedTaxTriageNoOwnerRowTests.swift - A TaxTriage row that names no sample, taxon or accession is keyed by its name
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// X10-7 row BLAST-SAVED-TAXTRIAGE-ROW-NO-OWNER. A TaxTriage row with no BAM owner, no taxon and no accessions builds a key
// of its result folder alone, which is the source of no search (BLAST-SAVED-ROW-LINEAGE-MATCHES-OTHER-ROUTE), so its own
// saved search never came back and a parked one emptied the pane. The key now holds the row's name, and a search is the
// row's when it was sent for that name. The look-up below is the one `ClassifierResultActions` runs. No network, no process.
// The row's older case, a saved contig list that holds the first reference where the row's holds the whole group, is not
// settled here.

import Foundation
import LungfishCore
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow
import XCTest

final class BlastSavedTaxTriageNoOwnerRowTests: XCTestCase {
    private var saved: SavedBlastSearchProject!
    private var folder: URL!

    override func setUpWithError() throws {
        saved = try SavedBlastSearchProject()
        folder = try saved.result("taxtriage-run")
        // The fixture's search is of "Example virus", sent with no sample, taxon or contig, as a row of no owner sends one.
        try saved.saveRecord(rid: "RID-BARE", sourceResult: "taxtriage-run", sample: nil, taxId: nil, contig: nil)
    }

    override func tearDownWithError() throws {
        saved?.remove()
    }

    private func shows(on row: BlastSavedSearchRow) -> Bool {
        let found = BlastVerificationArchive.newestSearch(in: saved.project) { lineage, url in
            row.isSource(of: lineage, recordAt: url)
        }
        if case .saved = found { return true }
        return false
    }

    private func row(named name: String, sample: String? = nil, taxId: Int? = nil, accessions: [String] = []) -> BlastSavedSearchRow {
        TaxTriageOrganism(name: name, score: 0, reads: 1, coverage: nil, taxId: taxId, rank: nil, sample: sample)
            .blastSavedSearchRow(accessions: accessions, sourceResultURL: folder)
    }

    func testARowWithNoOwnerTaxonOrAccessionsGetsItsOwnSearchBack() {
        XCTAssertTrue(shows(on: row(named: "Example virus")), "the search was sent for this row's name")
    }

    func testARowOfAnotherNameNeverShowsIt() {
        XCTAssertFalse(shows(on: row(named: "Unplaced organism")), "a search of another name is not this row's")
    }

    /// A row that names a taxon or accessions is decided by those, so its name is not in its key. A row with neither is told
    /// from another by its name, with its sample when it names one.
    func testARowThatNamesASampleATaxonOrAccessionsKeepsItsKey() {
        XCTAssertNotEqual(row(named: "Example virus", sample: "S1"), row(named: "Another", sample: "S1"))
        XCTAssertEqual(row(named: "Example virus", taxId: 11_320), row(named: "Another", taxId: 11_320))
        XCTAssertEqual(row(named: "Example virus", accessions: ["NC_001"]), row(named: "Another", accessions: ["NC_001"]))
        XCTAssertNotEqual(row(named: "Example virus"), row(named: "Another"), "a row that names nothing else is keyed by its name")
        XCTAssertFalse(shows(on: row(named: "Example virus", sample: "S1")), "the search names no sample")
        XCTAssertFalse(shows(on: row(named: "Example virus", accessions: ["NC_001"])), "the search names no contig")
    }

    func testTwoRowsOfOneSampleWithNoTaxonOrAccessionsGetOnlyTheirOwnSearch() throws {
        try saved.saveRecord(rid: "RID-S1", sourceResult: "taxtriage-run", sample: "S1", taxId: nil, contig: nil)
        XCTAssertTrue(shows(on: row(named: "Example virus", sample: "S1")), "the search was sent for this row's name and sample")
        XCTAssertFalse(shows(on: row(named: "Another", sample: "S1")), "a row of another name in the same sample does not show it")
    }
}
