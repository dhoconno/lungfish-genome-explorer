// BatchTableSelectionCaptureCostTests.swift - A capture after a select-all stops reading identities at the cap (BATCHTABLE-SELECTION-CAPTURE-COST-AFTER-SELECT-ALL)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
@testable import LungfishKit

private struct CostRow: Equatable {
    let name: String
}

/// A table that counts each identity it is asked for.
@MainActor
private final class CountingIdentityTable: BatchTableView<CostRow> {
    var identityCalls = 0

    override var columnSpecs: [BatchColumnSpec] {
        [
            BatchColumnSpec(
                identifier: NSUserInterfaceItemIdentifier("name"),
                title: "Name",
                width: 120,
                minWidth: 80,
                defaultAscending: true
            ),
        ]
    }

    override func cellContent(
        for column: NSUserInterfaceItemIdentifier,
        row: CostRow
    ) -> (text: String, alignment: NSTextAlignment, font: NSFont?) {
        (row.name, .left, nil)
    }

    override func rowIdentity(for row: CostRow) -> String? {
        identityCalls += 1
        return "r|\(row.name)"
    }
}

@MainActor
final class BatchTableSelectionCaptureCostTests: XCTestCase {
    private let limit = ViewMemoryRules.selectionIdentityLimit

    private func tableWithEverySelectedRow(count: Int) -> CountingIdentityTable {
        let table = CountingIdentityTable(frame: NSRect(x: 0, y: 0, width: 320, height: 160))
        table.tableView.allowsMultipleSelection = true
        table.configure(rows: (0..<count).map { CostRow(name: String($0)) })
        table.tableView.selectRowIndexes(IndexSet(integersIn: 0..<count), byExtendingSelection: false)
        table.identityCalls = 0
        return table
    }

    func testASelectAllPastTheCapReadsAtMostOneIdentityPastTheCap() {
        let table = tableWithEverySelectedRow(count: limit + 1_000)
        XCTAssertEqual(table.tableView.selectedRowIndexes.count, limit + 1_000)

        let memory = table.captureViewMemory()

        XCTAssertTrue(memory.selectionTooLarge)
        XCTAssertEqual(memory.selectedIdentities, [])
        XCTAssertLessThanOrEqual(table.identityCalls, limit + 1,
                                 "the capture read \(table.identityCalls) identities for a cap of \(limit)")
    }

    func testASelectionAtTheCapIsKeptWhole() {
        let table = tableWithEverySelectedRow(count: limit)

        let memory = table.captureViewMemory()

        XCTAssertFalse(memory.selectionTooLarge)
        XCTAssertEqual(memory.selectedIdentities.count, limit)
        XCTAssertEqual(table.identityCalls, limit)
    }
}
