// VariantBarBIOQ5FormsTests.swift - The Variants bar forms of ruling BIOQ5 apply as written or say why not
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Ruling BIOQ5 (lane VARBAR4). The Variants tab's filter bar showed no variants, or every variant, with no words for forms
// the manual or the placeholder offers: `key:value` on a key the bar read only with `=` (VARIANT-BAR-COLON-ANY-KEY), a
// position as one number (VARIANT-BAR-POS-ONE-NUMBER), an INFO value that holds `>` (VARIANT-BAR-INFO-VALUE-GT), a FILTER
// or type value that opens with `!` (VARIANT-BAR-FILTER-BANG) and two rules with only a space between them before a `;`
// (VARIANT-BAR-SPACE-JOINED-CLAUSE). Each such form now applies as written or says "Rule not applied" with the form to write.

import XCTest
@testable import LungfishIO
@testable import LungfishApp

@MainActor
final class VariantBarBIOQ5FormsTests: XCTestCase {

    // MARK: - Item 2, a colon on any key the bar reads

    /// BIOQ5 item 2. `text:rs1`, `qual:30`, `sc:2`, `region:chr1:1-100`, `chromosome:7` and a colon on an INFO key of the
    /// file's header missed every arm, so they were name searches with 0 rows and no words on both routes.
    func testAColonOnTextQualScRegionChromosomeOrAHeaderInfoKeyIsThatKeyWithEquals() throws {
        let range = try XCTUnwrap(AnnotationTableDrawerView(frame: .zero).parseRange("1-100"))
        for suffix in ["", "; DP>=10"] {
            let name = parsed("text:rs1\(suffix)")
            XCTAssertEqual(name.nameFilter, "rs1", "text:rs1\(suffix) is a name search for rs1")
            XCTAssertEqual(name.infoFilters.filter { $0.key.lowercased() == "text:rs1" }.count, 0)
            let quality = parsed("qual:30\(suffix)")
            XCTAssertEqual(quality.minQuality, 30, "qual:30\(suffix)")
            XCTAssertEqual(quality.maxQuality, 30, "qual:30\(suffix)")
            XCTAssertEqual(quality.nameFilter, "", "qual:30\(suffix) must not become a name search")
            let count = parsed("sc:2\(suffix)")
            XCTAssertEqual(count.minSampleCount, 2, "sc:2\(suffix)")
            XCTAssertEqual(count.maxSampleCount, 2, "sc:2\(suffix)")
            XCTAssertEqual(count.nameFilter, "", "sc:2\(suffix) must not become a name search")
            let region = parsed("region:chr1:1-100\(suffix)")
            XCTAssertEqual(region.region?.chromosome, "chr1", "region:chr1:1-100\(suffix)")
            XCTAssertEqual(region.region?.start, range.start, "region:chr1:1-100\(suffix)")
            XCTAssertEqual(region.region?.end, range.end, "region:chr1:1-100\(suffix)")
            XCTAssertEqual(region.nameFilter, "", "region:chr1:1-100\(suffix) must not become a name search")
            let chromosome = parsed("chromosome:7\(suffix)")
            XCTAssertEqual(chromosome.region?.chromosome, "7", "chromosome:7\(suffix)")
            XCTAssertEqual(chromosome.nameFilter, "", "chromosome:7\(suffix) must not become a name search")
            let info = parsed("MQRankSum:0\(suffix)")
            XCTAssertEqual(info.infoFilters.filter { $0.key == "MQRankSum" }.map(\.value), ["0"], "MQRankSum:0\(suffix)")
            XCTAssertEqual(info.infoFilters.first { $0.key == "MQRankSum" }?.op, .eq, "MQRankSum:0\(suffix)")
            XCTAssertEqual(info.nameFilter, "", "MQRankSum:0\(suffix) must not become a name search")
        }
        // A colon in a name or a locus keeps its name search after a `;` too (review VARBAR-3 SF1 pins them with none).
        for (text, name) in [("chr7:55249071; qual>=30", "chr7:55249071"), ("NC_045512.2:g.100del; qual>=30", "NC_045512.2:g.100del"),
                             ("1:12345:A:G; qual>=30", "1:12345:A:G"), ("Note: rs1; qual>=30", "Note: rs1")] {
            let query = parsed(text)
            XCTAssertEqual(query.nameFilter, name, "\(text) stays a name search")
            XCTAssertNil(query.region, text)
            XCTAssertEqual(query.infoFilters.count, 0, text)
        }
    }

