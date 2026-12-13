// FASTQAmpliconsTableTests.swift - The Amplicons tab's table, read from a child's amplicons.tsv
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishApp

final class FASTQAmpliconsTableTests: XCTestCase {
    /// As `AmpliconChildWriter.writeAmpliconsTable` writes it for a paired child.
    private static let pairedText = """
        group\tunit\tname\tunits_in\tdropped_by_quality\tdropped_by_length\ttopped_up\tkept\tresult
        1\tpair\tSARS-CoV-2_1\t2500\t120\t0\t0\t1000\tCapped
        2\tpair\tSARS-CoV-2_2\t640\t0\t0\t0\t640\tAll kept
        unassigned\tpair\tunassigned\t15\t0\t0\t3\t15\tAll kept

        """

    func testTheTableTakesThePlansColumnsAndWords() throws {
        let table = try FASTQAmpliconsTable.parse(Self.pairedText)
        XCTAssertEqual(FASTQAmpliconsTable.columnTitles,
                       ["Amplicon", "Reads In", "Below Quality Floor", "Added Back", "Kept", "Result"])
        XCTAssertEqual(table.unit, .pair)
        XCTAssertEqual(table.caption, "Counts are read pairs.")
        XCTAssertEqual(table.rows.map(\.amplicon), ["SARS-CoV-2_1", "SARS-CoV-2_2", "Unassigned"])
        XCTAssertEqual(table.rows.map(\.result), ["Capped", "All Kept", "All Kept"])
        XCTAssertEqual(table.rows[0].cells, ["SARS-CoV-2_1", "2,500", "120", "0", "1,000", "Capped"])
        XCTAssertEqual(table.rows[2].addedBack, 3)
    }

    func testASingleReadChildSaysReads() throws {
        let text = Self.pairedText.replacingOccurrences(of: "\tpair\t", with: "\tread\t")
        XCTAssertEqual(try FASTQAmpliconsTable.parse(text).caption, "Counts are reads.")
    }

    func testCopyAsTSVHoldsTheTitlesAndPlainNumbers() throws {
        let tsv = try FASTQAmpliconsTable.parse(Self.pairedText).tsv
        XCTAssertEqual(tsv.split(separator: "\n").map(String.init), [
            "Amplicon\tReads In\tBelow Quality Floor\tAdded Back\tKept\tResult",
            "SARS-CoV-2_1\t2500\t120\t0\t1000\tCapped",
            "SARS-CoV-2_2\t640\t0\t0\t640\tAll Kept",
            "Unassigned\t15\t0\t3\t15\tAll Kept",
        ])
    }

    func testAFileThatIsNotTheTableIsRefusedWithItsLine() {
        XCTAssertThrowsError(try FASTQAmpliconsTable.parse("group\tname\n1\tx\n")) { error in
            XCTAssertEqual(error as? FASTQAmpliconsTable.ReadError, .notAnAmpliconsTable)
        }
        let bad = Self.pairedText.replacingOccurrences(of: "\t640\t0", with: "\tmany\t0")
        XCTAssertThrowsError(try FASTQAmpliconsTable.parse(bad)) { error in
            XCTAssertEqual(error as? FASTQAmpliconsTable.ReadError, .badRow(line: 3))
        }
    }

    func testTheTabShowsOnlyForABundleThatHoldsTheTable() async throws {
        let root = try TestTempDirectory.make(prefix: "amplicons-table")
        defer { TestTempDirectory.cleanup(root) }
        let child = root.appendingPathComponent("amplicon-cap-n1000.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        XCTAssertFalse(FASTQAmpliconsTable.isPresent(in: child))
        let none = try await FASTQAmpliconsTable.load(from: child)
        XCTAssertNil(none, "no tab without amplicons.tsv")

        try Data(Self.pairedText.utf8).write(to: child.appendingPathComponent("amplicons.tsv"))
        XCTAssertTrue(FASTQAmpliconsTable.isPresent(in: child))
        let loaded = try await FASTQAmpliconsTable.load(from: child)
        XCTAssertEqual(loaded, try FASTQAmpliconsTable.parse(Self.pairedText))
    }
}
