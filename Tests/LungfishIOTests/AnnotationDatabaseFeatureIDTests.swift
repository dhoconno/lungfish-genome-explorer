// SPDX-License-Identifier: MIT

import Foundation
import LungfishTestSupport
import XCTest
@testable import LungfishIO

final class AnnotationDatabaseFeatureIDTests: XCTestCase {
    private func id(_ value: String) -> AnnotationDatabase.ColumnFilterClause {
        .init(key: "attr_ID", op: "=", value: value)
    }

    private func fixture(_ root: URL) throws -> AnnotationDatabase {
        let bed = root.appendingPathComponent("features.bed")
        let db = root.appendingPathComponent("features.db")
        let records: [(String, String, String, String)] = [
            ("chr6", "A child", "exon", "ID=exon:ENST00000396634.5:1;Parent=ENST00000396634.5"),
            ("chr6", "A prefix", "CDS", "ID=CDS:ENST00000396634.5;Parent=ENST00000396634.5"),
            ("chr6", "Other", "gene", "gene_id=ENST00000396634.5;ID=ENST00000396634.50"),
            ("chr6", "Transcript", "transcript", "ID=ENST00000396634.5;gene=HLA-A;Note=one%20two"),
            ("chr6", "Encoded", "exon", "ID=a%3Ab%25_c;Name=encoded"),
            ("chr7", "Later", "CDS", "Name=other;ID=\"a%3Ab%25_c\""),
            ("chr6", "Repeat", "gene", "ID=obsolete;ID=final%3Aid"),
            ("chr6", "GTF", "gene", "ID \"GTF-ID\";"),
            ("chr6", "Missing", "gene", "ID=.;gene=HLA-A"),
            ("chr6", "Malformed", "gene", "ID;bad;Note=ENST00000396634.5"),
            ("chr6", "NUL", "gene", "ID=prefix%00rest")
        ]
        let lines = records.enumerated().map { i, row in
            "\(row.0)\t\(i)\t\(i + 1)\t\(row.1)\t0\t+\t\(i)\t\(i + 1)\t0\t1\t1\t0\t\(row.2)\t\(row.3)"
        }
        try (lines.joined(separator: "\n") + "\n").write(to: bed, atomically: true, encoding: .utf8)
        try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: db)
        return try AnnotationDatabase(url: db)
    }

    func testExactFeatureIDBeforeLimitCountAndExport() throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let db = try fixture(root)
        for (key, type) in [
            ("ENST00000396634.5", "transcript"),
            ("exon:ENST00000396634.5:1", "exon"),
            ("CDS:ENST00000396634.5", "CDS")
        ] {
            let filter = [id(key)]
            let rows = db.queryForTable(columnFilters: filter, limit: 1)
            XCTAssertEqual(rows.map(\.type), [type])
            XCTAssertEqual(db.queryCountForTable(columnFilters: filter), 1)
            let exported = try db.queryForTableExport(columnFilters: filter, limit: 1)
            XCTAssertEqual(exported.map(\.rowID), rows.map(\.rowID))
        }
        XCTAssertEqual(db.queryForTable(nameFilter: "HLA-A").count, 2)
        XCTAssertTrue(db.queryForTable(nameFilter: "ENST00000396634.5").isEmpty)
        XCTAssertEqual(db.queryForTable(types: ["gene"], columnFilters: [id("ENST00000396634.5")]).count, 0)
    }

    func testEscapingScopeAndMalformedValues() throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let db = try fixture(root)
        XCTAssertEqual(db.queryCountForTable(columnFilters: [id("a:b%_c")]), 2)
        let records = db.queryForTable(columnFilters: [id("a:b%_c")], allowedChromosomes: ["chr7"])
        XCTAssertEqual(records.map(\.name), ["Later"])
        XCTAssertEqual(db.queryForTable(columnFilters: [id("final:id")]).map(\.name), ["Repeat"])
        XCTAssertEqual(db.queryForTable(columnFilters: [id("GTF-ID")]).map(\.name), ["GTF"])
        for key in ["", ".", "%", "_", "obsolete", "enst00000396634.5", "ENST00000396634",
                    "prefix", "ENST00000396634.5\u{0}suffix", "' OR 1=1 --"] {
            XCTAssertEqual(db.queryCountForTable(columnFilters: [id(key)]), 0, key)
        }
    }
}
