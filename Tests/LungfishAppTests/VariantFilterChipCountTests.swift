// VariantFilterChipCountTests.swift - Lane X3-3, rows HIGH-IMPACT-NO-WARM-CALLER (with VARIANT-HIGH-IMPACT-CHIP-OLD-DB)
// and VARIANT-CALLED-TRACK-NO-CHIP-COUNTS
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Two faults leave a filter chip of a variant track without its count while the filter itself finds the right rows.
//
// - HIGH-IMPACT-NO-WARM-CALLER (tsv:134, and tsv:461's chip). `warmHighImpactCache` and `warmSmartTokenCaches` have no
//   caller in Sources, so a database that an earlier release built keeps its filter tables unready for good. A database
//   stamped `member`, a database with an `Impact` key and no `_high_impact`, and a called track that lacks `_tok_dp10`
//   all read `variant_info` and show no chip count. This row stays open (X3-3 fix round 3): a warm at the viewer's
//   open held a read on the file that made a display-name save fail, so the open builds no table and takes no lock.
// - VARIANT-CALLED-TRACK-NO-CHIP-COUNTS (tsv:370). A called track is imported with the ultra-low-memory profile and its
//   INFO is materialized afterwards (`VariantDatabase+Import.swift`, `materializeVariantInfo`). The import ran with
//   `skipVariantInfo`, so it built no `_tok_dp10`, `_tok_rare`, `_tok_clinvar` or `_high_impact`, and the materialization
//   built none either. It builds them as the VCF import does.
//
// Fixture. DP 20, 5, 30, 8 (two at or above 10), AF 0.001, 0.2, 0.005, 0.4 (two below 0.01), CLNSIG Pathogenic, Benign,
// Likely_pathogenic, Benign (two pathogenic), and the key `Impact` in mixed case with HIGH, LOW, HIGH, MODERATE.

import XCTest
import SQLite3
import LungfishTestSupport
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishApp
@testable import LungfishOperations
import LungfishWorkflow

@MainActor
final class VariantFilterChipCountTests: XCTestCase {

    private nonisolated(unsafe) var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("variant-filter-chip-count-\(UUID().uuidString)", isDirectory: true)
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
        ##INFO=<ID=DP,Number=1,Type=Integer,Description="Depth">
        ##INFO=<ID=AF,Number=1,Type=Float,Description="Allele frequency">
        ##INFO=<ID=CLNSIG,Number=1,Type=String,Description="ClinVar significance">
        ##INFO=<ID=Impact,Number=1,Type=String,Description="Impact of the variant">
        #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO
        chr1\t100\trs100\tA\tG\t40\tPASS\tDP=20;AF=0.001;CLNSIG=Pathogenic;Impact=HIGH
        chr1\t200\trs200\tC\tT\t40\tPASS\tDP=5;AF=0.2;CLNSIG=Benign;Impact=LOW
        chr1\t300\trs300\tG\tA\t40\tPASS\tDP=30;AF=0.005;CLNSIG=Likely_pathogenic;Impact=HIGH
        chr1\t400\trs400\tT\tC\t40\tPASS\tDP=8;AF=0.4;CLNSIG=Benign;Impact=MODERATE

