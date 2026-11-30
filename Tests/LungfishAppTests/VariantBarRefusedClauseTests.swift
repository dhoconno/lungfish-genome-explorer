// VariantBarRefusedClauseTests.swift - A smart clause the parser refuses shows its words and filters nothing
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row VARIANT-BAR-REFUSED-CLAUSE-SILENT (S2). The variant filter bar parsed each `Sample[...]` clause with `try?`. A
// clause the parser refuses (`Sample[A].GTT=1/1` with an unknown field, `sample[A].GT=1/1` in lower case, or
// `Sample[A].DP>abc` with a value that is no number) fell through to an INFO filter on a key named after the clause, or to
// a name search. No variant holds that key, so the table showed zero rows and no line said the clause was not understood.
// A person could read zero rows as "no variant has this genotype".
//
// A token that starts with `Sample[` (in any letter case) and that the parser refuses now adds no filter, and the line of
// the chip bar that sums up the current logic carries the words of the parser's own refusal. Every other token keeps its
// route, so an INFO key the file lacks is still an INFO filter.
//
// The `Sample[A]=1` form, which leaves out the field, is not used here. At the base of this lane the parser traps on it
// (lane W8-3 fixes that), so it has no test of its own in this file.

import XCTest
@testable import LungfishIO
@testable import LungfishApp

@MainActor
final class VariantBarRefusedClauseTests: XCTestCase {

    // MARK: - The route with a semicolon

    func testAClauseWithAnUnknownFieldAndASemicolonShowsTheParsersWordsAndAddsNoInfoFilter() {
        assertRefused("Sample[A].GTT=1/1;", showing: "Unsupported sample field: GTT")
    }

    func testALowerCaseClauseWithASemicolonShowsTheParsersWordsAndAddsNoInfoFilter() {
        assertRefused("sample[A].GT=1/1;", showing: "Unsupported smart-filter clause: sample[A].GT=1/1")
    }

    func testARefusedClauseBesideOtherClausesDropsOnlyItself() {
        let drawer = AnnotationTableDrawerView(frame: .zero)
        let query = drawer.parseVariantFilterText("Sample[A].GT=1/1;Sample[B].GTT=1/1;DP>=10;NOSUCHKEY=5")
        XCTAssertEqual(query.smartFilter?.predicates.map(\.description), ["Sample[A].GT=1/1"],
                       "the clause the parser reads stays a smart filter")
        XCTAssertEqual(query.infoFilters.map(\.key), ["DP", "NOSUCHKEY"],
                       "the other tokens keep their INFO route, and the refused clause adds no INFO filter")
        XCTAssertTrue(summary(of: "Sample[A].GT=1/1;Sample[B].GTT=1/1;DP>=10;NOSUCHKEY=5")
            .contains("Rule not applied (Unsupported sample field: GTT. Use GT, AF or DP"), "the bar says that the clause on field GTT was not understood")
    }

    // MARK: - The route with no semicolon

    func testAClauseWithAnUnknownFieldAndNoSemicolonShowsTheParsersWordsAndAddsNoInfoFilter() {
        assertRefused("Sample[A].GTT=1/1", showing: "Unsupported sample field: GTT")
    }

    func testALowerCaseClauseWithNoSemicolonShowsTheParsersWordsAndAddsNoInfoFilter() {
        assertRefused("sample[A].GT=1/1", showing: "Unsupported smart-filter clause: sample[A].GT=1/1")
    }

    /// `InfoFilter.parse` returns nil for a number operator with a value that is no number, so before the fix this token
    /// reached the name search and not the INFO filter. It must reach neither.
    func testADepthWithNoNumberAndNoSemicolonShowsTheParsersWordsAndIsNoNameSearch() {
        assertRefused("Sample[A].DP>abc", showing: "Expected a numeric smart-filter value, found: abc")
    }

    func testARefusedClauseNextToAReadableOneWithNoSemicolonDropsOnlyItself() {
        let drawer = AnnotationTableDrawerView(frame: .zero)
        let text = "Sample[A].GT=1/1 sample[B].GT=1/1 NOSUCHKEY=5"
        let query = drawer.parseVariantFilterText(text)
        XCTAssertEqual(query.smartFilter?.predicates.map(\.description), ["Sample[A].GT=1/1"])
        XCTAssertEqual(query.infoFilters.map(\.key), ["NOSUCHKEY"])
        XCTAssertEqual(query.nameFilter, "")
        XCTAssertTrue(summary(of: text).contains(
            "Rule not applied (Unsupported smart-filter clause: sample[B].GT=1/1. Write it as Sample[name].GT=1/1"))
    }

