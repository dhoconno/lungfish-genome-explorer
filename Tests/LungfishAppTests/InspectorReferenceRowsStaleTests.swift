// InspectorReferenceRowsStaleTests.swift - A result takes the reference bundle's rows out of the Summary (sweep lane M3)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// UX-NVD-INSPECTOR-STALE. After a sidebar switch from a reference bundle, the Summary of an NVD, NAO-MGS, Kraken2,
// EsViritu or TaxTriage result still drew the bundle's Organism and Assembly rows above its own block. The result
// routes replaced the result block and left `manifest`, which feeds those two rows, as the bundle had set it.
//
// The first class reads the Summary's view model. The second class runs the routes the sidebar runs and reads the same
// state. No test here reads source text.

import AppKit
import LungfishTestSupport
import XCTest
@testable import LungfishApp
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishKit
@testable import LungfishWorkflow
@testable import LungfishTaxonomyUI

private enum ReferenceRowsFixture {
    static let referenceManifest = BundleManifest(
        name: "GRCh38", identifier: "test.grch38",
        source: SourceInfo(organism: "Homo sapiens", assembly: "GRCh38"),
        alignments: [],
        recordStore: nil)

    static let nvdManifest = NvdManifest(
        experiment: "exp-reference-rows", sampleCount: 1, contigCount: 1, hitCount: 1,
        blastDbVersion: "db", snakemakeRunId: "run", sourceDirectoryPath: "/tmp",
        samples: [], cachedTopContigs: nil
    )
}

@MainActor
final class InspectorReferenceRowsStaleTests: XCTestCase {
    private let referenceURL = URL(fileURLWithPath: "/tmp/GRCh38.lungfishref", isDirectory: true)

    /// An NVD result shown after a reference bundle holds its own block and none of the bundle's rows.
    func testNvdResultAfterReferenceBundleLeavesNoReferenceRows() {
        let model = DocumentSectionViewModel()
        model.update(manifest: ReferenceRowsFixture.referenceManifest, bundleURL: referenceURL)
        XCTAssertEqual(model.manifest?.source.organism, "Homo sapiens", "the reference bundle is shown first")

        model.updateNvdManifest(ReferenceRowsFixture.nvdManifest)

        XCTAssertNotNil(model.nvdManifest, "the NVD block is shown")
        XCTAssertNil(model.manifest, "an NVD result must not show the Organism and Assembly of the bundle before it")
        XCTAssertNil(model.bundleURL, "an NVD result must not keep the bundle before it")
        XCTAssertNil(model.selectedChromosome, "an NVD result must not keep a chromosome of the bundle before it")
    }

    /// A reference bundle shown after an NVD result keeps its rows, also when the NVD viewer's leave closure runs
    /// `showResultBlock(nil)` as the bundle opens. The clearing belongs to the start of a result route, not to the block.
    func testReferenceBundleAfterNvdResultKeepsItsRows() {
        let model = DocumentSectionViewModel()
        model.updateNvdManifest(ReferenceRowsFixture.nvdManifest)

        model.update(manifest: ReferenceRowsFixture.referenceManifest, bundleURL: referenceURL)
        model.showResultBlock(nil)

        XCTAssertEqual(model.manifest?.source.organism, "Homo sapiens", "the bundle's own rows stay")
        XCTAssertEqual(model.manifest?.source.assembly, "GRCh38")
        XCTAssertEqual(model.bundleURL, referenceURL)
    }
}

@MainActor
final class InspectorReferenceRowsStaleRouteTests: XCTestCase {
    private var root: URL!
    private var controller: MainSplitViewController!
    private var window: NSWindow!

    /// The result views save their column layouts to `UserDefaults.standard` under the result's path.
    private var hostDefaults: HostDefaultsRestorer?

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "inspector-reference-rows-stale")
        hostDefaults = HostDefaultsRestorer(keysContaining: root.lastPathComponent)
        let split = MainSplitViewController()
        let host = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
            styleMask: [.titled, .resizable, .closable],
            backing: .buffered,
            defer: false
        )
        host.contentViewController = split
        host.layoutIfNeeded()
        split.view.layoutSubtreeIfNeeded()
        controller = split
        window = host
    }

    override func tearDown() async throws {
        window.contentViewController = nil
        window = nil
        controller = nil
        hostDefaults?.restore()
        TestTempDirectory.cleanup(root)
        try await super.tearDown()
    }

    /// A Kraken2 result opened from the sidebar after a reference bundle shows no Organism or Assembly row.
    func testKraken2ResultAfterReferenceBundleShowsNoReferenceRows() throws {
        let kraken2 = try RoutingSafetyNetFixtures.kraken2Result(
            named: "kraken2-2026-11-28T10-00-00", in: root, samples: ["SRR12486983"]
        )
        try AnalysesFolder.writeAnalysisMetadata(
            AnalysesFolder.AnalysisMetadata(tool: "kraken2", isBatch: false, created: Date()),
            to: kraken2
        )
        showReferenceBundle()

        controller.displayContent(
            for: SidebarItem(title: kraken2.lastPathComponent, type: .classificationResult, url: kraken2)
        )

        XCTAssertNotNil(controller.viewerController.taxonomyViewController, "the Kraken2 result is shown")
        XCTAssertNil(summary.manifest, "a Kraken2 result must not show the Organism and Assembly of the bundle before it")
        XCTAssertNil(summary.bundleURL)
    }

    /// An NVD result opened from the sidebar after a reference bundle shows no Organism or Assembly row, as its route
    /// starts and when its manifest lands.
    func testNvdResultAfterReferenceBundleShowsNoReferenceRows() async throws {
        let nvd = try await RoutingSafetyNetFixtures.nvdResult(named: "nvd-reference-rows", in: root).bundle
        showReferenceBundle()

        controller.displayContent(for: SidebarItem(title: nvd.lastPathComponent, type: .nvdResult, url: nvd))

        XCTAssertNil(summary.manifest, "an NVD result as it opens must not show the bundle before it")
        let loaded = await waitUntil(budget: .lookup) { self.summary.nvdManifest != nil }
        XCTAssertTrue(loaded, "the NVD result never finished loading")
        XCTAssertNil(summary.manifest, "a loaded NVD result must not show the bundle before it")
    }

    // MARK: - Helpers

    private var summary: DocumentSectionViewModel {
        controller.inspectorController.viewModel.documentSectionViewModel
    }

    /// Shows a reference bundle's rows as the reference route does (`updateBundleMetadata`).
    private func showReferenceBundle(file: StaticString = #filePath, line: UInt = #line) {
        let bundle = root.appendingPathComponent("GRCh38.lungfishref", isDirectory: true)
        try? FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        controller.inspectorController.updateBundleMetadata(
            manifest: ReferenceRowsFixture.referenceManifest, bundleURL: bundle
        )
        XCTAssertEqual(summary.manifest?.source.organism, "Homo sapiens", "the reference bundle is shown", file: file, line: line)
    }
}