        """

    /// The chips that read a token table, each with the count the fixture gives it.
    private static let chipCounts: [(token: SmartToken, count: Int)] = [
        (.depthGE10, 2), (.rareVariant, 2), (.clinvarPathogenic, 2), (.highImpact, 2),
    ]

    private static let olderTables = ["_tok_dp10", "_tok_rare", "_tok_clinvar", "_high_impact", "_tok_bio_hi"]

    // MARK: - VARIANT-CALLED-TRACK-NO-CHIP-COUNTS

    /// A called track holds the token tables a VCF import of the same file holds, so its chips count.
    func testACalledTrackBuildsTheTokenTablesAVCFImportBuilds() throws {
        let called = try VariantDatabase(url: try importDatabase(Self.vcf, name: "called", called: true))
        let imported = try VariantDatabase(url: try importDatabase(Self.vcf, name: "imported", called: false))
        for (token, count) in Self.chipCounts {
            XCTAssertEqual(imported.tokenCacheState[token.rawValue]?.count, count, "VCF import, \(token.rawValue)")
            XCTAssertEqual(called.tokenCacheState[token.rawValue]?.count, count, "called track, \(token.rawValue)")
        }
        XCTAssertEqual(
            called.tokenCacheState["highImpactBiological"]?.count, imported.tokenCacheState["highImpactBiological"]?.count,
            "called track, the biological High Impact table")
        XCTAssertEqual(
            Set(called.tokenCacheState.filter { $0.value.ready }.keys), Set(imported.tokenCacheState.filter { $0.value.ready }.keys),
            "the called track holds the same ready tables as the import")
    }

    /// The tables serve the same rows the filters found without them.
    func testTheTablesOfACalledTrackServeTheRowsTheFilterFound() throws {
        let called = try VariantDatabase(url: try importDatabase(Self.vcf, name: "called-rows", called: true))
        let depth = [VariantDatabase.InfoFilter(key: "DP", op: .gte, value: "10")]
        XCTAssertEqual(called.queryForTable(infoFilters: depth, activeTokens: ["depthGE10"]).map { $0.position + 1 }.sorted(), [100, 300])
    }

    func testTheChipsOfABundleWithACalledTrackShowTheirCounts() throws {
        let dbURL = try importDatabase(Self.vcf, name: "called-chips", called: true)
        let drawer = makeDrawer(index: openIndex(databaseURL: dbURL))
        for (token, count) in Self.chipCounts {
            XCTAssertEqual(drawer.smartTokenCounts[token.rawValue], count, "the \(token.label) chip of a called track")
        }
    }

    // MARK: - X3-3 review B1, a typed filter on a chip's key

    /// A chip's table serves only the chip's own filter. A filter typed, or set on a column, on the same key still
    /// applies, so the query finds the same rows before and after the table exists, on a called track and on an older
    /// database.
    func testATypedFilterOnAChipKeyStillAppliesWhenTheTableIsReady() throws {
        typealias Filter = VariantDatabase.InfoFilter
        let cases: [(token: String, filters: [Filter])] = [
            ("depthGE10", [Filter(key: "DP", op: .gte, value: "10"), Filter(key: "DP", op: .gte, value: "25")]),
            ("rareVariant", [Filter(key: "AF", op: .lt, value: "0.01"), Filter(key: "AF", op: .gte, value: "0.005")]),
            ("clinvarPathogenic", [Filter(key: "CLNSIG", op: .like, value: "athogenic"), Filter(key: "CLNSIG", op: .like, value: "Likely")]),
        ]
        for called in [true, false] {
            let dbURL = try importDatabase(Self.vcf, name: "typed-\(called)", called: called)
            for table in Self.olderTables { try execute(dbURL, "DROP TABLE IF EXISTS \(table)") }
            let cold = try VariantDatabase(url: dbURL)
            let warm = try VariantDatabase(url: dbURL, readWrite: true)
            warm.warmSmartTokenCaches(availableInfoKeys: Set(warm.infoKeys().map(\.key)))
            for (token, filters) in cases {
                XCTAssertNotEqual(cold.tokenCacheState[token]?.ready, true, "called \(called), \(token): no table before the warm")
                XCTAssertEqual(warm.tokenCacheState[token]?.ready, true, "called \(called), \(token): the table after the warm")
                for database in [cold, warm] {
                    let rows = database.queryForTable(infoFilters: filters, activeTokens: [token])
                    XCTAssertEqual(rows.map { $0.position + 1 }.sorted(), [300], "called \(called), \(token), the typed filter applies")
                }
            }
        }
    }

    /// `_high_impact` holds the variants of every impact key the file stores. A typed filter on one of two impact keys is
    /// narrower than the chip, so it still applies.
    func testATypedFilterOnOneOfTwoImpactKeysStillAppliesWhenTheHighImpactTableIsReady() throws {
        let vcf = """
            ##fileformat=VCFv4.2
            ##contig=<ID=chr1,length=1000>
            ##INFO=<ID=ANN_IMPACT,Number=1,Type=String,Description="ANN impact">
            ##INFO=<ID=CSQ_IMPACT,Number=1,Type=String,Description="CSQ impact">
            #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO
            chr1\t100\trs100\tA\tG\t40\tPASS\tANN_IMPACT=HIGH;CSQ_IMPACT=LOW
            chr1\t200\trs200\tC\tT\t40\tPASS\tANN_IMPACT=LOW;CSQ_IMPACT=HIGH

