// VariantFilterSpaceSplitTests.swift - A filter typed with no `;` keeps a Sample[...] clause whole
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row VARIANT-FILTER-SPACE-SPLIT (S3, lane X4-7). A filter text with no `;` was cut at every space. `Sample[A].DP > 5` fell into
// the three tokens `Sample[A].DP`, `>` and `5`, and a sample name with a space, as a one-rule Query Builder text holds it
// (`Sample[HG 002].DP>5`), fell into two. The first piece was refused as a clause that is not whole, and the rest was read as an
// INFO key or a name search, so the table showed no rows for a clause that was well formed.
//
// A clause that opens with `Sample[` or `count(` now keeps the text inside `Sample[...]` whole, and takes in a space next to its
// comparison operator, so each spelling below filters as `Sample[A].DP>5` does. Every other token is cut at spaces as before.

import XCTest
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishApp

@MainActor
final class VariantFilterSpaceSplitTests: XCTestCase {

    private nonisolated(unsafe) var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("variant-filter-space-split-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        super.tearDown()
    }

    // MARK: - A space next to the operator

    func testTheFormWithNoSpaceIsTheReference() {
        assertReadsAs("Sample[A].DP>5", ["Sample[A].DP>5"])
    }

    func testASpaceNextToTheOperatorFiltersAsTheFormWithNoneDoes() {
        assertReadsAs("Sample[A].DP > 5", ["Sample[A].DP>5"])
        assertReadsAs("Sample[A].DP >5", ["Sample[A].DP>5"])
        assertReadsAs("Sample[A].DP> 5", ["Sample[A].DP>5"])
        assertReadsAs("Sample[A].DP >= 5", ["Sample[A].DP>=5"])
        assertReadsAs("Sample[A].GT = 1/1", ["Sample[A].GT=1/1"])
        assertReadsAs("Sample[A].GT != 0/1", ["Sample[A].GT!=0/1"])
        // X4-7 review SF3. A GT operator glued to the field with a space before the value reads as typed. At the base
        // `Sample[A].GT= 1/1` was an empty-genotype clause plus a name search `1/1`.
        assertReadsAs("Sample[A].GT= 1/1", ["Sample[A].GT=1/1"])
        assertReadsAs("Sample[A].GT!= 0/1", ["Sample[A].GT!=0/1"])
    }

    func testASpaceNextToTheOperatorOfACountClauseOrASampleComparisonIsKept() {
        assertReadsAs("count(Sample[*].GT=1/1) >= 2", ["count(Sample[*].GT=1/1)>=2"])
        assertReadsAs("Sample[A].GT = Sample[B].GT", ["Sample[A].GT=Sample[B].GT"])
    }

    // MARK: - A space in a sample name

    /// The text a one-rule Query Builder writes: one clause, so no `;`.
    func testASampleNameWithASpaceInAOneRuleQueryBuilderTextStaysWhole() throws {
        let rule = QueryRule(category: .sampleGenotype, field: "HG 002.DP", op: ">", value: "5")
        let text = try XCTUnwrap(rule.toFilterClause())
        XCTAssertEqual(text, "Sample[HG 002].DP>5", "the text the builder writes")
        assertReadsAs(text, ["Sample[HG 002].DP>5"])
    }

    func testASampleNameWithASpaceAndASpaceNextToTheOperatorStaysWhole() {
        assertReadsAs("Sample[HG 002].DP > 5", ["Sample[HG 002].DP>5"])
        assertReadsAs("Sample[HG 002].GT = Sample[HG 003].GT", ["Sample[HG 002].GT=Sample[HG 003].GT"])
    }

    // MARK: - What the filter finds

