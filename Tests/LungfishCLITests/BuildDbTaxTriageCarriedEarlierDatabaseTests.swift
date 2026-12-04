// BuildDbTaxTriageCarriedEarlierDatabaseTests.swift - A TaxTriage rebuild that cannot read the earlier database it carries from
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W3A-5. A rebuild keeps the earlier database's rows of each sample that no report of the folder holds
// (`BuildDbCommand+TaxTriageCarried.swift`). These tests damage one table of that database by renaming a column, which
// the table check at open lets through, and read what the carry does then (TT-CARRIED-FITTED-BAM-MARK-DROPPED).

import XCTest
import SQLite3
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishIO
@testable import LungfishWorkflow

final class BuildDbTaxTriageCarriedEarlierDatabaseTests: XCTestCase {
    private typealias Carried = BuildDbCommand.TaxTriageSubcommand.CarriedSamples

    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "build-db-taxtriage-carried-earlier")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    private func row(_ sample: String, _ organism: String, accession: String, bam: String?) -> TaxTriageTaxonomyRow {
        TaxTriageTaxonomyRow(
            sample: sample, organism: organism, taxId: nil, status: nil, tassScore: 0.5, readsAligned: 40, uniqueReads: 30,
            pctReads: nil, pctAlignedReads: nil, coverageBreadth: nil, meanCoverage: nil, meanDepth: nil, confidence: nil,
            k2Reads: nil, parentK2Reads: nil, giniCoefficient: nil, meanBaseQ: nil, meanMapQ: nil, mapqScore: nil,
            disparityScore: nil, minhashScore: nil, diamondIdentity: nil, k2DisparityScore: nil, siblingsScore: nil,
            breadthWeightScore: nil, hhsPercentile: nil, isAnnotated: nil, annClass: nil, microbialCategory: nil,
            highConsequence: nil, isSpecies: nil, pathogenicSubstrains: nil, sampleType: nil, bamPath: bam,
            bamIndexPath: bam.map { $0 + ".bai" }, primaryAccession: accession, accessionLength: 1_000
        )
    }

    /// The row of sample A, which the folder reads again.
    private var rowOfA: TaxTriageTaxonomyRow {
        row("A", "Influenza A virus", accession: "NC_000001.1", bam: "minimap2/A.bam")
    }

    /// An earlier database of A and B. B's row names the BAM of another sample, so the BAM-name rule calls B fitted,
    /// and the database's mark names no fitted sample.
    private func writeEarlierDatabase(at url: URL) throws {
        try TaxTriageDatabase.create(
            at: url,
            rows: [rowOfA, row("B", "Norovirus GII", accession: "NC_000003.1", bam: "minimap2/A.bam")],
            accessionMap: [
                TaxTriageAccessionEntry(sample: "A", organism: "Influenza A virus", accession: "NC_000001.1", description: nil),
                TaxTriageAccessionEntry(sample: "B", organism: "Norovirus GII", accession: "NC_000003.1", description: "genome"),
            ],
            metadata: [
                "tool_version": "test",
                TaxTriageDatabase.fittedBAMSamplesMetadataKey: TaxTriageDatabase.fittedBAMSamplesMetadataValue([]),
            ]
        )
    }

    /// Runs `sql` on the database at `url`, as a damage the table check at open does not see.
    private func damage(_ url: URL, _ sql: String) throws {
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &handle), SQLITE_OK)
        defer { sqlite3_close(handle) }
        XCTAssertEqual(sqlite3_exec(handle, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(handle)))
    }

    // MARK: - TT-CARRIED-FITTED-BAM-MARK-DROPPED

    /// The earlier database's metadata cannot be read, so its fitted-BAM mark is unknown. The carry throws, as it does for
    /// rows or accession entries it cannot read, and does not let the older BAM-name rule decide which carried sample
    /// was fitted to another sample's BAM.
    func testAnEarlierDatabaseWhoseMetadataCannotBeReadStopsTheCarry() throws {
        let url = root.appendingPathComponent("taxtriage.sqlite")
        try writeEarlierDatabase(at: url)
        try damage(url, "ALTER TABLE metadata RENAME COLUMN value TO v")
        XCTAssertNotNil(try? TaxTriageDatabase(at: url), "the table check at open lets the damaged database through")

        do {
            let carried = try Carried.read(from: url, keeping: [rowOfA])
            XCTFail(
                "the carry read \(carried?.samples ?? []) with fitted samples \(carried?.fittedSamples ?? []) from a database "
                    + "whose metadata it cannot read"
            )
        } catch {}
    }
}
