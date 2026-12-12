// VariantClinvarAndRawImpactS1Tests.swift - Lane VARS1, rows VARIANT-CLINVAR-JOINED-VALUE-LEFT-OUT (rank 3) and
// VARIANT-CALLED-HIGH-IMPACT-RAW-INFO (rank 4), ruling bio-s1-2026-12-11 BIO-RANKS sections 3 and 4
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Every expected number comes from bcftools 1.24 run directly on the same records, never from LGE.
//
// - ClinVar, a term of the value holds `athogenic` and does not start with `Conflicting`:
//   bcftools query -f '%POS\n' -i 'INFO/CLNSIG~"^[^&|,Cc][^&|,]*athogenic" || INFO/CLNSIG~"[&|,][^&|,Cc][^&|,]*athogenic"'
//   gives 100 for the one-record input and 100 200 300 400 500 600 900 for the nine values.
// - High impact, HIGH in an impact key's comma list:
//   bcftools query -f '%POS\n' -i 'INFO/IMPACT="HIGH"' gives 100 200 300,
//   bcftools +split-vep -a ANN -p ANN_ -d -f '%POS\n' -i 'ANN_Annotation_Impact="HIGH"' gives 500 and
//   bcftools +split-vep -a CSQ -p CSQ_ -d -f '%POS\n' -i 'CSQ_IMPACT="HIGH"' gives 700, so 100 200 300 500 700 for the
//   eight cases and 100 for the two-record input.
// - The eight cases in one `bcftools view -H -i` expression, the count both import profiles must give (lane VARSFIX, SF2):
//   bcftools view -H -i 'INFO/IMPACT="HIGH" || INFO/ANN ~ "^[^|]*[|][^|]*[|]HIGH[|]" || INFO/CSQ ~ "^[^|]*[|][^|]*[|]HIGH[|]"'
//   keeps 5 records, at 100 200 300 500 700.
// - CSQ in the header's own order, `Format: Consequence|IMPACT|Allele|SYMBOL`, two records:
//   bcftools view -H -i 'INFO/CSQ ~ "^[^|]*[|]HIGH[|]"' keeps 100, and
//   bcftools +split-vep -a CSQ -p CSQ_ -d -f '%POS %CSQ_IMPACT %CSQ_Allele\n' -i 'CSQ_IMPACT="HIGH"' prints `100 HIGH G`.
//   A read by the VEP template (IMPACT third) would keep 200.

import XCTest
import SQLite3
@testable import LungfishIO