    // MARK: - Item 3, a position as one number

    /// BIOQ5 item 3. `parseRange` needed two numbers, so `pos=100` became an INFO key `pos` with 0 rows alone, and after a
    /// `;` the rule was dropped and every row showed, with no words either way.
    func testAPositionAsOneNumberIsOneBaseAndAnUnreadValueSaysWhyNot() throws {
        let site = try XCTUnwrap(AnnotationTableDrawerView(frame: .zero).parseRange("150-150"))
        XCTAssertEqual(AnnotationTableDrawerView(frame: .zero).parseRange("150")?.start, site.start, "one number is one base")
        XCTAssertEqual(AnnotationTableDrawerView(frame: .zero).parseRange("150")?.end, site.end, "one number is one base")
        for (text, chromosome) in [("pos=150", "NC_1"), ("pos:150", "NC_1"), ("pos = 150", "NC_1"), ("range=150", "NC_1"),
                                   ("pos=150; qual>=30", "NC_1"), ("qual>=30; pos=150", "NC_1"), ("chr=7; pos=150", "7"),
                                   ("region=chr1:150", "chr1"), ("region=chr1:150; qual>=30", "chr1")] {
            let (query, line) = parsedWithSummary(text)
            XCTAssertEqual(query.region?.chromosome, chromosome, text)
            XCTAssertEqual(query.region?.start, site.start, text)
            XCTAssertEqual(query.region?.end, site.end, text)
            XCTAssertEqual(query.infoFilters.count, 0, "\(text) must not become an INFO filter")
            XCTAssertEqual(query.nameFilter, "", text)
            XCTAssertFalse(line.contains("Rule not applied"), "\(text) applies, found \"\(line)\"")
        }
        for (text, clause) in [("pos=1,000-2,000", "pos=1,000-2,000"), ("pos=abc; qual>=30", "pos=abc"), ("range=100-", "range=100-"),
                               ("qual>=30; pos=1,000", "pos=1,000")] {
            let (query, line) = parsedWithSummary(text)
            XCTAssertNil(query.region, "\(text) must set no region")
            XCTAssertEqual(query.infoFilters.count, 0, "\(text) must not become an INFO filter")
            XCTAssertEqual(query.nameFilter, "", "\(text) must not become a name search")
            XCTAssertTrue(line.contains("Rule not applied (\(clause). Write pos=<start>-<end>, such as pos=100-200.)"),
                          "\(text) must say why, found \"\(line)\"")
        }
    }

    // MARK: - Item 4, an INFO value that holds `>`

    /// BIOQ5 item 4. `InfoFilter.parse` and `parseSearchClauses` took the first operator of their lists, not the leftmost,
    /// so the Query Builder rule `HGVS=c.20A>T` was a name search alone and an INFO key `HGVS=c.20A` after a `;`, 0 rows.
    func testAnInfoValueThatHoldsAGreaterThanSignKeepsTheOperatorThatStartsLeftmost() {
        let cases: [(typed: String, op: VariantDatabase.InfoFilter.ComparisonOp)] = [("HGVS=c.20A>T", .eq), ("HGVS~c.20A>T", .like)]
        for (typed, op) in cases {
            for text in [typed, "\(typed); qual>=30"] {
                let query = parsed(text)
                XCTAssertEqual(query.infoFilters.map(\.key), ["HGVS"], "\(text) is one INFO filter on HGVS")
                XCTAssertEqual(query.infoFilters.first?.value, "c.20A>T", text)
                XCTAssertEqual(query.infoFilters.first?.op, op, text)
                XCTAssertEqual(query.nameFilter, "", "\(text) must not become a name search")
            }
            let info = VariantDatabase.InfoFilter.parse(typed)
            XCTAssertEqual(info?.key, "HGVS", typed)
            XCTAssertEqual(info?.value, "c.20A>T", typed)
            let clause = AnnotationTableDrawerView(frame: .zero).parseSearchClauses(typed).first
            XCTAssertEqual(clause?.key, "HGVS", typed)
            XCTAssertEqual(clause?.value, "c.20A>T", typed)
        }
        // The forms the ruling names keep their parse.
        let depth = VariantDatabase.InfoFilter.parse("DP>=20")
        XCTAssertEqual(depth?.key, "DP")
        XCTAssertEqual(depth?.op, .gte)
        XCTAssertEqual(depth?.value, "20")
        let drawer = AnnotationTableDrawerView(frame: .zero)
        for (text, key, op, value) in [("DP>=20", "DP", ">=", "20"), ("filter!=PASS", "filter", "!=", "PASS"),
                                       ("IMPACT!~HIGH", "IMPACT", "!~", "HIGH"), ("type<=SNP", "type", "<=", "SNP")] {
            let clause = drawer.parseSearchClauses(text).first
            XCTAssertEqual(clause?.key, key, text)
            XCTAssertEqual(clause?.op, op, text)
            XCTAssertEqual(clause?.value, value, text)
        }
        XCTAssertEqual(parsed("DP>=20").infoFilters.map(\.key), ["DP"])
        let hgvsName = parsed("NM_000546.6:c.215C>G")
        XCTAssertEqual(hgvsName.nameFilter, "NM_000546.6:c.215C>G", "an HGVS name alone stays a name search")
        XCTAssertEqual(hgvsName.infoFilters.count, 0, "an HGVS name alone stays a name search")
    }

