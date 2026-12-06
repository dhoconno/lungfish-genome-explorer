// QueryPresetIndelsOnlyTests.swift - The Query Builder's built-in "Indels Only" preset finds insertions and deletions
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Fix INDELPRESET (ruling BIOQ10, S1). The built-in preset holds `Type = Indel` and `Filter = PASS`
// (`QueryRule.swift:248-255`), so its text is `type=Indel; filter=PASS`. The bar split a type list only at `,` and `|`
// and the database compares `variant_type IN (...)` as written, and no database stores `Indel` (stored types are SNP,
// MNP, INS, DEL, SV, REF, OTHER and COMPLEX). So the preset showed 0 rows on every file, with no words. The same held for
// the refusal words' example `type=INDEL,MNP`, which dropped every indel.
//
// `Indel` in any letter case now names the Indel chip's types, and `SNV` in any case or `SNP` in another case the SNV
// chip's (`SmartFilterTokens.swift:236,239`), so a rule and its chip find the same rows. `SNP` as stored keeps its one
// name, which finds the same rows.

import XCTest
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishApp

@MainActor
final class QueryPresetIndelsOnlyTests: XCTestCase {

    private nonisolated(unsafe) var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("query-preset-indels-only-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        super.tearDown()
    }

    // MARK: - Fixture

    /// One PASS SNP (rs1) and one PASS deletion (rs2).
    private static let vcf = """
        ##fileformat=VCFv4.2
        ##contig=<ID=chr1,length=1000>
        ##INFO=<ID=DP,Number=1,Type=Integer,Description="Depth">
        #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO
        chr1\t100\trs1\tA\tG\t50\tPASS\tDP=20
        chr1\t200\trs2\tACG\tA\t50\tPASS\tDP=20

        """

    private func makeDatabase() throws -> VariantDatabase {
        let vcfURL = directory.appendingPathComponent("calls.vcf")
        let dbURL = directory.appendingPathComponent("calls.db")
        try Self.vcf.write(to: vcfURL, atomically: true, encoding: .utf8)
        _ = try VariantDatabase.createFromVCF(vcfURL: vcfURL, outputURL: dbURL)
        return try VariantDatabase(url: dbURL)
    }

    private func context(_ database: VariantDatabase) -> AnnotationVariantQueryContext {
        AnnotationVariantQueryContext(
            databases: [(trackId: "calls", db: database)], trackNames: ["calls": "Calls"],
            trackChromosomes: ["calls": ["chr1"]], annotationDatabases: [], infoKeys: ["DP"], variantAliasMap: [:]
        )
    }

    /// The IDs of the rows the drawer's variant query shows for the bar text `text`: its parse, the SQL query with the
    /// parsed types, and the post filters the drawer applies off the main thread (`+Filtering.swift:437-451, :691-692,
    /// :831-839`).
    private func shown(_ text: String, in database: VariantDatabase, line: UInt = #line) -> [String] {
        let drawer = AnnotationTableDrawerView(frame: .zero)
        let query = drawer.parseVariantFilterText(text)
        XCTAssertEqual(query.refusedClauseWords, [], "\(text) is refused", line: line)
        let rows = context(database).queryVariantsOnly(types: query.explicitTypeFilter ?? [])
        return applyVariantAdvancedFiltersOffMain(rows, query: query).map(\.name).sorted()
    }

    /// The IDs of the rows the chip `token` shows alone, its type set and its table as the drawer sends them.
    private func chipRows(_ token: SmartToken, in database: VariantDatabase) -> [String] {
        let types = Set([token]).composeFilters(infoKeys: ["DP"]).typeRestrictions
        return context(database).queryVariantsOnly(types: types, activeTokens: [token.rawValue]).map(\.name).sorted()
    }

    private func indelsOnly() throws -> QueryPreset {
        try XCTUnwrap(QueryPreset.builtInPresets.first { $0.name == "Indels Only" })
    }

    // MARK: - The preset

    /// The built-in preset's rules, joined as the sheet's Apply joins them, find the PASS deletion.
    func testTheBuiltInIndelsOnlyPresetFindsThePassDeletion() throws {
        let database = try makeDatabase()
        let preset = try indelsOnly()
        XCTAssertEqual(preset.rules.map(\.value), ["Indel", "PASS"], "the preset keeps its value Indel")
        let text = preset.rules.compactMap { $0.toFilterClause() }.joined(separator: "; ")
        XCTAssertEqual(text, "type=Indel; filter=PASS", "the text the builder writes")
        XCTAssertEqual(shown(text, in: database), ["rs2"], "the preset finds the PASS deletion")
    }

