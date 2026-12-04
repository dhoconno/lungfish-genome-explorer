// VariantClinvarConflictingTests.swift - Lane CLV, row VARIANT-CLINVAR-CHIP-COUNTS-CONFLICTING (BIO-probes-2 item 3)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The "ClinVar Path." chip and four other routes matched CLNSIG with `LIKE '%athogenic%'`, which also matches
// `Conflicting_interpretations_of_pathogenicity` and `Conflicting_classifications_of_pathogenicity`. ClinVar's
// conflicting class holds variants whose submitters disagree only between uncertain and benign, so the chip counted and
// kept variants no submitter called pathogenic. Each route below keeps `Pathogenic`, `Likely_pathogenic` and
// `Pathogenic/Likely_pathogenic` (with a pipe-joined term after it) and leaves out both conflicting values and Benign:
// the import's `_tok_clinvar`, the table a warm builds, the chip's filter with no table (and the count and export the
// same token serves), the drawer's chip count, the Clinical profile, the "Rare Pathogenic" preset, and a bundle an
// earlier release made, whose `_tok_clinvar` holds the old match.
//
// Fixture. CLNSIG Pathogenic (100), Likely_pathogenic (200), Conflicting_interpretations_of_pathogenicity (300),
// Conflicting_classifications_of_pathogenicity (400), Benign (500), Pathogenic/Likely_pathogenic|risk_factor (600) and
// Conflicting_classifications_of_pathogenicity|other (700). Every row is PASS with AF 0.001, so the profile's PASS and
// the preset's AF < 0.01 keep them all.

import XCTest
import SQLite3
import LungfishTestSupport
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishApp
@testable import LungfishOperations
import LungfishWorkflow

@MainActor
final class VariantClinvarConflictingTests: XCTestCase {

    private nonisolated(unsafe) var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("variant-clinvar-conflicting-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        super.tearDown()
    }

    // MARK: - Fixture

    private static let vcf = """
        ##fileformat=VCFv4.2
        ##contig=<ID=chr1,length=1000>
        ##INFO=<ID=AF,Number=1,Type=Float,Description="Allele frequency">
        ##INFO=<ID=CLNSIG,Number=.,Type=String,Description="Aggregate germline classification for this single variant">
        #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO
        chr1\t100\trs100\tA\tG\t40\tPASS\tAF=0.001;CLNSIG=Pathogenic
        chr1\t200\trs200\tC\tT\t40\tPASS\tAF=0.001;CLNSIG=Likely_pathogenic
        chr1\t300\trs300\tG\tA\t40\tPASS\tAF=0.001;CLNSIG=Conflicting_interpretations_of_pathogenicity
        chr1\t400\trs400\tT\tC\t40\tPASS\tAF=0.001;CLNSIG=Conflicting_classifications_of_pathogenicity
        chr1\t500\trs500\tA\tC\t40\tPASS\tAF=0.001;CLNSIG=Benign
        chr1\t600\trs600\tC\tG\t40\tPASS\tAF=0.001;CLNSIG=Pathogenic/Likely_pathogenic|risk_factor
        chr1\t700\trs700\tG\tT\t40\tPASS\tAF=0.001;CLNSIG=Conflicting_classifications_of_pathogenicity|other

        """

    /// The variants a submitter called pathogenic or likely pathogenic.
    private static let pathogenic = [100, 200, 600]
    /// What `LIKE '%athogenic%'` keeps: the three above and the three conflicting rows.
    private static let oldMatch = [100, 200, 300, 400, 600, 700]
    private static let token = SmartToken.clinvarPathogenic.rawValue

    // MARK: - The token table, built at import and by a warm

    func testTheImportedTableHoldsNoConflictingVariant() throws {
        let database = try VariantDatabase(url: try importDatabase(name: "imported"))
        XCTAssertEqual(database.tokenCacheState[Self.token]?.ready, true, "the import built _tok_clinvar")
        XCTAssertEqual(database.tokenCacheState[Self.token]?.count, Self.pathogenic.count, "the import's _tok_clinvar")
        try checkChipRows(database, "as imported")
    }

    func testTheTableAWarmBuildsHoldsNoConflictingVariant() throws {
        let dbURL = try importDatabase(name: "warmed")
        try execute(dbURL, "DROP TABLE IF EXISTS _tok_clinvar")
        let warm = try VariantDatabase(url: dbURL, readWrite: true)
        warm.warmSmartTokenCaches(availableInfoKeys: Set(warm.infoKeys().map(\.key)))
        XCTAssertEqual(warm.tokenCacheState[Self.token]?.ready, true, "the warm built _tok_clinvar")
        XCTAssertEqual(warm.tokenCacheState[Self.token]?.count, Self.pathogenic.count, "the warm's _tok_clinvar")
        try checkChipRows(warm, "after the warm")
    }