    // MARK: - Item 6, a FILTER or type value that opens with `!`

    /// BIOQ5 item 6. The FILTER arm took `!PASS` as written, so `filter=!PASS` showed the calls whose FILTER is the text
    /// "!PASS", 0 rows with no words, on both routes. A type value that opens with `!` was the type "!SNP" the same way.
    func testAFilterOrTypeValueThatOpensWithABangSaysWhyNot() {
        let filterWords = "Write filter=<value> naming the FILTER values you want, such as filter=LowQual."
        let typeWords = "Write type=<list> to show those variant types, such as type=INDEL,MNP."
        let cases: [(text: String, clause: String, words: String)] = [
            ("filter=!PASS", "filter=!PASS", filterWords), ("filter = !PASS", "filter=!PASS", filterWords),
            ("filter=!PASS; qual>=30", "filter=!PASS", filterWords), ("qual>=30; FILTER=!PASS", "FILTER=!PASS", filterWords),
            ("type=!SNP", "type=!SNP", typeWords), ("variant_type=!SNP", "variant_type=!SNP", typeWords),
            ("type=!SNP; qual>=30", "type=!SNP", typeWords), ("qual>=30; variant_type=!SNP", "variant_type=!SNP", typeWords),
        ]
        for (text, clause, words) in cases {
            let (query, line) = parsedWithSummary(text)
            XCTAssertNil(query.filterValue, "\(text) must set no FILTER")
            XCTAssertNil(query.explicitTypeFilter, "\(text) must set no type")
            XCTAssertEqual(query.infoFilters.count, 0, "\(text) must not become an INFO filter")
            XCTAssertEqual(query.nameFilter, "", "\(text) must not become a name search")
            XCTAssertTrue(line.contains("Rule not applied (\(clause). \(words))"), "\(text) must say why, found \"\(line)\"")
            if text.contains(";") {
                XCTAssertEqual(query.minQuality, 30, "the QUAL clause beside \(text) still applies")
            }
        }
        let colon = parsedWithSummary("filter:!PASS")
        XCTAssertNil(colon.0.filterValue, "filter:!PASS must set no FILTER")
        XCTAssertTrue(colon.1.contains(filterWords), "filter:!PASS must say why, found \"\(colon.1)\"")
    }

    // MARK: - Item 7, two rules with only a space between them before a `;`