    /// Samples `A` and `HG 002`. The reference clause finds the variants where `A` holds more than 5 reads, and each spelling of
    /// the clause for `HG 002` finds the variants the same clause finds in a database queried with no bar in between.
    func testEachSpellingFindsTheVariantsTheReferenceFormFinds() throws {
        let vcfURL = directory.appendingPathComponent("cohort.vcf")
        let dbURL = directory.appendingPathComponent("cohort.db")
        try Self.cohortVCF.write(to: vcfURL, atomically: true, encoding: .utf8)
        _ = try VariantDatabase.createFromVCF(vcfURL: vcfURL, outputURL: dbURL, parseGenotypes: true)
        let database = try VariantDatabase(url: dbURL)
        let drawer = AnnotationTableDrawerView(frame: .zero)

        func found(_ text: String) throws -> [String] {
            let clauses = drawer.debugParseVariantSmartFilterDescriptions(text).joined(separator: "; ")
            return try database.query(smartFilter: clauses).map(\.variantID)
        }

        XCTAssertEqual(try found("Sample[A].DP>5"), ["rs1"], "the reference form")
        XCTAssertEqual(try found("Sample[A].DP > 5"), ["rs1"], "a space next to the operator")
        XCTAssertEqual(try found("Sample[HG 002].DP>5"), ["rs2"], "a sample name with a space")
        XCTAssertEqual(try found("Sample[HG 002].DP > 5"), ["rs2"], "both")
    }

    // MARK: - Every other token keeps its route

    func testTheTokensAroundAClauseAreCutAtSpacesAsBefore() {
        let drawer = AnnotationTableDrawerView(frame: .zero)
        let query = drawer.parseVariantFilterText("rs123 Sample[A B].DP > 5 NOSUCHKEY=5")
        XCTAssertEqual(query.smartFilter?.predicates.map(\.description), ["Sample[A B].DP>5"])
        XCTAssertEqual(query.infoFilters.map(\.key), ["NOSUCHKEY"])
        XCTAssertEqual(query.nameFilter, "rs123")
        XCTAssertEqual(query.refusedClauseWords, [])
    }

    /// A word that starts with an operator character after a clause that is whole is a word of its own.
    func testAWordAfterACompleteClauseIsNotTakenIntoIt() {
        let drawer = AnnotationTableDrawerView(frame: .zero)
        let query = drawer.parseVariantFilterText("Sample[A].GT=1/1 <DEL>")
        XCTAssertEqual(query.smartFilter?.predicates.map(\.description), ["Sample[A].GT=1/1"])
        XCTAssertEqual(query.nameFilter, "<DEL>")
    }

    /// A `[` with no `]` after it is an ordinary character, so the text still ends at its spaces and the clause is refused.
    func testAnOpenBracketWithNoCloseIsRefusedAndTheRestKeepsItsRoute() {
        let drawer = AnnotationTableDrawerView(frame: .zero)
        let query = drawer.parseVariantFilterText("Sample[A rs123")
        XCTAssertNil(query.smartFilter)
        XCTAssertEqual(query.refusedClauseWords.count, 1)
        XCTAssertEqual(query.nameFilter, "rs123")
    }

    func testTheGeneListWithASpaceAfterItsCommaIsStillOneList() {
        let drawer = AnnotationTableDrawerView(frame: .zero)
        XCTAssertEqual(drawer.debugParseVariantFilterText("genes=BRCA1, TP53").geneList, ["BRCA1", "TP53"])
    }

    // MARK: - Helpers

    /// Checks that `text` is a smart filter of `predicates` and adds no INFO filter, name search or refusal.
    private func assertReadsAs(_ text: String, _ predicates: [String], line: UInt = #line) {
        let drawer = AnnotationTableDrawerView(frame: .zero)
        let query = drawer.parseVariantFilterText(text)
        XCTAssertEqual(query.smartFilter?.predicates.map(\.description), predicates, "\(text) is a smart filter", line: line)
        XCTAssertEqual(query.infoFilters.map(\.key), [], "\(text) adds no INFO filter", line: line)
        XCTAssertEqual(query.nameFilter, "", "\(text) is no name search", line: line)
        XCTAssertEqual(query.refusedClauseWords, [], "\(text) shows no refusal", line: line)
    }

    private static let cohortVCF = """
        ##fileformat=VCFv4.2
        ##contig=<ID=chr1,length=1000>
        ##FORMAT=<ID=GT,Number=1,Type=String,Description="Genotype">
        ##FORMAT=<ID=DP,Number=1,Type=Integer,Description="Read depth">
        #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\tFORMAT\tA\tHG 002
        chr1\t100\trs1\tA\tG\t50\tPASS\t.\tGT:DP\t1/1:30\t0/1:3
        chr1\t200\trs2\tC\tT\t50\tPASS\t.\tGT:DP\t0/1:3\t1/1:30

        """
}
