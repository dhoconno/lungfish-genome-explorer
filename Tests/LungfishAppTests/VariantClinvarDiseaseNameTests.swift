// VariantClinvarDiseaseNameTests.swift - Lane CLINVAR, row VARIANT-CLINVAR-CLNDN-MATCH (BIO ruling 28b7a8b6b, item 4)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The ClinVar key list of the "ClinVar Path." chip ended in `CLNDN`, ClinVar's disease name. A VCF with `CLNDN` and no
// significance key (CLNSIG, ClinVar_SIG, clinvar_sig) thus got a `_tok_clinvar` table, a chip, a chip count, the
// Clinical profile and a "Rare Pathogenic" preset that matched `%athogenic%` against disease names. A name such as
// `Enteropathogenic_E._coli_infection` was counted as a pathogenic variant and `Cystic_fibrosis` was not. A disease
// name says nothing of a variant's significance, so a file with `CLNDN` alone has no ClinVar Pathogenic count. The chip
// is not offered and says why, the Clinical profile is not offered, and the preset finds no row. A database an earlier
// release built holds a stamped `_tok_clinvar` read from `CLNDN`, and an open no longer reads it.
//
// Fixture. Two PASS rows with AF 0.001. Row 100 has CLNDN Enteropathogenic_E._coli_infection, whose letters hold
// "pathogenic", and row 200 has CLNDN Cystic_fibrosis. The control file adds CLNSIG=Pathogenic to both rows, so it has
// two pathogenic variants, counted by reading the two INFO fields.

import XCTest
import SQLite3
import LungfishTestSupport
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishApp
@testable import LungfishOperations
import LungfishWorkflow

@MainActor
final class VariantClinvarDiseaseNameTests: XCTestCase {

    private nonisolated(unsafe) var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("variant-clinvar-disease-name-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        super.tearDown()
    }

    // MARK: - Fixtures

    private static let diseaseNameOnlyVCF = """
        ##fileformat=VCFv4.2
        ##contig=<ID=chr1,length=1000>
        ##INFO=<ID=AF,Number=1,Type=Float,Description="Allele frequency">
        ##INFO=<ID=CLNDN,Number=.,Type=String,Description="ClinVar's preferred disease name">
        #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO
        chr1\t100\trs100\tA\tG\t40\tPASS\tAF=0.001;CLNDN=Enteropathogenic_E._coli_infection
        chr1\t200\trs200\tC\tT\t40\tPASS\tAF=0.001;CLNDN=Cystic_fibrosis

        """

    private static let significanceVCF = """
        ##fileformat=VCFv4.2
        ##contig=<ID=chr1,length=1000>
        ##INFO=<ID=AF,Number=1,Type=Float,Description="Allele frequency">
        ##INFO=<ID=CLNSIG,Number=.,Type=String,Description="Aggregate germline classification for this single variant">
        ##INFO=<ID=CLNDN,Number=.,Type=String,Description="ClinVar's preferred disease name">
        #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO
        chr1\t100\trs100\tA\tG\t40\tPASS\tAF=0.001;CLNSIG=Pathogenic;CLNDN=Enteropathogenic_E._coli_infection
        chr1\t200\trs200\tC\tT\t40\tPASS\tAF=0.001;CLNSIG=Pathogenic;CLNDN=Cystic_fibrosis

        """

    private static let token = SmartToken.clinvarPathogenic.rawValue
    /// The rows that carry CLNSIG=Pathogenic in the control file.
    private static let significancePathogenic = [100, 200]
    /// The row whose disease name holds the letters "athogenic", which the old key list counted.
    private static let diseaseNameMatch = [100]
    /// The words the chip shows when the file names ClinVar diseases but has no significance.
    private static let diseaseNameOnlyReason =
        "This file names ClinVar diseases (CLNDN) but has no ClinVar significance (CLNSIG), "
        + "so no variant can be counted as pathogenic. Use a VCF annotated with CLNSIG."

    // MARK: - The import's table

    func testADiseaseNameAloneBuildsNoClinvarTable() throws {
        let dbURL = try importDatabase(Self.diseaseNameOnlyVCF, name: "disease-only")
        XCTAssertEqual(
            try value(dbURL, "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = '_tok_clinvar'"), "0",
            "the import builds no _tok_clinvar from disease names")
        let database = try VariantDatabase(url: dbURL)
        XCTAssertNil(database.tokenCacheState[Self.token], "no ClinVar Pathogenic count from disease names")
    }

