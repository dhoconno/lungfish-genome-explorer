// VariantBarNegatedFilterTypeTests.swift - A FILTER, type, QUAL or sample count rule the Variants bar cannot apply adds no filter
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row VARIANT-BAR-NEGATED-FILTER-TYPE (S1, ruling BIOQ Q1). The Variants tab's filter bar read `filter!=PASS` and `type!=SNP`
// as their opposite. With no `;` the clause became an INFO filter on a key named `filter` or `type`, which no variant holds,
// so the table showed zero rows with no words. After a `;` the operator was dropped, so the table showed only PASS calls or
// only SNPs, and a table export wrote that set. The same `;` route read `qual!=30` and `sc!=2` as `qual=30` and `sc=2`.
//
// A clause on `filter`, `type` or `variant_type` with any operator but `=` or `:`, and a clause on `qual` or `sc` with `!=`,
// `~`, `^=`, `$=` or `!~`, now adds no filter of any kind, and the bar's summary line says "Rule not applied" with the
// clause and the form to write.

import XCTest
@testable import LungfishIO
@testable import LungfishApp

@MainActor
final class VariantBarNegatedFilterTypeTests: XCTestCase {

    private static let filterWords = "Write filter=<value> to show calls with that FILTER, such as filter=LowQual."
    private static let typeWords = "Write type=<list> to show those variant types, such as type=INDEL,MNP."

    // MARK: - The texts of the ruling

    func testANegatedFilterAloneAddsNoFilterAndShowsTheFilterWords() {
        for text in ["filter!=PASS", "filter != PASS"] {
            assertRefused(text, clause: "filter!=PASS", words: Self.filterWords)
        }
    }

    func testANegatedTypeAloneAddsNoFilterAndShowsTheTypeWords() {
        assertRefused("type!=SNP", clause: "type!=SNP", words: Self.typeWords)
    }

    func testANegatedFilterBeforeASemicolonIsNotReadAsPassAndKeepsTheOtherClause() {
        let query = assertRefused("filter!=PASS; qual>=30", clause: "filter!=PASS", words: Self.filterWords)
        XCTAssertEqual(query.minQuality, 30, "the QUAL clause beside it still applies")
    }

    func testANegatedTypeBeforeASemicolonIsNotReadAsSNPAndKeepsTheOtherClause() {
        let query = assertRefused("type!=SNP; qual>=30", clause: "type!=SNP", words: Self.typeWords)
        XCTAssertEqual(query.minQuality, 30, "the QUAL clause beside it still applies")
    }

    // MARK: - QUAL and sample count after a semicolon

    /// The `default:` arms of the `;` route read any other operator as `=`, so `qual!=30` showed only QUAL 30.
    func testAQualityClauseWithAnOperatorTheBarCannotApplyAfterASemicolonIsNoEquality() {
        for op in ["!=", "~", "^=", "$=", "!~"] {
            let query = assertRefused("DP>=10; qual\(op)30", clause: "qual\(op)30",
                                      words: "Write qual with >, >=, <, <= or =, such as qual>=30.")
            XCTAssertNil(query.minQuality, op)
            XCTAssertNil(query.maxQuality, op)
            XCTAssertEqual(query.infoFilters.map(\.key), ["DP"], "the DP clause beside it still applies (\(op))")
        }
    }

    func testASampleCountClauseWithAnOperatorTheBarCannotApplyAfterASemicolonIsNoEquality() {
        for op in ["!=", "~", "^=", "$=", "!~"] {
            let query = assertRefused("DP>=10; sc\(op)2", clause: "sc\(op)2",
                                      words: "Write sc with >, >=, <, <= or =, such as sc>=2.")
            XCTAssertNil(query.minSampleCount, op)
            XCTAssertNil(query.maxSampleCount, op)
            XCTAssertEqual(query.infoFilters.map(\.key), ["DP"], "the DP clause beside it still applies (\(op))")
        }
    }