    /// The walk's step: the preset with its Filter rule removed is one rule with no `;`, and finds the deletion too.
    func testThePresetsTypeRuleAloneFindsTheDeletion() throws {
        let database = try makeDatabase()
        let typeRule = try XCTUnwrap(try indelsOnly().rules.first { $0.field == "Type" })
        let text = try XCTUnwrap(typeRule.toFilterClause())
        XCTAssertEqual(text, "type=Indel")
        XCTAssertEqual(shown(text, in: database), ["rs2"])
    }

    func testIndelInAnyCaseAndInAListFindsTheDeletion() throws {
        let database = try makeDatabase()
        for text in ["type=indel", "type=INDEL", "type:Indel", "variant_type=indel", "type=indel; filter=PASS",
                     "filter=PASS; variant_type=INDEL"] {
            XCTAssertEqual(shown(text, in: database), ["rs2"], text)
        }
        XCTAssertEqual(shown("type=SNP,INDEL", in: database), ["rs1", "rs2"], "a list keeps each type it names")
        XCTAssertEqual(shown("type=SNP|indel", in: database), ["rs1", "rs2"])
        XCTAssertEqual(shown("type=DEL", in: database), ["rs2"], "a stored type reads as before")
    }

    /// The refusal words for a type rule the bar cannot apply give the example `type=INDEL,MNP`. It finds what it names:
    /// the deletion, and any MNP (this file holds none).
    func testTheRefusalWordsExampleFindsWhatItNames() throws {
        let database = try makeDatabase()
        let drawer = AnnotationTableDrawerView(frame: .zero)
        for refused in ["type!=SNP", "type=!SNP"] {
            let words = try XCTUnwrap(drawer.parseVariantFilterText(refused).refusedClauseWords.first, refused)
            XCTAssertTrue(words.hasSuffix("such as type=INDEL,MNP."), words)
        }
        XCTAssertEqual(shown("type=INDEL,MNP", in: database), ["rs2"], "the example finds the deletion")
        XCTAssertEqual(shown("type=INDEL,MNP; filter=PASS", in: database), ["rs2"])
    }

    func testSNVOrSNPInAnyCaseFindsTheSNP() throws {
        let database = try makeDatabase()
        for text in ["type=SNP", "type=snp", "type=Snp", "type=SNV", "type=snv", "type=snv; filter=PASS"] {
            XCTAssertEqual(shown(text, in: database), ["rs1"], text)
        }
    }

    // MARK: - The Type pop-up (ruling BIOQ10 item 4, S3)

    /// The Type pop-up lists the file's stored types, which never hold `Indel`, so it showed a blank for the preset. It
    /// now lists the rule's value too when that value is not among them, as the field pop-up does.
    func testTheTypePopUpShowsTheValueOfTheIndelsOnlyPreset() throws {
        let typeRule = try XCTUnwrap(try indelsOnly().rules.first { $0.field == "Type" })
        XCTAssertEqual(VariantQueryBuilderView.typeChoices(available: ["DEL", "SNP"], keeping: typeRule.value),
                       ["Indel", "DEL", "SNP"], "the preset's value is a choice")
        XCTAssertEqual(VariantQueryBuilderView.typeChoices(available: ["DEL", "SNP"], keeping: "DEL"), ["DEL", "SNP"])
        XCTAssertEqual(VariantQueryBuilderView.typeChoices(available: ["DEL", "SNP"], keeping: ""), ["DEL", "SNP"],
                       "Any is its own item")
    }

    /// A rule and its chip give one count.
    func testTheRuleAndItsChipFindTheSameRows() throws {
        let database = try makeDatabase()
        XCTAssertEqual(chipRows(.indel, in: database), ["rs2"], "the Indel chip")
        XCTAssertEqual(shown("type=Indel", in: database), chipRows(.indel, in: database))
        XCTAssertEqual(chipRows(.snv, in: database), ["rs1"], "the SNV chip")
        XCTAssertEqual(shown("type=snv", in: database), chipRows(.snv, in: database))
    }
}
