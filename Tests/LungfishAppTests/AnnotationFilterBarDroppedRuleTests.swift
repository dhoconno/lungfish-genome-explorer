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
