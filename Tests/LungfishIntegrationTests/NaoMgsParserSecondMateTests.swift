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

    /// X4-2 review SF3, red at the base (the parser gave 34 hits and the import gave 3 unique reads for the taxon below). The
    /// four-row file proves that the parser and the import agree on a made-up file. The shipped file is real NAO-MGS output
    /// and holds all three lone shapes. In taxon 1187973 of the sample NY_PLC_009_20260318, the lone second mate of data row
    /// 34 (start 1360, forward, length 145) sits where the second mate of data row 35's pair sits, so it counts as a duplicate.
    func testParserAndImportCountTheSameHitsOnTheShippedPairedFixture() async throws {
        let url = TestFixtures.naomgs.virusHitsTsvGz
        let parser = NaoMgsResultParser()
        let hits = try await parser.parseVirusHits(at: url)
        let parsed = parser.aggregateByTaxon(hits)
        let dbURL = root.appendingPathComponent("shipped.sqlite")
        _ = try await NaoMgsDatabase.createStreaming(at: dbURL, from: [url])
        let rows = try NaoMgsDatabase(at: dbURL).fetchTaxonSummaryRows()

        XCTAssertEqual(hits.count, 68, "35 rows: 33 full pairs, a lone first mate and a lone second mate, so 68 placed mates")
        XCTAssertEqual(rows.map(\.hitCount).reduce(0, +), 68, "the import counts the same placed mates")
        // aggregateByTaxon groups across samples, so each taxon is compared with the import's rows summed over its samples.
        for summary in parsed {
            let imported = rows.filter { $0.taxId == summary.taxId }.map(\.hitCount).reduce(0, +)
            XCTAssertEqual(summary.hitCount, imported, "taxon \(summary.taxId): the parser's hits are the import's")
        }
        // The import names a sample without its lane, so the file's ...NY_PLC_009_20260318_S27_L001 and ..._S27_L002 are one row.
        // It holds four placed mates: the lone R1 of data row 33 (lane 2, start 1393), the lone R2 of row 34 and the pair of
        // row 35 (lane 1, both mates at 1360). Only the lone R2 shares a place, with the R2 of the pair.
        let taxon = try XCTUnwrap(
            rows.first { $0.sample.hasSuffix("NY_PLC_009_20260318") && $0.taxId == 1187973 },
            "Precondition: the shipped file has taxon 1187973 in the sample NY_PLC_009_20260318. Samples: \(Set(rows.map(\.sample)).sorted())"
        )
        let place = "the lone R2 of row 34 sits where row 35's pair's R2 sits, and no other mate shares a place"
        XCTAssertEqual(taxon.hitCount, 4, place)
        XCTAssertEqual(taxon.uniqueReadCount, 3, place)
        XCTAssertEqual(taxon.pcrDuplicateCount, 1, place)
    }
}