    /// Review VARBAR SF1. The refusal covers the route with no `;` too, where such a clause became an INFO filter on a key no
    /// variant holds.
    func testAQualityOrSampleCountClauseTheBarCannotApplyWithNoSemicolonAddsNoFilter() {
        for text in ["qual!=30", "quality~30", "sc!=2", "samples^=2", "samplecount!~2"] {
            let query = parsed(text)
            XCTAssertNil(query.minQuality, text)
            XCTAssertNil(query.maxQuality, text)
            XCTAssertNil(query.minSampleCount, text)
            XCTAssertNil(query.maxSampleCount, text)
            XCTAssertEqual(query.infoFilters.count, 0, "\(text) must not become an INFO filter")
            XCTAssertTrue(summary(of: text).contains("Rule not applied (\(text). Write "), text)
        }
    }

    // MARK: - Every other operator on FILTER and type

    func testEveryOperatorButEqualsOnFilterOrTypeAddsNoFilterInBothRoutes() {
        let cases = [("filter", "PASS", Self.filterWords), ("type", "SNP", Self.typeWords), ("variant_type", "SNP", Self.typeWords)]
        for op in ["!=", "~", "^=", "$=", "!~", ">", "<", ">=", "<="] {
            for (key, value, words) in cases {
                assertRefused("\(key)\(op)\(value)", clause: "\(key)\(op)\(value)", words: words)
                let query = assertRefused("\(key)\(op)\(value); qual>=30", clause: "\(key)\(op)\(value)", words: words)
                XCTAssertEqual(query.minQuality, 30, "\(key)\(op)\(value)")
            }
        }
    }

    // MARK: - Location, name and INFO keys after a semicolon

    /// Review VARBAR blocker 1. The location, gene and name arms of the `;` route never looked at the operator, so
    /// `chr!=NC_045512; qual>=30` showed only NC_045512, and an INFO key with `!~`, `^=` or `$=` became an equality.
    func testAnOperatorTheLocationNameOrInfoArmsCannotApplyAfterASemicolonAddsNoFilter() {
        for clause in ["chr!=NC_045512", "genes!=BRCA1", "text!=rs123", "region!=NC_045512:1-100"] {
            let text = "\(clause); qual>=30"
            let query = parsed(text)
            XCTAssertNil(query.region, text)
            XCTAssertNil(query.geneList, text)
            XCTAssertEqual(query.nameFilter, "", text)
            XCTAssertEqual(query.minQuality, 30, "the QUAL clause beside it still applies (\(text))")
            XCTAssertTrue(summary(of: text).contains("Rule not applied (\(clause). Write "), text)
        }
        for op in ["!~", "^=", "$="] {
            let text = "IMPACT\(op)LOW; qual>=30"
            XCTAssertEqual(parsed(text).infoFilters.count, 0, text)
            XCTAssertTrue(summary(of: text).contains("Rule not applied (IMPACT\(op)LOW. Write IMPACT with "), text)
        }
        XCTAssertEqual(parsed("text~rs1; qual>=30").nameFilter, "rs1", "text~ keeps its name search")
    }

    // MARK: - variant_type= with no semicolon

    /// Ruling BIOQ3 Q1 (VARIANT-BAR-VARIANT-TYPE-EQ). The type chain of the route with no `;` read `type:`, `type=` and
    /// `variant_type:` only, so `variant_type=SNP` became an INFO filter on a key no variant holds and showed 0 rows.
    func testVariantTypeEqualsWithNoSemicolonIsTheTypeFilter() {
        for text in ["variant_type=SNP", "VARIANT_TYPE=SNP", "variant_type = SNP"] {
            let query = parsed(text)
            XCTAssertEqual(query.explicitTypeFilter, ["SNP"], text)
            XCTAssertEqual(query.infoFilters.filter { $0.key.lowercased() == "variant_type" }.count, 0,
                           "\(text) must not become an INFO filter")
        }
    }

