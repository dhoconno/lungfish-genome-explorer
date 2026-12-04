// TaxTriageRunEndReloadTests.swift - A run ending while a TaxTriage result is shown keeps the organism picked (FOCUSDROP-RUNEND-SELECTION-RESET)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero lane X7-7. On 2026.11.9 a second run's end reloaded the sidebar, the sidebar told the split view that the
// selection was unchanged, the result was shown again with a new viewer, and its table selected the top row, so the viewer
// and the Inspector moved to another organism's contig with no words. The viewer has kept its view for each result since
// the view memory work (VS), and the new viewer restores the kept rows through the late restore. The test makes that
// route as the sidebar does (`sidebarDidRefreshSelectedItems`) and reads the selected row of the viewer the person sees.

import AppKit
import LungfishTestSupport
import XCTest
@testable import LungfishApp
@testable import LungfishIO
@testable import LungfishKit
@testable import LungfishTaxTriageUI

@MainActor
final class TaxTriageRunEndReloadTests: XCTestCase {
    private var root: URL!
    /// The TaxTriage result view may save its column layout to `UserDefaults.standard` under the result's path.
    private var hostDefaults: HostDefaultsRestorer?

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "taxtriage-run-end-reload")
        hostDefaults = HostDefaultsRestorer(keysContaining: root.lastPathComponent)
    }

    override func tearDown() async throws {
        hostDefaults?.restore()
        TestTempDirectory.cleanup(root)
        try await super.tearDown()
    }

    func testARunEndingWhileAResultIsShownKeepsTheOrganismThePersonPicked() async throws {
        let batch = try RoutingSafetyNetFixtures.taxTriageResult(
            named: "taxtriage-batch-2026-10-31T10-00-00", in: root, samples: ["HG002"]
        )
        try AnalysesFolder.writeAnalysisMetadata(
            AnalysesFolder.AnalysisMetadata(tool: "taxtriage", isBatch: true, created: Date()),
            to: batch
        )
        try TaxTriageViewStateDriver.build(in: batch, stamp: "2026-01-15T12:30:00Z")
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let item = SidebarItem(title: batch.lastPathComponent, type: .batchGroup, url: batch)
        func shown() -> TaxTriageResultViewController? {
            (harness.split.viewerController.surfaceHost.activeViewport as? TaxTriageSurface)?.controller
        }
        func selectedRows(_ viewer: TaxTriageResultViewController) -> [String] {
            let table = viewer.testBatchFlatTableView
            return table.tableView.selectedRowIndexes.compactMap { index in
                index < table.displayedRows.count
                    ? "\(table.displayedRows[index].sample ?? "none") \(table.displayedRows[index].organism)" : nil
            }
        }

        harness.select(item)
        let opened = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) {
            guard let viewer = shown() else { return false }
            return viewer.viewMemoryIsSettled && !viewer.testBatchFlatTableView.tableView.selectedRowIndexes.isEmpty
        }
        XCTAssertTrue(opened, "the TaxTriage batch never settled on its top row")
        let first = try XCTUnwrap(shown())
        let table = first.testBatchFlatTableView
        let topRow = selectedRows(first)
        let rows = table.displayedRows
        let pick = try XCTUnwrap(rows.indices.last, "the viewer shows no rows")
        XCTAssertGreaterThan(rows.count, 1, "the fixture holds one organism")
        table.tableView.selectRowIndexes(IndexSet(integer: pick), byExtendingSelection: false)
        let picked = selectedRows(first)
        XCTAssertEqual(picked.count, 1)
        XCTAssertNotEqual(picked, topRow, "the pick is the top row, so the test cannot tell a reset from a keep")

        // A second run ends. The sidebar reloads and tells the split view that the selection is unchanged.
        harness.split.sidebarDidRefreshSelectedItems([item])
        let reshown = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) {
            guard let viewer = shown(), viewer !== first else { return false }
            return viewer.viewMemoryIsSettled && !viewer.testBatchFlatTableView.tableView.selectedRowIndexes.isEmpty
        }
        XCTAssertTrue(reshown, "the refreshed result never showed a selected row")
        let second = try XCTUnwrap(shown())
        XCTAssertEqual(
            selectedRows(second), picked,
            "the viewer after the run ended selects \(selectedRows(second)), not the organism picked, \(picked)"
        )
    }
}