            """
        let database = try VariantDatabase(url: try importDatabase(vcf, name: "two-impact-keys", called: false))
        XCTAssertEqual(database.tokenCacheState["highImpact"]?.ready, true, "the import built _high_impact")
        let chip = VariantDatabase.InfoFilter(key: "ANN_IMPACT", op: .eq, value: "HIGH", alsoKeys: ["CSQ_IMPACT"])
        let typed = VariantDatabase.InfoFilter(key: "ANN_IMPACT", op: .eq, value: "HIGH")
        let positions = { (filters: [VariantDatabase.InfoFilter]) in
            database.queryForTable(infoFilters: filters, activeTokens: ["highImpact"]).map { $0.position + 1 }.sorted()
        }
        XCTAssertEqual(positions([chip]), [100, 200], "the chip alone finds HIGH in either key")
        XCTAssertEqual(positions([chip, typed]), [100], "the typed ANN_IMPACT filter still applies")
    }

    // MARK: - X3-3 re-review B1, a typed filter on a second AF or ClinVar key

    private static let twoKeyVCF = """
        ##fileformat=VCFv4.2
        ##contig=<ID=chr1,length=1000>
        ##INFO=<ID=AF,Number=1,Type=Float,Description="Allele frequency in the cohort">
        ##INFO=<ID=gnomAD_AF,Number=1,Type=Float,Description="Allele frequency in gnomAD">
        ##INFO=<ID=CLNSIG,Number=1,Type=String,Description="ClinVar significance">
        ##INFO=<ID=CLNDN,Number=1,Type=String,Description="ClinVar disease name">
        #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO
        chr1\t100\trs100\tA\tG\t40\tPASS\tAF=0.001;gnomAD_AF=0.5;CLNSIG=Pathogenic;CLNDN=not_provided
        chr1\t200\trs200\tC\tT\t40\tPASS\tAF=0.001;gnomAD_AF=0.001;CLNSIG=Pathogenic;CLNDN=Pathogenic_disorder
        chr1\t300\trs300\tG\tA\t40\tPASS\tAF=0.5;gnomAD_AF=0.001;CLNSIG=Benign;CLNDN=Pathogenic_disorder

        """

    /// The Rare chip's table holds one AF key, the first the file declares in a fixed order, here `AF`. A typed filter on
    /// a second AF key ("rare in gnomAD too") still applies, and so does one on a second ClinVar key. That holds on a
    /// current import, on a called track, and on an older database before and after a warm.
    func testTheRareChipWithATypedGnomADFilterKeepsOnlyRowsThatPassBoth() throws {
        typealias Filter = VariantDatabase.InfoFilter
        let keys: Set<String> = ["AF", "gnomAD_AF", "CLNSIG", "CLNDN"]
        func chipFilters(_ token: SmartToken) -> [Filter] {
            token.filterEffects(infoKeys: keys).flatMap { effect -> [Filter] in
                if case .infoFilters(let filters) = effect { return filters }
                return []
            }
        }
        let rareChip = chipFilters(.rareVariant)
        let clinvarChip = chipFilters(.clinvarPathogenic)
        XCTAssertEqual(rareChip.map(\.key), ["AF"], "the Rare chip takes the first AF key in its fixed order")
        XCTAssertEqual(clinvarChip.map(\.key), ["CLNSIG"], "the ClinVar chip takes the first ClinVar key in its fixed order")
        let cases: [(token: String, chip: [Filter], typed: Filter)] = [
            ("rareVariant", rareChip, Filter(key: "gnomAD_AF", op: .lt, value: "0.01")),
            ("clinvarPathogenic", clinvarChip, Filter(key: "CLNDN", op: .like, value: "athogenic")),
        ]
        func check(_ database: VariantDatabase, ready: Bool, _ label: String) {
            for (token, chip, typed) in cases {
                XCTAssertEqual(database.tokenCacheState[token]?.ready == true, ready, "\(label), \(token): the table")
                let rows = { (filters: [Filter], tokens: Set<String>) in
                    database.queryForTable(infoFilters: filters, activeTokens: tokens).map { $0.position + 1 }.sorted()
                }
                XCTAssertEqual(rows(chip, [token]), [100, 200], "\(label), \(token): the chip alone")
                XCTAssertEqual(rows(chip + [typed], [token]), [200], "\(label), \(token): the chip and the typed \(typed.key) filter")
                XCTAssertEqual(rows(chip + [typed], []), [200], "\(label), \(token): the same filters with no table")
            }
        }
        for called in [false, true] {
            let dbURL = try importDatabase(Self.twoKeyVCF, name: "two-keys-\(called)", called: called)
            check(try VariantDatabase(url: dbURL), ready: true, "called \(called), as imported")
            for table in Self.olderTables { try execute(dbURL, "DROP TABLE IF EXISTS \(table)") }
            check(try VariantDatabase(url: dbURL), ready: false, "called \(called), older, before the warm")
            let warm = try VariantDatabase(url: dbURL, readWrite: true)
            warm.warmSmartTokenCaches(availableInfoKeys: Set(warm.infoKeys().map(\.key)))
            check(warm, ready: true, "called \(called), older, after the warm")
        }
    }

    // MARK: - X3-3 review B2, an open writes nothing

    /// A database that holds every table it needs is not written. A file with no impact key gets no empty `_high_impact`
    /// and no stamp from the open, so its bytes, and the digest a record keeps of it, stay as they were.
    func testOpeningACompleteDatabaseLeavesItsFileAsItWas() throws {
        let noImpact = Self.vcf.replacingOccurrences(of: "Impact", with: "Note")
        let dbURL = try importDatabase(noImpact, name: "complete", called: false)
        let before = try Data(contentsOf: dbURL)
        _ = openIndex(databaseURL: dbURL)
        XCTAssertEqual(try Data(contentsOf: dbURL), before, "the open wrote nothing into a database that was complete")
    }

    // MARK: - X3-3 fix round 3, an open takes no lock and writes nothing

    private static let sampleVCF = """
        ##fileformat=VCFv4.2
        ##contig=<ID=chr1,length=1000>
        ##INFO=<ID=DP,Number=1,Type=Integer,Description="Depth">
        ##INFO=<ID=AF,Number=1,Type=Float,Description="Allele frequency">
        ##INFO=<ID=CLNSIG,Number=1,Type=String,Description="ClinVar significance">
        ##INFO=<ID=Impact,Number=1,Type=String,Description="Impact of the variant">
        ##FORMAT=<ID=GT,Number=1,Type=String,Description="Genotype">
        #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\tFORMAT\tS1
        chr1\t100\trs100\tA\tG\t40\tPASS\tDP=20;AF=0.001;CLNSIG=Pathogenic;Impact=HIGH\tGT\t0/1
        chr1\t200\trs200\tC\tT\t40\tPASS\tDP=5;AF=0.2;CLNSIG=Benign;Impact=LOW\tGT\t0/1

