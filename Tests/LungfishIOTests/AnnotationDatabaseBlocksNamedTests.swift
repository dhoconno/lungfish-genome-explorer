// AnnotationDatabaseBlocksNamedTests.swift - Which parts a one-line GFF3 row takes from its location text
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishTestSupport
import XCTest
@testable import LungfishIO

final class AnnotationDatabaseBlocksNamedTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "blocks-named")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// The blocks `text` gives a line from base 101 to 400 (0-based 100 to 400) as "count|sizes|starts", or nil.
    private func blocks(_ text: String?, line: (start: Int, end: Int) = (start: 100, end: 400)) -> String? {
        AnnotationDatabase.blocksNamed(by: text, line: line).map { "\($0.count)|\($0.sizes)|\($0.starts)" }
    }

    /// Parts that reach both ends of the line give its blocks, ascending, whatever the order, strand, percent-encoding or
    /// spacing of the text.
    func testPartsThatReachBothEndsOfTheLineGiveItsBlocks() {
        XCTAssertEqual(blocks("join(101..200,301..400)"), "2|100,100|0,200")
        XCTAssertEqual(blocks("complement(join(101..200,301..400))"), "2|100,100|0,200")
        XCTAssertEqual(blocks("join(101..200%2C301..400)"), "2|100,100|0,200")
        XCTAssertEqual(blocks("join(101..200, 301..400)"), "2|100,100|0,200")
        XCTAssertEqual(blocks("order(101..150,201..250,301..400)"), "3|50,50,100|0,100,200")
        XCTAssertEqual(blocks("join(4990..5000,1..10)", line: (start: 0, end: 5000)), "2|10,11|0,4989")
    }

    /// Everything else keeps the line as one part: no text, one part, parts that stop short of the line or run past it,
    /// parts that overlap or repeat, a part in another record, a text that is no location, and a span written across
    /// the origin (`4990..10`), which needs the record's length and is not read.
    func testAnythingElseKeepsTheLineAsOnePart() {
        XCTAssertNil(blocks(nil), "no text, as in every file another tool writes")
        XCTAssertNil(blocks("101..400"), "one part")
        XCTAssertNil(blocks("complement(101..400)"), "one part")
        XCTAssertNil(blocks("join(101..200,301..350)"), "the last part stops short of the line")
        XCTAssertNil(blocks("join(111..200,301..400)"), "the first part starts after the line starts")
        XCTAssertNil(blocks("join(101..200,301..450)"), "the last part runs past the line")
        XCTAssertNil(blocks("join(91..200,301..400)"), "the first part starts before the line")
        XCTAssertNil(blocks("join(101..300,201..400)"), "overlapping parts")
        XCTAssertNil(blocks("join(101..200,101..200,301..400)"), "a repeated part")
        XCTAssertNil(blocks("join(101..200,AB123456.1:301..400)"), "a part in another record")
        XCTAssertNil(blocks("not a location"))
        XCTAssertNil(blocks("4990..10", line: (start: 0, end: 5000)), "a span across the origin is not read")
    }

    /// The import gives a one-line row that is not a CDS the parts its text names, and keeps a one-line CDS, a line with no
    /// text and a line whose text stops short of it as one part.
    func testTheImportBuildsPartsForARowThatIsNotACDS() async throws {
        let lines = [
            "##gff-version 3",
            "chrT\ttest\tmRNA\t101\t400\t.\t+\t.\tID=m1;Name=m1;_lf_raw_genbank_location=join(101..200%2C301..400)",
            "chrT\ttest\tCDS\t101\t400\t.\t+\t0\tID=c1;Name=c1;_lf_raw_genbank_location=join(101..200%2C301..400)",
            "chrT\ttest\tmRNA\t501\t800\t.\t+\t.\tID=m2;Name=m2",
            "chrT\ttest\tmRNA\t901\t1200\t.\t+\t.\tID=m3;Name=m3;_lf_raw_genbank_location=join(901..1000%2C1101..1150)",
        ]
        let url = root.appendingPathComponent("named.gff3"), databaseURL = root.appendingPathComponent("named.db")
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        _ = try await AnnotationDatabase.createFromGFF3(gffURL: url, outputURL: databaseURL)
        let rows = try AnnotationDatabase(url: databaseURL).queryByRegion(chromosome: "chrT", start: 0, end: 100_000, limit: 100)
        let shapes = Dictionary(uniqueKeysWithValues: rows.map {
            ($0.name, "\($0.blockCount ?? 1)|\($0.blockSizes ?? "-")|\($0.blockStarts ?? "-")")
        })
        XCTAssertEqual(shapes["m1"], "2|100,100|0,200", "an mRNA takes its parts from its text")
        XCTAssertEqual(shapes["c1"], "1|-|-", "a CDS keeps one part, so its column 8 stays the phase of one block")
        XCTAssertEqual(shapes["m2"], "1|-|-", "a line with no text keeps one part")
        XCTAssertEqual(shapes["m3"], "1|-|-", "a text that stops short of its line keeps one part")
    }
}