    // MARK: - A colon key after a semicolon

    /// Ruling BIOQ3 Q2 (VARIANT-BAR-COLON-AFTER-SEMICOLON). The `;` route has no `:` operator, so `filter:PASS; qual>=30` was a
    /// name search and showed 0 rows, where `filter:PASS qual>=30` with a space read the FILTER.
    func testAColonKeyAfterASemicolonIsReadAsThatKeyWithEquals() {
        for text in ["filter:PASS; qual>=30", "FILTER:PASS; qual>=30"] {
            let query = parsed(text)
            XCTAssertEqual(query.filterValue, "PASS", text)
            XCTAssertEqual(query.minQuality, 30, text)
            XCTAssertEqual(query.nameFilter, "", text)
        }
        let type = parsed("type:SNP; qual>=30")
        XCTAssertEqual(type.explicitTypeFilter, ["SNP"])
        XCTAssertEqual(type.nameFilter, "")
        let chromosome = parsed("chr:7; qual>=30")
        XCTAssertEqual(chromosome.region?.chromosome, "7", "chr:7 sets the region")
        XCTAssertEqual(chromosome.nameFilter, "")
    }

    // MARK: - A spaced tilde with no semicolon

    /// Ruling BIOQ3 Q3 (VARIANT-BAR-SPACED-TILDE). `~` did not join a clause, so `filter ~ PASS` stayed three name tokens and
    /// showed 0 rows with no words. A spaced `~`, `^=` or `$=` now joins its clause, as a spaced `!=` does.
    func testASpacedTildeJoinsItsClause() {
        assertRefused("filter ~ PASS", clause: "filter~PASS", words: Self.filterWords)
        assertRefused("type ~ SNP", clause: "type~SNP", words: Self.typeWords)
        assertRefused("filter ^= PASS", clause: "filter^=PASS", words: Self.filterWords)
        assertRefused("type $= SNP", clause: "type$=SNP", words: Self.typeWords)
        let impact = parsed("IMPACT ~ HIGH")
        XCTAssertEqual(impact.infoFilters.count, 1, "IMPACT ~ HIGH is one INFO filter")
        XCTAssertEqual(impact.infoFilters.first?.op, .like)
        XCTAssertEqual(impact.nameFilter, "")
    }

    /// Review VARBAR-2 blocker 1. The Query Builder writes one Chromosome, Region or ID/Name rule with no `;`, and the route
    /// with no `;` read none of `chr=`, `region=` or `text=`, so each became an INFO key no variant holds and showed 0 rows.
    /// The operators review VARBAR blocker 1 refuses after a `;` gave 0 rows with no words there too.
    func testALocationOrNameRuleWithNoSemicolonIsReadAsAfterASemicolon() {
        let chromosome = parsed("chr=NC_045512")
        XCTAssertEqual(chromosome.region?.chromosome, "NC_045512", "one Query Builder Chromosome rule sets the region")
        XCTAssertEqual(chromosome.infoFilters.count, 0, "chr= alone must not become an INFO filter")
        XCTAssertEqual(parsed("chrom=7").region?.chromosome, "7")
        XCTAssertEqual(parsed("chromosome=7").region?.chromosome, "7")
        let region = parsed("region=chr1:100-500")
        XCTAssertEqual(region.region?.chromosome, "chr1", "one Query Builder Region rule sets the region")
        XCTAssertEqual(region.infoFilters.count, 0, "region= alone must not become an INFO filter")
        let name = parsed("text=rs12345")
        XCTAssertEqual(name.nameFilter, "rs12345", "one Query Builder ID/Name rule is a name search")
        XCTAssertEqual(name.infoFilters.count, 0, "text= alone must not become an INFO filter")
        XCTAssertEqual(parsed("id=rs1").nameFilter, "rs1")
        XCTAssertEqual(parsed("name~rs1").nameFilter, "rs1")
        for clause in ["chr!=NC_045512", "genes!=BRCA1", "text!=rs123", "region!=chr1:1-100"] {
            let query = parsed(clause)
            XCTAssertNil(query.region, clause)
            XCTAssertNil(query.geneList, clause)
            XCTAssertEqual(query.infoFilters.count, 0, "\(clause) must not become an INFO filter")
            XCTAssertTrue(summary(of: clause).contains("Rule not applied (\(clause). Write "), clause)
        }
        for op in ["!~", "^=", "$="] {
            let text = "IMPACT\(op)LOW"
            XCTAssertEqual(parsed(text).infoFilters.count, 0, text)
            XCTAssertTrue(summary(of: text).contains("Rule not applied (IMPACT\(op)LOW. Write IMPACT with "), text)
        }
    }

