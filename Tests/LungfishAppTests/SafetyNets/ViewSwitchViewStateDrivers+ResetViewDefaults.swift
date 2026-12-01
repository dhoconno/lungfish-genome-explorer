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

    /// The annotation filter text and the visible types enable Reset View while they differ from their defaults, and
    /// Reset View returns them and turns the item off (VS-RESET-DIM-ON-FILTERS).
    func testResetViewIsEnabledWhileAnAnnotationFilterDiffersFromItsDefault() async throws {
        let driver = ReferenceViewStateDriver(route: .reference)
        let (fixture, _) = try await fixtures(for: driver)
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        harness.keepViews(in: loadedStore())
        try await show(fixture, in: harness, driver: driver)
        let inspector = harness.split.inspectorController!
        let annotations = inspector.viewModel.annotationSectionViewModel
        XCTAssertFalse(inspector.openViewDiffersFromItsStart, "a first visit shows its starting view")

        annotations.filterText = "orf"
        annotations.notifyFilterChanged()
        XCTAssertTrue(inspector.openViewDiffersFromItsStart, "the annotation filter text enables the item")
        chooseResetView(in: harness)
        XCTAssertEqual(annotations.filterText, "", "Reset View clears the filter text")
        XCTAssertFalse(inspector.openViewDiffersFromItsStart, "Reset View disables the item")

        annotations.visibleTypes = [.gene]
        annotations.notifyFilterChanged()
        XCTAssertTrue(inspector.openViewDiffersFromItsStart, "the visible types enable the item")
        chooseResetView(in: harness)
        XCTAssertEqual(annotations.visibleTypes, Set(AnnotationType.allCases), "Reset View shows every type")
        XCTAssertFalse(inspector.openViewDiffersFromItsStart, "Reset View disables the item")
    }

    /// The variant filters turn the item on while they differ from their defaults, as the annotation filters do, since
    /// Reset View returns them too (VS-RESET-VARIANT-FILTERS-NO-ENABLE, the rule at the top of this file).
    func testResetViewIsEnabledWhileAVariantFilterDiffersFromItsDefault() async throws {
        let driver = ReferenceViewStateDriver(route: .reference)
        let (fixture, _) = try await fixtures(for: driver)
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        harness.keepViews(in: loadedStore())
        try await show(fixture, in: harness, driver: driver)
        let inspector = harness.split.inspectorController!
        let variants = inspector.viewModel.annotationSectionViewModel
        variants.setAvailableVariantTypes(["INS", "SNP"]) // what a bundle with variants loads
        XCTAssertFalse(inspector.openViewDiffersFromItsStart, "a first visit shows its starting view")

        variants.variantFilterText = "rs1"
        variants.notifyVariantFilterChanged()
        XCTAssertTrue(inspector.openViewDiffersFromItsStart, "the variant filter text enables the item")
        chooseResetView(in: harness)
        XCTAssertEqual(variants.variantFilterText, "", "Reset View clears the variant filter text")
        XCTAssertFalse(inspector.openViewDiffersFromItsStart, "Reset View disables the item")

        variants.toggleVariantType("SNP") // hides one type
        XCTAssertTrue(inspector.openViewDiffersFromItsStart, "a hidden variant type enables the item")
        chooseResetView(in: harness)
        XCTAssertEqual(variants.visibleVariantTypes, ["INS", "SNP"], "Reset View shows every variant type")
        XCTAssertFalse(inspector.openViewDiffersFromItsStart, "Reset View disables the item")

        variants.showVariants = false
        variants.notifyVariantFilterChanged()
        XCTAssertTrue(inspector.openViewDiffersFromItsStart, "hidden variants enable the item")
        chooseResetView(in: harness)
        XCTAssertTrue(variants.showVariants, "Reset View shows the variants")
        XCTAssertFalse(inspector.openViewDiffersFromItsStart, "Reset View disables the item")

        variants.hiddenVariantTrackIDs = ["track-1"]
        variants.notifyVariantFilterChanged()
        XCTAssertTrue(inspector.openViewDiffersFromItsStart, "a hidden variant track enables the item")
        chooseResetView(in: harness)
        XCTAssertTrue(variants.hiddenVariantTrackIDs.isEmpty, "Reset View shows every variant track")
        XCTAssertFalse(inspector.openViewDiffersFromItsStart, "Reset View disables the item")
    }

    /// Reset View returns the drawer's row and tab to the drawer's default, and the view kept after it holds no drawer
    /// entry, so the next visit's drawer is at the default too (VS-RESET-DRAWER).
    func testResetViewReturnsTheDrawerToItsDefaultNowAndAtTheNextVisit() async throws {
        let driver = ReferenceViewStateDriver(route: .reference)
        let (fixture, other) = try await fixtures(for: driver)
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        harness.keepViews(in: loadedStore())
        try await show(fixture, in: harness, driver: driver)
        let inspector = harness.split.inspectorController!

        var drawer = try await shownResetDrawer(in: harness)
        drawer.tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) // a person's pick
        XCTAssertNotNil(drawer.keptViewMemory?.row, "the drawer holds its row")
        try await driver.change(in: harness)
        chooseResetView(in: harness)
        XCTAssertTrue(drawer.tableView.selectedRowIndexes.isEmpty, "Reset View leaves no drawer row selected")
        XCTAssertNil(drawer.keptViewMemory, "the drawer is at its default after the row")
        XCTAssertFalse(inspector.openViewDiffersFromItsStart, "Reset View disables the item")

        drawer.switchToTab(.samples)
        XCTAssertEqual(drawer.keptViewMemory?.tab, AnnotationTableDrawerView.DrawerTab.samples.rawValue)
        try await driver.change(in: harness)
        chooseResetView(in: harness)
        XCTAssertEqual(drawer.activeTab, .annotations, "Reset View shows the drawer's default tab")
        XCTAssertNil(drawer.keptViewMemory, "the drawer is at its default after the tab")
        XCTAssertFalse(inspector.openViewDiffersFromItsStart, "Reset View disables the item")

        // A change after the reset is kept, and it keeps no drawer entry.
        try await driver.change(in: harness)
        try await leave(for: other, in: harness, driver: driver)
        try await show(fixture, in: harness, driver: driver)
        drawer = try await shownResetDrawer(in: harness)
        XCTAssertEqual(drawer.activeTab, .annotations, "the next visit's drawer opens on its default tab")
        XCTAssertTrue(drawer.tableView.selectedRowIndexes.isEmpty, "the next visit's drawer selects no row")
    }

    /// The reference viewer's drawer, opened as View > Show Drawer opens it, with rows on show: the bundle's own once
    /// they load, or two rows of the in-memory path.
    private func shownResetDrawer(in harness: ViewSwitchWindowHarness) async throws -> AnnotationTableDrawerView {
        let viewport = try XCTUnwrap(
            (harness.split.viewerController.installedSurface as? ReferenceBundleSurface)?.controller, "the reference shows")
        if !viewport.isEmbeddedAnnotationDrawerOpen { viewport.toggleEmbeddedAnnotationDrawer() }
        let drawer = try XCTUnwrap(viewport.testEmbeddedViewerController.annotationDrawerView, "the drawer opens")
        // The rows below stand in when the bundle's do not load, so this wait stays short.
        _ = await waitUntil(budget: .standard, pollInterval: .milliseconds(25)) {
            !drawer.isLoading && !drawer.displayedAnnotations.isEmpty
        }
        if drawer.displayedAnnotations.isEmpty {
            drawer.setAnnotations([
                AnnotationSearchResult(name: "orf1ab", chromosome: "MT192765.1", start: 265, end: 21_555, trackId: "genes",
                                       annotationRowId: 1),
                AnnotationSearchResult(name: "S", chromosome: "MT192765.1", start: 21_562, end: 25_384, trackId: "genes",
                                       annotationRowId: 2),
            ])
        }
        XCTAssertFalse(drawer.displayedAnnotations.isEmpty, "the drawer shows rows")
        return drawer
    }
}
