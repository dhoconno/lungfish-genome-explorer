// ViralDetectionTableFirstOpenSortArrowTests.swift - The EsViritu table shows its sort arrow at the first open (TABLE-SORT-ARROW-FIRST-OPEN)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
@testable import LungfishEsVirituUI

/// A first open shows no kept view, so the host restores nothing and the table's header drew no arrow, though the rows
/// were sorted largest first. The header draws its arrow from the outline's sort descriptors, so a table built to sort
/// by Reads, largest first, holds that descriptor from the start.
@MainActor
final class ViralDetectionTableFirstOpenSortArrowTests: XCTestCase {
    func testAFreshTableHoldsTheReadsDescriptorItsRowsAreSortedBy() {
        let table = ViralDetectionTableView(frame: NSRect(x: 0, y: 0, width: 720, height: 360))

        let shown = table.outlineView.sortDescriptors.first
        XCTAssertEqual(shown?.key, "reads", "the Reads column carries the arrow of the order the rows show")
        XCTAssertEqual(shown?.ascending, false, "the rows show largest first")
        XCTAssertEqual(table.exportSortKey, "reads", "the table's own order is the one the arrow names")
        XCTAssertEqual(table.exportSortAscending, false)
    }
}