    /// The control. The same rows with CLNSIG=Pathogenic count both, in the table, the chip, its count, the Clinical
    /// profile and the preset, after the import and after a reopen.
    func testTheSameRowsWithASignificanceCountAsBefore() throws {
        let dbURL = try importDatabase(Self.significanceVCF, name: "significance")
        let database = try VariantDatabase(url: dbURL)
        XCTAssertEqual(database.tokenCacheState[Self.token]?.ready, true, "a reopen reads the stamped table")
        XCTAssertEqual(database.tokenCacheState[Self.token]?.count, Self.significancePathogenic.count, "the table's count")
        let keys = Set(database.infoKeys().map(\.key))
        XCTAssertTrue(SmartToken.clinvarPathogenic.isAvailable(infoKeys: keys, variantTypes: ["SNV"], hasGenotypes: false))
        let chip = chipFilters(keys)
        XCTAssertEqual(chip.map(\.key), ["CLNSIG"], "the chip reads the significance key")
        XCTAssertEqual(positions(database, chip, tokens: [Self.token]), Self.significancePathogenic, "the chip with the table")
        XCTAssertEqual(positions(database, chip, tokens: []), Self.significancePathogenic, "the chip with no table")
        XCTAssertEqual(
            positions(database, FilterProfile.clinical.smartTokens.composeFilters(infoKeys: keys).infoFilters,
                      tokens: Set(FilterProfile.clinical.activeTokens)),
            Self.significancePathogenic, "the Clinical profile")

        let drawer = makeDrawer(index: openIndex(databaseURL: dbURL))
        XCTAssertEqual(drawer.smartTokenCounts[Self.token], Self.significancePathogenic.count, "the chip's count")
        XCTAssertEqual(positions(database, try presetFilters(drawer), tokens: []), Self.significancePathogenic, "the Rare Pathogenic preset")
    }

    // MARK: - The chip, its count, the Clinical profile and the preset

    func testTheChipIsNotOfferedOnADiseaseNameAloneAndSaysWhy() throws {
        let dbURL = try importDatabase(Self.diseaseNameOnlyVCF, name: "chip")
        let keys = Set(try VariantDatabase(url: dbURL).infoKeys().map(\.key))
        XCTAssertEqual(keys, ["AF", "CLNDN"], "the file's INFO keys")
        let chip = SmartToken.clinvarPathogenic
        XCTAssertFalse(chip.isAvailable(infoKeys: keys, variantTypes: ["SNV"], hasGenotypes: false), "the chip is not offered")
        XCTAssertEqual(
            chip.unavailabilityReason(infoKeys: keys, variantTypes: ["SNV"], hasGenotypes: false), Self.diseaseNameOnlyReason,
            "the chip's words")
        XCTAssertEqual(
            chip.unavailabilityReason(infoKeys: ["AF"], variantTypes: ["SNV"], hasGenotypes: false),
            "Requires ClinVar annotation (CLNSIG field not found)", "a file with no ClinVar key keeps its words")
        XCTAssertTrue(chipFilters(keys).isEmpty, "the chip writes no filter on a disease name")
        // The profile menu offers a built-in profile only when each of its chips is available
        // (AnnotationTableDrawerView+TableView.swift, rebuildProfileMenu).
        XCTAssertFalse(
            FilterProfile.clinical.smartTokens.allSatisfy {
                $0.isAvailable(infoKeys: keys, variantTypes: ["SNV"], hasGenotypes: false)
            }, "the Clinical profile is not offered")

        let drawer = makeDrawer(index: openIndex(databaseURL: dbURL))
        XCTAssertNil(drawer.smartTokenCounts[Self.token], "the chip has no count, never one read from disease names")
        XCTAssertEqual(drawer.makeSmartTokenChipButton(token: chip).title, "ClinVar Path.", "the chip's title")
    }

    /// The preset writes `CLNSIG~athogenic`, which the drawer resolved to `CLNDN` when the file had no CLNSIG. A filter
    /// typed on `CLNDN` itself still compares the disease name as typed.
    func testTheRarePathogenicPresetFindsNoRowFromADiseaseName() throws {
        let dbURL = try importDatabase(Self.diseaseNameOnlyVCF, name: "preset")
        let drawer = makeDrawer(index: openIndex(databaseURL: dbURL))
        for typed in ["CLNSIG", "clinvar", "clinvar_sig"] {
            XCTAssertNotEqual(drawer.resolveVariantInfoKey(typed), "CLNDN", "\(typed) never names the disease name")
        }
        let database = try VariantDatabase(url: dbURL)
        XCTAssertEqual(positions(database, try presetFilters(drawer), tokens: []), [], "the Rare Pathogenic preset")
        let typed = drawer.resolveVariantInfoFilter(VariantDatabase.InfoFilter(key: "CLNDN", op: .like, value: "athogenic"))
        XCTAssertEqual(positions(database, [typed], tokens: []), Self.diseaseNameMatch, "a filter typed on CLNDN")
    }

    // MARK: - A database an earlier release built

