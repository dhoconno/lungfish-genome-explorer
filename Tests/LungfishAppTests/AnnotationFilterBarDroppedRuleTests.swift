// AnnotationFilterBarDroppedRuleTests.swift - The Annotations tab's filter bar reads each rule or says why not
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Fix ANNBAR (ruling BIOQ6, ANNOTATION-BAR-DROPPED-RULE). The Annotations tab's filter bar dropped a region, start or end
// value it could not read, so `type=gene; region=chr1` showed every gene on every chromosome. With no `;` it read only
// `key:` forms, so `chr=NC_045512` or the placeholder's own `type=gene` became a name search with 0 rows. Neither showed
// words. A region with no range is now the whole chromosome, every key reads with `=` and `:` on both routes, and a rule
// the bar cannot apply adds nothing and says "Rule not applied" with the form to write.

import XCTest
@testable import LungfishApp

@MainActor
final class AnnotationFilterBarDroppedRuleTests: XCTestCase {
    private static let regionWords = "Write region=<chromosome>:<start>-<end>, such as region=chr1:1-1000."

    // MARK: - The brief's texts

    func testAnUnreadRegionSaysWhyAndARegionWithNoRangeIsTheWholeChromosome() throws {
        let (dropped, line) = parsedWithSummary("type=gene; region=chr1:1,000-2,000")
        XCTAssertNil(dropped.chromosome, "an unread region sets no chromosome")
        XCTAssertEqual(dropped.typeFilter, ["gene"], "the type rule beside it still applies")
        XCTAssertTrue(line.contains("Rule not applied (region=chr1:1,000-2,000. \(Self.regionWords))"), "found \"\(line)\"")
        for text in ["region=chr1", "type=gene; region=chr1", "region:chr1", "region:chr1; type=gene"] {
            let (query, line) = parsedWithSummary(text)
            XCTAssertEqual(query.chromosome, "chr1", "\(text) is the whole chromosome")
            XCTAssertNil(query.start, text)
            XCTAssertNil(query.end, text)
            XCTAssertEqual(query.nameFilter, "", "\(text) must not become a name search")
            XCTAssertFalse(line.contains("Rule not applied"), "\(text) applies, found \"\(line)\"")
        }
        let range = try XCTUnwrap(AnnotationTableDrawerView(frame: .zero).parseRange("1-100"))
        for text in ["region=NC_045512.2:1-100", "region:NC_045512.2:1-100", "type=gene; region=NC_045512.2:1-100"] {
            let query = parsed(text)
            XCTAssertEqual(query.chromosome, "NC_045512.2", text)
            XCTAssertEqual(query.start, range.start, text)
            XCTAssertEqual(query.end, range.end, text)
            XCTAssertEqual(query.nameFilter, "", text)
        }
        for text in ["chr=NC_045512", "chrom=NC_045512", "chromosome=NC_045512", "chr:NC_045512"] {
            let query = parsed(text)
            XCTAssertEqual(query.chromosome, "NC_045512", "\(text) filters to that chromosome")
            XCTAssertEqual(query.nameFilter, "", "\(text) must not become a name search")
        }
        XCTAssertEqual(parsed("type=gene").typeFilter, ["gene"])
        XCTAssertEqual(parsed("type=gene").nameFilter, "")
        XCTAssertEqual(parsed("text=geneX").nameFilter, "geneX")
        let name = parsed("geneX")
        XCTAssertEqual(name.nameFilter, "geneX", "a bare word stays a name search")
        XCTAssertNil(name.chromosome)
        for (text, clause, words) in [("chr=chr1; start=1,000", "start=1,000", "Write start=<number>, such as start=100."),
                                      ("start:1,000", "start=1,000", "Write start=<number>, such as start=100."),
                                      ("end=2,000; type=gene", "end=2,000", "Write end=<number>, such as end=100.")] {
            let (query, line) = parsedWithSummary(text)
            XCTAssertNil(query.start, text)
            XCTAssertNil(query.end, text)
            XCTAssertEqual(query.nameFilter, "", "\(text) must not become a name search")
            XCTAssertTrue(line.contains("Rule not applied (\(clause). \(words))"), "\(text) must say why, found \"\(line)\"")
        }
    }

    // MARK: - A spaced rule with no semicolon

