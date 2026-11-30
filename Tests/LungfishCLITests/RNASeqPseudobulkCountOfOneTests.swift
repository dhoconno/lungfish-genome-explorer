// RNASeqPseudobulkCountOfOneTests.swift - `lungfish-cli rnaseq pseudobulk` words for a count of one (backlog zero lane W11-3)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// COUNT-OF-ONE-PSEUDOBULK. A group of one cell is common in single-cell data, and a table of one label sums into one group.
// The case uses the helpers of `RNASeqPseudobulkNoteLevelTests`.

import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

extension RNASeqPseudobulkNoteLevelTests {
    /// A label that holds 1 cell is left out as `holds 1 cell`, and a run that keeps one group reads `into 1 group`. Every cell has a
    /// label, so the run holds no other note. A kept group holds 10 cells or more, so its sum never reads `1 cells`.
    func testAGroupOfOneCellAndOneGroupKeptReadInTheSingular() async throws {
        let (result, barcodes) = try makeResult()
        let run = try await runPseudobulk(result, labels: try table(barcodes, [("all", 199), ("solo", 1)], file: "one.tsv"), output: "one")
        XCTAssertEqual(run.logs, ["warning: Group \(Self.sample) solo holds 1 cell, under 10, and is left out."])
        XCTAssertEqual(run.complete, "Summed 199 cells into 1 group of one")
    }
}