    // MARK: - Every bar key with every operator

    /// The coordinator's matrix (round 3). Every key of `knownClausePrefixes`, with every operator the bar or
    /// `VariantSmartFilter` knows, alone, before `qual>=30` and after it, typed close and with spaces. The expected outcome
    /// follows the rulings, not today's output: these keys apply only with `=` or `:` (the location and gene keys take only
    /// `=`, review VARBAR blocker 1, `filter` and `type` only `=`, BIOQ item 2, and `:` reads as `=`, BIOQ3 items 3 and 4).
    /// Every other operator says "Rule not applied" with the clause and sets nothing. No case may become an INFO filter keyed
    /// by the key's name or a name search, and the QUAL clause beside it always applies.
    func testEveryBarKeyWithEveryOperatorAppliesAsWrittenOrSaysWhyNot() {
        let keys: [(key: String, value: String)] = [
            ("chr", "7"), ("chrom", "7"), ("pos", "100-200"), ("range", "100-200"), ("type", "SNP"),
            ("variant_type", "SNP"), ("genes", "BRCA1"), ("genelist", "BRCA1"), ("gene_list", "BRCA1"), ("filter", "PASS"),
        ]
        for (key, value) in keys {
            for op in ["=", "!=", ":", "<", "<=", ">", ">=", "~", "!~", "^=", "$="] {
                let clause = "\(key)\(op)\(value)"
                for typed in [clause, "\(key) \(op) \(value)"] {
                    for text in [typed, "\(typed); qual>=30", "qual>=30; \(typed)"] {
                        let (query, line) = parsedWithSummary(text)
                        XCTAssertFalse(query.infoFilters.contains { $0.key.lowercased() == key }, "\(text) became an INFO filter")
                        XCTAssertEqual(query.nameFilter, "", "\(text) became a name search")
                        if text.contains(";") {
                            XCTAssertEqual(query.minQuality, 30, "the QUAL clause beside \(text) still applies")
                        }
                        if op == "=" || op == ":" {
                            assertApplied(key: key, query, text)
                            XCTAssertFalse(line.contains("Rule not applied"), "\(text) applies, found \"\(line)\"")
                        } else {
                            XCTAssertNil(query.region, "\(text) must set no region")
                            XCTAssertNil(query.explicitTypeFilter, "\(text) must set no type")
                            XCTAssertNil(query.geneList, "\(text) must set no gene list")
                            XCTAssertNil(query.filterValue, "\(text) must set no FILTER")
                            XCTAssertTrue(line.contains("Rule not applied (\(clause). "), "\(text) must say why, found \"\(line)\"")
                        }
                    }
                }
            }
        }
    }