    // MARK: - A count clause the parser refuses

    func testACountClauseWithNoIntegerAndASemicolonShowsTheParsersWordsAndAddsNoInfoFilter() {
        assertRefused("count(Sample[*].GT=1/1)>=x;", showing: "Expected an integer count threshold, found: x")
    }

    func testACountClauseWithNoIntegerAndNoSemicolonShowsTheParsersWordsAndIsNoNameSearch() {
        assertRefused("count(Sample[*].GT=1/1)>=x", showing: "Expected an integer count threshold, found: x")
    }

    // MARK: - Every other token keeps its route

    /// An INFO key the file lacks is still an INFO filter in both routes, and the bar shows no refusal for it.
    func testAKeyTheFileLacksStaysAnInfoFilterAndShowsNoRefusal() {
        for text in ["NOSUCHKEY=5", "NOSUCHKEY=5;DP>=10"] {
            let drawer = AnnotationTableDrawerView(frame: .zero)
            let keys = drawer.parseVariantFilterText(text).infoFilters.map(\.key)
            XCTAssertEqual(keys.first, "NOSUCHKEY", text)
            XCTAssertFalse(summary(of: text).contains("Unsupported"), text)
        }
    }

    /// A key that only begins with the word `Sample` has no bracket, so it is no smart clause.
    func testAKeyThatBeginsWithTheWordSampleStaysAnInfoFilterAndShowsNoRefusal() {
        for text in ["SampleName=abc", "SampleName=abc;DP>=10"] {
            let drawer = AnnotationTableDrawerView(frame: .zero)
            XCTAssertEqual(drawer.parseVariantFilterText(text).infoFilters.first?.key, "SampleName", text)
            XCTAssertFalse(summary(of: text).contains("Unsupported"), text)
        }
    }

    /// A clause the parser reads is still a smart filter in both routes, and it adds no INFO filter and no words.
    func testAClauseTheParserReadsStaysASmartFilterAndShowsNoRefusal() {
        for text in ["Sample[A].GT=1/1", "Sample[A].GT=1/1;", "Sample[A].DP>=10;count(Sample[*].GT=1/1)>=2"] {
            let drawer = AnnotationTableDrawerView(frame: .zero)
            let query = drawer.parseVariantFilterText(text)
            XCTAssertNotNil(query.smartFilter, text)
            XCTAssertEqual(query.infoFilters.map(\.key), [], text)
            XCTAssertEqual(query.nameFilter, "", text)
            XCTAssertFalse(summary(of: text).contains("Unsupported"), text)
            XCTAssertFalse(summary(of: text).contains("Expected"), text)
        }
    }

    // MARK: - Helpers

    /// Checks that `text` adds no filter of any kind, and that the bar's summary line holds `words`.
    private func assertRefused(_ text: String, showing words: String, line: UInt = #line) {
        let drawer = AnnotationTableDrawerView(frame: .zero)
        let query = drawer.parseVariantFilterText(text)
        XCTAssertEqual(query.infoFilters.map(\.key), [], "\(text) must not become an INFO filter", line: line)
        XCTAssertEqual(query.nameFilter, "", "\(text) must not become a name search", line: line)
        XCTAssertNil(query.smartFilter, "\(text) is refused, so no smart filter applies", line: line)
        // The words of the clause and field refusals go on past their first sentence, with the form to write, so the line is
        // matched from its opening bracket to the end of `words`.
        XCTAssertTrue(summary(of: text).contains("Rule not applied (\(words)"),
                      "the bar's line must carry \"Rule not applied (\(words)\" for \(text), found \"\(summary(of: text))\"",
                      line: line)
    }

    /// The text of the chip bar's summary line once the Variants tab holds `text` as its filter.
    private func summary(of text: String) -> String {
        let drawer = AnnotationTableDrawerView(frame: .zero)
        drawer.activeTab = .variants
        drawer.debugSetVariantFilterText(text)
        return drawer.chipSummaryLabel.stringValue
    }
}
