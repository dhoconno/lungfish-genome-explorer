// ViewSwitchViewStateDrivers+ResetListFilters.swift - Reset View empties a list's search and column filters (VSR)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row RESET-VIEW-LEAVES-LIST-SEARCH of backlog zero lane VSR. The start Reset View hands back holds an empty search and
// no column filter, and the table's restore set them only when the kept view held one, so a person's search stayed and
// the list showed none of the open's rows. The fixture's reference and mapping result each list one sequence, so the
// only search or filter that narrows the list is one that matches nothing.

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishKit
import LungfishTestSupport
import LungfishWorkflow

@MainActor
extension ViewSwitchViewStateTests {
    /// A search typed into a reference's sequence list is part of the view, so Reset View empties it and the open's rows
    /// return.
    func testResetViewEmptiesTheReferenceSequenceListSearch() async throws {
        let driver = ReferenceViewStateDriver(route: .reference)
        let (fixture, _) = try await fixtures(for: driver)
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        harness.keepViews(in: loadedStore())
        try await show(fixture, in: harness, driver: driver)
        let viewport = try XCTUnwrap((harness.split.viewerController.installedSurface as? ReferenceBundleSurface)?.controller)
        let list = viewport.testSequenceTableView
        let opened = viewport.testDisplayedSequenceNames
        XCTAssertFalse(opened.isEmpty, "the reference lists its sequence")
        viewport.testApplySequenceFilter("no sequence has this name")
        let hidden = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) {
            viewport.testDisplayedSequenceNames.isEmpty
        }
        XCTAssertTrue(hidden, "the search hides the list's rows")
        XCTAssertTrue(try XCTUnwrap(harness.split.inspectorController).openViewDiffersFromItsStart, "a list search turns on Reset View")

        chooseResetView(in: harness)
        let back = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) {
            viewport.testDisplayedSequenceNames == opened
        }
        XCTAssertTrue(back, "the sequence list shows the open's rows \(opened), not \(viewport.testDisplayedSequenceNames)")
        XCTAssertEqual(list.currentFilterText, "", "Reset View empties the list's search")
        XCTAssertEqual(list.testSearchField.stringValue, "", "the search field shows no text")
        XCTAssertFalse(list.testNoMatchesStatusVisible, "no 'no matches' line stays")
    }

    /// A column filter set on the mapping list through the table's own path is part of the view, so Reset View removes
    /// it and the open's rows return.
    func testResetViewRemovesAColumnFilterFromTheMappingList() async throws {
        let driver = ReferenceViewStateDriver(route: .mapping)
        let (fixture, _) = try await fixtures(for: driver)
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        harness.keepViews(in: loadedStore())
        try await show(fixture, in: harness, driver: driver)
        let viewport = try XCTUnwrap((harness.split.viewerController.installedSurface as? ReferenceBundleSurface)?.controller)
        let list = viewport.testContigTableView
        func shown() -> [String] { list.displayedRows.map(\.contigName) }
        let opened = shown()
        XCTAssertFalse(opened.isEmpty, "the mapping result lists its contig")
        list.setColumnFilter(ColumnFilter(columnId: "contig", op: .contains, value: "no contig has this name"), for: "contig")
        let hidden = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) { list.displayedRows.isEmpty }
        XCTAssertTrue(hidden, "the column filter hides the list's rows")
        XCTAssertTrue(try XCTUnwrap(harness.split.inspectorController).openViewDiffersFromItsStart, "a column filter turns on Reset View")

        chooseResetView(in: harness)
        let back = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) { shown() == opened }
        XCTAssertTrue(back, "the mapping list shows the open's rows \(opened), not \(shown())")
        XCTAssertTrue(list.columnFilterSet.activeFilters.isEmpty, "Reset View removes the column filter")
        XCTAssertFalse(list.testNoMatchesStatusVisible, "no 'no matches' line stays")
    }
}
