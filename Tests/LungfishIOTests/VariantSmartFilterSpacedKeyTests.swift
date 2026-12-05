// VariantSmartFilterSpacedKeyTests.swift - A key the filter bar reads keeps a space next to its operator
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row VARIANT-FILTER-SPACED-INFO-OPERATOR (S3, lane W3A-19, from X4-7.md:63). A filter text with no `;` is cut at its spaces,
// and only a clause that opens with `Sample[` or `count(` took in a space next to its operator. `DP > 5`, `qual >= 30` and
// `type = SNP` fell into three tokens each, none of which the filter bar reads as a clause, so the bar searched variant
// names for them, found nothing and said nothing.
//
// A bare token that is a key the bar reads without the VCF header (the type, FILTER, QUAL and sample count keys, and the
// INFO keys the bar names itself) now opens a clause too, and takes in the next word when that word starts with an
// operator. Any other word stays a token of its own, so `rs1 <DEL>` is still two tokens.

import XCTest
@testable import LungfishIO

final class VariantSmartFilterSpacedKeyTests: XCTestCase {

    // MARK: - The row's three texts

    func testASpacedOperatorAfterTheDepthKeyIsOneToken() {
        XCTAssertEqual(VariantSmartFilter.tokens(of: "DP > 5"), ["DP>5"])
    }

    func testASpacedOperatorAfterTheTypeKeyIsOneToken() {
        XCTAssertEqual(VariantSmartFilter.tokens(of: "type = SNP"), ["type=SNP"])
    }

    func testASpacedOperatorAfterTheQualityKeyIsOneToken() {
        XCTAssertEqual(VariantSmartFilter.tokens(of: "qual >= 30"), ["qual>=30"])
    }

    // MARK: - The guard

    /// `rs1` is no key, so a word after it that starts with `<` is a token of its own.
    func testAWordThatStartsWithAnOperatorAfterANameIsNotTakenIn() {
        XCTAssertEqual(VariantSmartFilter.tokens(of: "rs1 <DEL>"), ["rs1", "<DEL>"])
    }

    // MARK: - Each key and spacing

    func testEachKeyTheBarReadsTakesInASpaceOnEitherSideOfItsOperator() {
        let spelled: [(String, String)] = [
            ("DP >5", "DP>5"),
            ("DP> 5", "DP>5"),
            ("dp > 5", "dp>5"),
            ("Qual < 10", "Qual<10"),
            ("quality = 30", "quality=30"),
            ("variant_type = SNP", "variant_type=SNP"),
            ("filter = PASS", "filter=PASS"),
            ("filter != PASS", "filter!=PASS"),
            ("sc >= 2", "sc>=2"),
            ("samples < 3", "samples<3"),
            ("samplecount >= 2", "samplecount>=2"),
            ("MQ >= 40", "MQ>=40"),
            ("AF > 0.05", "AF>0.05"),
            ("impact = HIGH", "impact=HIGH"),
        ]
        for (text, token) in spelled {
            XCTAssertEqual(VariantSmartFilter.tokens(of: text), [token], text)
        }
    }

    // MARK: - Every other word keeps its own token

    func testTheWordsAroundAKeyClauseAreCutAtSpacesAsBefore() {
        XCTAssertEqual(VariantSmartFilter.tokens(of: "rs1 DP > 5 rs2"), ["rs1", "DP>5", "rs2"])
        XCTAssertEqual(VariantSmartFilter.tokens(of: "DP > 5 qual >= 30"), ["DP>5", "qual>=30"])
    }

    /// A key clause that holds its value is whole, so a word after it that starts with an operator is not taken in.
    func testAWordAfterAWholeKeyClauseIsNotTakenIn() {
        XCTAssertEqual(VariantSmartFilter.tokens(of: "DP>5 <DEL>"), ["DP>5", "<DEL>"])
        XCTAssertEqual(VariantSmartFilter.tokens(of: "DP > 5 <DEL>"), ["DP>5", "<DEL>"])
    }

    /// A key followed by a word that does not start with an operator is a name search, as before.
    func testAKeyWithNoOperatorAfterItStaysAWordOfItsOwn() {
        XCTAssertEqual(VariantSmartFilter.tokens(of: "type SNP"), ["type", "SNP"])
        XCTAssertEqual(VariantSmartFilter.tokens(of: "DP rs1"), ["DP", "rs1"])
    }
}
