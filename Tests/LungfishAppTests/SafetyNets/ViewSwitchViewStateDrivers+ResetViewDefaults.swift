// ViewSwitchViewStateDrivers+ResetViewDefaults.swift - What Reset View returns to its start or default, and the
// enabled state that follows it (VS-RESET-NVD, VS-RESET-TAXTRIAGE, VS-RESET-DIM-ON-FILTERS, VS-RESET-DRAWER)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The rule (UX-b ruling 4): anything Reset View returns to its start or default turns the item on. The annotation
// filters are not kept across visits (VS B6), but Reset View returns them, so they turn it on. The drawer's tab and row
// return to the drawer's default too, and the drawer stays out of the compare, since its own reload looks like a
// person's change. Each window keeps its views in a store under the test's own folder (QA 6).

import AppKit
import LungfishCore
import XCTest
@testable import LungfishApp
@testable import LungfishKit
@testable import LungfishWorkflow
import LungfishTestSupport

extension ViewSwitchViewStateTests {
    /// Reset View on an NVD result closes the rows a person opened, since its start opens none (VS-RESET-NVD).
    func testResetViewClosesTheNvdRowsAPersonOpened() async throws {
        let driver = NvdViewStateDriver()
        let harness = try await shownForReset(driver)
        defer { harness.close() }
        try await driver.change(in: harness)
        await driver.settle(in: harness)
        XCTAssertNotEqual(try driver.read(in: harness)[NvdViewStateDriver.expandedLine], "expanded ", "rows are open")

        chooseResetView(in: harness)
        let closed = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) {
            (try? driver.read(in: harness))?[NvdViewStateDriver.expandedLine] == "expanded "
        }
        XCTAssertTrue(closed, "Reset View closes the rows: \((try? driver.read(in: harness)) ?? [])")
    }

    /// Reset View on a TaxTriage result returns the open's order, which has no sort, and so the open's top row
    /// (VS-RESET-TAXTRIAGE).
    func testResetViewReturnsTheTaxTriageOrderAndItsTopRow() async throws {
        let driver = TaxTriageViewStateDriver()
        let harness = try await shownForReset(driver)
        defer { harness.close() }
        await driver.settle(in: harness)
        let start = try driver.read(in: harness)
        try await driver.change(in: harness)
        await driver.settle(in: harness)
        XCTAssertNotEqual(try driver.read(in: harness)[TaxTriageViewStateDriver.sortLine], start[TaxTriageViewStateDriver.sortLine])

        chooseResetView(in: harness)
        let back = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) {
            guard let now = try? driver.read(in: harness) else { return false }
            return now[TaxTriageViewStateDriver.sortLine] == start[TaxTriageViewStateDriver.sortLine]
                && now[TaxTriageViewStateDriver.selectedLine] == start[TaxTriageViewStateDriver.selectedLine]
        }
        XCTAssertTrue(back, "Reset View shows \(start), not \((try? driver.read(in: harness)) ?? [])")
    }

    /// A window that keeps its views, showing the driver's kind as the loop shows it.
    private func shownForReset(_ driver: any ViewStateDriver) async throws -> ViewSwitchWindowHarness {
        let fixture = try await ViewSwitchFixtures.build(try ViewSwitchFixtures.kind(named: driver.kind), in: project)
        try driver.prepare(fixture)
        let harness = try ViewSwitchWindowHarness()
        harness.keepViews(in: loadedStore())
        try await show(fixture, in: harness, driver: driver)
        return harness
    }
}
