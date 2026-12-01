// VCFImportVisitTests.swift - A VCF import begins its bundle's visit, and a late reload puts nothing back
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane X8-3 of backlog zero wave 2. VCF-IMPORT-NO-VISIT-BEGIN: the import showed its bundle with no visit begin, so a
// pick on it was kept for the item shown before. VCF-RELOAD-REPLACES-VIEW: the reload after a merge, or after a cancel
// that came too late, put the bundle back after the person had moved on, so the viewer no longer matched the sidebar.

import AppKit
import XCTest
@testable import LungfishApp
import LungfishTestSupport

@MainActor
final class VCFImportVisitTests: XCTestCase {
    private var root: URL!
    private var retained: MainSplitViewController?

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "VCFImportVisit")
    }

    override func tearDown() async throws {
        retained?.bundleOpenTask?.cancel()
        retained = nil
        if let root { TestTempDirectory.cleanup(root) }
        root = nil
        try await super.tearDown()
    }

    private func makeSplit() -> MainSplitViewController {
        let split = MainSplitViewController()
        split.loadViewIfNeeded()
        retained = split
        return split
    }

    private func makeBundle(_ name: String) throws -> URL {
        try MappingRoutingFixture.makeReferenceBundle(name: name, chromosomes: [.init(name: "chr1", length: 1_000)], in: root)
    }

    /// Runs every block the main queue holds now, so a reload that dispatched to it has run.
    private func flushMainQueue() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    func testAVCFImportBeginsTheInspectorsVisitToItsBundle() throws {
        let split = makeSplit()
        let before = try makeBundle("Before")
        let imported = try makeBundle("Imported")
        split.inspectorController.beginViewMemoryVisit(for: before)
        XCTAssertEqual(split.inspectorController.viewModel.viewMemoryVisit?.url, before.standardizedFileURL)
        split.showImportedVCFBundle(at: imported)
        XCTAssertEqual(
            split.inspectorController.viewModel.viewMemoryVisit?.url, imported.standardizedFileURL,
            "a pick on the imported bundle is kept for the item shown before")
        split.bundleOpenTask?.cancel()
    }

    func testAMergeThatEndsAfterThePersonMovedOnReloadsNothing() async throws {
        let split = makeSplit()
        let merged = try makeBundle("Merged")
        let movedTo = try makeBundle("MovedTo")
        split.displayReferenceBundleViewportFromSidebar(at: movedTo)
        split.bundleOpenTask?.cancel()
        split.bundleOpenTask = nil
        split.reloadMergedReferenceBundle(at: merged)
        await flushMainQueue()
        XCTAssertNil(split.bundleOpenTask, "the late reload put the merged bundle back after the person moved on")
        XCTAssertEqual(split.activeContentSelectionIdentity?.standardizedURLPath, movedTo.standardizedFileURL.path)
    }

    func testAMergeThatEndsWhileTheBundleStillShowsReloadsIt() async throws {
        let split = makeSplit()
        let merged = try makeBundle("Merged")
        split.displayReferenceBundleViewportFromSidebar(at: merged)
        split.bundleOpenTask?.cancel()
        split.bundleOpenTask = nil
        split.reloadMergedReferenceBundle(at: merged)
        await flushMainQueue()
        XCTAssertNotNil(split.bundleOpenTask, "the merge's reload did not show the bundle again")
    }
}