    /// BIOQ5 item 7. With no `;` the bar reads `chr:7 pos:100-200` as two rules. After a `;` the colon rewrite made the
    /// chromosome "7 pos:100-200", and `chr=7 pos=100-200` made it "7 pos=100-200", 0 rows with no words.
    func testTwoRulesWithOnlyASpaceBetweenThemBeforeASemicolonAreReadAsTwoRules() throws {
        let range = try XCTUnwrap(AnnotationTableDrawerView(frame: .zero).parseRange("100-200"))
        for typed in ["chr:7 pos:100-200", "chr=7 pos=100-200", "chr = 7 pos = 100-200", "chr: 7 pos: 100-200"] {
            for text in ["\(typed); qual>=30", "qual>=30; \(typed)"] {
                let (query, line) = parsedWithSummary(text)
                XCTAssertEqual(query.region?.chromosome, "7", text)
                XCTAssertEqual(query.region?.start, range.start, text)
                XCTAssertEqual(query.region?.end, range.end, text)
                XCTAssertEqual(query.minQuality, 30, "the QUAL clause beside \(text) still applies")
                XCTAssertEqual(query.nameFilter, "", "\(text) must not become a name search")
                XCTAssertFalse(line.contains("Rule not applied"), "\(text) applies, found \"\(line)\"")
            }
        }
        let both = parsed("text=rs1 type=SNP; qual>=30")
        XCTAssertEqual(both.nameFilter, "rs1")
        XCTAssertEqual(both.explicitTypeFilter, ["SNP"])
        // A value with a space or a comma list keeps its clause.
        XCTAssertEqual(parsed("genes=BRCA1, TP53; qual>=30").geneList, ["BRCA1", "TP53"])
        let words = parsed("CLNDN~Breast cancer; qual>=30")
        XCTAssertEqual(words.infoFilters.map(\.value), ["Breast cancer"], "a value with a space stays one value")
        XCTAssertEqual(words.nameFilter, "")
    }

    // MARK: - The matrix of BIOQ5's forms

    /// The sibling of `testEveryBarKeyWithEveryOperatorAppliesAsWrittenOrSaysWhyNot` for BIOQ5's forms: the keys of item 2
    /// under `:` and a spaced `:`, `pos=N`, `filter=!X`, `type=!X` and `variant_type=!X`, a space-joined pair of rules, and
    /// `KEY=a>b`, `KEY~a>b` and `KEY=a<b` on an INFO key. Each, alone, before `; qual>=30` and after `qual>=30;`, applies as
    /// written, or says "Rule not applied" with its clause and sets nothing. The QUAL clause beside it always applies.
    func testEveryBIOQ5FormAppliesAsWrittenOrSaysWhyNot() throws {
        let probe = AnnotationTableDrawerView(frame: .zero)
        let site = try XCTUnwrap(probe.parseRange("100-100"))
        let pair = try XCTUnwrap(probe.parseRange("100-200"))
        let locus = try XCTUnwrap(probe.parseRange("1-100"))
        typealias Query = AnnotationTableDrawerView.VariantFilterQuery
        func info(_ op: VariantDatabase.InfoFilter.ComparisonOp, _ value: String) -> (Query) -> Bool {
            { query in query.infoFilters.contains { $0.key == "HGVS" && $0.op == op && $0.value == value } }
        }
        let colonKeys: [(key: String, value: String, check: (Query) -> Bool)] = [
            ("text", "rs1", { $0.nameFilter == "rs1" }), ("name", "rs1", { $0.nameFilter == "rs1" }),
            ("id", "rs1", { $0.nameFilter == "rs1" }),
            ("region", "chr1:1-100", { $0.region?.chromosome == "chr1" && $0.region?.start == locus.start && $0.region?.end == locus.end }),
            ("qual", "40", { $0.maxQuality == 40 && $0.maxQualityInclusive }),
            ("quality", "40", { $0.maxQuality == 40 && $0.maxQualityInclusive }),
            ("sc", "2", { $0.minSampleCount == 2 && $0.maxSampleCount == 2 }),
            ("chromosome", "7", { $0.region?.chromosome == "7" }),
            ("MQRankSum", "0", { $0.infoFilters.contains { $0.key == "MQRankSum" && $0.op == .eq && $0.value == "0" } }),
        ]
        var applied: [(typed: String, check: (Query) -> Bool)] = []
        for (key, value, check) in colonKeys {
            applied += [("\(key):\(value)", check), ("\(key) : \(value)", check)]
        }
        let oneSite: (Query) -> Bool = { $0.region?.chromosome == "NC_1" && $0.region?.start == site.start && $0.region?.end == site.end }
        let twoRules: (Query) -> Bool = { $0.region?.chromosome == "7" && $0.region?.start == pair.start && $0.region?.end == pair.end }
        applied += [("pos=100", oneSite), ("pos = 100", oneSite), ("chr:7 pos:100-200", twoRules), ("chr=7 pos=100-200", twoRules),
                    ("HGVS=c.20A>T", info(.eq, "c.20A>T")), ("HGVS~c.20A>T", info(.like, "c.20A>T")),
                    ("HGVS=c.20A<T", info(.eq, "c.20A<T"))]
        // Fix REGION: a region with no range is the whole chromosome.
        let wholeChromosome: (Query) -> Bool = { $0.region?.chromosome == "chr1" && $0.region?.start == 0 && $0.region?.end == Int.max }
        applied += [("region=chr1", wholeChromosome), ("region:chr1", wholeChromosome), ("region = chr1", wholeChromosome)]
        for (typed, check) in applied {
            for text in [typed, "\(typed); qual>=30", "qual>=30; \(typed)"] {
                let (query, line) = parsedWithSummary(text)
                XCTAssertTrue(check(query), "\(text) applies as written")
                XCTAssertFalse(line.contains("Rule not applied"), "\(text) applies, found \"\(line)\"")
                if text.contains(";") && !typed.hasPrefix("qual") {
                    XCTAssertEqual(query.minQuality, 30, "the QUAL clause beside \(text) still applies")
                }
            }
        }
        let refused: [(typed: String, clause: String)] = [
            ("filter=!LowQual", "filter=!LowQual"), ("filter = !LowQual", "filter=!LowQual"), ("type=!SNP", "type=!SNP"),
            ("type = !SNP", "type=!SNP"), ("variant_type=!SNP", "variant_type=!SNP"),
            ("region=chr1:1,000-2,000", "region=chr1:1,000-2,000"), ("region=chr1:abc", "region=chr1:abc"),
        ]
        for (typed, clause) in refused {
            for text in [typed, "\(typed); qual>=30", "qual>=30; \(typed)"] {
                let (query, line) = parsedWithSummary(text)
                XCTAssertNil(query.region, "\(text) must set no region")
                XCTAssertNil(query.explicitTypeFilter, "\(text) must set no type")
                XCTAssertNil(query.geneList, "\(text) must set no gene list")
                XCTAssertNil(query.filterValue, "\(text) must set no FILTER")
                XCTAssertEqual(query.infoFilters.count, 0, "\(text) must not become an INFO filter")
                XCTAssertEqual(query.nameFilter, "", "\(text) must not become a name search")
                XCTAssertTrue(line.contains("Rule not applied (\(clause). "), "\(text) must say why, found \"\(line)\"")
                if text.contains(";") {
                    XCTAssertEqual(query.minQuality, 30, "the QUAL clause beside \(text) still applies")
                }
            }
        }
    }