final class VariantClinvarAndRawImpactS1Tests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("vars1-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let directory { try? FileManager.default.removeItem(at: directory) }
        try super.tearDownWithError()
    }

    // MARK: - Inputs

    static let clinvarValues = [
        "Pathogenic",
        "Pathogenic&Conflicting_classifications_of_pathogenicity",
        "Likely_pathogenic|Conflicting_interpretations_of_pathogenicity",
        "conflicting_interpretations_of_pathogenicity&pathogenic",
        "Pathogenic,Conflicting_classifications_of_pathogenicity",
        "Benign&Pathogenic",
        "Conflicting_classifications_of_pathogenicity",
        "Conflicting_classifications_of_pathogenicity|other",
        "Pathogenic|risk_factor",
    ]
    static let clinvarHeader = [
        "##INFO=<ID=CLNSIG,Number=.,Type=String,Description=\"Clinical significance\">",
    ]

    static let impactCases = [
        "IMPACT=HIGH",
        "IMPACT=HIGH,LOW",
        "IMPACT=LOW,HIGH",
        "IMPACT=LOW;OLD_CONSEQUENCE=stop_gained",
        "ANN=T|stop_gained|HIGH|G1|G1|transcript|T1|protein_coding|2/5",
        "ANN=T|missense_variant|MODERATE|G1|G1|transcript|T1|protein_coding|2/5",
        "CSQ=T|transcript_amplification|HIGH|G1",
        "DP=40;NOTE=stop_lost_in_ref_assembly",
    ]
    static let impactHeader = [
        "##INFO=<ID=IMPACT,Number=.,Type=String,Description=\"Impact\">",
        "##INFO=<ID=OLD_CONSEQUENCE,Number=1,Type=String,Description=\"Older consequence\">",
        "##INFO=<ID=DP,Number=1,Type=Integer,Description=\"Depth\">",
        "##INFO=<ID=NOTE,Number=1,Type=String,Description=\"Note\">",
        "##INFO=<ID=ANN,Number=.,Type=String,Description=\"Functional annotations: 'Allele | Annotation | "
            + "Annotation_Impact | Gene_Name | Gene_ID | Feature_Type | Feature_ID | Transcript_BioType | Rank'\">",
        "##INFO=<ID=CSQ,Number=.,Type=String,Description=\"Consequence annotations from Ensembl VEP. "
            + "Format: Allele|Consequence|IMPACT|SYMBOL\">",
    ]

    /// One record a value at positions 100, 200, ... as the bcftools inputs hold them.
    static func vcf(header: [String], infos: [String]) -> String {
        var lines = ["##fileformat=VCFv4.2", "##contig=<ID=chr1,length=10000>"] + header
        lines.append("#CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO")
        for (index, info) in infos.enumerated() {
            lines.append("chr1\t\((index + 1) * 100)\t.\tA\tG\t40\tPASS\t\(info)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Rank 3, VARIANT-CLINVAR-JOINED-VALUE-LEFT-OUT

    /// The smallest failing input: one record whose ClinVar value joins Pathogenic with a Conflicting term.
    func testAJoinedClinVarValueWithAPathogenicTermIsKept() throws {
        let url = try importDatabase(Self.vcf(header: Self.clinvarHeader, infos: ["CLNSIG=" + Self.clinvarValues[1]]), name: "clinvar-1")
        XCTAssertEqual(try tablePositions(url, "_tok_clinvar"), [100], "the ClinVar table")
        let db = try VariantDatabase(url: url)
        XCTAssertEqual(db.tokenCacheState["clinvarPathogenic"]?.count, 1, "the ClinVar chip's count")
    }

    /// The nine values of the ruling count as bcftools counts them, in the table, in the chip's filter and in a filter
    /// typed as the chip writes it.
    func testTheNineJoinedValuesCountAsBcftoolsCounts() throws {
        let infos = Self.clinvarValues.map { "CLNSIG=" + $0 }
        let url = try importDatabase(Self.vcf(header: Self.clinvarHeader, infos: infos), name: "clinvar-9")
        let expected = [100, 200, 300, 400, 500, 600, 900]
        XCTAssertEqual(try tablePositions(url, "_tok_clinvar"), expected, "the ClinVar table")
        let db = try VariantDatabase(url: url)
        let chip = [VariantDatabase.InfoFilter(key: "CLNSIG", op: .like, value: VariantDatabase.clinvarPathogenicValue)]
        XCTAssertEqual(db.queryForTable(infoFilters: chip, activeTokens: ["clinvarPathogenic"]).map { $0.position + 1 }.sorted(), expected,
                       "the chip's filter with its table")
        XCTAssertEqual(db.queryForTable(infoFilters: chip, activeTokens: []).map { $0.position + 1 }.sorted(), expected,
                       "the same filter read from variant_info")
    }

    /// Open question 9(b): the import stores a comma-joined `Number=.` CLNSIG as one row with the whole value, so a
    /// comma join reaches the per-value match just as `&` and `|` do.
    func testACommaJoinedClinVarValueIsStoredAsOneRow() throws {
        let infos = Self.clinvarValues.map { "CLNSIG=" + $0 }
        let url = try importDatabase(Self.vcf(header: Self.clinvarHeader, infos: infos), name: "clinvar-comma")
        let rows = try strings(url, """
            SELECT vi.value FROM variant_info vi JOIN variants v ON v.id = vi.variant_id
            WHERE v.position = 499 AND vi.key = 'CLNSIG'
            """)
        XCTAssertEqual(rows, ["Pathogenic,Conflicting_classifications_of_pathogenicity"])
    }

    /// A table built with the whole-value rule, stamped `no-conflicting`, is not read, so its count never shows.
    func testAClinVarTableBuiltWithTheWholeValueRuleIsNotRead() throws {
        let infos = Self.clinvarValues.map { "CLNSIG=" + $0 }
        let url = try importDatabase(Self.vcf(header: Self.clinvarHeader, infos: infos), name: "clinvar-older")
        try execute(url, "DELETE FROM _tok_clinvar WHERE variant_id IN (SELECT id FROM variants WHERE position IN (199, 299, 399, 499))")
        try execute(url, "INSERT OR REPLACE INTO db_metadata VALUES ('clinvar_match', 'no-conflicting')")
        let readOnly = try VariantDatabase(url: url)
        XCTAssertNotEqual(readOnly.tokenCacheState["clinvarPathogenic"]?.ready, true, "a read-only open does not read the older table")
        let writable = try VariantDatabase(url: url, readWrite: true)
        writable.warmSmartTokenCaches(availableInfoKeys: ["CLNSIG"])
        XCTAssertEqual(writable.tokenCacheState["clinvarPathogenic"]?.count, 7, "a writable warm rebuilds it")
    }

    // MARK: - Rank 4, VARIANT-CALLED-HIGH-IMPACT-RAW-INFO

    /// The smallest failing input, imported the ultra-low-memory way: the High impact table holds the record with HIGH in
    /// its list and not the one whose other note names a severe term.
    func testTheUltraLowMemoryHighImpactTableCountsByKey() throws {
        let vcf = Self.vcf(header: Self.impactHeader, infos: [Self.impactCases[1], Self.impactCases[3]])
        let url = try importDatabase(vcf, name: "impact-2", ultraLowMemory: true)
        XCTAssertEqual(try tablePositions(url, "_tok_bio_hi"), [100])
    }

    /// The eight cases of the ruling count as bcftools counts them, before and after the INFO materialization that every
    /// ultra-low-memory import runs (`VCFBundleVariantImport.swift`, `ImportCommand+VCFModes.swift`).
    func testTheEightCasesCountAsBcftoolsCounts() throws {
        let url = try importDatabase(Self.vcf(header: Self.impactHeader, infos: Self.impactCases), name: "impact-8", ultraLowMemory: true)
        let expected = [100, 200, 300, 500, 700]
        XCTAssertEqual(try tablePositions(url, "_tok_bio_hi"), expected, "imported")
        XCTAssertEqual(try VariantDatabase(url: url).tokenCacheState["highImpactBiological"]?.count, 5, "the chip's count")
        // The full import of the same file gives the same table and the same count (VARSFIX SF2, a pin of what the code does).
        let fastEight = try importDatabase(Self.vcf(header: Self.impactHeader, infos: Self.impactCases), name: "impact-8-fast")
        XCTAssertEqual(try tablePositions(fastEight, "_tok_bio_hi"), expected, "the full import")
        XCTAssertEqual(try VariantDatabase(url: fastEight).tokenCacheState["highImpactBiological"]?.count, 5, "the chip's count, full import")
        _ = try VariantDatabase.materializeVariantInfo(existingDBURL: url)
        XCTAssertEqual(try tablePositions(url, "_tok_bio_hi"), expected, "materialized")
        XCTAssertEqual(try VariantDatabase(url: url).tokenCacheState["highImpactBiological"]?.count, 5, "the chip's count, materialized")
    }

    /// The raw High impact table splits CSQ by the order the header's Format list gives, as the full import does, and not by
    /// the VEP template (VARSFIX SF2, a pin of what the code already does). The header lists `Consequence|IMPACT|Allele|SYMBOL`,
    /// so IMPACT is the second part. bcftools view -H -i 'INFO/CSQ ~ "^[^|]*[|]HIGH[|]"' keeps 100, and
    /// bcftools +split-vep -a CSQ -p CSQ_ -d -f '%POS %CSQ_IMPACT %CSQ_Allele\n' -i 'CSQ_IMPACT="HIGH"' prints `100 HIGH G`.
    /// A read by the template, where IMPACT is third, would keep 200 and miss 100.
    func testTheUltraLowMemoryHighImpactTableReadsCsqByTheHeadersOwnOrder() throws {
        let header = ["##INFO=<ID=CSQ,Number=.,Type=String,Description=\"Consequence annotations from Ensembl VEP. "
            + "Format: Consequence|IMPACT|Allele|SYMBOL\">"]
        let vcf = Self.vcf(header: header, infos: ["CSQ=missense_variant|HIGH|G|G1", "CSQ=missense_variant|LOW|HIGH|G1"])
        let ultra = try importDatabase(vcf, name: "csq-order-ulm", ultraLowMemory: true)
        let fast = try importDatabase(vcf, name: "csq-order-fast")
        XCTAssertEqual(try tablePositions(ultra, "_tok_bio_hi"), [100], "ultra-low-memory")
        XCTAssertEqual(try tablePositions(fast, "_tok_bio_hi"), [100], "full import")
    }

    /// A raw table an earlier release built carries no `bio_high_impact_raw_match` stamp. A read-only open leaves the chip
    /// unready and a writable warm rebuilds the table by key.
    func testARawHighImpactTableAnEarlierReleaseBuiltIsNotRead() throws {
        let vcf = Self.vcf(header: Self.impactHeader, infos: [Self.impactCases[1], Self.impactCases[3]])
        let url = try importDatabase(vcf, name: "impact-older", ultraLowMemory: true)
        try execute(url, "DELETE FROM db_metadata WHERE key = 'bio_high_impact_raw_match'")
        try execute(url, "DELETE FROM _tok_bio_hi")
        try execute(url, "INSERT INTO _tok_bio_hi SELECT id FROM variants WHERE position = 199")
        XCTAssertNotEqual(try VariantDatabase(url: url).tokenCacheState["highImpactBiological"]?.ready, true, "read-only open")
        let writable = try VariantDatabase(url: url, readWrite: true)
        writable.warmSmartTokenCaches(availableInfoKeys: [])
        XCTAssertEqual(writable.tokenCacheState["highImpactBiological"]?.count, 1, "a writable warm rebuilds it")
        XCTAssertEqual(try tablePositions(url, "_tok_bio_hi"), [100])
    }

    // MARK: - Helpers

    private func importDatabase(_ vcf: String, name: String, ultraLowMemory: Bool = false) throws -> URL {
        let vcfURL = directory.appendingPathComponent("\(name).vcf")
        try vcf.write(to: vcfURL, atomically: true, encoding: .utf8)
        let dbURL = directory.appendingPathComponent("\(name).db")
        _ = try VariantDatabase.createFromVCF(
            vcfURL: vcfURL, outputURL: dbURL, parseGenotypes: false, sourceFile: nil,
            progressHandler: nil, shouldCancel: nil, importProfile: ultraLowMemory ? .ultraLowMemory : .fast
        )
        return dbURL
    }

    /// The 1-based positions of the variants a token table holds.
    private func tablePositions(_ url: URL, _ table: String) throws -> [Int] {
        try strings(url, "SELECT v.position + 1 FROM \(table) t JOIN variants v ON v.id = t.variant_id ORDER BY v.position")
            .compactMap(Int.init)
    }

    private func strings(_ url: URL, _ sql: String) throws -> [String] {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { throw CocoaError(.fileReadUnknown) }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
            XCTFail("prepare failed: \(String(cString: sqlite3_errmsg(handle))) in \(sql)")
            return []
        }
        var rows: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            rows.append(sqlite3_column_text(statement, 0).map { String(cString: $0) } ?? "")
        }
        return rows
    }

    private func execute(_ url: URL, _ sql: String) throws {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        XCTAssertEqual(sqlite3_exec(handle, sql, nil, nil, nil), SQLITE_OK, sql)
    }
}
