// VariantSmartFilterBracketEdgeTests.swift - A field reference that ends at its closing bracket is refused, not crashed on
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W8-3, finding 3 of the lane report. `parseSampleReference` read the character after the closing `]` of a field
// reference with `text[text.index(after: close)]`, which is out of bounds when the `]` ends the text. A clause such as
// `Sample[A]=1`, where the field was forgotten, reached it, and the process trapped. The clause is refused with the
// words of `VariantSmartFilterError.unsupportedClause` ("Unsupported smart-filter clause: ...") instead.

import XCTest
@testable import LungfishIO

final class VariantSmartFilterBracketEdgeTests: XCTestCase {

    /// Each clause holds a field reference whose `]` is the last character of the text left of the operator.
    private static let clauses = [
        "Sample[A]=1",
        "Sample[A]>5",
        "Sample[A]!=Sample[B].GT",
        "Sample[A].GT=Sample[B]",
        "count(Sample[A]=1)>=2",
        "Sample[A=B]=1",
    ]

    func testAFieldReferenceThatEndsAtItsBracketIsRefusedWithWords() {
        for clause in Self.clauses {
            XCTAssertThrowsError(try VariantSmartFilter.parse(clause), clause) { error in
                guard let refused = error as? VariantSmartFilterError, case .unsupportedClause(let text) = refused else {
                    XCTFail("\(clause): \(error)")
                    return
                }
                XCTAssertTrue(text.contains("Sample["), "\(clause): the words name the clause, found \(text)")
                XCTAssertTrue(
                    refused.errorDescription?.hasPrefix("Unsupported smart-filter clause: \(text). ") == true,
                    "\(clause): the words of the refusal, found \(refused.errorDescription ?? "none")")
            }
        }
    }

    /// Guard. A well-formed clause with the field after the bracket still parses.
    func testAWellFormedClauseStillParses() throws {
        let filter = try VariantSmartFilter.parse("Sample[A].GT=1/1")
        XCTAssertEqual(filter.predicates.map(\.description), ["Sample[A].GT=1/1"])
    }
}