    /// Review VARBAR4 blocker 1. The leftmost operator of `count(Sample[*].DP>10)>=2` is the inner `>`, so `InfoFilter.parse`
    /// found no rule and the clause became a name search, 0 rows with no words. It applied at 0f9ec39c8.
    func testACountClauseOnANumericSampleFieldKeepsItsSmartRoute() {
        for text in ["count(Sample[*].DP>10)>=2", "count(Sample[*].DP<5)<=2", "count(Sample[*].DP>10)>=2; qual>=30"] {
            let (query, line) = parsedWithSummary(text)
            XCTAssertEqual(query.smartFilter?.predicates.count, 1, "\(text) is one smart count clause")
            XCTAssertEqual(query.nameFilter, "", "\(text) must not become a name search")
            XCTAssertFalse(line.contains("Rule not applied"), "\(text) applies, found \"\(line)\"")
        }
    }

    /// Review VARBAR4 blocker 2. A comparison after a white space before a `;` went into the rule before it, so
    /// `chr=7 qual>=30; MQRankSum>0` made the chromosome "7 qual>=30", 0 rows with no words.
    func testAComparisonJoinedByASpaceBeforeASemicolonIsItsOwnRule() {
        for text in ["chr=7 qual>=30; MQRankSum>0", "MQRankSum>0; chr=7 qual>=30", "chr=7 MQRankSum>0; qual>=30",
                     "chr=7 sc>=2; qual>=30", "chr=7 Sample[A].DP>5; qual>=30"] {
            let (query, line) = parsedWithSummary(text)
            XCTAssertEqual(query.region?.chromosome, "7", text)
            XCTAssertEqual(query.minQuality, 30, text)
            XCTAssertFalse(line.contains("Rule not applied"), "\(text) applies, found \"\(line)\"")
        }
        XCTAssertEqual(parsed("chr=7 qual>=30; MQRankSum>0").infoFilters.map(\.key), ["MQRankSum"])
        XCTAssertEqual(parsed("chr=7 Sample[A].DP>5; qual>=30").smartFilter?.predicates.count, 1)
        XCTAssertEqual(parsed("CLNDN~Breast cancer; qual>=30").infoFilters.map(\.value), ["Breast cancer"])
    }

