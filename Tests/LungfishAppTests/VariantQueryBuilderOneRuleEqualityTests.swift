// VariantQueryBuilderOneRuleEqualityTests.swift - A one-rule Quality = or Sample Count = sets both bounds
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Ruling QBEQ (S2). The variant Query Builder joins its rules with "; ", so a single rule gives `qual=136` or `sc=1`
// with no semicolon and takes the token path of `parseVariantFilterText`. That path knew only `>=`, `<=`, `>` and `<`,
// so the token became an INFO filter on a key the file does not have and the table showed 0 rows with no words.
// The token path now reads `=` as equality, setting min and max to the value, both inclusive, as the clause path does.

import XCTest
@testable import LungfishIO
@testable import LungfishApp

@MainActor
final class VariantQueryBuilderOneRuleEqualityTests: XCTestCase {

    func testOneRuleQualityEqualsSetsBothBoundsInclusiveAndNoInfoFilter() {
        let drawer = AnnotationTableDrawerView(frame: .zero)
        let query = drawer.parseVariantFilterText("qual=136")
        XCTAssertEqual(query.infoFilters.map(\.key), [], "qual=136 adds no INFO filter")
        XCTAssertEqual(query.minQuality, 136)
        XCTAssertEqual(query.maxQuality, 136)
        XCTAssertTrue(query.minQualityInclusive)
        XCTAssertTrue(query.maxQualityInclusive)
    }

    func testOneRuleSampleCountEqualsSetsBothBoundsInclusiveAndNoInfoFilter() {
        let drawer = AnnotationTableDrawerView(frame: .zero)
        let query = drawer.parseVariantFilterText("sc=1")
        XCTAssertEqual(query.infoFilters.map(\.key), [], "sc=1 adds no INFO filter")
        XCTAssertEqual(query.minSampleCount, 1)
        XCTAssertEqual(query.maxSampleCount, 1)
        XCTAssertTrue(query.minSampleCountInclusive)
        XCTAssertTrue(query.maxSampleCountInclusive)
    }

    func testOneRuleQualityAtLeastSetsOnlyTheMinimum() {
        let drawer = AnnotationTableDrawerView(frame: .zero)
        let query = drawer.parseVariantFilterText("qual>=136")
        XCTAssertEqual(query.infoFilters.map(\.key), [])
        XCTAssertEqual(query.minQuality, 136)
        XCTAssertTrue(query.minQualityInclusive)
        XCTAssertNil(query.maxQuality)
    }

    func testOneRuleQualityAtMostSetsOnlyTheMaximum() {
        let drawer = AnnotationTableDrawerView(frame: .zero)
        let query = drawer.parseVariantFilterText("qual<=136")
        XCTAssertEqual(query.infoFilters.map(\.key), [])
        XCTAssertEqual(query.maxQuality, 136)
        XCTAssertTrue(query.maxQualityInclusive)
        XCTAssertNil(query.minQuality)
    }
}