        """

    /// Opening a bundle starts no task that takes a lock on a variant database and writes nothing into it (X3-3 fix
    /// round 3). The file is an older one with none of the filter tables, the case the removed open-time warm built
    /// them for. Right after the open, another connection takes the file's exclusive lock at once, and a display-name
    /// save made as the drawer makes it is kept.
    func testAnOpenTakesNoLockSoADisplayNameSaveRightAfterItIsKept() throws {
        let dbURL = try importDatabase(Self.sampleVCF, name: "open-then-save", called: false)
        for table in Self.olderTables { try execute(dbURL, "DROP TABLE IF EXISTS \(table)") }
        try execute(dbURL, "DELETE FROM db_metadata WHERE key = 'high_impact_match'")
        let before = try Data(contentsOf: dbURL)
        let index = openIndex(databaseURL: dbURL)
        let drawer = makeDrawer(index: index)
        let viewer = try XCTUnwrap(index.variantDatabaseHandles.first?.db)

        XCTAssertEqual(try Data(contentsOf: dbURL), before, "the open wrote nothing into the database")
        var other: OpaquePointer?
        defer { sqlite3_close(other) }
        XCTAssertEqual(sqlite3_open_v2(dbURL.path, &other, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        XCTAssertEqual(
            sqlite3_exec(other, "BEGIN EXCLUSIVE", nil, nil, nil), SQLITE_OK, "no connection holds a lock on the file after the open")
        sqlite3_exec(other, "ROLLBACK", nil, nil, nil)

        let saver = try VariantDatabase(url: viewer.databaseURL, readWrite: true)
        try saver.setDisplayName(forSample: "S1", displayName: "Patient one")
        XCTAssertEqual(
            try value(dbURL, "SELECT display_name FROM samples WHERE name = 'S1'"), "Patient one", "the save right after the open was kept")
        XCTAssertNotEqual(viewer.tokenCacheState["depthGE10"]?.ready, true, "the open built no DP >= 10 table")
        XCTAssertFalse(viewer.highImpactCacheReady, "the open built no High Impact table")
        XCTAssertNil(drawer.smartTokenCounts[SmartToken.depthGE10.rawValue], "the DP >= 10 chip of the older file shows no count")
    }

    // MARK: - VARIANT-DISPLAY-NAME-SAVE-LOST-BUSY

    /// In the file's rollback-journal mode a read on another connection blocks a writer's commit. A display-name save
    /// made during such a read waits for it to end and is kept, within the save's 1 s wait. The read here is on a
    /// read-only connection in this process, as the viewer's and the drawer's reads are. macOS's SQLite then fails the
    /// save's lock at once with SQLITE_IOERR_LOCK (errno EBADF), not SQLITE_BUSY, so a busy timeout alone does not wait.
    /// Restored from `b5c2f84a5` with its 0.5 s release. The probe release of `c995691cf` read on a read-only
    /// connection too, so it never saw the save wait.
    func testADisplayNameSaveMadeWhileABuildReadsTheFileIsKept() throws {
        let vcf = """
            ##fileformat=VCFv4.2
            ##contig=<ID=chr1,length=1000>
            ##INFO=<ID=DP,Number=1,Type=Integer,Description="Depth">
            ##FORMAT=<ID=GT,Number=1,Type=String,Description="Genotype">
            #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\tFORMAT\tS1
            chr1\t100\trs100\tA\tG\t40\tPASS\tDP=20\tGT\t0/1