    /// Fix REGION (review VARBAR4 backlog line 1, S2). A region value `parseRegion` could not read added no filter and said
    /// nothing, so every row showed, as for `region=chr1` and `region=chr1:1,000-2,000`. A region with no range is now the
    /// whole chromosome, as `chr=` reads it, and any other unread value says why. `parseRange` reads no commas.
    func testARegionWithNoRangeIsTheWholeChromosomeAndAnUnreadRegionSaysWhyNot() {
        let words = "Write region=<chromosome>:<start>-<end>, such as region=chr1:1-1000."
        for (text, chromosomeText) in [("region=chr1", "chr=chr1"), ("region:chr1", "chr=chr1"), ("region = chr1", "chr=chr1"),
                                       ("region=chr1; qual>=30", "chr=chr1; qual>=30"), ("qual>=30; region:chr1", "qual>=30; chr=chr1")] {
            let (query, line) = parsedWithSummary(text)
            let chromosome = parsed(chromosomeText)
            XCTAssertEqual(query.region?.chromosome, "chr1", text)
            XCTAssertEqual(query.region?.start, chromosome.region?.start, "\(text) gives the rows of \(chromosomeText)")
            XCTAssertEqual(query.region?.end, chromosome.region?.end, "\(text) gives the rows of \(chromosomeText)")
            XCTAssertEqual(query.infoFilters.count, 0, text)
            XCTAssertEqual(query.nameFilter, "", text)
            XCTAssertFalse(line.contains("Rule not applied"), "\(text) applies, found \"\(line)\"")
            if text.contains(";") {
                XCTAssertEqual(query.minQuality, 30, "the QUAL clause beside \(text) still applies")
            }
        }
        for (text, value) in [("region=chr1:1,000-2,000", "chr1:1,000-2,000"), ("region=chr1:1,000-2,000; qual>=30", "chr1:1,000-2,000"),
                              ("region:chr1:1,000-2,000", "chr1:1,000-2,000"), ("qual>=30; region=chr1:abc", "chr1:abc"),
                              ("region=chr1:200-100", "chr1:200-100")] {
            let (query, line) = parsedWithSummary(text)
            XCTAssertNil(query.region, "\(text) must set no region")
            XCTAssertEqual(query.infoFilters.count, 0, "\(text) must not become an INFO filter")
            XCTAssertEqual(query.nameFilter, "", "\(text) must not become a name search")
            XCTAssertTrue(line.contains("Rule not applied (region=\(value). \(words))"), "\(text) must say why, found \"\(line)\"")
            if text.contains(";") {
                XCTAssertEqual(query.minQuality, 30, "the QUAL clause beside \(text) still applies")
            }
        }
    }

    // MARK: - Helpers

    /// A Variants drawer whose viewport is on chromosome NC_1 and whose file's header names the INFO key MQRankSum.
    private func drawer() -> AnnotationTableDrawerView {
        let drawer = AnnotationTableDrawerView(frame: .zero)
        drawer.viewportRegion = (chromosome: "NC_1", start: 0, end: 1_000)
        drawer.infoColumnKeys = [(key: "MQRankSum", type: "Float", description: "Rank sum")]
        drawer.activeTab = .variants
        return drawer
    }

    private func parsed(_ text: String) -> AnnotationTableDrawerView.VariantFilterQuery {
        drawer().parseVariantFilterText(text)
    }

    /// The parse of `text` and the chip bar's summary line, from one drawer of ``drawer()``.
    private func parsedWithSummary(_ text: String) -> (AnnotationTableDrawerView.VariantFilterQuery, String) {
        let drawer = drawer()
        drawer.debugSetVariantFilterText(text)
        return (drawer.parseVariantFilterText(text), drawer.chipSummaryLabel.stringValue)
    }
}
