// NaoMgsPlacedReadCountTests.swift - The import counts read pairs and placed mates apart (NAOMGS-HITS-COUNT-MATES-WORDS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishIO
import LungfishTestSupport

/// Ruling W3-BIO-A:25. `hitCount` counts the table's rows, which are read pairs, while taxon rows and the viewer's
/// total count placed mates, so one word named two numbers. The streaming import now also counts the placed mates,
/// and the manifest keeps both. A manifest written before this row has no placed count.
final class NaoMgsPlacedReadCountTests: XCTestCase {
    /// Red at the base, which counted rows only.
    func testTheStreamCountsReadPairsAndPlacedMates() async throws {
        let folder = try TestTempDirectory.make(prefix: "naomgs-placed-reads")
        addTeardownBlock { TestTempDirectory.cleanup(folder) }
        let tsv = try NaoMgsMateCountFixtures.write(.withRevStart, in: folder)
        let databaseURL = folder.appendingPathComponent("hits.sqlite")
        let result = try await NaoMgsDatabase.createStreaming(at: databaseURL, from: [tsv])
        XCTAssertEqual(result.hitCount, 3, "three rows, three read pairs")
        XCTAssertEqual(result.placedReadCount, 6, "both mates of each pair are placed")
        XCTAssertEqual(
            try NaoMgsDatabase(at: databaseURL).totalHitCount(), result.placedReadCount,
            "the placed count is the viewer's total"
        )
    }

    func testTheManifestKeepsBothCountsAndAnOlderOneHasNoPlacedCount() throws {
        let manifest = NaoMgsManifest(
            sampleName: "S1", sourceFilePath: "/data/with_rev_start.tsv", hitCount: 3, taxonCount: 1, placedReadCount: 6
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let data = try encoder.encode(manifest)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["hitCount"] as? Int, 3)
        XCTAssertEqual(json["placedReadCount"] as? Int, 6)
        XCTAssertEqual(try decoder.decode(NaoMgsManifest.self, from: data).placedReadCount, 6)

        var older = json
        older.removeValue(forKey: "placedReadCount")
        let olderData = try JSONSerialization.data(withJSONObject: older)
        let decodedOlder = try decoder.decode(NaoMgsManifest.self, from: olderData)
        XCTAssertEqual(decodedOlder.hitCount, 3)
        XCTAssertNil(decodedOlder.placedReadCount, "a manifest from before this row reads with no placed count")
    }
}