            """
        let dbURL = try importDatabase(vcf, name: "display-name", called: false)
        var reader: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(dbURL.path, &reader, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(reader, "BEGIN; SELECT COUNT(*) FROM variants;", nil, nil, nil), SQLITE_OK)
        nonisolated(unsafe) let heldReader = reader
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
            sqlite3_exec(heldReader, "COMMIT", nil, nil, nil)
            sqlite3_close(heldReader)
        }
        let database = try VariantDatabase(url: dbURL, readWrite: true)
        try database.setDisplayName(forSample: "S1", displayName: "Patient one")
        XCTAssertEqual(
            try value(dbURL, "SELECT display_name FROM samples WHERE name = 'S1'"), "Patient one",
            "the save waited for the read to end and was kept")
    }

    /// The drawer's inline sample metadata edit writes through `updateSampleMetadata`. Made during a read on a
    /// read-only connection in this process, it fails the same way a display-name save did, so it too waits for the
    /// read to end, within 1 s, and is kept (SV1 row 3).
    func testASampleMetadataEditMadeWhileABuildReadsTheFileIsKept() throws {
        let dbURL = try importDatabase(Self.sampleVCF, name: "metadata-edit", called: false)
        var reader: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(dbURL.path, &reader, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(reader, "BEGIN; SELECT COUNT(*) FROM variants;", nil, nil, nil), SQLITE_OK)
        nonisolated(unsafe) let heldReader = reader
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
            sqlite3_exec(heldReader, "COMMIT", nil, nil, nil)
            sqlite3_close(heldReader)
        }
        let database = try VariantDatabase(url: dbURL, readWrite: true)
        try database.updateSampleMetadata(name: "S1", metadata: ["cohort": "case"])
        XCTAssertEqual(
            try VariantDatabase(url: dbURL).sampleMetadata(name: "S1")["cohort"], "case",
            "the edit waited for the read to end and was kept")
    }

    // MARK: - Helpers

    /// A database imported as a VCF import does, or as a called track is: the ultra-low-memory profile and then the
    /// INFO materialization (`ImportCommand+VCFModes.swift`, `VCFBundleVariantImport.swift`).
    private func importDatabase(_ vcf: String, name: String, called: Bool) throws -> URL {
        let vcfURL = directory.appendingPathComponent("\(name).vcf")
        try vcf.write(to: vcfURL, atomically: true, encoding: .utf8)
        let dbURL = directory.appendingPathComponent("\(name).db")
        if called {
            _ = try VariantDatabase.createFromVCF(
                vcfURL: vcfURL, outputURL: dbURL, parseGenotypes: false, sourceFile: nil,
                progressHandler: nil, shouldCancel: nil, importProfile: .ultraLowMemory
            )
            _ = try VariantDatabase.materializeVariantInfo(existingDBURL: dbURL)
        } else {
            _ = try VariantDatabase.createFromVCF(vcfURL: vcfURL, outputURL: dbURL)
        }
        return dbURL
    }

    /// The viewer's open of a bundle in `directory` whose one variant track is the database given.
    private func openIndex(databaseURL: URL, into index: AnnotationSearchIndex = AnnotationSearchIndex()) -> AnnotationSearchIndex {
        let track = VariantTrackInfo(
            id: "track", name: "track", path: "track.bcf", indexPath: "track.bcf.csi",
            databasePath: databaseURL.lastPathComponent
        )
        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "One track",
            identifier: "test.x3-3.chip-counts",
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
            throw NSError(domain: "VariantFilterChipCountTests", code: 1, userInfo: [NSLocalizedDescriptionKey: sql])
        }
        XCTAssertEqual(sqlite3_exec(handle, sql, nil, nil, nil), SQLITE_OK, sql)
    }

    private func value(_ dbURL: URL, _ query: String) throws -> String? {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        guard sqlite3_open_v2(dbURL.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            throw NSError(domain: "VariantFilterChipCountTests", code: 2, userInfo: [NSLocalizedDescriptionKey: query])
        }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(handle, query, -1, &statement, nil) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW,
              let text = sqlite3_column_text(statement, 0) else { return nil }
        return String(cString: text)
    }
}