    /// Fix ANNBAR3 ruling 2 (ANNOTATION-BAR-SPACED-RULE). With no `;` the bar split at white space before it read a rule, so
    /// `type = gene`, `text ~ geneX` or `chr = NC_045512` searched names for the literal text, 0 rows with no words, and
    /// `type= gene` set an empty type and searched names for "gene". A spaced rule on a key the bar reads now reads as the
    /// Variants bar reads one, and applies or says "Rule not applied".
    func testASpacedRuleWithNoSemicolonIsReadAsTheRule() {
        for text in ["type = gene", "type= gene", "type =gene", "type : gene", "type: gene", "type :gene"] {
            let (query, line) = parsedWithSummary(text)
            XCTAssertEqual(query.typeFilter, ["gene"], text)
            XCTAssertEqual(query.nameFilter, "", "\(text) must not become a name search")
            XCTAssertFalse(line.contains("Rule not applied"), "\(text) applies, found \"\(line)\"")
        }
        XCTAssertEqual(parsed("text ~ geneX").nameFilter, "geneX")
        XCTAssertEqual(parsed("chr = NC_045512").chromosome, "NC_045512")
        XCTAssertEqual(parsed("chr = NC_045512").nameFilter, "")
        let both = parsed("chr = NC_045512 type = gene")
        XCTAssertEqual(both.chromosome, "NC_045512")
        XCTAssertEqual(both.typeFilter, ["gene"])
        XCTAssertEqual(both.nameFilter, "")
        for (text, clause) in [("chr != NC_045512", "chr!=NC_045512"), ("start > 100", "start>100")] {
            let (query, line) = parsedWithSummary(text)
            XCTAssertNil(query.chromosome, text)
            XCTAssertNil(query.start, text)
            XCTAssertEqual(query.nameFilter, "", "\(text) must not become a name search")
            XCTAssertTrue(line.contains("Rule not applied (\(clause). Write "), "\(text) must say why, found \"\(line)\"")
        }
        // Words that are no key of this bar keep their name search, as before.
        XCTAssertEqual(parsed("my gene = x").nameFilter, "my gene = x")
        XCTAssertEqual(parsed("geneX").nameFilter, "geneX")
    }

    // MARK: - The Annotations matrix

    /// Every key `parseAnnotationFilterText` reads, with `=`, `:` and `!=`, alone, before `; type=gene` and after
    /// `type=gene;`. The outcome follows the rules: `=` and `:` apply the key as written, and `!=`, which the bar read as
    /// `=`, says "Rule not applied" with the clause and sets nothing. No known key may become a name search or be dropped,
    /// and the type rule beside it always applies.
    func testEveryAnnotationKeyWithEqualsColonAndNotEqualsAppliesOrSaysWhyNot() throws {
        let probe = AnnotationTableDrawerView(frame: .zero)
        let locus = try XCTUnwrap(probe.parseRange("1-100"))
        let bounds = try XCTUnwrap(probe.parseRange("100-200"))
        typealias Query = AnnotationTableDrawerView.AnnotationFilterQuery
        let keys: [(key: String, value: String, check: (Query) -> Bool)] = [
            ("text", "geneX", { $0.nameFilter == "geneX" }), ("name", "geneX", { $0.nameFilter == "geneX" }),
            ("id", "geneX", { $0.nameFilter == "geneX" }), ("type", "gene", { $0.typeFilter == ["gene"] }),
            ("chr", "NC_1", { $0.chromosome == "NC_1" }), ("chrom", "NC_1", { $0.chromosome == "NC_1" }),
            ("chromosome", "NC_1", { $0.chromosome == "NC_1" }), ("strand", "+", { $0.strand == "+" }),
            ("start", "100", { $0.start == bounds.start }), ("end", "200", { $0.end == bounds.end }),
            ("region", "NC_1:1-100", { $0.chromosome == "NC_1" && $0.start == locus.start && $0.end == locus.end }),
            ("region", "NC_1", { $0.chromosome == "NC_1" && $0.start == nil && $0.end == nil }),
        ]
        for (key, value, check) in keys {
            for op in ["=", ":", "!="] {
                let clause = "\(key)\(op)\(value)"
                for text in [clause, "\(clause); type=gene", "type=gene; \(clause)"] {
                    let (query, line) = parsedWithSummary(text)
                    let paired = text.contains(";")
                    if paired {
                        XCTAssertEqual(query.typeFilter, ["gene"], "the type rule beside \(text) still applies")
                    }
                    if op == "!=" {
                        XCTAssertTrue(line.contains("Rule not applied (\(clause). "), "\(text) must say why, found \"\(line)\"")
                        XCTAssertEqual(query.nameFilter, "", "\(text) must not become a name search")
                        XCTAssertNil(query.chromosome, "\(text) must set no chromosome")
                        XCTAssertNil(query.strand, "\(text) must set no strand")
                        XCTAssertNil(query.start, "\(text) must set no start")
                        XCTAssertNil(query.end, "\(text) must set no end")
                        if !paired {
                            XCTAssertNil(query.typeFilter, "\(text) must set no type")
                        }
                    } else {
                        XCTAssertTrue(check(query), "\(text) applies as written")
                        XCTAssertFalse(line.contains("Rule not applied"), "\(text) applies, found \"\(line)\"")
                        if !["text", "name", "id"].contains(key) {
                            XCTAssertEqual(query.nameFilter, "", "\(text) became a name search")
                        }
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func parsed(_ text: String) -> AnnotationTableDrawerView.AnnotationFilterQuery {
        AnnotationTableDrawerView(frame: .zero).parseAnnotationFilterText(text)
    }

    /// The parse of `text` and the chip bar's summary line once the Annotations tab holds `text` as its filter.
    private func parsedWithSummary(_ text: String) -> (AnnotationTableDrawerView.AnnotationFilterQuery, String) {
        let drawer = AnnotationTableDrawerView(frame: .zero)
        drawer.activeTab = .annotations
        drawer.debugSetAnnotationFilterText(text)
        return (drawer.parseAnnotationFilterText(text), drawer.chipSummaryLabel.stringValue)
    }
}
