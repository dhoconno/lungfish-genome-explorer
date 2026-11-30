// BuildDbTaxTriageCarriedBAMTests.swift - A TaxTriage rebuild keeps what a carried sample's rows name of their BAM files
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W6-4 (TT-CARRIED-BAM-UNTESTED). A rebuild keeps the earlier database's rows of each sample that no
// report of the folder holds (`BuildDbCommand+TaxTriageCarried.swift`). `BuildDbTaxTriageKeepsTopTests` and
// `BuildDbTaxTriageNoReportCarryTests` run that on folders whose rows name no BAM, so the carried accession entries, the
// organism references and the mark of a sample whose BAM is a fit of another file's name were never read back. These
// tests carry rows that name BAM files through `CarriedSamples.read` and `publish`, with no samtools, and pin today's
// behaviour. Each row keeps the BAM and index it named, each organism keeps its accessions and references, and the
// carried fitted samples are the ones the earlier database marked or, for a database built before the mark, the ones
// the builder's own name rule names (`taxTriageFittedBAMSamples`).

import XCTest
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishIO
@testable import LungfishWorkflow

final class BuildDbTaxTriageCarriedBAMTests: XCTestCase {
    private typealias Carried = BuildDbCommand.TaxTriageSubcommand.CarriedSamples

    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "build-db-taxtriage-carried-bam")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    private func row(
        _ sample: String, _ organism: String, accession: String, bam: String?, index: String?
    ) -> TaxTriageTaxonomyRow {
        TaxTriageTaxonomyRow(
            sample: sample, organism: organism, taxId: nil, status: nil, tassScore: 0.5, readsAligned: 40, uniqueReads: 30,
            pctReads: nil, pctAlignedReads: nil, coverageBreadth: nil, meanCoverage: nil, meanDepth: nil, confidence: nil,
            k2Reads: nil, parentK2Reads: nil, giniCoefficient: nil, meanBaseQ: nil, meanMapQ: nil, mapqScore: nil,
            disparityScore: nil, minhashScore: nil, diamondIdentity: nil, k2DisparityScore: nil, siblingsScore: nil,
            breadthWeightScore: nil, hhsPercentile: nil, isAnnotated: nil, annClass: nil, microbialCategory: nil,
            highConsequence: nil, isSpecies: nil, pathogenicSubstrains: nil, sampleType: nil, bamPath: bam,
            bamIndexPath: index, primaryAccession: accession, accessionLength: 1_000
        )
    }

    /// Four samples as the database of a TaxTriage folder holds them. S1 and S2 own their BAMs under the two names the
    /// pipeline gives a sample's own, S3's row names the BAM of another sample, and S4's names none.
    private func earlierRows() -> [TaxTriageTaxonomyRow] {
        [
            row("S1", "Influenza A virus", accession: "NC_000001.1", bam: "minimap2/S1.bam", index: "minimap2/S1.bam.bai"),
            row(
                "S2", "Hepatitis B virus", accession: "NC_000002.1",
                bam: "minimap2/S2.S2.dwnld.references.bam", index: "minimap2/S2.S2.dwnld.references.bam.bai"
            ),
            row("S3", "Norovirus GII", accession: "NC_000003.1", bam: "minimap2/S9.bam", index: "minimap2/S9.bam.bai"),
            row("S4", "Rotavirus A", accession: "NC_000004.1", bam: nil, index: nil),
        ]
    }

    private func earlierAccessions() -> [TaxTriageAccessionEntry] {
        [
            TaxTriageAccessionEntry(sample: "S1", organism: "Influenza A virus", accession: "NC_000001.1", description: "segment 4"),
            TaxTriageAccessionEntry(sample: "S1", organism: "Influenza A virus", accession: "NC_000099.1", description: "segment 5"),
            TaxTriageAccessionEntry(sample: "S2", organism: "Hepatitis B virus", accession: "NC_000002.1", description: nil),
            TaxTriageAccessionEntry(sample: "S3", organism: "Norovirus GII", accession: "NC_000003.1", description: "genome"),
            TaxTriageAccessionEntry(sample: "S4", organism: "Rotavirus A", accession: "NC_000004.1", description: nil),
        ]
    }

    private func earlierReferences() -> [TaxTriageOrganismReference] {
        [
            TaxTriageOrganismReference(sample: "S1", primaryAccession: "NC_000001.1", accession: "NC_000001.1", length: 2_341, mappedReads: 30),
            TaxTriageOrganismReference(sample: "S1", primaryAccession: "NC_000001.1", accession: "NC_000099.1", length: 1_778, mappedReads: 10),
            TaxTriageOrganismReference(sample: "S3", primaryAccession: "NC_000003.1", accession: "NC_000003.1", length: 7_500, mappedReads: 25),
        ]
    }

    /// The database of the folder as an earlier build left it, with the metadata `metadata` holds.
    private func writeEarlierDatabase(at url: URL, metadata: [String: String]) throws {
        try TaxTriageDatabase.create(at: url, rows: earlierRows(), accessionMap: earlierAccessions(), metadata: metadata)
        try TaxTriageDatabase.storeOrganismReferences(earlierReferences(), at: url)
    }

    private func marked(_ samples: [String]) -> [String: String] {
        [
            "tool_version": "test",
            TaxTriageDatabase.fittedBAMSamplesMetadataKey: TaxTriageDatabase.fittedBAMSamplesMetadataValue(samples),
        ]
    }

    /// Each row as `sample|BAM|index`, in byte order.
    private func bamSummary(_ rows: [TaxTriageTaxonomyRow]) -> [String] {
        rows.map { "\($0.sample)|\($0.bamPath ?? "nil")|\($0.bamIndexPath ?? "nil")" }.sorted()
    }

    private func referenceSummary(_ references: [TaxTriageOrganismReference]) -> [String] {
        references.map { "\($0.sample)|\($0.primaryAccession)|\($0.accession)|\($0.length ?? -1)|\($0.mappedReads ?? -1)" }.sorted()
    }

    private let ownBAMRows = [
        "S1|minimap2/S1.bam|minimap2/S1.bam.bai",
        "S2|minimap2/S2.S2.dwnld.references.bam|minimap2/S2.S2.dwnld.references.bam.bai",
        "S3|minimap2/S9.bam|minimap2/S9.bam.bai",
        "S4|nil|nil",
    ]

    // MARK: - What the carry reads back

    func testACarriedSampleKeepsItsBAMPathsItsAccessionsAndItsReferences() throws {
        let url = root.appendingPathComponent("taxtriage.sqlite")
        try writeEarlierDatabase(at: url, metadata: marked(["S3"]))

        let carried = try XCTUnwrap(try Carried.read(from: url, keeping: []))

        XCTAssertEqual(carried.samples, ["S1", "S2", "S3", "S4"])
        XCTAssertEqual(bamSummary(carried.rows), ownBAMRows, "each carried row keeps the BAM and the index it named")
        XCTAssertEqual(
            carried.accessionMap.map { "\($0.sample)|\($0.organism)|\($0.accession)|\($0.description ?? "nil")" }.sorted(),
            [
                "S1|Influenza A virus|NC_000001.1|segment 4",
                "S1|Influenza A virus|NC_000099.1|segment 5",
                "S2|Hepatitis B virus|NC_000002.1|nil",
                "S3|Norovirus GII|NC_000003.1|genome",
                "S4|Rotavirus A|NC_000004.1|nil",
            ],
            "each organism keeps every accession the earlier database mapped to it"
        )
        XCTAssertEqual(
            referenceSummary(carried.references), referenceSummary(earlierReferences()),
            "each row keeps the references, with their lengths and mapped reads, that the earlier database stored for it"
        )
        XCTAssertEqual(carried.fittedSamples, ["S3"], "the earlier database marked S3 as fitted to another sample's BAM")
    }

    func testTheRebuiltDatabaseHoldsTheCarriedBAMRowsBesideTheCountedOnes() throws {
        let url = root.appendingPathComponent("taxtriage.sqlite")
        try writeEarlierDatabase(at: url, metadata: marked(["S3"]))
        let counted = [
            row("S0", "Mumps orthorubulavirus", accession: "NC_000010.1", bam: "minimap2/S0.bam", index: "minimap2/S0.bam.bai"),
        ]
        let countedAccessions = [
            TaxTriageAccessionEntry(sample: "S0", organism: "Mumps orthorubulavirus", accession: "NC_000010.1", description: nil),
        ]

        // The command reads the earlier database first, then replaces it with the database of the rows it counted.
        let carried = try XCTUnwrap(try Carried.read(from: url, keeping: counted))
        XCTAssertEqual(carried.samples, ["S1", "S2", "S3", "S4"], "S0 is counted, so it is not carried")
        try FileManager.default.removeItem(at: url)
        try TaxTriageDatabase.create(at: url, rows: counted, accessionMap: countedAccessions, metadata: ["tool_version": "test"])

        try carried.publish(at: url, accessionMap: countedAccessions, metadata: ["tool_version": "test"])

        let rebuilt = try TaxTriageDatabase(at: url)
        let samples = ["S0", "S1", "S2", "S3", "S4"]
        XCTAssertEqual(try rebuilt.fetchSamples().map(\.sample).sorted(), samples)
        let rows = try rebuilt.fetchRows(samples: samples)
        XCTAssertEqual(bamSummary(rows), ["S0|minimap2/S0.bam|minimap2/S0.bam.bai"] + ownBAMRows)
        XCTAssertEqual(
            try rebuilt.fetchAccessions(sample: "S1", organism: "Influenza A virus").map(\.accession).sorted(),
            ["NC_000001.1", "NC_000099.1"], "a carried organism keeps its accession entries"
        )
        XCTAssertEqual(
            try rebuilt.fetchAccessions(sample: "S3", organism: "Norovirus GII").map(\.accession), ["NC_000003.1"]
        )
        XCTAssertEqual(
            try rebuilt.fetchAccessions(sample: "S0", organism: "Mumps orthorubulavirus").map(\.accession), ["NC_000010.1"],
            "the counted organism keeps its own"
        )
        let references = try rebuilt.fetchOrganismReferences(of: rows)
        XCTAssertEqual(
            references[TaxTriageOrganismReference.rowKey(sample: "S1", primaryAccession: "NC_000001.1")]?.map(\.accession),
            ["NC_000001.1", "NC_000099.1"], "a carried row keeps its references in the order they were stored"
        )
        XCTAssertEqual(
            references[TaxTriageOrganismReference.rowKey(sample: "S3", primaryAccession: "NC_000003.1")]?.map(\.mappedReads),
            [25]
        )
    }

    // MARK: - The fitted-BAM mark

    func testADatabaseBuiltBeforeTheMarkIsFittedByTheNameRuleOfTheBuilder() throws {
        let url = root.appendingPathComponent("taxtriage.sqlite")
        try writeEarlierDatabase(at: url, metadata: ["tool_version": "test"])

        let carried = try XCTUnwrap(try Carried.read(from: url, keeping: []))

        XCTAssertEqual(carried.fittedSamples, ["S3"], "only S3 names a BAM that is neither S3.bam nor S3.S3.dwnld.references.bam")
        XCTAssertEqual(
            carried.fittedSamples, BuildDbCommand.TaxTriageSubcommand.taxTriageFittedBAMSamples(in: carried.rows),
            "the carry reads the BAM names as the builder does (BuildDbCommand+TaxTriageBAM.swift taxTriageFittedBAMSamples)"
        )
    }

    func testTheMarkOfAnEarlierDatabaseNamesTheFittedSamplesAndTheNameRuleIsNotAsked() throws {
        let url = root.appendingPathComponent("taxtriage.sqlite")
        try writeEarlierDatabase(at: url, metadata: marked(["S1"]))

        let carried = try XCTUnwrap(try Carried.read(from: url, keeping: []))

        XCTAssertEqual(carried.fittedSamples, ["S1"], "the mark names S1, whose BAM the name rule would call its own, and not S3")
    }

    func testAMarkedSampleThatTheFolderReadsAgainIsNotCarriedAsFitted() throws {
        let url = root.appendingPathComponent("taxtriage.sqlite")
        try writeEarlierDatabase(at: url, metadata: marked(["S1", "S3"]))
        let rowsOfTheFolder = [earlierRows()[0]]

        let carried = try XCTUnwrap(try Carried.read(from: url, keeping: rowsOfTheFolder))

        XCTAssertEqual(carried.samples, ["S2", "S3", "S4"], "S1 has a report in the folder")
        XCTAssertEqual(carried.fittedSamples, ["S3"], "the build marks S1 itself when it counts S1 again")
    }
}
