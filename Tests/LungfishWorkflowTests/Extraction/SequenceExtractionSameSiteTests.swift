// SequenceExtractionSameSiteTests.swift - Extraction to a new bundle keeps every source row
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// BIO-EXTRACT-DROPS-17. The annotation step of an extracted bundle skipped any row whose name, type, chromosome,
// start, end and strand it had seen, so two features at one site became one. Two modification sites on one
// codon share all six and differ only in their attributes (HBB's N-acetylvaline and its Hb A1c glycation site),
// and the new bundle lost one of them with no word. Each case runs the managed bgzip and samtools faidx, so it
// skips without them unless `LUNGFISH_REQUIRE_TOOLS=1`.

import LungfishCore
import LungfishIO
import LungfishTestSupport
import SQLite3
import XCTest
@testable import LungfishWorkflow

final class SequenceExtractionSameSiteTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "extraction-same-site")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    private static let chromosome = ChromosomeInfo(name: "chr1", length: 120, offset: 6, lineBases: 120, lineWidth: 121)

    /// The two notes of one HBB site: one name, type, site and strand, two different facts.
    private static let acetylation = "note=N-acetylvaline;evidence=ECO:0000250"
    private static let glycation = "note=N-linked (Glc) (glycation) valine, in Hb A1c;evidence=ECO:0000269"

    private func requireTools(file: StaticString = #filePath, line: UInt = #line) async throws {
        do {
            try await BundleBuildHelpers.validateTools(using: .shared)
        } catch {
            try ToolAvailability.skipOrFail("Managed bgzip and samtools are required: \(error)", file: file, line: line)
        }
    }

    /// A source annotation database of `attributes`, one row each at chr1 10-13 on the plus strand, named HBB, of type
    /// misc_feature, in the order given.
    private func makeSourceDatabase(attributesInOrder: [String], name: String) throws -> URL {
        let bedURL = root.appendingPathComponent("\(name).bed")
        let lines = attributesInOrder.map {
            "chr1\t10\t13\tHBB\t0\t+\t10\t13\t0\t1\t3,\t0,\tmisc_feature\t\($0)"
        }
        try lines.joined(separator: "\n").write(to: bedURL, atomically: true, encoding: .utf8)
        let databaseURL = root.appendingPathComponent("\(name).db")
        _ = try AnnotationDatabase.createFromBED(bedURL: bedURL, outputURL: databaseURL)
        return databaseURL
    }

    /// Extracts the whole contig with the one source track and reads the new bundle's annotation database back.
    private func extractWholeContig(
        from databaseURL: URL, name: String, chromosome: ChromosomeInfo = SequenceExtractionSameSiteTests.chromosome
    ) async throws -> (records: [AnnotationDatabaseRecord], featureCount: Int) {
        let result = LungfishCore.ExtractionResult(
            fastaHeader: "chr1:1-120", nucleotideSequence: String(repeating: "ACGT", count: 30), proteinSequence: nil,
            sourceName: "chr1:1-120", chromosome: "chr1", effectiveStart: 0, effectiveEnd: 120,
            isReverseComplement: false)
        let output = root.appendingPathComponent("out-\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let bundleURL = try await SequenceExtractionPipeline().buildBundle(
            from: result,
            outputDirectory: output,
            sourceBundleName: "Source Ref",
            desiredBundleName: name,
            sourceBundleChromosomes: [chromosome],
            sourceAnnotationTracks: [
                .init(id: "hbb", name: "HBB", databaseURL: databaseURL, annotationType: .gene),
            ]
        )
        let manifest = try BundleManifest.load(from: bundleURL)
        let track = try XCTUnwrap(manifest.annotations.first, "the new bundle keeps the track")
        let database = try AnnotationDatabase(url: bundleURL.appendingPathComponent(track.databasePath ?? track.path))
        let records = database.allChromosomes().flatMap {
            database.queryByRegion(chromosome: $0, start: 0, end: 120, limit: 100)
        }
        return (records, track.featureCount ?? -1)
    }

    /// Two source rows that agree on name, type, chromosome, start, end and strand and differ in `attributes` both reach
    /// the new bundle, and the track counts both (BIO-EXTRACT-DROPS-17 items 3 and 4). Each source order is its own test
    /// method below, so a run that loses a row in one order only names that order.
    private func assertBothTwinsAreCopied(label: String, attributesInOrder: [String]) async throws {
        try await requireTools()
        let source = try makeSourceDatabase(attributesInOrder: attributesInOrder, name: label)
        XCTAssertEqual(
            try AnnotationDatabase(url: source).queryByRegion(chromosome: "chr1", start: 0, end: 120).count, 2,
            "\(label): the source holds both rows")
        let extracted = try await extractWholeContig(from: source, name: label)
        XCTAssertEqual(extracted.records.count, 2, "\(label): both rows reach the new bundle")
        XCTAssertEqual(
            Set(extracted.records.compactMap(\.attributes)), [Self.acetylation, Self.glycation],
            "\(label): both attribute strings are kept")
        XCTAssertEqual(extracted.featureCount, 2, "\(label): the track counts both rows")
    }

    func testTwoFeaturesAtOneSiteAreBothCopiedAcetylationFirst() async throws {
        try await assertBothTwinsAreCopied(
            label: "acetylation-first", attributesInOrder: [Self.acetylation, Self.glycation])
    }

    func testTwoFeaturesAtOneSiteAreBothCopiedGlycationFirst() async throws {
        try await assertBothTwinsAreCopied(
            label: "glycation-first", attributesInOrder: [Self.glycation, Self.acetylation])
    }

    /// A row that comes back under two query chromosomes (a chromosome and its alias) is one feature and is copied once,
    /// and its twin at the same site is copied too. Rows with no source row id are told apart by every column
    /// (BIO-EXTRACT-DROPS-17 item 5).
    func testARowReturnedUnderTwoQueryChromosomesIsCopiedOnce() {
        func record(_ rowID: Int64?, _ attributes: String) -> AnnotationDatabaseRecord {
            AnnotationDatabaseRecord(
                rowID: rowID, name: "HBB", type: "misc_feature", chromosome: "chr1", start: 10, end: 13, strand: "+",
                attributes: attributes)
        }
        let acetylation = record(1, Self.acetylation)
        let glycation = record(2, Self.glycation)
        let kept = SequenceExtractionBundleBuilder.distinctSourceRecords([acetylation, glycation, acetylation])
        XCTAssertEqual(kept.map(\.rowID), [1, 2], "the row that came back twice is copied once, and so is its twin")

        let unnumbered = record(nil, Self.acetylation)
        let keptWithoutRowIDs = SequenceExtractionBundleBuilder.distinctSourceRecords(
            [unnumbered, record(nil, Self.glycation), unnumbered])
        XCTAssertEqual(keptWithoutRowIDs.compactMap(\.attributes), [Self.acetylation, Self.glycation])
    }

    /// EXTRACT-ALIAS-GUARD-CALL-UNPINNED (review SAME-SITE-DEDUP BL-7). The extraction asks the source track for the
    /// rows of chr1 and of its alias `1`, and copies the row that comes back under both once. A database Lungfish builds
    /// matches the chromosome exactly and never returns a row twice, so this source is built to: its `annotations` table
    /// declares a column named `rowid`, which `queryByRegion` then reads as the row id, and holds the one HBB row under
    /// chr1 and under `1` with row id 7. Without the guard's call in the extraction both copies reach the new bundle.
    func testARowTheSourceReturnsUnderAChromosomeAndItsAliasIsCopiedOnce() async throws {
        try await requireTools()
        let source = try makeSourceDatabase(attributesInOrder: [Self.acetylation], name: "alias-repeat")
        try Self.putTheRowUnderTheAliasToo(source, alias: "1")
        let database = try AnnotationDatabase(url: source)
        XCTAssertEqual(
            ["chr1", "1"].flatMap { database.queryByRegion(chromosome: $0, start: 0, end: 120) }.map(\.rowID), [7, 7],
            "Precondition: the source returns the row with row id 7 under chr1 and again under its alias"
        )
        let aliased = ChromosomeInfo(name: "chr1", length: 120, offset: 6, lineBases: 120, lineWidth: 121, aliases: ["1"])

        let extracted = try await extractWholeContig(from: source, name: "alias-repeat", chromosome: aliased)

        XCTAssertEqual(extracted.records.count, 1, "the row the source returned under chr1 and under 1 is copied twice")
        XCTAssertEqual(extracted.records.first?.attributes, Self.acetylation)
        XCTAssertEqual(extracted.featureCount, 1, "the track counts the row the source returned twice as two")
    }

    /// Rebuilds the `annotations` table of the database at `url` with a declared `rowid` column of 7 for every row, and
    /// adds a copy of each row under `alias`.
    private static func putTheRowUnderTheAliasToo(_ url: URL, alias: String) throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            throw CocoaError(.fileReadUnknown)
        }
        let columns = "name, type, chromosome, start, end, strand, attributes, block_count, block_sizes, block_starts, gene_name"
        let sql = """
            ALTER TABLE annotations RENAME TO annotations_built;
            CREATE TABLE annotations AS SELECT 7 AS rowid, \(columns) FROM annotations_built;
            INSERT INTO annotations SELECT 7, name, type, '\(alias)', start, end, strand, attributes, block_count,
                block_sizes, block_starts, gene_name FROM annotations_built;
            DROP TABLE annotations_built;
            """
        var message: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(db, sql, nil, nil, &message) == SQLITE_OK else {
            let text = message.map { String(cString: $0) } ?? "unknown error"
            sqlite3_free(message)
            XCTFail("the source could not be rebuilt: \(text)")
            throw CocoaError(.fileWriteUnknown)
        }
    }
}
