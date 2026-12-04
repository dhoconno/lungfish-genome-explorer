// BuildDbTaxTriageCarriedEarlierDatabaseTests.swift - A TaxTriage rebuild that cannot read the earlier database it carries from
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W3A-5. A rebuild keeps the earlier database's rows of each sample that no report of the folder holds
// (`BuildDbCommand+TaxTriageCarried.swift`). These tests damage one table of that database by renaming a column, which
// the table check at open lets through, and read what the carry does then (TT-CARRIED-FITTED-BAM-MARK-DROPPED) and what it
// says (TT-CARRY-QUERY-FAILED-WORDS).

import ArgumentParser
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

    // MARK: - TT-CARRY-QUERY-FAILED-WORDS

    /// What a failed carry says, an ArgumentParser `ValidationError`'s own message or the error's description.
    private func words(of error: Error) -> String {
        (error as? ValidationError)?.message ?? error.localizedDescription
    }

    /// The words name the samples, the database and the error, say the build kept that database, and say what to do.
    func testAnEarlierDatabaseWhoseAccessionMapCannotBeReadSaysTheDatabaseWasKept() throws {
        let url = root.appendingPathComponent("taxtriage.sqlite")
        try writeEarlierDatabase(at: url)
        try damage(url, "ALTER TABLE accession_map RENAME COLUMN description TO note")

        XCTAssertThrowsError(try Carried.read(from: url, keeping: [rowOfA])) { error in
            let words = self.words(of: error)
            XCTAssertTrue(words.hasPrefix("Lungfish could not read the rows of B from the earlier taxtriage.sqlite: "), words)
            XCTAssertTrue(words.contains("no such column: description"), words)
            XCTAssertTrue(words.contains("kept that database unchanged"), words)
            XCTAssertTrue(words.hasSuffix("Import the original TaxTriage run folder again to rebuild it."), words)
        }
    }

    /// The walk's route, `lungfish build-db taxtriage <batch> --force` over a database whose metadata table is damaged.
    /// The rebuild has no report for B, so it carries B, cannot read the metadata, stops with the words, and leaves the
    /// database byte for byte as it was.
    func testARebuildOverAnEarlierDatabaseWhoseMetadataCannotBeReadStopsAndKeepsIt() async throws {
        let batch = try makeBatch()
        let databaseURL = batch.appendingPathComponent("taxtriage.sqlite")
        try await BuildDbCommand.TaxTriageSubcommand.parse([batch.path, "-q"]).run()
        XCTAssertEqual(try TaxTriageDatabase(at: databaseURL).fetchSamples().map(\.sample).sorted(), ["B", "SRR12486983"])
        try FileManager.default.removeItem(at: batch.appendingPathComponent("B/top", isDirectory: true))
        try damage(databaseURL, "ALTER TABLE metadata RENAME COLUMN value TO v")
        let before = try Data(contentsOf: databaseURL)

        do {
            try await BuildDbCommand.TaxTriageSubcommand.parse([batch.path, "--force", "-q"]).run()
            XCTFail("the rebuild replaced a database whose metadata it could not read")
        } catch {
            let words = words(of: error)
            XCTAssertTrue(words.hasPrefix("Lungfish could not read the rows of B from the earlier taxtriage.sqlite: "), words)
            XCTAssertTrue(words.contains("no such column: value"), words)
            XCTAssertTrue(
                words.contains(
                    "The build stopped and kept that database unchanged. Import the original TaxTriage run folder again to rebuild it."
                ),
                words
            )
        }
        XCTAssertEqual(try Data(contentsOf: databaseURL), before, "the database stays as it was")
    }

    // MARK: - TT-NOT-RECOUNTED-WORDS-ONE-CAUSE

    /// A twin of the words check of `BuildDbTaxTriageRebuildKeepsSamplesTests`. A sample is carried when an earlier build
    /// removed its `top/` folder or when it was renamed since, so the warning names both causes and calls neither usual.
    func testTheKeptRowsWarningNamesASampleRenameAsACause() throws {
        let url = root.appendingPathComponent("taxtriage.sqlite")
        try writeEarlierDatabase(at: url)

        let words = try XCTUnwrap(try Carried.read(from: url, keeping: [rowOfA])).warning(databaseName: url.lastPathComponent)

        XCTAssertTrue(words.contains("Kept the rows of B from the earlier taxtriage.sqlite without recounting them"), words)
        XCTAssertTrue(words.contains("or the sample may have been renamed since"), words)
        XCTAssertFalse(words.contains("usually"), words)
    }

    /// A batch of sample SRR12486983, whose organism report holds a row, and sample B, whose organism report holds its
    /// header alone and whose only rows are in `top/B.top_report.tsv` (as `BuildDbTaxTriageRebuildKeepsSamplesTests`).
    private func makeBatch() throws -> URL {
        let batch = root.appendingPathComponent("taxtriage-batch", isDirectory: true)
        let sampleA = BuildDbStreamCapture.fixturesFolder
            .appendingPathComponent("taxtriage-odr-3.3.8/SRR12486983", isDirectory: true)
        try FileManager.default.createDirectory(at: batch, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: sampleA, to: batch.appendingPathComponent("SRR12486983", isDirectory: true))

        let report = try String(contentsOf: sampleA.appendingPathComponent("report/SRR12486983.odr.txt"), encoding: .utf8)
        let header = try XCTUnwrap(report.components(separatedBy: "\n").first, "the fixture report holds a header")
        let reportFolder = batch.appendingPathComponent("B/report", isDirectory: true)
        let topFolder = batch.appendingPathComponent("B/top", isDirectory: true)
        try FileManager.default.createDirectory(at: reportFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: topFolder, withIntermediateDirectories: true)
        try Data((header + "\n").utf8).write(to: reportFolder.appendingPathComponent("B.odr.txt"))
        let top = "abundance\tclade_fragments_covered\tnumber_fragments_assigned\trank\ttaxid\tname\n"
            + "0.5\t7.0\t7.0\tS\t3052040\tBocaparvovirus primate1\n"
        try Data(top.utf8).write(to: topFolder.appendingPathComponent("B.top_report.tsv"))
        return batch
    }
}
