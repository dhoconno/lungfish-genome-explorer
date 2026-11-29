// AnnotationDatabasePlaceholderIDTests.swift - A GFF3 `ID=.` or empty ID is no ID
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// MULTIPART-PLACEHOLDER-ID-MERGES-SEPARATE-FEATURES (S1, PR-10 row 5, rulings/PROBE-S1.md items 4 and 5). The import
// took `ID=.` for an ID, so every `ID=.` exon of one type on one strand of a sequence joined one row: three unrelated
// 100 bp exons became one 2.1 kb feature named `.` with three parts, and the feature count fell from 3 to 1 with no
// word. In a GFF3 column `.` means no value, so `ID=.` and an empty ID are no ID. A real ID shared by two lines is
// still one feature of two parts.

import Foundation
import LungfishTestSupport
import XCTest
@testable import LungfishIO

final class AnnotationDatabasePlaceholderIDTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "placeholder-id")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// The probe's seven lines (`probes/PR-10.md:68`) with `id` as the three exons' ID attribute: three exons, two
    /// exon lines that share the real ID `exon`, and two genes.
    private func importProbeLines(exonID id: String, file: String) async throws -> [AnnotationDatabaseRecord] {
        let lines = [
            "chrT\ttest\texon\t101\t200\t.\t+\t.\tID=\(id)",
            "chrT\ttest\texon\t1101\t1200\t.\t+\t.\tID=\(id)",
            "chrT\ttest\texon\t2101\t2200\t.\t+\t.\tID=\(id)",
            "chrT\ttest\texon\t3101\t3200\t.\t+\t.\tID=exon",
            "chrT\ttest\texon\t4101\t4200\t.\t+\t.\tID=exon",
            "chrT\ttest\tgene\t5101\t5200\t.\t+\t.\tID=g1",
            "chrT\ttest\tgene\t5301\t5400\t.\t+\t.\tID=g2",
        ]
        let sourceURL = root.appendingPathComponent(file)
        try (lines.joined(separator: "\n") + "\n").write(to: sourceURL, atomically: true, encoding: .utf8)
        let databaseURL = root.appendingPathComponent("\(file).db")
        _ = try await AnnotationDatabase.createFromGFF3(gffURL: sourceURL, outputURL: databaseURL)
        return try AnnotationDatabase(url: databaseURL)
            .queryByRegion(chromosome: "chrT", start: 0, end: 100_000, limit: 1000)
    }

    private func assertThreeExonsStayThree(
        _ rows: [AnnotationDatabaseRecord], _ label: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        let placeholders = rows.filter { $0.type == "exon" && $0.start < 3000 }
        XCTAssertEqual(placeholders.count, 3, "\(label): three exon lines with no ID are three rows. \(placeholders)",
                       file: file, line: line)
        XCTAssertEqual(placeholders.map { "\($0.start)-\($0.end)" }.sorted(), ["100-200", "1100-1200", "2100-2200"],
                       "\(label): each row is its own line's span", file: file, line: line)
        XCTAssertTrue(placeholders.allSatisfy { $0.blockCount == nil }, "\(label): no row has parts", file: file, line: line)
        XCTAssertFalse(placeholders.contains { $0.name == "." }, "\(label): no row is named after the placeholder",
                       file: file, line: line)
    }

    /// The shared real ID still makes one two-part row, and the genes stay two rows.
    private func assertTheRealIDStillJoins(
        _ rows: [AnnotationDatabaseRecord], _ label: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        let joined = rows.filter { $0.type == "exon" && $0.start >= 3000 }
        XCTAssertEqual(joined.count, 1, "\(label): two lines with ID=exon are one row", file: file, line: line)
        XCTAssertEqual(joined.first.map { [$0.start, $0.end] }, [3100, 4200], "\(label)", file: file, line: line)
        XCTAssertEqual(joined.first?.blockCount, 2, "\(label)", file: file, line: line)
        XCTAssertEqual(joined.first?.blockSizes, "100,100", "\(label)", file: file, line: line)
        XCTAssertEqual(joined.first?.blockStarts, "0,1000", "\(label)", file: file, line: line)
        XCTAssertEqual(rows.filter { $0.type == "gene" }.count, 2, "\(label): two genes", file: file, line: line)
    }

    func testThreeExonLinesWithThePlaceholderIDDotAreThreeRows() async throws {
        let rows = try await importProbeLines(exonID: ".", file: "dot.gff3")
        assertThreeExonsStayThree(rows, "ID=.")
        assertTheRealIDStillJoins(rows, "ID=.")
        XCTAssertEqual(rows.count, 6, "seven lines are six features. \(rows.map { "\($0.name):\($0.start)" })")
    }

    func testThreeExonLinesWithAnEmptyIDAreThreeRows() async throws {
        let rows = try await importProbeLines(exonID: "", file: "empty.gff3")
        assertThreeExonsStayThree(rows, "ID=")
        assertTheRealIDStillJoins(rows, "ID=")
        XCTAssertEqual(rows.count, 6, "seven lines are six features. \(rows.map { "\($0.name):\($0.start)" })")
    }
}
