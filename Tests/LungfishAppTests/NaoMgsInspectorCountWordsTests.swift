// NaoMgsInspectorCountWordsTests.swift - The Inspector's NAO-MGS block names the unit of each count (NAOMGS-HITS-COUNT-MATES-WORDS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishApp
import LungfishIO

/// Ruling W3-BIO-A:25. The block's "Virus Hits" showed the manifest's `hitCount`, the table's rows (read pairs),
/// while the viewer's total shows placed mates: two numbers for one word. The block now names read pairs, and adds
/// placed mates when the manifest holds them. A manifest written before this row shows read pairs only.
@MainActor
final class NaoMgsInspectorCountWordsTests: XCTestCase {
    /// Red at the base, which showed one "Virus Hits" row.
    func testTheBlockShowsReadPairsAndPlacedMates() {
        let manifest = NaoMgsManifest(
            sampleName: "S1", sourceFilePath: "/data/with_rev_start.tsv", hitCount: 3, taxonCount: 1, placedReadCount: 6
        )
        let rows = MetagenomicsResultSummarySection.naoMgsCountRows(manifest)
        XCTAssertEqual(rows.map { $0.label }, ["Read pairs (rows)", "Placed reads (mates)"])
        XCTAssertEqual(rows.map { $0.value }, ["3", "6"])
    }

    func testAnOlderManifestShowsReadPairsOnly() {
        let manifest = NaoMgsManifest(sampleName: "S1", sourceFilePath: "/data/old.tsv", hitCount: 3, taxonCount: 1)
        XCTAssertEqual(MetagenomicsResultSummarySection.naoMgsCountRows(manifest).map { $0.label }, ["Read pairs (rows)"])
    }
}
