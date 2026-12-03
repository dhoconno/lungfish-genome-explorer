// VariantFilterProbeVTests.swift - Probe V rows HIGH-IMPACT-NEQ-ANYKEY, GENEINFO-WHOLE-VALUE, VARIANT-FILTER-EDGE-KEYS 3
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Probe V (backlog-zero 2026-11-29). Three rows of the BIO-c ruling (SCR2 rulings/BIO-c.md, lane L1):
// - HIGH-IMPACT-NEQ-ANYKEY (S1?). Over the gene alias, `!=` is the complement of `=` on the same keys. A ClinVar
//   `GENEINFO=BRCA1:672` beside a SnpEff gene of BRCA1 must leave `gene!=BRCA1`. Red at the base, where GENEINFO's
//   whole value `BRCA1:672` differs from `BRCA1`, so the EXISTS of `VariantDatabase+InfoFilterKinds.swift:42-45` holds
//   and every BRCA1 record is listed by `gene=BRCA1` and by `gene!=BRCA1`.
// - GENEINFO-WHOLE-VALUE (S2?). GENEINFO is a `|`-joined list of `SYMBOL:GeneID`, so the alias compares each entry's
//   symbol. Red at the base, where a file whose only gene key is GENEINFO counts 0 for `gene=BRCA1`
//   (`VariantDatabase+Query.swift:239`).
// - VARIANT-FILTER-EDGE-KEYS part 3 (S1?). A chip shows a count only for a token that is ready in every variant track.
//   Red at the base, where `loadSmartTokenCounts` (`AnnotationTableDrawerView+Columns.swift:935-936`) sums the ready
//   tracks alone, so the DP >= 10 chip counts one track while the filter it applies finds the rows of both.
//
// Fixture of the two gene rows: v1 GENEINFO=BRCA1:672, v2 GENEINFO=BRCA1:672|NBR2:10230, v3 GENEINFO=TP53:7157, the
// form ClinVar's VCF writes. With ANN, SnpEff names BRCA1 on v1 and v2 and TP53 on v3.

import XCTest
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishApp
@testable import LungfishOperations

@MainActor
final class VariantFilterProbeVTests: XCTestCase {

    private nonisolated(unsafe) var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("variant-filter-probe-v-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        super.tearDown()
    }

    // MARK: - Fixtures

    private static let geneInfoHeader = "##INFO=<ID=GENEINFO,Number=1,Type=String,Description=\"Gene(s) for the variant "
        + "reported as gene symbol:gene id. The gene symbol and id are delimited by a colon (:) and each pair is "
        + "delimited by a vertical bar (|)\">"

    private static let annHeader = "##INFO=<ID=ANN,Number=.,Type=String,Description=\"Functional annotations: 'Allele | "
        + "Annotation | Annotation_Impact | Gene_Name | Gene_ID | Feature_Type | Feature_ID | Transcript_BioType | Rank | "
        + "HGVS.c | HGVS.p | cDNA.pos / cDNA.length | CDS.pos / CDS.length | AA.pos / AA.length | Distance | "
        + "ERRORS / WARNINGS / INFO' \">"

    private static let records: [(pos: Int, geneInfo: String, annGene: String)] = [
        (100, "BRCA1:672", "BRCA1"),
        (200, "BRCA1:672|NBR2:10230", "BRCA1"),
        (300, "TP53:7157", "TP53"),
    ]

