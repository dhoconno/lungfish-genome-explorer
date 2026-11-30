// SingleCellPackCardWordsTests.swift - The Single-Cell Analysis card names the command that uses it (backlog-zero lane W4-3, row SC-PACK-CARD-COMPUTE-WORDS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The app has no compute pane (the UX ruling keeps SC-COMPUTE-APP out), so the card says the pack serves
// `lungfish-cli rnaseq cell-map compute`, and its size is the 765 MB measured, not the 800 MB it gave.

import XCTest
@testable import LungfishWorkflow

final class SingleCellPackCardWordsTests: XCTestCase {
    func testTheCardNamesTheComputeCommandAndTheMeasuredSize() throws {
        let pack = try XCTUnwrap(PluginPack.builtIn.first { $0.id == "single-cell" })
        XCTAssertTrue(pack.description.contains("lungfish-cli rnaseq cell-map compute"), pack.description)
        XCTAssertEqual(pack.estimatedSizeMB, 765)
    }
}
