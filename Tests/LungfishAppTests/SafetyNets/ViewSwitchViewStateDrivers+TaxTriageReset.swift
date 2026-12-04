// ViewSwitchViewStateDrivers+TaxTriageReset.swift - Reset View on a TaxTriage result clears the pick and leaves no marker (X8-5)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Rows VS-RESET-ENABLE-NVD-TAXTRIAGE and VS-CLASS-MARKER of backlog zero lane X8-5. A person who only picks a row, with no
// sort, sample or search change, got no row back from Reset View, since a restore that reloads no page selected nothing.
// A restore that holds a row and reloads no page must also leave nothing waiting for a later page to take, so the next
// sample change selects its list's top row as any sample change does.

import AppKit
import XCTest
@testable import LungfishApp
import LungfishIO
@testable import LungfishKit
@testable import LungfishTaxTriageUI
import LungfishTestSupport
import LungfishWorkflow

@MainActor
extension ViewSwitchViewStateTests {
    /// A row picked in place of the open's top row is the only change. Reset View puts the top row back and turns the item
    /// off, as it does after a sort or a sample change.
    func testResetViewReturnsTheTopRowToATaxTriagePersonWhoOnlyPickedAnotherRow() async throws {
        let driver = TaxTriageViewStateDriver()
        let (fixture, _) = try await fixtures(for: driver)
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        harness.keepViews(in: loadedStore())
        try await show(fixture, in: harness, driver: driver)
        await driver.settle(in: harness)
        let viewer = try XCTUnwrap(driver.viewer(in: harness))
        let table = viewer.testBatchFlatTableView
        let inspector = try XCTUnwrap(harness.split.inspectorController)
        let line = TaxTriageViewStateDriver.selectedLine
        let top = try driver.read(in: harness)[line]
        table.tableView.selectRowIndexes(IndexSet(integer: table.displayedRows.count - 1), byExtendingSelection: false)
        XCTAssertNotEqual(try driver.read(in: harness)[line], top, "the pick is not the open's top row")
        XCTAssertTrue(inspector.openViewDiffersFromItsStart, "a picked row enables Reset View")

        chooseResetView(in: harness)
        let cleared = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) {
            (try? driver.read(in: harness)[line]) == top
        }
        let shown = (try? driver.read(in: harness)[line]) ?? "no reading"
        XCTAssertTrue(cleared, "Reset View left \(shown) in place of the open's top row, \(top)")
        let off = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) { !inspector.openViewDiffersFromItsStart }
        XCTAssertTrue(off, "Reset View turns the item off")
    }

    /// Two Resets with a pick between them: the second restores a row and reloads no page, so no restore may wait for the
    /// next page. A sample change then selects the top row of its own list, not nothing (VS-CLASS-MARKER).
    func testTaxTriageSelectsTheTopRowOfASampleChangeAfterAResetViewThatRestoredARow() async throws {
        let driver = TaxTriageViewStateDriver()
        let (fixture, _) = try await fixtures(for: driver)
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        harness.keepViews(in: loadedStore())
        try await show(fixture, in: harness, driver: driver)
        await driver.settle(in: harness)
        let viewer = try XCTUnwrap(driver.viewer(in: harness))
        let table = viewer.testBatchFlatTableView
        let host = harness.split.viewerController.surfaceHost
        // The first reset makes the view as it stands, with the open's row picked, the start from now on.
        host.resetViewMemory()
        table.tableView.selectRowIndexes(IndexSet(integer: table.displayedRows.count - 1), byExtendingSelection: false)
        // The second restores that row and reloads no page.
        host.resetViewMemory()

        let segments = viewer.testSampleFilterControl
        segments.selectedSegment = 2
        _ = segments.sendAction(segments.action, to: segments.target)
        let shown = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) {
            !table.displayedRows.isEmpty && table.displayedRows.allSatisfy { $0.sample == "MMU-17" }
        }
        XCTAssertTrue(shown, "the segment shows MMU-17's rows")
        let top = try XCTUnwrap(table.displayedRows.first, "MMU-17's list has a top row")
        XCTAssertEqual(
            try driver.read(in: harness)[TaxTriageViewStateDriver.selectedLine], "selected MMU-17 \(top.organism)",
            "the sample change after the second reset selects its top row"
        )
        assertNoLayoutKeyWritten()
    }

    /// The flat table offers header column filters, which are part of the view, so Reset View removes one and the open's
    /// rows return (RESET-VIEW-LEAVES-LIST-SEARCH, lane VSR).
    func testResetViewRemovesATaxTriageColumnFilter() async throws {
        let driver = TaxTriageViewStateDriver()
        let (fixture, _) = try await fixtures(for: driver)
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        harness.keepViews(in: loadedStore())
        try await show(fixture, in: harness, driver: driver)
        await driver.settle(in: harness)
        let viewer = try XCTUnwrap(driver.viewer(in: harness))
        let table = viewer.testBatchFlatTableView
        func shown() -> [String] { table.displayedRows.map { "\($0.sample ?? "none") \($0.organism)" } }
        let opened = shown()
        XCTAssertFalse(opened.isEmpty, "the TaxTriage result lists its rows")
        table.setColumnFilter(ColumnFilter(columnId: "tt_reads", op: .greaterOrEqual, value: "1000000000"), for: "tt_reads")
        let hidden = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) { table.displayedRows.isEmpty }
        XCTAssertTrue(hidden, "the column filter hides the table's rows")

        chooseResetView(in: harness)
        let back = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) { shown() == opened }
        XCTAssertTrue(back, "the TaxTriage table shows the open's rows \(opened), not \(shown())")
        XCTAssertTrue(table.columnFilterSet.activeFilters.isEmpty, "Reset View removes the column filter")
        XCTAssertFalse(table.testNoMatchesStatusVisible, "no 'no matches' line stays")
    }
}