    /// An earlier release built `_tok_clinvar` from `CLNDN` for this file and stamped it with the current match. An open
    /// reads it no longer and writes nothing, so the chip has no count and the chip's filter, named from another track's
    /// CLNSIG, finds no row here. A writable warm drops the table.
    func testAnOlderDatabaseWhoseTableWasReadFromDiseaseNamesIsNotTrusted() throws {
        let dbURL = try importDatabase(Self.diseaseNameOnlyVCF, name: "older")
        try execute(dbURL, "DROP TABLE IF EXISTS _tok_clinvar")
        try execute(dbURL, """
            CREATE TABLE _tok_clinvar AS SELECT DISTINCT variant_id FROM variant_info WHERE key = 'CLNDN' \
            AND (value LIKE '%athogenic%' ESCAPE '\\' AND value NOT LIKE '%conflicting%')
            """)
        try execute(dbURL, "CREATE INDEX IF NOT EXISTS _idx__tok_clinvar ON _tok_clinvar(variant_id)")
        try execute(dbURL, "INSERT OR REPLACE INTO db_metadata VALUES ('clinvar_match', 'no-conflicting')")
        XCTAssertEqual(try value(dbURL, "SELECT COUNT(*) FROM _tok_clinvar"), "\(Self.diseaseNameMatch.count)", "the older table")

        // The read handles close before the warm takes its write.
        do {
            let before = try Data(contentsOf: dbURL)
            let older = try VariantDatabase(url: dbURL)
            XCTAssertNotEqual(older.tokenCacheState[Self.token]?.ready, true, "the open does not read the older table")
            let otherTrackChip = [VariantDatabase.InfoFilter(key: "CLNSIG", op: .like, value: "athogenic")]
            XCTAssertEqual(positions(older, otherTrackChip, tokens: [Self.token]), [], "the chip named from another track")
            XCTAssertEqual(older.queryCountForTable(infoFilters: otherTrackChip, activeTokens: [Self.token]), 0, "its count query")
            let drawer = makeDrawer(index: openIndex(databaseURL: dbURL))
            XCTAssertNil(drawer.smartTokenCounts[Self.token], "the chip has no count from the older table")
            XCTAssertEqual(try Data(contentsOf: dbURL), before, "the open wrote nothing")
        }

        let warm = try VariantDatabase(url: dbURL, readWrite: true)
        warm.warmSmartTokenCaches(availableInfoKeys: Set(warm.infoKeys().map(\.key)))
        XCTAssertNil(warm.tokenCacheState[Self.token], "the warm builds no table from disease names")
        XCTAssertEqual(
            try value(dbURL, "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = '_tok_clinvar'"), "0",
            "the warm dropped the older table")
        XCTAssertNil(try VariantDatabase(url: dbURL).tokenCacheState[Self.token], "after a reopen")
    }

    // MARK: - Helpers

    private func chipFilters(_ keys: Set<String>) -> [VariantDatabase.InfoFilter] {
        SmartToken.clinvarPathogenic.filterEffects(infoKeys: keys).flatMap { effect -> [VariantDatabase.InfoFilter] in
            if case .infoFilters(let filters) = effect { return filters }
            return []
        }
    }

    /// The "Rare Pathogenic" preset's rules as the drawer resolves their keys against the open track.
    private func presetFilters(_ drawer: AnnotationTableDrawerView) throws -> [VariantDatabase.InfoFilter] {
        let preset = try XCTUnwrap(QueryPreset.builtInPresets.first { $0.name == "Rare Pathogenic" })
        let filters = preset.rules.compactMap { $0.toFilterClause() }.compactMap(VariantDatabase.InfoFilter.parse)
        XCTAssertEqual(filters.map(\.key), ["AF", "CLNSIG"], "the preset's rules")
        return filters.map(drawer.resolveVariantInfoFilter)
    }

    private func positions(_ database: VariantDatabase, _ filters: [VariantDatabase.InfoFilter], tokens: Set<String>) -> [Int] {
        database.queryForTable(infoFilters: filters, activeTokens: tokens).map { $0.position + 1 }.sorted()
    }

    private func importDatabase(_ vcf: String, name: String) throws -> URL {
        let vcfURL = directory.appendingPathComponent("\(name).vcf")
        try vcf.write(to: vcfURL, atomically: true, encoding: .utf8)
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
            identifier: "test.clinvar.disease-name",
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
            throw NSError(domain: "VariantClinvarDiseaseNameTests", code: 1, userInfo: [NSLocalizedDescriptionKey: sql])
        }
        XCTAssertEqual(sqlite3_exec(handle, sql, nil, nil, nil), SQLITE_OK, sql)
    }

    private func value(_ dbURL: URL, _ query: String) throws -> String? {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        guard sqlite3_open_v2(dbURL.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            throw NSError(domain: "VariantClinvarDiseaseNameTests", code: 2, userInfo: [NSLocalizedDescriptionKey: query])
        }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(handle, query, -1, &statement, nil) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW,
              let text = sqlite3_column_text(statement, 0) else { return nil }
        return String(cString: text)
    }
}