    /// Review VARBAR-3 blocker 1. With no `;`, a spaced ID/Name rule, or a spaced rule on an INFO key the file's header
    /// names, stayed three name tokens and showed 0 rows with no words, while after a `;` it applied.
    func testASpacedIDNameOrHeaderInfoRuleJoinsItsClause() {
        for key in ["text", "name", "id"] {
            for op in ["=", "~"] {
                for text in ["\(key) \(op) rs1", "\(key) \(op) rs1; qual>=30", "qual>=30; \(key) \(op) rs1"] {
                    let (query, line) = parsedWithSummary(text)
                    XCTAssertEqual(query.nameFilter, "rs1", "\(text) is a name search for rs1")
                    XCTAssertFalse(line.contains("Rule not applied"), "\(text) applies, found \"\(line)\"")
                }
            }
            for op in ["!=", "<", ">=", "!~", "^=", "$="] {
                let text = "\(key) \(op) rs1"
                let (query, line) = parsedWithSummary(text)
                XCTAssertEqual(query.nameFilter, "", "\(text) must not become a name search")
                XCTAssertEqual(query.infoFilters.count, 0, "\(text) must not become an INFO filter")
                XCTAssertTrue(line.contains("Rule not applied (\(key)\(op)rs1. Write \(key)=<value> instead."),
                              "\(text) must say why, found \"\(line)\"")
            }
        }
        let drawer = AnnotationTableDrawerView(frame: .zero)
        drawer.infoColumnKeys = [(key: "MQRankSum", type: "Float", description: "Rank sum")]
        for text in ["MQRankSum > 0", "MQRankSum >= 0", "MQRankSum ~ 0"] {
            let query = drawer.parseVariantFilterText(text)
            XCTAssertEqual(query.nameFilter, "", "\(text) must not become a name search")
            XCTAssertEqual(query.infoFilters.map(\.key), ["MQRankSum"], "\(text) is one INFO filter on MQRankSum")
        }
    }

    /// Review VARBAR-3 SF1. Texts that worked before the matrix fix keep their parse: a colon in a name or region search,
    /// rs IDs and gene lists. Sample clauses are pinned in VariantBarRefusedClauseTests.
    func testAColonOrNameSearchKeepsItsRouteAfterTheMatrixFix() {
        for text in ["chr7:55249071", "NC_045512.2:g.100del", "1:12345:A:G", "rs123", "chr7:55249071 rs1", "Note: rs1"] {
            let (query, line) = parsedWithSummary(text)
            XCTAssertEqual(query.nameFilter, text, "\(text) stays a name search")
            XCTAssertNil(query.region, text)
            XCTAssertEqual(query.infoFilters.count, 0, text)
            XCTAssertFalse(line.contains("Rule not applied"), text)
        }
        let both = parsed("chr:7 pos:100-200")
        let range = AnnotationTableDrawerView(frame: .zero).parseRange("100-200")
        XCTAssertEqual(both.region?.chromosome, "7")
        XCTAssertEqual(both.region?.start, range?.start)
        XCTAssertEqual(both.region?.end, range?.end)
        XCTAssertEqual(parsed("region=NC_045512.2:1-100").region?.chromosome, "NC_045512.2")
        XCTAssertEqual(parsed("genes=BRCA1, TP53").geneList, ["BRCA1", "TP53"])
        XCTAssertEqual(parsed("genes = BRCA1, TP53").geneList, ["BRCA1", "TP53"])
    }

    /// Checks that `query` holds the field `key` means, as `=` sets it.
    private func assertApplied(key: String, _ query: AnnotationTableDrawerView.VariantFilterQuery, _ text: String) {
        switch key {
        case "chr", "chrom":
            XCTAssertEqual(query.region?.chromosome, "7", text)
        case "pos", "range":
            let range = AnnotationTableDrawerView(frame: .zero).parseRange("100-200")
            XCTAssertEqual(query.region?.chromosome, "NC_1", "\(text) takes the viewport's chromosome")
            XCTAssertEqual(query.region?.start, range?.start, text)
            XCTAssertEqual(query.region?.end, range?.end, text)
        case "type", "variant_type":
            XCTAssertEqual(query.explicitTypeFilter, ["SNP"], text)
        case "genes", "genelist", "gene_list":
            XCTAssertEqual(query.geneList, ["BRCA1"], text)
        default:
            XCTAssertEqual(query.filterValue, "PASS", text)
        }
    }

