// VariantSmartFilterSampleNameTests.swift - A sample name that holds `=`, `<` or `>` stays whole in a smart filter clause
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row VARIANT-FILTER-EDGE-KEYS part 2 (S3, BIO-c ruling, lane W8-3). A clause such as `Sample[NA12878].GT=1/1` looked for
// its comparison operator anywhere in the clause, trying >=, <=, !=, >, < and = in that order, so a character of the
// sample name inside the brackets could be taken for the operator and cut the name. The operator is now looked for after
// the closing `]` of the first field reference.
//
// The ruling's example `Sample[A=B].DP>10` parses at the base, since `>` is tried before `=`. The clauses that failed
// there are those whose own operator ranks below a character of the name: `Sample[A=B].GT=1/1`, `Sample[A<B].DP<10`,
// `Sample[A>B].GT=1/1`, `Sample[A!=B].GT=0/1`.

import XCTest
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishApp

@MainActor
final class VariantSmartFilterSampleNameTests: XCTestCase {

    private nonisolated(unsafe) var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("variant-smart-sample-name-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        super.tearDown()
    }

    // MARK: - Parsing

    private static let predicateCases: [(clause: String, sample: String, field: VariantSampleField, op: VariantSmartComparisonOp, value: String)] = [
        ("Sample[A=B].DP>10", "A=B", .depth, .gt, "10"),
        ("Sample[A=B].GT=1/1", "A=B", .genotype, .eq, "1/1"),
        ("Sample[A<B].DP<10", "A<B", .depth, .lt, "10"),
        ("Sample[A>B].GT=1/1", "A>B", .genotype, .eq, "1/1"),
        ("Sample[A!=B].GT=0/1", "A!=B", .genotype, .eq, "0/1"),
        ("Sample[A=B].AF>=0.5", "A=B", .alleleFrequency, .gte, "0.5"),
        // The forms that held no operator character in the name parse as they did.
        ("Sample[NA12878].GT=1/1", "NA12878", .genotype, .eq, "1/1"),
        ("Sample[NA12878].DP >= 30", "NA12878", .depth, .gte, "30"),
    ]

    func testASamplePredicateKeepsASampleNameThatHoldsAnOperatorCharacter() {
        for testCase in Self.predicateCases {
            do {
                let filter = try VariantSmartFilter.parse(testCase.clause)
                guard filter.predicates.count == 1, case .sample(let predicate) = filter.predicates[0] else {
                    XCTFail("\(testCase.clause) is one sample predicate, found \(filter.predicates)")
                    continue
                }
                XCTAssertEqual(predicate.sampleName, testCase.sample, "\(testCase.clause): sample")
                XCTAssertEqual(predicate.field, testCase.field, "\(testCase.clause): field")
                XCTAssertEqual(predicate.op, testCase.op, "\(testCase.clause): operator")
                XCTAssertEqual(predicate.value, testCase.value, "\(testCase.clause): value")
            } catch {
                XCTFail("\(testCase.clause) did not parse: \(error)")
            }
        }
    }

    /// A comparison of two samples reads its operator after the first reference too, so a name that holds `=` does not
    /// turn the clause into a predicate whose value is the second reference.
    func testASampleComparisonKeepsASampleNameThatHoldsAnOperatorCharacter() {
        do {
            let filter = try VariantSmartFilter.parse("Sample[A=B].GT=Sample[E].GT")
            guard filter.predicates.count == 1, case .sampleFieldComparison(let comparison) = filter.predicates[0] else {
                XCTFail("one comparison of two samples, found \(filter.predicates)")
                return
            }
            XCTAssertEqual(comparison.lhs.sampleName, "A=B", "left sample")
            XCTAssertEqual(comparison.rhs.sampleName, "E", "right sample")
            XCTAssertEqual(comparison.op, .eq, "operator")
        } catch {
            XCTFail("Sample[A=B].GT=Sample[E].GT did not parse: \(error)")
        }
    }

    // MARK: - What the filter finds

    /// Samples `A=B`, `C<D` and `E`, the sample names of a file that was named with an operator character.
    private static let cohortVCF = """
        ##fileformat=VCFv4.2
        ##contig=<ID=chr1,length=1000>
        ##FORMAT=<ID=GT,Number=1,Type=String,Description="Genotype">
        ##FORMAT=<ID=DP,Number=1,Type=Integer,Description="Read depth">
        #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\tFORMAT\tA=B\tC<D\tE
        chr1\t100\trs1\tA\tG\t50\tPASS\t.\tGT:DP\t1/1:30\t0/1:5\t1/1:20
        chr1\t200\trs2\tC\tT\t50\tPASS\t.\tGT:DP\t0/1:12\t1/1:25\t0/1:9
        chr1\t300\trs3\tG\tA\t50\tPASS\t.\tGT:DP\t0/1:40\t1/1:8\t1/1:30

        """

    func testTheFilterFindsTheVariantsOfASampleWhoseNameHoldsAnOperatorCharacter() throws {
        let vcfURL = directory.appendingPathComponent("cohort.vcf")
        let dbURL = directory.appendingPathComponent("cohort.db")
        try Self.cohortVCF.write(to: vcfURL, atomically: true, encoding: .utf8)
        _ = try VariantDatabase.createFromVCF(vcfURL: vcfURL, outputURL: dbURL, parseGenotypes: true)
        let database = try VariantDatabase(url: dbURL)

        // Every call of the fixture is a het or hom-alt call, since the import stores no hom-ref call.
        let expectations: [(clause: String, ids: [String])] = [
            ("Sample[A=B].GT=1/1", ["rs1"]),
            ("Sample[C<D].DP<10", ["rs1", "rs3"]),
            ("Sample[A=B].DP>10", ["rs1", "rs2", "rs3"]),
            ("Sample[A=B].GT=Sample[E].GT", ["rs1", "rs2"]),
        ]
        for expectation in expectations {
            do {
                XCTAssertEqual(
                    try database.query(smartFilter: expectation.clause).map(\.variantID), expectation.ids, expectation.clause)
            } catch {
                XCTFail("\(expectation.clause) did not run: \(error)")
            }
        }
    }

    /// The filter bar reads the clause as a smart filter, not as an INFO filter on a key named `Sample[A`. Typed with no `;`,
    /// the bar reads a token as a smart filter only when `InfoFilter.parse` takes the token first, and that fails at the
    /// first `<` or `>` of a name (`AnnotationTableDrawerView+Filtering.swift:1681`), so only the name that holds `=` is
    /// asserted there. A `;` after the clause skips that gate.
    func testTheFilterBarReadsTheClauseAsASmartFilter() {
        let drawer = AnnotationTableDrawerView(frame: .zero)
        let typed: [(text: String, read: String)] = [
            ("Sample[A=B].GT=1/1", "Sample[A=B].GT=1/1"),
            ("Sample[A=B].GT=1/1;", "Sample[A=B].GT=1/1"),
            ("Sample[C<D].DP<10;", "Sample[C<D].DP<10"),
            ("Sample[A>B].GT=1/1;", "Sample[A>B].GT=1/1"),
        ]
        for entry in typed {
            XCTAssertEqual(drawer.debugParseVariantSmartFilterDescriptions(entry.text), [entry.read], entry.text)
        }
    }
}
