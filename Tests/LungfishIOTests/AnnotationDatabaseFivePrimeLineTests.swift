// AnnotationDatabaseFivePrimeLineTests.swift - Which line of a merged GFF3 row is its 5' line
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishIO

final class AnnotationDatabaseFivePrimeLineTests: XCTestCase {
    /// The two lines of a CDS across the origin, 1-based, in file order of a file that lists the low line first.
    private let lines = [(start: 1, end: 100), (start: 4901, end: 5000)]

    /// A text that names exactly the lines gives its first part on plus and its last part under `complement(`.
    func testATextNamingTheLinesGivesTheFivePrimeLine() {
        XCTAssertEqual(AnnotationDatabase.fivePrimeLine(of: lines, strand: "+", location: "join(4901..5000,1..100)"), 1)
        XCTAssertEqual(AnnotationDatabase.fivePrimeLine(of: lines, strand: "-", location: "complement(join(4901..5000,1..100))"), 0)
        XCTAssertEqual(AnnotationDatabase.fivePrimeLine(of: lines, strand: "+", location: "join(4901..5000%2C1..100)"), 1)
    }

    /// An ascending text agrees with the coordinate rule, so no ordinary GenBank join moves.
    func testAnAscendingTextGivesTheLineTheCoordinatesGive() {
        XCTAssertEqual(AnnotationDatabase.fivePrimeLine(of: lines, strand: "+", location: "join(1..100,4901..5000)"), 0)
        XCTAssertEqual(AnnotationDatabase.fivePrimeLine(of: lines, strand: "-", location: "complement(join(1..100,4901..5000))"), 1)
    }

    /// No text, a text that names other spans and a text that is no location keep the coordinate rule: the lowest start on
    /// plus, the highest end on minus, and the first line on a tie.
    func testNoTextOrAnotherTextKeepsTheCoordinateRule() {
        XCTAssertEqual(AnnotationDatabase.fivePrimeLine(of: lines, strand: "+", location: nil), 0)
        XCTAssertEqual(AnnotationDatabase.fivePrimeLine(of: lines, strand: "-", location: nil), 1)
        XCTAssertEqual(AnnotationDatabase.fivePrimeLine(of: lines, strand: "+", location: "join(4901..5000,2..100)"), 0)
        XCTAssertEqual(AnnotationDatabase.fivePrimeLine(of: lines, strand: "-", location: "complement(join(4901..5000,2..100))"), 1)
        XCTAssertEqual(AnnotationDatabase.fivePrimeLine(of: lines, strand: "+", location: "not a location"), 0)
        let repeated = [(start: 1, end: 100), (start: 1, end: 100)]
        XCTAssertEqual(AnnotationDatabase.fivePrimeLine(of: repeated, strand: "+", location: nil), 0)
        XCTAssertEqual(AnnotationDatabase.fivePrimeLine(of: repeated, strand: "-", location: nil), 0)
    }
}