    // MARK: - The chip's filter and the query token with no table

    func testTheChipFilterWithNoTableKeepsNoConflictingVariant() throws {
        let dbURL = try importDatabase(name: "cold")
        try execute(dbURL, "DROP TABLE IF EXISTS _tok_clinvar")
        let cold = try VariantDatabase(url: dbURL)
        XCTAssertNotEqual(cold.tokenCacheState[Self.token]?.ready, true, "no table")
        try checkChipRows(cold, "no table")
    }

    // MARK: - The chip's count in the drawer

    func testTheChipCountLeavesOutConflictingVariants() throws {
        let drawer = makeDrawer(index: openIndex(databaseURL: try importDatabase(name: "drawer")))
        XCTAssertEqual(drawer.smartTokenCounts[Self.token], Self.pathogenic.count, "the ClinVar Path. chip's count")
    }

    // MARK: - The Clinical profile and the Rare Pathogenic preset

    func testTheClinicalProfileKeepsNoConflictingVariant() throws {
        let dbURL = try importDatabase(name: "clinical")
        let profile = FilterProfile.clinical
        XCTAssertEqual(profile.smartTokens, [.passOnly, .clinvarPathogenic], "the Clinical profile's chips")
        for label in ["with the table", "no table"] {
            if label == "no table" { try execute(dbURL, "DROP TABLE IF EXISTS _tok_clinvar") }
            let database = try VariantDatabase(url: dbURL)
            XCTAssertEqual(database.tokenCacheState[Self.token]?.ready == true, label == "with the table", label)
            let keys = Set(database.infoKeys().map(\.key))
            let composed = profile.smartTokens.composeFilters(infoKeys: keys)
            XCTAssertEqual(composed.filterValue, "PASS", label)
            XCTAssertEqual(
                positions(database, composed.infoFilters, tokens: Set(profile.activeTokens)), Self.pathogenic,
                "the Clinical profile, \(label)")
        }
    }

    func testTheRarePathogenicPresetKeepsNoConflictingVariant() throws {
        let preset = try XCTUnwrap(QueryPreset.builtInPresets.first { $0.name == "Rare Pathogenic" })
        let clauses = preset.rules.compactMap { $0.toFilterClause() }
        let filters = clauses.compactMap(VariantDatabase.InfoFilter.parse)
        XCTAssertEqual(filters.count, 2, "both of the preset's rules are INFO filters: \(clauses)")
        let database = try VariantDatabase(url: try importDatabase(name: "preset"))
        XCTAssertEqual(positions(database, filters, tokens: []), Self.pathogenic, "the Rare Pathogenic preset")
    }

    // MARK: - A bundle an earlier release made

    /// An earlier release stored `_tok_clinvar` built with `LIKE '%athogenic%'` and no stamp. An open neither trusts nor
    /// writes it, so the chip reads `variant_info`. A writable warm replaces it with the current match.
    func testAnOlderBundlesTableBuiltWithTheOldMatchIsNotTrusted() throws {
        let dbURL = try importDatabase(name: "older")
        try execute(dbURL, "DROP TABLE IF EXISTS _tok_clinvar")
        try execute(
            dbURL,
            "CREATE TABLE _tok_clinvar AS SELECT DISTINCT variant_id FROM variant_info WHERE key = 'CLNSIG' AND value LIKE '%athogenic%'")
        try execute(dbURL, "CREATE INDEX IF NOT EXISTS _idx__tok_clinvar ON _tok_clinvar(variant_id)")
        try execute(dbURL, "DELETE FROM db_metadata WHERE key = 'clinvar_match'")
        XCTAssertEqual(try value(dbURL, "SELECT COUNT(*) FROM _tok_clinvar"), "\(Self.oldMatch.count)", "the older table")

        // The read handles close before the warm takes its write.
        do {
            let before = try Data(contentsOf: dbURL)
            let older = try VariantDatabase(url: dbURL)
            XCTAssertNotEqual(older.tokenCacheState[Self.token]?.ready, true, "the open does not read the older table")
            try checkChipRows(older, "older, opened")
            let drawer = makeDrawer(index: openIndex(databaseURL: dbURL))
            XCTAssertNil(drawer.smartTokenCounts[Self.token], "an older bundle's chip has no count, never a zero or the old count")
            XCTAssertEqual(drawer.makeSmartTokenChipButton(token: .clinvarPathogenic).title, "ClinVar Path.", "the chip's words on an older bundle")
            XCTAssertEqual(try Data(contentsOf: dbURL), before, "the open wrote nothing")
        }

        let warm = try VariantDatabase(url: dbURL, readWrite: true)
        warm.warmSmartTokenCaches(availableInfoKeys: Set(warm.infoKeys().map(\.key)))
        XCTAssertEqual(warm.tokenCacheState[Self.token]?.count, Self.pathogenic.count, "the warm replaced the older table")
        XCTAssertEqual(try value(dbURL, "SELECT COUNT(*) FROM _tok_clinvar"), "\(Self.pathogenic.count)", "the stored table")
        let reopened = try VariantDatabase(url: dbURL)
        XCTAssertEqual(reopened.tokenCacheState[Self.token]?.ready, true, "the replaced table is read after a reopen")
        XCTAssertEqual(reopened.tokenCacheState[Self.token]?.count, Self.pathogenic.count, "after a reopen")
        try checkChipRows(reopened, "older, after the warm and a reopen")
    }