    /// The parse of `text` and the chip bar's summary line, from one Variants drawer whose viewport is on chromosome NC_1.
    private func parsedWithSummary(_ text: String) -> (AnnotationTableDrawerView.VariantFilterQuery, String) {
        let drawer = AnnotationTableDrawerView(frame: .zero)
        drawer.viewportRegion = (chromosome: "NC_1", start: 0, end: 1_000)
        drawer.activeTab = .variants
        drawer.debugSetVariantFilterText(text)
        return (drawer.parseVariantFilterText(text), drawer.chipSummaryLabel.stringValue)
    }

    // MARK: - Equality keeps its route

    func testEqualityOnFilterTypeQualityAndSampleCountKeepsItsRouteAndShowsNoRefusal() {
        for text in ["filter=PASS", "filter:PASS", "filter=PASS; qual>=30", "FILTER=PASS; qual>=30"] {
            XCTAssertEqual(parsed(text).filterValue, "PASS", text)
            XCTAssertFalse(summary(of: text).contains("Rule not applied"), text)
        }
        for text in ["type=SNP", "type:SNP", "variant_type:SNP", "type=SNP; qual>=30", "variant_type=SNP; qual>=30"] {
            XCTAssertEqual(parsed(text).explicitTypeFilter, ["SNP"], text)
            XCTAssertFalse(summary(of: text).contains("Rule not applied"), text)
        }
        let quality = parsed("DP>=10; qual=30")
        XCTAssertEqual(quality.minQuality, 30)
        XCTAssertEqual(quality.maxQuality, 30)
        let count = parsed("DP>=10; sc=2")
        XCTAssertEqual(count.minSampleCount, 2)
        XCTAssertEqual(count.maxSampleCount, 2)
        for text in ["DP>=10; qual=30", "DP>=10; sc=2", "qual>=30", "sc<3"] {
            XCTAssertFalse(summary(of: text).contains("Rule not applied"), text)
        }
    }

    // MARK: - Helpers

    private func parsed(_ text: String) -> AnnotationTableDrawerView.VariantFilterQuery {
        AnnotationTableDrawerView(frame: .zero).parseVariantFilterText(text)
    }

    /// Checks that `text` adds no FILTER, type, QUAL or sample count filter, no INFO filter on those keys and no name search
    /// for `clause`, and that the bar's summary line says "Rule not applied" with `clause` and `words`.
    @discardableResult
    private func assertRefused(
        _ text: String, clause: String, words: String, line: UInt = #line
    ) -> AnnotationTableDrawerView.VariantFilterQuery {
        let query = parsed(text)
        XCTAssertNil(query.filterValue, "\(text) must not become a FILTER equality", line: line)
        XCTAssertNil(query.explicitTypeFilter, "\(text) must not become a type equality", line: line)
        let barKeys: Set<String> = ["filter", "type", "variant_type", "qual", "quality", "sc"]
        XCTAssertEqual(query.infoFilters.map(\.key).filter { barKeys.contains($0.lowercased()) }, [],
                       "\(text) must not become an INFO filter", line: line)
        XCTAssertEqual(query.nameFilter, "", "\(text) must not become a name search", line: line)
        let shown = summary(of: text)
        XCTAssertTrue(shown.contains("Rule not applied (\(clause). \(words))"),
                      "the bar's line must say why \(clause) was not applied for \(text), found \"\(shown)\"", line: line)
        return query
    }

    /// The text of the chip bar's summary line once the Variants tab holds `text` as its filter.
    private func summary(of text: String) -> String {
        let drawer = AnnotationTableDrawerView(frame: .zero)
        drawer.activeTab = .variants
        drawer.debugSetVariantFilterText(text)
        return drawer.chipSummaryLabel.stringValue
    }
}
