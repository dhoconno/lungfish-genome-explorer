// NaoMgsStreamSecondMateStartTests.swift - A second mate with no start counts no hit (NAOMGS-STREAM-R2-NO-REV-START-DUPLICATE)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishIO
import LungfishTestSupport

/// Ruling W3-BIO-A:23. The streaming import counted a second mate whose table has no `prim_align_ref_start_rev`
/// column as a hit, but gave it no place, so it could never be unique. On three pairs it gave hits 6 and unique 3, a
/// false duplicate for every pair. A mate counts where its place is known, as the parser's rule says, and the import
/// warns once that the file cannot place second mates.
final class NaoMgsStreamSecondMateStartTests: XCTestCase {
    private func importTable(_ table: NaoMgsMateCountFixtures.Table) async throws -> (
        result: NaoMgsDatabase.StreamingImportResult, row: NaoMgsTaxonSummaryRow
    ) {
        let folder = try TestTempDirectory.make(prefix: "naomgs-rev-start")
        addTeardownBlock { TestTempDirectory.cleanup(folder) }
        let tsv = try NaoMgsMateCountFixtures.write(table, in: folder)
        let databaseURL = folder.appendingPathComponent("hits.sqlite")
        let result = try await NaoMgsDatabase.createStreaming(at: databaseURL, from: [tsv])
        let rows = try NaoMgsDatabase(at: databaseURL).fetchTaxonSummaryRows()
        let row = try XCTUnwrap(rows.first { $0.taxId == NaoMgsMateCountFixtures.taxId }, "the taxon has a row: \(rows)")
        return (result, row)
    }

    /// Red at the base, which gave hits 6 and unique 3.
    func testATableWithNoSecondMateStartCountsEachFirstMateOnce() async throws {
        let row = try await importTable(.noRevStart).row
        XCTAssertEqual(row.hitCount, 3, "three placed first mates; a second mate with no start is not placed")
        XCTAssertEqual(row.uniqueReadCount, 3, "the three first mates sit at three places")
        XCTAssertEqual(row.pcrDuplicateCount, 0, "no mate is a duplicate")
    }

    /// The same pairs with second-mate starts keep counting both mates.
    func testATableWithSecondMateStartsCountsBothMates() async throws {
        let row = try await importTable(.withRevStart).row
        XCTAssertEqual(row.hitCount, 6)
        XCTAssertEqual(row.uniqueReadCount, 6)
    }

    /// Red at the base, which had no warning. A table with second-mate sequences and no start column says why the
    /// second mates count nothing, once, and a table with the column says nothing.
    func testATableWithSecondMatesButNoStartColumnWarnsOnce() async throws {
        let noStarts = try await importTable(.noRevStart).result
        XCTAssertEqual(noStarts.warnings, [
            "This file has no prim_align_ref_start_rev column, so LGE cannot place second mates and counts first mates "
                + "only. NAO-MGS v2 writes that column.",
        ])
        let withStarts = try await importTable(.withRevStart).result
        XCTAssertEqual(withStarts.warnings, [])
    }
}
