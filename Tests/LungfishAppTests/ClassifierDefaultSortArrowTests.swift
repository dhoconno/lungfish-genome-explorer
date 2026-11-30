// ClassifierDefaultSortArrowTests.swift - A kept default order draws its arrow on a Kraken2 or EsViritu table
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishEsVirituUI
@testable import LungfishIO
import LungfishKit
import LungfishKitTestSupport
import LungfishTestSupport
@testable import LungfishTaxonomyUI

/// A person leaves a Kraken2 or EsViritu result and comes back. Both tables hold their default order, Reads with the
/// largest first, as state from the start and never set the outline's sort descriptors when they are built. The
/// restore compared the kept order with that state, found them equal and set nothing, so the Reads header drew no
/// arrow while the order was right (ESVIRITU-KRAKEN2-NO-SORT-ARROW-AT-DEFAULT). The header draws its arrow from the
/// outline's descriptors, so the tests read those after the viewer restores the view it keeps at its default.
@MainActor
final class ClassifierDefaultSortArrowTests: XCTestCase {
    private var window: ScopeOwningWindowController!

    override func setUp() async throws {
        try await super.setUp()
        window = ScopeOwningWindowController()
    }

    override func tearDown() async throws {
        window.close()
        window = nil
        try await super.tearDown()
    }

    private func makeResultDirectory() throws -> URL {
        let root = try TestTempDirectory.make(prefix: "ClassifierDefaultSortArrow")
        addTeardownBlock { TestTempDirectory.cleanup(root) }
        return root
    }

    func testAKeptDefaultOrderDrawsTheReadsArrowOnAKraken2Table() throws {
        let root = try makeResultDirectory()
        let database = try Kraken2Database.create(
            at: root.appendingPathComponent("kraken2.sqlite"),
            rows: [
                Self.krakenRow("sample-a", "root", taxId: 1, parent: nil),
                Self.krakenRow("sample-a", "Ribo virus", taxId: 100, parent: 1),
            ],
            metadata: [:]
        )
        let viewport = TaxonomyViewController()
        isolateLayouts(viewport)
        window.host(viewport.view)
        viewport.configureFromDatabase(database)
        let outline = viewport.testTableView.outlineView
        let kept = viewport.captureTaxonomyViewMemory()
        XCTAssertEqual(kept.sort, BatchTableMemory.Sort(key: "reads", ascending: false), "the default order is what the view keeps")

        _ = viewport.applyTaxonomyViewMemory(kept, dataChanged: false)

        XCTAssertEqual(outline.sortDescriptors.first?.key, "reads", "the Reads header has no arrow")
        XCTAssertEqual(outline.sortDescriptors.first?.ascending, false, "the arrow points the wrong way")
    }

    func testAKeptDefaultOrderDrawsTheReadsArrowOnAnEsVirituTable() throws {
        let root = try makeResultDirectory()
        let database = try EsVirituDatabase.create(
            at: root.appendingPathComponent("esviritu.sqlite"),
            rows: [Self.esVirituRow(sample: "sample-a", virusName: "Ribo virus", accession: "NC_000001.1", assembly: "ASM_1")],
            metadata: [:]
        )
        let viewport = EsVirituResultViewController()
        isolateLayouts(viewport)
        window.host(viewport.view)
        viewport.configureFromDatabase(database, resultURL: root)
        let outline = viewport.testDetectionTableView.testOutlineView
        let kept = viewport.captureEsVirituViewMemory()
        XCTAssertEqual(kept.sort, BatchTableMemory.Sort(key: "reads", ascending: false), "the default order is what the view keeps")

        _ = viewport.applyEsVirituViewMemory(kept, dataChanged: false)

        XCTAssertEqual(outline.sortDescriptors.first?.key, "reads", "the Reads header has no arrow")
        XCTAssertEqual(outline.sortDescriptors.first?.ascending, false, "the arrow points the wrong way")
    }

