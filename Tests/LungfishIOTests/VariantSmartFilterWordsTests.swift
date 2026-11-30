// VariantSmartFilterWordsTests.swift - The words of a refused smart-filter clause say what to write
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row VARIANT-SMARTFILTER-WORDS-NO-STEP (S3, lane X4-7). "Unsupported smart-filter clause: X" said what happened and not what
// to try next. A person who typed `sample[A].GT=1/1` (a lower-case s) or `Sample[A]GT=1/1` (no dot after the bracket) read the
// clause back and saw no difference from the form the parser takes. The words now name the clause form, `Sample[name].GT=1/1`
// with its capital S and the dot after the closing bracket, and the three fields, GT, AF and DP. The first sentence is the
// one the parser always gave, so a script or a manual that quotes it still finds it.

import XCTest
@testable import LungfishIO

final class VariantSmartFilterWordsTests: XCTestCase {

    private static let clauseStep =
        "Write it as Sample[name].GT=1/1, with a capital S, a dot after the bracket, and GT, AF or DP as the field."

    func testAnUnsupportedClauseNamesTheClauseFormAndTheFields() {
        XCTAssertEqual(
            VariantSmartFilterError.unsupportedClause("sample[A].GT=1/1").errorDescription,
            "Unsupported smart-filter clause: sample[A].GT=1/1. " + Self.clauseStep)
    }

    func testAnUnsupportedFieldNamesTheFields() {
        XCTAssertEqual(
            VariantSmartFilterError.unsupportedField("GTT").errorDescription,
            "Unsupported sample field: GTT. Use GT, AF or DP, as in Sample[name].GT=1/1.")
    }

    /// The words come from the parser's own refusals, so each shape of a clause it cannot read carries the step.
    func testTheClausesTheParserRefusesCarryTheStep() {
        let refused = [
            "sample[A].GT=1/1",     // a lower-case s
            "Sample[A]GT=1/1",      // no dot after the bracket
            "Sample[A].GT",         // no operator
            "Sample[A]=1",          // no field
            "Sample[A].DP>Sample[B].GT",  // two different fields
        ]
        for text in refused {
            XCTAssertThrowsError(try VariantSmartFilter.parse(text), text) { error in
                XCTAssertEqual(
                    error.localizedDescription, "Unsupported smart-filter clause: \(text). " + Self.clauseStep, text)
            }
        }
    }

    func testAnUnknownFieldTheParserRefusesNamesTheFields() {
        XCTAssertThrowsError(try VariantSmartFilter.parse("Sample[A].GTT=1/1")) { error in
            XCTAssertEqual(
                error.localizedDescription, "Unsupported sample field: GTT. Use GT, AF or DP, as in Sample[name].GT=1/1.")
        }
    }

    /// The refusals that already say what to write keep their words.
    func testTheOtherRefusalsKeepTheirWords() {
        XCTAssertThrowsError(try VariantSmartFilter.parse("Sample[A].DP>abc")) { error in
            XCTAssertEqual(error.localizedDescription, "Expected a numeric smart-filter value, found: abc")
        }
        XCTAssertThrowsError(try VariantSmartFilter.parse("count(Sample[*].GT=1/1)>=x")) { error in
            XCTAssertEqual(error.localizedDescription, "Expected an integer count threshold, found: x")
        }
        XCTAssertThrowsError(try VariantSmartFilter.parse(" ; ")) { error in
            XCTAssertEqual(error.localizedDescription, "Filter is empty.")
        }
    }
}
