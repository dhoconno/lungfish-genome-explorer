// NaoMgsParserSecondMateTests.swift - The parser counts each placed mate, as the import does (NAOMGS-PARSER-DROPS-SECOND-MATE)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishIO
import LungfishTestSupport

/// `NaoMgsResultParser` made one hit of each NAO-MGS row from the first mate's columns and dropped a row whose first
/// mate was `NA`, so `lungfish-cli nao-mgs summary`, `nao-mgs import` and `NaoMgsDatabase.create(at:hits:)` counted 3 hits
/// on a file where the streaming import, which the app opens, counts 6 (ruling W2-BIO R-3, NAOMGS-CREATE-HITS-PER-PAIR).
/// The parser now emits one hit for each placed mate and keeps a row whose only placed mate is the second.
final class NaoMgsParserSecondMateTests: XCTestCase {
    /// Four rows of one taxon: two full pairs, one row with only the first mate placed and one with only the second.
    private static let fourRowFile = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/naomgs/paired-mates/virus_hits_final.tsv")

    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "naomgs-second-mate")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    /// The streaming import's taxon row for the file, the count the app's table and summary show.
    private func streamingTaxonRow() async throws -> NaoMgsTaxonSummaryRow {
        let dbURL = root.appendingPathComponent("streaming.sqlite")
        _ = try await NaoMgsDatabase.createStreaming(at: dbURL, from: [Self.fourRowFile])
        return try XCTUnwrap(try NaoMgsDatabase(at: dbURL).fetchTaxonSummaryRows().first)
    }

    /// Red at the base, with 3 hits. The parser and its taxon summary count the six placed mates the import counts.
    func testParserTaxonHitsEqualTheStreamingImportsOnAPairedFile() async throws {
        let parser = NaoMgsResultParser()
        let hits = try await parser.parseVirusHits(at: Self.fourRowFile)
        let summary = try XCTUnwrap(parser.aggregateByTaxon(hits).first)
        let streaming = try await streamingTaxonRow()

        XCTAssertEqual(streaming.hitCount, 6, "the import counts six placed mates")
        XCTAssertEqual(hits.count, 6, "one hit for each placed mate")
        XCTAssertEqual(summary.hitCount, streaming.hitCount, "the parser's taxon hits are the import's")
        XCTAssertEqual(
            hits.map(\.refStart).sorted(), [100, 300, 500, 700, 900, 1200],
            "each mate at its own start, the second-mate-only row's at 1200"
        )
        XCTAssertEqual(hits.filter(\.isReverseComplement).count, 3, "the three placed second mates keep their strand")
    }

    /// Red at the base, with 3 hits. `create(at:hits:)` on the parsed hits counts what the streaming import counts.
    func testCreateFromParsedHitsCountsEachPlacedMate() async throws {
        let hits = try await NaoMgsResultParser().parseVirusHits(at: Self.fourRowFile)
        let dbURL = root.appendingPathComponent("created.sqlite")
        let created = try XCTUnwrap(try NaoMgsDatabase.create(at: dbURL, hits: hits).fetchTaxonSummaryRows().first)
        let streaming = try await streamingTaxonRow()

        XCTAssertEqual(created.hitCount, 6, "six placed mates")
        XCTAssertEqual(created.hitCount, streaming.hitCount)
        XCTAssertEqual(created.uniqueReadCount, streaming.uniqueReadCount, "no two mates share a place, so all are unique")
    }
}