    /// W12-3b review R1 (S3). The header menu's sort moves the table's own key and leaves the outline's descriptors. A
    /// restore of the kept default (a come-back, or Reset View) that compared only the descriptors found them equal to the
    /// kept order and skipped the whole block, so a sort chosen from the header menu survived Reset View.
    func testARestoreOfTheKeptDefaultPutsBackAHeaderMenuSortOnAKraken2Table() throws {
        let root = try makeResultDirectory()
        let database = try Kraken2Database.create(
            at: root.appendingPathComponent("kraken2.sqlite"),
            rows: [
                Self.krakenRow("sample-a", "root", taxId: 1, parent: nil),
                Self.krakenRow("sample-a", "Ribo virus", taxId: 100, parent: 1),
            ],
            metadata: [:]
        )
        let viewport = TaxonomyViewController()
        isolateLayouts(viewport)
        window.host(viewport.view)
        viewport.configureFromDatabase(database)
        let table = viewport.testTableView
        let kept = viewport.captureTaxonomyViewMemory()
        _ = viewport.applyTaxonomyViewMemory(kept, dataChanged: false)
        table.columnHeaderFilterMenu(sortByKey: "name", ascending: true)
        XCTAssertEqual(table.currentSortKey, "name", "the header menu's sort took")

        _ = viewport.applyTaxonomyViewMemory(kept, dataChanged: false)

        XCTAssertEqual(table.currentSortKey, "reads", "Reset View puts the order back")
        XCTAssertFalse(table.currentSortAscending, "largest first again")
    }

    func testARestoreOfTheKeptDefaultPutsBackAHeaderMenuSortOnAnEsVirituTable() throws {
        let root = try makeResultDirectory()
        let database = try EsVirituDatabase.create(
            at: root.appendingPathComponent("esviritu.sqlite"),
            rows: [Self.esVirituRow(sample: "sample-a", virusName: "Ribo virus", accession: "NC_000001.1", assembly: "ASM_1")],
            metadata: [:]
        )
        let viewport = EsVirituResultViewController()
        isolateLayouts(viewport)
        window.host(viewport.view)
        viewport.configureFromDatabase(database, resultURL: root)
        let table = viewport.testDetectionTableView
        let kept = viewport.captureEsVirituViewMemory()
        _ = viewport.applyEsVirituViewMemory(kept, dataChanged: false)
        table.columnHeaderFilterMenu(sortByKey: "name", ascending: true)
        XCTAssertEqual(table.exportSortKey, "name", "the header menu's sort took")

        _ = viewport.applyEsVirituViewMemory(kept, dataChanged: false)

        XCTAssertEqual(table.exportSortKey, "reads", "Reset View puts the order back")
        XCTAssertFalse(table.exportSortAscending, "largest first again")
    }

    // MARK: - Fixtures

    private static func krakenRow(_ sample: String, _ name: String, taxId: Int, parent: Int?) -> Kraken2ClassificationRow {
        Kraken2ClassificationRow(
            sample: sample, taxonName: name, taxId: taxId, rank: parent == nil ? "R" : "S",
            rankDisplayName: parent == nil ? "Root" : "Species", readsDirect: parent == nil ? 0 : 5, readsClade: 10,
            percentage: 50, parentTaxId: parent, depth: parent == nil ? 0 : 1, fractionDirect: 0.5
        )
    }

    private static func esVirituRow(
        sample: String,
        virusName: String,
        accession: String,
        assembly: String
    ) -> EsVirituDetectionRow {
        EsVirituDetectionRow(
            sample: sample, virusName: virusName, description: nil,
            contigLength: 1_000, segment: nil, accession: accession,
            assembly: assembly, assemblyLength: 1_000, kingdom: nil, phylum: nil,
            tclass: nil, torder: nil, family: nil, genus: nil, species: nil,
            subspecies: nil, rpkmf: 1, readCount: 4, uniqueReads: 3,
            coveredBases: 1_000, meanCoverage: 1, avgReadIdentity: 0.99,
            pi: nil, filteredReadsInSample: 4, bamPath: nil, bamIndexPath: nil
        )
    }
}
