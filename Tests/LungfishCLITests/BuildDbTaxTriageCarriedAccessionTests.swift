// BuildDbTaxTriageCarriedAccessionTests.swift - A TaxTriage rebuild carries every accession entry of a carried sample
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W9-1 (TT-CARRIED-ACCESSION-BY-EXACT-NAME). A rebuild keeps the earlier database's rows of each sample
// that no report of the folder holds (`BuildDbCommand+TaxTriageCarried.swift`). It carried the accession entries of each
// row by asking for the row's own organism name, so an entry whose gcfmap name is not that name, such as a strain listed
// under its species row, was asked for by nobody and the rebuilt database lost it. The carry now reads every accession
// entry of each carried sample, so the rebuilt database holds what the earlier one held.

import XCTest
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishIO
@testable import LungfishWorkflow

final class BuildDbTaxTriageCarriedAccessionTests: XCTestCase {
    private typealias Carried = BuildDbCommand.TaxTriageSubcommand.CarriedSamples

    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "build-db-taxtriage-carried-accession")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    private func row(_ sample: String, _ organism: String, accession: String) -> TaxTriageTaxonomyRow {
        TaxTriageTaxonomyRow(
            sample: sample, organism: organism, taxId: nil, status: nil, tassScore: 0.5, readsAligned: 40, uniqueReads: 30,
            pctReads: nil, pctAlignedReads: nil, coverageBreadth: nil, meanCoverage: nil, meanDepth: nil, confidence: nil,
            k2Reads: nil, parentK2Reads: nil, giniCoefficient: nil, meanBaseQ: nil, meanMapQ: nil, mapqScore: nil,
            disparityScore: nil, minhashScore: nil, diamondIdentity: nil, k2DisparityScore: nil, siblingsScore: nil,
            breadthWeightScore: nil, hhsPercentile: nil, isAnnotated: nil, annClass: nil, microbialCategory: nil,
            highConsequence: nil, isSpecies: nil, pathogenicSubstrains: nil, sampleType: nil, bamPath: nil,
            bamIndexPath: nil, primaryAccession: accession, accessionLength: 1_000
        )
    }

    /// The name the gcfmap gave a strain, where the report's row for it holds the species name.
    private let strain = "Influenza A virus (A/swine/Iowa/A02524810/2020(H1N1))"

    /// A rebuild of a folder that reports on S0 only carries S1 and S2 from the database it replaces. S1's second entry
    /// is named for a strain and its row for the species, so asking per row name never reached it.
    func testAnAccessionEntryWhoseGcfmapNameDiffersFromItsRowSurvivesARebuild() throws {
        let url = root.appendingPathComponent("taxtriage.sqlite")
        let metadata = ["tool_version": "test"]
        try TaxTriageDatabase.create(
            at: url,
            rows: [
                row("S1", "Influenza A virus", accession: "NC_000001.1"),
                row("S2", "Hepatitis B virus", accession: "NC_000002.1"),
            ],
            accessionMap: [
                TaxTriageAccessionEntry(sample: "S1", organism: "Influenza A virus", accession: "NC_000001.1", description: "segment 4"),
                TaxTriageAccessionEntry(sample: "S1", organism: strain, accession: "NC_000099.1", description: "segment 5 of the strain"),
                TaxTriageAccessionEntry(sample: "S2", organism: "Hepatitis B virus", accession: "NC_000002.1", description: nil),
            ],
            metadata: metadata
        )
        let counted = [row("S0", "Mumps orthorubulavirus", accession: "NC_000010.1")]

        // The command reads the earlier database first, then replaces it with the database of the rows it counted.
        let carried = try XCTUnwrap(try Carried.read(from: url, keeping: counted))
        XCTAssertEqual(carried.samples, ["S1", "S2"])
        XCTAssertEqual(
            carried.accessionMap.map(\.accession).sorted(), ["NC_000001.1", "NC_000002.1", "NC_000099.1"],
            "every entry of a carried sample is carried, whatever name its gcfmap line used"
        )
        try FileManager.default.removeItem(at: url)
        try TaxTriageDatabase.create(at: url, rows: counted, accessionMap: [], metadata: metadata)
        try carried.publish(at: url, accessionMap: [], metadata: metadata)

        let rebuilt = try TaxTriageDatabase(at: url)
        XCTAssertEqual(
            try rebuilt.fetchAccessions(sample: "S1", organism: strain).map(\.accession), ["NC_000099.1"],
            "the entry the gcfmap named \(strain) is in the rebuilt database"
        )
        XCTAssertEqual(
            try rebuilt.fetchAccessions(sample: "S1", organism: "Influenza A virus").map(\.accession), ["NC_000001.1"],
            "the entry named for the row is still carried"
        )
        XCTAssertEqual(
            try rebuilt.fetchAccessions(sample: "S2", organism: "Hepatitis B virus").map(\.accession), ["NC_000002.1"]
        )
    }
}
