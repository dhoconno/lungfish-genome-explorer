// ViewSwitchViewStateDrivers+InspectorFallback.swift - The window's tab as a fallback, the empty-selection churn, the
// kept tab at once and the reconcile after Selected Item (lane W5-2)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// INSP-WINDOW-TAB-BECOMES-PICK, INSP-NIL-VISIT-AFTER-EMPTY-SELECTION-CHURN, INSP-KEPT-TAB-LANDS-AFTER-READ-FLICKER,
// INSP-RECONCILE-SELECTED-TAB-REAPPLIES-KEPT-TAB and INSP-RELAUNCH-ON-PROJECT-SEQUENCE-DROPS-WINDOW-TAB (not
// reproducible, kept as a pin) (`SCR2/rulings/SWIFT.md`, `SCR2/rulings/UX-b.md`). Each window keeps its views in a store
// under the test's own folder (QA 6).

import AppKit
import XCTest
@testable import LungfishApp
import LungfishCore
@testable import LungfishKit
import LungfishTestSupport

extension ViewSwitchViewStateTests {
    /// The window state a relaunch applies, with `content` on show and `tab` as the window's Inspector tab.
    private func relaunchSnapshot(_ content: RestorableContentState, tab: InspectorTab, projectURL: URL)
        -> ProjectWindowSnapshot {
        ProjectWindowSnapshot(
            id: UUID(), projectURL: projectURL, windowOrdinal: 1, windowOrder: 0, windowTitleSuffix: nil, frame: nil,
            isFullScreen: false, selectedSidebarURL: nil, expandedSidebarURLs: [], sidebarSearchText: nil,
            activeContent: content, inspectorTab: tab.rawValue, sidebarCollapsed: false, inspectorCollapsed: false,
            sidebarWidth: nil, inspectorWidth: nil, operationsPanelFilter: nil, operationsPanelVisible: false)
    }

    /// A relaunch shows the window's tab as a fallback that is never the item's pick: a subsection change keeps the
    /// item's entry with no tab, so the window's tab is not kept for it (INSP-WINDOW-TAB-BECOMES-PICK).
    func testWindowTabAtARelaunchIsNotKeptAsTheItemsPick() async throws {
        // Applying a snapshot can save the panels' state to the runner's defaults, so those keys go back as they were.
        let panelDefaults = HostDefaultsRestorer(keys: [
            MainSplitViewController.sidebarCollapsedDefaultsKey, MainSplitViewController.inspectorCollapsedDefaultsKey,
            MainSplitViewController.sidebarWidthDefaultsKey, MainSplitViewController.inspectorWidthDefaultsKey,
        ])
        defer { panelDefaults.restore() }
        let driver = ReferenceViewStateDriver(route: .reference)
        let (fixture, _) = try await fixtures(for: driver)
        let url = try XCTUnwrap(fixture.item.url, "the reference fixture has a URL")
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let store = loadedStore()
        harness.keepViews(in: store)
        harness.split.applyProjectWindowSnapshot(
            relaunchSnapshot(RestorableContentState(kind: "referenceBundle", url: url), tab: .analysis, projectURL: project))
        let shown = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) {
            driver.isShown(in: harness) && harness.split.inspectorController.viewMemoryIsSettled
        }
        XCTAssertTrue(shown, "the relaunch showed the reference and the Inspector read its entry")
        await driver.settle(in: harness)
        await assertShownTab(.analysis, in: harness, "the relaunch opens on the window's tab")
        let model = harness.split.inspectorController.viewModel
        model.selectedReadStyleViewSubsection = .reads

