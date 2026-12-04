// NaoMgsStreamMateScoresTests.swift - The streaming import scores each placed mate on its own (NAOMGS-STREAM-MATE-SCORES-SHARED)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishIO
import LungfishTestSupport

/// Ruling W3-BIO-A:24. The streaming import computed one identity and one score a row, from the first mate, and
/// added them once for each placed mate, so a pair whose second mate aligned worse read as well as its first. The
/// parser scores each mate on its own (`NaoMgsResultParser.swift`, `mateHit`), so the app's Avg Identity and Avg Bit
/// Score now agree with `nao-mgs summary`. On the ruling's table the first mate is 100 bases with edit distance 0 and
/// score 200, the second 50 bases with edit distance 5 and score 60: identities 100 and 90, scores 200 and 60.
final class NaoMgsStreamMateScoresTests: XCTestCase {
    private func importRow(minIdentity: Double = 0) async throws -> NaoMgsTaxonSummaryRow? {
        let folder = try TestTempDirectory.make(prefix: "naomgs-mate-scores")
        addTeardownBlock { TestTempDirectory.cleanup(folder) }
        let tsv = try NaoMgsMateCountFixtures.write(.withRevStart, in: folder)
        let databaseURL = folder.appendingPathComponent("hits.sqlite")
        _ = try await NaoMgsDatabase.createStreaming(at: databaseURL, from: [tsv], minIdentity: minIdentity)
        return try NaoMgsDatabase(at: databaseURL).fetchTaxonSummaryRows()
            .first { $0.taxId == NaoMgsMateCountFixtures.taxId }
    }

    /// Red at the base, which gave 100.0 and 200.0.
    func testAvgIdentityAndBitScoreAverageEachPlacedMate() async throws {
        let imported = try await importRow()
        let row = try XCTUnwrap(imported)
        XCTAssertEqual(row.hitCount, 6)
        XCTAssertEqual(row.avgIdentity, 95.0, accuracy: 1e-9, "(100 + 90) / 2 over three pairs")
        XCTAssertEqual(row.avgBitScore, 130.0, accuracy: 1e-9, "(200 + 60) / 2 over three pairs")
    }

    /// The identity floor stays a row test on the first mate's identity, so no row changes import.
    func testTheIdentityFloorStillTestsTheRow() async throws {
        let imported = try await importRow(minIdentity: 95)
        let kept = try XCTUnwrap(imported, "the rows' first mates are 100% identical")
        XCTAssertEqual(kept.hitCount, 6, "the floor keeps whole rows, so the 90% second mates stay")
    }
}