    private static func geneVCF(withANN: Bool) -> String {
        var lines = ["##fileformat=VCFv4.2", "##contig=<ID=chr17,length=100000>", geneInfoHeader]
        if withANN { lines.append(annHeader) }
        lines.append("#CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO")
        for record in records {
            var info = "GENEINFO=\(record.geneInfo)"
            if withANN {
                info += ";ANN=T|missense_variant|MODERATE|\(record.annGene)|ENSG\(record.pos)|transcript|ENST\(record.pos)"
                    + "|protein_coding|1/2|c.\(record.pos)A>T|p.Lys1Met|1/100|1/90|1/30||"
            }
            lines.append("chr17\t\(record.pos)\tv\(record.pos)\tA\tT\t50\tPASS\t\(info)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - HIGH-IMPACT-NEQ-ANYKEY

    func testGeneNotEqualDropsARecordThatAnyGeneKeyNamesTheGene() throws {
        let database = try VariantDatabase(url: try importDatabase(Self.geneVCF(withANN: true), name: "geneinfo-ann"))
        let keys = database.infoKeys().map(\.key)
        XCTAssertTrue(keys.contains("GENEINFO") && keys.contains("ANN_Gene"), "the alias reads GENEINFO and ANN_Gene: \(keys)")

        XCTAssertEqual(typedPositions("gene=BRCA1", in: database), [100, 200], "SnpEff names BRCA1 on v1 and v2")
        XCTAssertEqual(
            typedPositions("gene!=BRCA1", in: database), [300],
            "gene!=BRCA1 is the complement of gene=BRCA1, so it keeps v3 alone and lists no BRCA1 record"
        )
        // V2 guard: GENEINFO TP53:7157 beside ANN TP53 leaves gene!=TP53 too.
        XCTAssertEqual(typedPositions("gene!=TP53", in: database), [100, 200], "gene!=TP53 lists no TP53 record")
    }

    // MARK: - GENEINFO-WHOLE-VALUE

    func testGeneInfoAloneIsComparedByTheSymbolOfEachEntry() throws {
        let database = try VariantDatabase(url: try importDatabase(Self.geneVCF(withANN: false), name: "geneinfo-only"))
        XCTAssertEqual(typedPositions("gene=BRCA1", in: database), [100, 200], "GENEINFO names BRCA1 on v1 and v2")
        XCTAssertEqual(typedPositions("gene=NBR2", in: database), [200], "the second entry of v2 is NBR2")
        XCTAssertEqual(typedPositions("gene!=BRCA1", in: database), [300], "gene!=BRCA1 keeps v3 alone")
        // V2 guards: the ruling's `gene!=NBR2` drops v2, and a gene ID is no symbol.
        XCTAssertEqual(typedPositions("gene!=NBR2", in: database), [100, 300], "gene!=NBR2 drops v2")
        XCTAssertEqual(typedPositions("gene=672", in: database), [], "672 is BRCA1's gene ID, not a symbol")
        // A key typed in full keeps the whole-value compare.
        XCTAssertEqual(typedPositions("GENEINFO=BRCA1:672", in: database), [100], "a typed full key compares the whole value")
    }

    // MARK: - VARIANT-FILTER-EDGE-KEYS part 3

    /// Track A is imported as the app imports a small VCF, so its DP >= 10 table is built at import. Track B is imported
    /// with the ultra-low-memory profile and then has its INFO materialized, as `ImportCommand+VCFModes.swift:86` does.
    /// The materialization builds the table too (VARIANT-CALLED-TRACK-NO-CHIP-COUNTS), so both tracks can count and the
    /// chip shows the rows of both, which is what the filter finds. Before that fix track B held DP in `variant_info`
    /// and no `_tok_dp10`, and the chip counted track A alone.
    func testAChipCountsOnlyWhenItsTokenIsReadyInEveryTrack() throws {
        let trackA = try importDatabase(Self.depthVCF(depths: [100: 20, 200: 20, 300: 5]), name: "track-a")
        let trackBVCF = directory.appendingPathComponent("track-b.vcf")
        try Self.depthVCF(depths: [400: 30, 500: 40, 600: 50]).write(to: trackBVCF, atomically: true, encoding: .utf8)
        let trackB = directory.appendingPathComponent("track-b.db")
        _ = try VariantDatabase.createFromVCF(
            vcfURL: trackBVCF, outputURL: trackB, parseGenotypes: false, sourceFile: nil,
            progressHandler: nil, shouldCancel: nil, importProfile: .ultraLowMemory
        )
        _ = try VariantDatabase.materializeVariantInfo(existingDBURL: trackB)

        let drawer = makeDrawer(trackDatabases: ["track-a": trackA, "track-b": trackB])
        let handles = try XCTUnwrap(drawer.searchIndex).variantDatabaseHandles
        XCTAssertEqual(handles.count, 2, "both tracks are open")
        let readiness = handles.map { $0.db.tokenCacheState["depthGE10"]?.ready == true }
        XCTAssertEqual(readiness, [true, true], "both tracks hold a DP >= 10 table, track B's built by the materialization")

        // What the chip applies, track by track, as the table queries each track.
        let depthFilter = [VariantDatabase.InfoFilter(key: "DP", op: .gte, value: "10")]
        let rowsPerTrack = handles.map { $0.db.queryForTable(infoFilters: depthFilter, activeTokens: ["depthGE10"]).count }
        XCTAssertEqual(rowsPerTrack, [2, 3], "the filter finds 2 rows in track A and 3 in track B")

        // The chip counts the rows of both tracks, never track A's 2 alone for the 5 rows the filter finds.
        let shown = drawer.smartTokenCounts[SmartToken.depthGE10.rawValue]
        XCTAssertEqual(shown, rowsPerTrack.reduce(0, +), "the DP >= 10 chip counts the rows the filter finds")
    }

    /// V2 round 2. A chip shows a count only for a token that every track can count, so a track that holds no DP key keeps
    /// the DP >= 10 chip blank whatever track A counts. The open builds no table, so the readiness of both tracks is the
    /// same at every moment of the open.
    func testAChipStaysBlankWhileATrackHoldsNoKeyForItsToken() throws {
        let trackA = try importDatabase(Self.depthVCF(depths: [100: 20, 200: 20, 300: 5]), name: "track-a-dp")
        let noDepthVCF = Self.depthVCF(depths: [400: 30])
            .replacingOccurrences(of: "DP=30", with: "NS=3")
            .replacingOccurrences(
                of: "##INFO=<ID=DP,Number=1,Type=Integer,Description=\"Total depth\">",
                with: "##INFO=<ID=NS,Number=1,Type=Integer,Description=\"Samples\">")
        let trackB = try importDatabase(noDepthVCF, name: "track-b-no-dp")

        let drawer = makeDrawer(trackDatabases: ["track-a": trackA, "track-b": trackB])
        let handles = try XCTUnwrap(drawer.searchIndex).variantDatabaseHandles
        XCTAssertEqual(
            handles.map { $0.db.tokenCacheState["depthGE10"]?.ready == true }, [true, false],
            "track A holds a DP >= 10 table and track B holds no DP key to build one from")
        XCTAssertNil(drawer.smartTokenCounts[SmartToken.depthGE10.rawValue], "the DP >= 10 chip shows no count while track B cannot count")
    }

    /// X3-3 final review B1. The Rare chip names one key from the union of every track's keys, here `AF`, and the table sends
    /// that filter to both tracks. Track B declares only `gnomAD_AF`, so its Rare table has to stand in for a filter on a key
    /// the file lacks. If the table keeps that filter instead, track B lists no rows while its chip counts two, and the chip
    /// reads more than the table shows.
    func testTheRareChipCountsTheRowsItShowsWhenTracksHoldDifferentAFKeys() throws {
        func afVCF(infoID: String, rows: [(pos: Int, ref: String, alt: String, value: String)]) -> String {
            var lines = [
                "##fileformat=VCFv4.2",
                "##contig=<ID=chr1,length=1000>",
                "##INFO=<ID=\(infoID),Number=A,Type=Float,Description=\"Allele frequency\">",
                "##FORMAT=<ID=GT,Number=1,Type=String,Description=\"Genotype\">",
                "#CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\tFORMAT\tS1",
            ]
            for row in rows {
                lines.append("chr1\t\(row.pos)\tv\(row.pos)\t\(row.ref)\t\(row.alt)\t40\tPASS\t\(infoID)=\(row.value)\tGT\t0/1")
            }
            return lines.joined(separator: "\n") + "\n"
        }
        let trackA = try importDatabase(
            afVCF(infoID: "AF", rows: [(100, "A", "G", "0.001"), (200, "C", "T", "0.5")]), name: "track-a-af"
        )
        let trackB = try importDatabase(
            afVCF(infoID: "gnomAD_AF", rows: [(300, "A", "G", "0.001"), (400, "C", "T", "0.002"), (500, "G", "A", "0.5")]),
            name: "track-b-gnomad-af"
        )

        let drawer = makeDrawer(trackDatabases: ["track-a": trackA, "track-b": trackB])
        let handles = try XCTUnwrap(drawer.searchIndex).variantDatabaseHandles
        let token = SmartToken.rareVariant.rawValue
        XCTAssertEqual(
            handles.map { $0.db.tokenCacheState[token]?.ready == true }, [true, true], "both tracks hold a Rare table"
        )
        let effects = SmartToken.rareVariant.filterEffects(infoKeys: ["AF", "gnomAD_AF"])
        XCTAssertEqual(effects.count, 1, "the chip names one filter")
        guard case .infoFilters(let chipFilters) = try XCTUnwrap(effects.first) else {
            return XCTFail("the Rare chip names an INFO filter")
        }
        XCTAssertEqual(chipFilters.map(\.key), ["AF"], "the chip's filter names AF, the first key of the union")

        // What the chip applies, track by track, as the table queries each track.
        let rows = handles.map {
            $0.db.queryForTable(
                infoFilters: [VariantDatabase.InfoFilter(key: "AF", op: .lt, value: "0.01")], activeTokens: [token]
            ).count
        }
        XCTAssertEqual(rows.sorted(), [1, 2], "track A lists its one rare AF row and track B its two rare gnomAD_AF rows")
        XCTAssertEqual(drawer.smartTokenCounts[token], rows.reduce(0, +), "the Rare chip counts the rows the table lists")
    }

    // MARK: - V2 round 2 (BIO and Codex reviews)

    /// BIO review B1. A filter typed with `;` between clauses reads the gene alias as the whitespace route does.
    func testSemicolonClausesReadTheGeneAliasToo() throws {
        let database = try VariantDatabase(url: try importDatabase(Self.geneVCF(withANN: false), name: "geneinfo-semicolon"))
        XCTAssertEqual(typedPositions("gene=BRCA1;", in: database), [100, 200], "gene=BRCA1; reads GENEINFO by entry")
        XCTAssertEqual(typedPositions("gene!=BRCA1;", in: database), [300], "gene!=BRCA1; keeps v3 alone")
        XCTAssertEqual(typedPositions("GENEINFO=BRCA1:672;", in: database), [100], "a typed full key keeps the whole value")
    }

    /// Codex review. A term that holds `|` spans two GENEINFO entries, so the alias compares it with the whole value
    /// alone and never across entries.
    func testAGeneTermThatHoldsABarIsComparedByTheWholeValueAlone() throws {
        let database = try VariantDatabase(url: try importDatabase(Self.geneVCF(withANN: false), name: "geneinfo-bar"))
        func positions(_ value: String) -> [Int] {
            let filter = VariantDatabase.InfoFilter(key: "GENEINFO", op: .eq, value: value, isGeneAlias: true)
            return database.queryForTable(infoFilters: [filter]).map(\.position).map { $0 + 1 }.sorted()
        }
        XCTAssertEqual(positions("BRCA1:672:|NBR2"), [], "no entry of v2 is BRCA1:672:|NBR2")
        XCTAssertEqual(positions("BRCA1:672|NBR2:10230"), [200], "the whole value of v2 still matches")
    }

    /// Codex review. Gene fields that disagree, a record with no gene field, a bare symbol, a full entry and case.
    /// u1 GENEINFO BRCA1:672 with ANN NBR2, u2 GENEINFO NBR2:10230 with ANN BRCA1, u3 a bare GENEINFO BRCA1, u4 DP
    /// alone, u5 GENEINFO TP53:7157 with ANN TP53.
    func testGeneNotEqualOverDisagreeingFieldsAndARecordWithNone() throws {
        let rows: [(pos: Int, info: String)] = [
            (100, "GENEINFO=BRCA1:672;ANN=" + Self.annEntry(gene: "NBR2", pos: 100)),
            (200, "GENEINFO=NBR2:10230;ANN=" + Self.annEntry(gene: "BRCA1", pos: 200)),
            (300, "GENEINFO=BRCA1"),
            (400, "DP=12"),
            (500, "GENEINFO=TP53:7157;ANN=" + Self.annEntry(gene: "TP53", pos: 500)),
        ]
        var lines = ["##fileformat=VCFv4.2", "##contig=<ID=chr17,length=100000>", Self.geneInfoHeader, Self.annHeader,
                     "##INFO=<ID=DP,Number=1,Type=Integer,Description=\"Total depth\">",
                     "#CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO"]
        lines += rows.map { "chr17\t\($0.pos)\tu\($0.pos)\tA\tT\t50\tPASS\t\($0.info)" }
        let database = try VariantDatabase(
            url: try importDatabase(lines.joined(separator: "\n") + "\n", name: "disagreeing-genes"))

        XCTAssertEqual(typedPositions("gene=BRCA1", in: database), [100, 200, 300], "GENEINFO on u1, ANN on u2, bare on u3")
        XCTAssertEqual(
            typedPositions("gene!=BRCA1", in: database), [500],
            "u1 and u2 leave, as one of their fields names BRCA1, and u4 has no gene field, so neither filter lists it"
        )
        XCTAssertEqual(typedPositions("gene!=NBR2", in: database), [300, 500], "ANN names NBR2 on u1, GENEINFO on u2")
        XCTAssertEqual(typedPositions("gene=BRCA1:672", in: database), [100], "a full entry matches its own record")
        XCTAssertEqual(typedPositions("gene=brca1", in: database), [], "a symbol compares in its own case")
    }

    private static func annEntry(gene: String, pos: Int) -> String {
        "T|missense_variant|MODERATE|\(gene)|ENSG\(pos)|transcript|ENST\(pos)|protein_coding|1/2|c.\(pos)A>T|p.Lys1Met"
            + "|1/100|1/90|1/30||"
    }

    private static func depthVCF(depths: [Int: Int]) -> String {
        var lines = [
            "##fileformat=VCFv4.2",
            "##contig=<ID=chr1,length=100000>",
            "##INFO=<ID=DP,Number=1,Type=Integer,Description=\"Total depth\">",
            "#CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO",
        ]
        for (pos, depth) in depths.sorted(by: { $0.key < $1.key }) {
            lines.append("chr1\t\(pos)\tv\(pos)\tA\tG\t50\tPASS\tDP=\(depth)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Helpers

    /// The positions the filter bar finds for `text` in `database`.
    private func typedPositions(_ text: String, in database: VariantDatabase) -> [Int] {
        let drawer = AnnotationTableDrawerView(frame: .zero)
        drawer.infoColumnKeys = database.infoKeys().map { (key: $0.key, type: $0.type, description: $0.description) }
        return database.queryForTable(infoFilters: drawer.parseVariantFilterText(text).infoFilters)
            .map(\.position).map { $0 + 1 }.sorted()
    }

    private func importDatabase(_ vcf: String, name: String) throws -> URL {
        let vcfURL = directory.appendingPathComponent("\(name).vcf")
        try vcf.write(to: vcfURL, atomically: true, encoding: .utf8)
        let dbURL = directory.appendingPathComponent("\(name).db")
        _ = try VariantDatabase.createFromVCF(vcfURL: vcfURL, outputURL: dbURL)
        return dbURL
    }

    /// A drawer over a bundle in `directory` whose variant tracks are the databases given, in track id order.
    private func makeDrawer(trackDatabases: [String: URL]) -> AnnotationTableDrawerView {
        let tracks = trackDatabases.keys.sorted().map { id in
            VariantTrackInfo(
                id: id, name: id, path: "\(id).bcf", indexPath: "\(id).bcf.csi",
                databasePath: trackDatabases[id]!.lastPathComponent
            )
        }
        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "Two tracks",
            identifier: "test.probe-v.two-tracks",
            source: SourceInfo(organism: "Test", assembly: "test"),
            genome: GenomeInfo(path: "seq.fa.gz", indexPath: "seq.fa.gz.fai", totalLength: 100_000, chromosomes: []),
            variants: tracks
        )
        let index = AnnotationSearchIndex()
        index.buildIndex(bundle: ReferenceBundle(url: directory, manifest: manifest), chromosomes: [])
        let drawer = AnnotationTableDrawerView(frame: NSRect(x: 0, y: 0, width: 800, height: 200))
        drawer.setSearchIndex(index)
        return drawer
    }
}