        let visit = try XCTUnwrap(model.viewMemoryVisit, "the relaunch began the reference's visit")
        let key = try XCTUnwrap(visit.key, "the Inspector read the reference's key")
        guard case .view(let kept, _, _) = store.restorable(InspectorViewMemory.self, for: key, folder: visit.item?.folder)
        else { return XCTFail("the subsection change kept the reference's entry") }
        XCTAssertEqual(kept.readStyleSubsection, ReadStyleViewSubsection.reads.rawValue, "the subsection is kept")
        XCTAssertNil(kept.tab, "the window's tab is not kept as the reference's pick: \(kept.tab ?? "nil")")
    }

    /// A relaunch on a project sequence opens on the window's tab. The base already did: the nil visit drops
    /// `windowStateTab`, but nothing sets the sequence's own tab afterwards (closed as not reproducible at 1e0161423).
    func testRelaunchOnAProjectSequenceOpensOnTheWindowsTab() async throws {
        let panelDefaults = HostDefaultsRestorer(keys: [
            MainSplitViewController.sidebarCollapsedDefaultsKey, MainSplitViewController.inspectorCollapsedDefaultsKey,
            MainSplitViewController.sidebarWidthDefaultsKey, MainSplitViewController.inspectorWidthDefaultsKey,
        ])
        defer { panelDefaults.restore() }
        let native = project.deletingLastPathComponent().appendingPathComponent("Native.lungfish", isDirectory: true)
        let file = try ProjectFile.create(at: native, name: "Native")
        _ = try file.addSequence(Sequence(name: "chrS", alphabet: .dna, bases: "ACGTACGTACGT"))
        try file.save()
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        harness.keepViews(in: loadedStore())
        let session = harness.split.projectSession
        try session.openProject(at: native)
        let document = try XCTUnwrap(session.documents.first { $0.projectSequenceID != nil }, "the project lists chrS")
        let id = try XCTUnwrap(document.projectSequenceID)
        let content = RestorableContentState(
            kind: "projectSequence", url: document.url, payload: ["projectSequenceID": id.uuidString])
        // The relaunch of a native project, as `AppDelegate` opens one with its window's snapshot.
        harness.split.applyProjectSessionState(restoring: relaunchSnapshot(content, tab: .view, projectURL: native))
        let landed = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) {
            harness.split.externalDocumentLoadTask == nil
                && harness.split.inspectorController.viewModel.contentMode == .genomics
        }
        XCTAssertTrue(landed, "the relaunch showed the project sequence")
        XCTAssertEqual(shownTab(in: harness), .view, "the project sequence opens on the window's tab")
    }

    /// An empty notice and then the same row again, as a sidebar rescan posts with no person's deselect, keep the
    /// visit: the kept tab and subsection stay with no Bundle frame (INSP-NIL-VISIT-AFTER-EMPTY-SELECTION-CHURN).
    func testEmptySelectionChurnKeepsTheInspectorsVisit() async throws {
        let driver = ReferenceViewStateDriver(route: .reference)
        let (fixture, _) = try await fixtures(for: driver)
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        harness.keepViews(in: loadedStore())
        try await settledShow(fixture, in: harness, driver: driver)
        pick(.provenance, in: harness)
        let model = harness.split.inspectorController.viewModel
        model.selectedReadStyleViewSubsection = .reads
        let sidebar: SidebarViewController = harness.split.sidebarController
        let scope = try XCTUnwrap(sidebar.windowStateScope, "the sidebar has no window scope")
        NotificationCenter.default.post(
            name: .sidebarSelectionChanged, object: sidebar,
            userInfo: ["items": [SidebarItem](), NotificationUserInfoKey.windowStateScope: scope])
        NotificationCenter.default.post(
            name: .sidebarSelectionChanged, object: sidebar,
            userInfo: ["item": fixture.item, "items": [fixture.item], NotificationUserInfoKey.windowStateScope: scope])

        XCTAssertEqual(shownTab(in: harness), .provenance, "the churn shows no Bundle frame")
        XCTAssertEqual(model.selectedReadStyleViewSubsection, .reads, "the subsection keeps its state through the churn")
    }

    /// A return to an item whose kept tab the Inspector read before shows that tab at once, before this visit's read
    /// lands (INSP-KEPT-TAB-LANDS-AFTER-READ-FLICKER). The check runs in the turn of the select, which the read cannot
    /// land in, coming from a mapping result that offers Provenance too.
    func testReturnShowsTheKeptTabBeforeTheReadLands() async throws {
        let driver = ReferenceViewStateDriver(route: .reference)
        let (fixture, _) = try await fixtures(for: driver)
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        harness.keepViews(in: loadedStore())
        try await settledShow(fixture, in: harness, driver: driver)
        pick(.provenance, in: harness)
        try await showBuilt("Mapping result", in: harness, driver: ReferenceViewStateDriver(route: .mapping))
        await waitForInspectorRead(in: harness)
        XCTAssertTrue(
            harness.split.inspectorController.viewModel.availableTabs.contains(.provenance),
            "the mapping result offers Provenance")

        harness.select(fixture.item)
        XCTAssertFalse(harness.split.inspectorController.viewMemoryIsSettled, "the return's read has not landed")
        XCTAssertEqual(shownTab(in: harness), .provenance, "the kept tab shows at once on the return")
        await assertShownTab(.provenance, in: harness, "the kept tab stays once the reference and the read land")
    }

    /// In one visit the kept tab shows, a viewer pick sets Selected Item, and an alignment load's reconcile leaves
    /// Selected Item on show (INSP-RECONCILE-SELECTED-TAB-REAPPLIES-KEPT-TAB).
    func testReconcileAfterTheAppSetSelectedItemKeepsSelectedItem() {
        let model = InspectorViewModel()
        model.contentMode = .genomics
        model.personTab = .provenance
        model.reconcileSelectedTab()
        XCTAssertEqual(model.selectedTab, .provenance, "the kept tab shows")
        model.setAppTab(.selectedItem)
        model.reconcileSelectedTab()
        XCTAssertEqual(model.selectedTab, .selectedItem, "the reconcile does not move off the app's Selected Item")
    }
}
