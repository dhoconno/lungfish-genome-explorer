// NaoMgsImportCountWordsTests.swift - `import nao-mgs` names the unit of each count (NAOMGS-HITS-COUNT-MATES-WORDS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCLI
import LungfishWorkflow

/// Ruling W3-BIO-A:25. The import's table printed "Total hits" for the table's rows (read pairs), and the row's words
/// called them reads, while taxon rows and the viewer's total count placed mates. On the ruling's `with_rev_start.tsv`
/// (three pairs, both mates placed) the import gives read pairs 3 and placed reads 6.
final class NaoMgsImportCountWordsTests: XCTestCase {
    private func imported(placed: Int?) -> NaoMgsImportResult {
        NaoMgsImportResult(
            resultDirectory: URL(fileURLWithPath: "/data/Imports/naomgs-S1"), sampleName: "S1", totalHitReads: 3,
            taxonCount: 1, fetchedReferenceCount: 0, createdBAM: true, placedReadCount: placed
        )
    }

    /// Red at the base, which printed one "Total hits" row of 3.
    func testTheImportTableNamesReadPairsAndPlacedMates() {
        let rows = NaoMgsNvdImportWords.naoMgsCountRows(imported(placed: 6))
        XCTAssertEqual(rows.map { $0.0 }, ["Read pairs (rows)", "Placed reads (mates)"])
        XCTAssertEqual(rows.map { $0.1 }, ["3", "6"])
        XCTAssertEqual(
            NaoMgsNvdImportWords.naoMgsCountUnits,
            "LGE counts each placed mate as a read, so a pair placed on both mates counts 2. NAO-MGS's own counts are "
                + "read pairs."
        )
        XCTAssertEqual(
            NaoMgsNvdImportWords.naoMgsCountRows(imported(placed: nil)).map { $0.0 }, ["Read pairs (rows)"],
            "with no placed count the table names the rows only"
        )
    }

    /// Red at the base, whose row words said "3 reads".
    func testTheRowWordsCountReadPairs() {
        XCTAssertEqual(NaoMgsNvdImportWords.naoMgs(imported(placed: 6)), "Imported NAO-MGS result: 3 read pairs, 1 taxa")
    }
}
