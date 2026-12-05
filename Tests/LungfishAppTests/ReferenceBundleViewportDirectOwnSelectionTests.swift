// ReferenceBundleViewportDirectOwnSelectionTests.swift - A reference opened after another in one viewport takes none of
// the first one's rows as its own selection (REFERENCE-LIST-SELECTION-READ-EARLY, probe)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W3B-13 of backlog zero 2026-11-29. `viewMemoryOwnSelection` reads a direct bundle's first displayed row with no
// wait for its rows (`viewMemoryRowsArePending` covers a mapping result only). Opening reference A and then reference B
// in one viewport must not leave A's row as B's own selection, before B's read lands or after it. The start B's visit
// compares with is not pinned here (W3B-13 review, row 3 follow-up). Every store lives under a `TestTempDirectory`.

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

        // The start B's visit compares with can still hold A's row after B's read, by another path than this property
        // (lane report, MOVE TO DECIDE), so this pin reads the property only.
        try await settle(viewer, on: b)
        XCTAssertTrue(aRows.isDisjoint(with: viewport.viewMemoryOwnSelection), "nothing of A's after B's read")
    }

    private func settle(_ viewer: ViewerViewController, on bundle: URL) async throws {
        let shown = await waitUntil(budget: .lookup) {
            viewer.currentBundleURL?.standardizedFileURL == bundle.standardizedFileURL && viewer.viewMemoryIsSettled
        }
        XCTAssertTrue(shown, "\(bundle.lastPathComponent) was not shown.")
    }
}
