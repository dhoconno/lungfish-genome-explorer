// ReferenceBundleViewportDirectOwnSelectionTests.swift - A reference opened after another in one viewport takes none of
// the first one's rows as its own selection (REFERENCE-LIST-SELECTION-READ-EARLY, probe)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W3B-13 of backlog zero 2026-11-29. `viewMemoryOwnSelection` reads a direct bundle's first displayed row with no
// wait for its rows (`viewMemoryRowsArePending` covers a mapping result only). Opening reference A and then reference B
// in one viewport must not leave A's row as B's own selection, before B's read lands or after it, nor in the start B's
// visit compares with, so a kept row of B comes back on that route too (lane W3B-13F, REFERENCE-OPENING-HOLDS-PRIOR-ROWS).
// Every store lives under a `TestTempDirectory`.

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishKit
import LungfishTestSupport

@MainActor
final class ReferenceBundleViewportDirectOwnSelectionTests: XCTestCase {
    private typealias Chromosome = MappingRoutingFixture.Chromosome

    private var root: URL!

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "DirectOwnSelection")
    }

    override func tearDown() async throws {
        if let root { TestTempDirectory.cleanup(root) }
        root = nil
        try await super.tearDown()
    }

    /// B configured straight after A, as a display request makes it.
    func testAReferenceOpenedAfterAnotherInOneViewportKeepsNoneOfItsRowsAsItsOwnSelection() async throws {
        try await openAThenB(progressive: false)
    }

    /// B opened as the sidebar route makes it: the loading state first, then the rows, with the viewer's first open held
    /// for one turn (`deferFirstViewerOpen`).
    func testAReferenceOpenedProgressivelyAfterAnotherKeepsNoneOfItsRowsAsItsOwnSelection() async throws {
        try await openAThenB(progressive: true)
    }

    // MARK: - Support

    private func openAThenB(progressive: Bool) async throws {
        let a = try MappingRoutingFixture.makeReferenceBundle(
            name: "Alpha", chromosomes: [.init(name: "alpha1", length: 4_000), .init(name: "alpha2", length: 3_000)], in: root)
        let b = try MappingRoutingFixture.makeReferenceBundle(
            name: "Beta", chromosomes: [.init(name: "beta1", length: 2_000), .init(name: "beta2", length: 1_000)], in: root)
        let viewport = ReferenceBundleViewportController()
        _ = viewport.view
        let viewer = viewport.testEmbeddedViewerController
        viewer.viewMemoryStore = ViewMemoryStore(root: root.appendingPathComponent("view-memory", isDirectory: true))
        try viewport.configureForTesting(input: .directBundle(bundleURL: a, manifest: try BundleManifest.load(from: a)))
        try await settle(viewer, on: a)
        let table = viewport.sequenceTableView
        let aRows = Set(table.displayedRows.compactMap { table.rowIdentity(for: $0) })
        XCTAssertEqual(viewport.viewMemoryOwnSelection.count, 1, "A's own selection is its first row")
        XCTAssertTrue(aRows.isSuperset(of: viewport.viewMemoryOwnSelection), "A's own selection is one of A's rows")

        if progressive { viewport.showOpenLoading(title: "Beta", documentURL: b) }
        try viewport.configureForTesting(input: .directBundle(bundleURL: b, manifest: try BundleManifest.load(from: b)))
        XCTAssertFalse(
            viewer.currentBundleURL?.standardizedFileURL == b.standardizedFileURL && viewer.viewMemoryIsSettled,
            "B's read has not landed")
        let early = viewport.viewMemoryOwnSelection
        XCTAssertTrue(aRows.isDisjoint(with: early), "nothing of A's is B's own selection before B's read: \(early)")
        XCTAssertEqual(
            early, table.displayedRows.first.flatMap { table.rowIdentity(for: $0) }.map { [$0] } ?? [],
            "B's own selection before its read is B's first row")
        XCTAssertTrue(early.allSatisfy { $0.hasSuffix("beta1") }, "B's own selection is beta1: \(early)")

        try await settle(viewer, on: b)
        XCTAssertTrue(aRows.isDisjoint(with: viewport.viewMemoryOwnSelection), "nothing of A's after B's read")
        let start = viewer.viewMemory?.start.viewport?.table.selectedIdentities ?? []
        XCTAssertTrue(aRows.isDisjoint(with: start), "nothing of A's is in the start B's visit compares with: \(start)")
    }

    /// B's kept row comes back when B is configured straight after A in one viewport, as it does in a viewport of its
    /// own. The pick reaches the store first, which a fresh viewport on the same store shows.
    func testAKeptViewOfAReferenceOpenedAfterAnotherInOneViewportIsRestored() async throws {
        let a = try MappingRoutingFixture.makeReferenceBundle(
            name: "Alpha", chromosomes: [.init(name: "alpha1", length: 4_000), .init(name: "alpha2", length: 3_000)], in: root)
        let b = try MappingRoutingFixture.makeReferenceBundle(
            name: "Beta", chromosomes: [.init(name: "beta1", length: 2_000), .init(name: "beta2", length: 1_000)], in: root)
        let store = ViewMemoryStore(root: root.appendingPathComponent("view-memory", isDirectory: true))
        let (viewport, viewer) = makeViewport(store: store)
        try viewport.configureForTesting(input: .directBundle(bundleURL: b, manifest: try BundleManifest.load(from: b)))
        try await settle(viewer, on: b)
        let table = viewport.sequenceTableView
        let beta2 = try XCTUnwrap(table.displayedRows.firstIndex { $0.summary.name == "beta2" }, "B lists beta2")
        // A person's click on beta2: the selection change, then the table's action.
        table.tableView.selectRowIndexes(IndexSet(integer: beta2), byExtendingSelection: false)
        viewport.noteRowClick(at: beta2, in: table.tableView)
        // The pick's navigation schedules the view's save, which runs half a second later while B is still on show.
        viewer.keepViewMemoryNow()

        try viewport.configureForTesting(input: .directBundle(bundleURL: a, manifest: try BundleManifest.load(from: a)))
        try await settle(viewer, on: a)
        let (fresh, freshViewer) = makeViewport(store: store)
        try fresh.configureForTesting(input: .directBundle(bundleURL: b, manifest: try BundleManifest.load(from: b)))
        try await settle(freshViewer, on: b)
        let kept = selectedIdentities(in: fresh)
        XCTAssertTrue(kept.count == 1 && kept[0].hasSuffix("beta2"), "the store keeps B's pick: \(kept)")

        try viewport.configureForTesting(input: .directBundle(bundleURL: b, manifest: try BundleManifest.load(from: b)))
        try await settle(viewer, on: b)
        let selected = selectedIdentities(in: viewport)
        XCTAssertTrue(selected.count == 1 && selected[0].hasSuffix("beta2"), "B shows its kept row: \(selected)")
    }

    private func makeViewport(store: ViewMemoryStore) -> (ReferenceBundleViewportController, ViewerViewController) {
        let viewport = ReferenceBundleViewportController()
        _ = viewport.view
        viewport.testEmbeddedViewerController.viewMemoryStore = store
        return (viewport, viewport.testEmbeddedViewerController)
    }

    private func selectedIdentities(in viewport: ReferenceBundleViewportController) -> [String] {
        let table = viewport.sequenceTableView
        return table.tableView.selectedRowIndexes.compactMap {
            $0 < table.displayedRows.count ? table.rowIdentity(for: table.displayedRows[$0]) : nil
        }
    }

    private func settle(_ viewer: ViewerViewController, on bundle: URL) async throws {
        let shown = await waitUntil(budget: .lookup) {
            viewer.currentBundleURL?.standardizedFileURL == bundle.standardizedFileURL && viewer.viewMemoryIsSettled
        }
        XCTAssertTrue(shown, "\(bundle.lastPathComponent) was not shown.")
    }
}
