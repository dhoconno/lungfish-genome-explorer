// VariantSmartFilterSpacedKeyRouteTests.swift - The filter bar reads `DP > 5` as it reads `DP>5`
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row VARIANT-FILTER-SPACED-INFO-OPERATOR (S3, lane W3A-19, from X4-7.md:63). Typed with no `;`, `DP > 5`, `qual >= 30` and
// `type = SNP` were cut into three words each and read as a name search, so the variant table showed no rows and said
// nothing. Each spaced text now filters as its form with no space does, and a name followed by a word that starts with an
// operator (`rs1 <DEL>`) is still a name search.

import XCTest
@testable import LungfishIO
@testable import LungfishApp

@MainActor
final class VariantSmartFilterSpacedKeyRouteTests: XCTestCase {

    func testTheDepthKeyWithSpacesIsAnInfoFilterAndNoNameSearch() {
        let query = AnnotationTableDrawerView(frame: .zero).parseVariantFilterText("DP > 5")
        XCTAssertEqual(query.infoFilters.map { "\($0.key)\($0.op.rawValue)\($0.value)" }, ["DP>5"])
        XCTAssertEqual(query.nameFilter, "")
        XCTAssertEqual(query.refusedClauseWords, [])
    }

    func testTheQualityKeyWithSpacesIsAQualityBoundAndNoNameSearch() {
        let query = AnnotationTableDrawerView(frame: .zero).parseVariantFilterText("qual >= 30")
        XCTAssertEqual(query.minQuality, 30)
        XCTAssertTrue(query.minQualityInclusive)
        XCTAssertEqual(query.infoFilters.map(\.key), [])
        XCTAssertEqual(query.nameFilter, "")
    }

    func testTheTypeKeyWithSpacesIsTheTypeFilterOfTheFormWithNoSpace() {
        let drawer = AnnotationTableDrawerView(frame: .zero)
        let reference = drawer.parseVariantFilterText("type=SNP")
        XCTAssertNotNil(reference.explicitTypeFilter, "the form with no space")
        let query = drawer.parseVariantFilterText("type = SNP")
        XCTAssertEqual(query.explicitTypeFilter, reference.explicitTypeFilter)
        XCTAssertEqual(query.infoFilters.map(\.key), [])
        XCTAssertEqual(query.nameFilter, "")
    }

    func testTheFilterKeyWithSpacesIsTheFilterColumnValue() {
        let query = AnnotationTableDrawerView(frame: .zero).parseVariantFilterText("filter = PASS")
        XCTAssertEqual(query.filterValue, "PASS")
        XCTAssertEqual(query.nameFilter, "")
    }

    func testTheSampleCountKeyWithSpacesIsASampleCountBound() {
        let query = AnnotationTableDrawerView(frame: .zero).parseVariantFilterText("sc > 2")
        XCTAssertEqual(query.minSampleCount, 2)
        XCTAssertFalse(query.minSampleCountInclusive)
        XCTAssertEqual(query.nameFilter, "")
    }

    func testANameFollowedByAWordThatStartsWithAnOperatorIsStillANameSearch() {
        let query = AnnotationTableDrawerView(frame: .zero).parseVariantFilterText("rs1 <DEL>")
        XCTAssertEqual(query.nameFilter, "rs1 <DEL>")
        XCTAssertEqual(query.infoFilters.map(\.key), [])
    }
}
