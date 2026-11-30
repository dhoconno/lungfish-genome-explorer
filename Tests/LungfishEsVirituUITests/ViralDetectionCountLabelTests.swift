// ViralDetectionCountLabelTests.swift - The EsViritu assembly table's count label for an empty table
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishEsVirituUI

@MainActor
final class ViralDetectionCountLabelTests: XCTestCase {
    /// A typed filter with no sample ticked leaves a table with no assemblies, and "0 of 0 assemblies" reads as a
    /// count taken from nothing. The label says "0 assemblies" whatever the filter (ESVIRITU-ZERO-OF-ZERO-ASSEMBLIES).
    func testAnEmptyTableReadsZeroAssembliesWhateverTheFilter() {
        XCTAssertEqual(ViralDetectionTableView.countLabelText(filtered: 0, total: 0), "0 assemblies")
        XCTAssertEqual(ViralDetectionTableView.countLabelText(filtered: nil, total: 0), "0 assemblies")
    }

    /// A filter that narrows a table with assemblies in it keeps its "of" count.
    func testAFilterOverAssembliesKeepsItsOfCount() {
        XCTAssertEqual(ViralDetectionTableView.countLabelText(filtered: 0, total: 2), "0 of 2 assemblies")
        XCTAssertEqual(ViralDetectionTableView.countLabelText(filtered: 1, total: 2), "1 of 2 assemblies")
        XCTAssertEqual(ViralDetectionTableView.countLabelText(filtered: nil, total: 2), "2 assemblies")
    }
}