    // MARK: - Helpers

    /// The chip's filter, as the drawer applies it with the chip on, through the row query, the count and the export.
    private func checkChipRows(_ database: VariantDatabase, _ label: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let keys = Set(database.infoKeys().map(\.key))
        let chip = SmartToken.clinvarPathogenic.filterEffects(infoKeys: keys).flatMap { effect -> [VariantDatabase.InfoFilter] in
            if case .infoFilters(let filters) = effect { return filters }
            return []
        }
        XCTAssertEqual(chip.map(\.key), ["CLNSIG"], "\(label): the chip's key", file: file, line: line)
        XCTAssertEqual(positions(database, chip, tokens: [Self.token]), Self.pathogenic, "\(label): the chip's rows", file: file, line: line)
        XCTAssertEqual(
            database.queryCountForTable(infoFilters: chip, activeTokens: [Self.token]), Self.pathogenic.count,
            "\(label): the chip's count query", file: file, line: line)
        let exported = try database.queryForTableExport(infoFilters: chip, activeTokens: [Self.token], limit: Int.max)
        XCTAssertEqual(exported.map { $0.position + 1 }.sorted(), Self.pathogenic, "\(label): a filtered export", file: file, line: line)
    }

    private func positions(_ database: VariantDatabase, _ filters: [VariantDatabase.InfoFilter], tokens: Set<String>) -> [Int] {
        database.queryForTable(infoFilters: filters, activeTokens: tokens).map { $0.position + 1 }.sorted()
    }

    private func importDatabase(name: String) throws -> URL {
        let vcfURL = directory.appendingPathComponent("\(name).vcf")
        try Self.vcf.write(to: vcfURL, atomically: true, encoding: .utf8)
        let dbURL = directory.appendingPathComponent("\(name).db")
        _ = try VariantDatabase.createFromVCF(vcfURL: vcfURL, outputURL: dbURL)
        return dbURL
    }

    /// The viewer's open of a bundle in `directory` whose one variant track is the database given.
    private func openIndex(databaseURL: URL) -> AnnotationSearchIndex {
        let index = AnnotationSearchIndex()
        let track = VariantTrackInfo(
            id: "track", name: "track", path: "track.bcf", indexPath: "track.bcf.csi",
            databasePath: databaseURL.lastPathComponent
        )
        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "One track",
            identifier: "test.clv.clinvar-conflicting",
            source: SourceInfo(organism: "Test", assembly: "test"),
            genome: GenomeInfo(path: "seq.fa.gz", indexPath: "seq.fa.gz.fai", totalLength: 1_000, chromosomes: []),
            variants: [track]
        )
        index.buildIndex(bundle: ReferenceBundle(url: directory, manifest: manifest), chromosomes: [])
        return index
    }

    private func makeDrawer(index: AnnotationSearchIndex) -> AnnotationTableDrawerView {
        let drawer = AnnotationTableDrawerView(frame: NSRect(x: 0, y: 0, width: 800, height: 200))
        drawer.setSearchIndex(index)
        return drawer
    }

    private func execute(_ dbURL: URL, _ sql: String) throws {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        guard sqlite3_open_v2(dbURL.path, &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            throw NSError(domain: "VariantClinvarConflictingTests", code: 1, userInfo: [NSLocalizedDescriptionKey: sql])
        }
        XCTAssertEqual(sqlite3_exec(handle, sql, nil, nil, nil), SQLITE_OK, sql)
    }

    private func value(_ dbURL: URL, _ query: String) throws -> String? {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        guard sqlite3_open_v2(dbURL.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            throw NSError(domain: "VariantClinvarConflictingTests", code: 2, userInfo: [NSLocalizedDescriptionKey: query])
        }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(handle, query, -1, &statement, nil) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW,
              let text = sqlite3_column_text(statement, 0) else { return nil }
        return String(cString: text)
    }
}
