// TaxonomyViewControllerTests.swift - Tests for TaxonomyViewController and sub-components
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishApp
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow
import LungfishKit
import LungfishTestSupport
@testable import LungfishTaxonomyUI

// MARK: - Test Helpers

/// Builds a taxonomy tree suitable for TaxonomyViewController tests.
///
/// Structure:
/// ```
/// root (taxId: 1, clade: 10000)
///   +-- Bacteria (taxId: 2, domain, clade: 8000, direct: 100)
///   |     +-- Proteobacteria (taxId: 1224, phylum, clade: 5000, direct: 50)
///   |     |     +-- Gammaproteobacteria (taxId: 1236, class, clade: 3000, direct: 30)
///   |     |     |     +-- Enterobacterales (taxId: 91347, order, clade: 2000, direct: 20)
///   |     |     |     |     +-- Enterobacteriaceae (taxId: 543, family, clade: 1500, direct: 10)
///   |     |     |     |     |     +-- Escherichia (taxId: 561, genus, clade: 1200, direct: 50)
///   |     |     |     |     |     |     +-- E. coli (taxId: 562, species, clade: 1000, direct: 1000)
///   |     |     |     |     |     |     +-- E. fergusonii (taxId: 564, species, clade: 200, direct: 200)
///   |     |     |     |     |     +-- Klebsiella (taxId: 570, genus, clade: 300, direct: 300)
///   |     |     |     |     +-- Yersiniaceae (taxId: 1903411, family, clade: 500, direct: 500)
///   |     |     |     +-- Pseudomonadales (taxId: 72274, order, clade: 1000, direct: 1000)
///   |     |     +-- Alphaproteobacteria (taxId: 28211, class, clade: 2000, direct: 2000)
///   |     +-- Firmicutes (taxId: 1239, phylum, clade: 2000, direct: 50)
///   |     |     +-- Bacilli (taxId: 91061, class, clade: 2000, direct: 2000)
///   |     +-- Actinobacteria (taxId: 201174, phylum, clade: 1000, direct: 1000)
///   +-- Archaea (taxId: 2157, domain, clade: 2000, direct: 2000)
/// ```
@MainActor
private func makeTestTree() -> TaxonTree {
    let root = TaxonNode(
        taxId: 1, name: "root", rank: .root, depth: 0,
        readsDirect: 0, readsClade: 10000, fractionClade: 1.0, fractionDirect: 0.0,
        parentTaxId: nil
    )

    let bacteria = TaxonNode(
        taxId: 2, name: "Bacteria", rank: .domain, depth: 1,
        readsDirect: 100, readsClade: 8000, fractionClade: 0.8, fractionDirect: 0.01,
        parentTaxId: 1
    )
    bacteria.parent = root
    root.children = [bacteria]

    let archaea = TaxonNode(
        taxId: 2157, name: "Archaea", rank: .domain, depth: 1,
        readsDirect: 2000, readsClade: 2000, fractionClade: 0.2, fractionDirect: 0.2,
        parentTaxId: 1
    )
    archaea.parent = root
    root.children.append(archaea)

    let proteobacteria = TaxonNode(
        taxId: 1224, name: "Proteobacteria", rank: .phylum, depth: 2,
        readsDirect: 50, readsClade: 5000, fractionClade: 0.5, fractionDirect: 0.005,
        parentTaxId: 2
    )
    proteobacteria.parent = bacteria

    let firmicutes = TaxonNode(
        taxId: 1239, name: "Firmicutes", rank: .phylum, depth: 2,
        readsDirect: 50, readsClade: 2000, fractionClade: 0.2, fractionDirect: 0.005,
        parentTaxId: 2
    )
    firmicutes.parent = bacteria

    let actinobacteria = TaxonNode(
        taxId: 201174, name: "Actinobacteria", rank: .phylum, depth: 2,
        readsDirect: 1000, readsClade: 1000, fractionClade: 0.1, fractionDirect: 0.1,
        parentTaxId: 2
    )
    actinobacteria.parent = bacteria
    bacteria.children = [proteobacteria, firmicutes, actinobacteria]

    let gamma = TaxonNode(
        taxId: 1236, name: "Gammaproteobacteria", rank: .class, depth: 3,
        readsDirect: 30, readsClade: 3000, fractionClade: 0.3, fractionDirect: 0.003,
        parentTaxId: 1224
    )
    gamma.parent = proteobacteria

    let alpha = TaxonNode(
        taxId: 28211, name: "Alphaproteobacteria", rank: .class, depth: 3,
        readsDirect: 2000, readsClade: 2000, fractionClade: 0.2, fractionDirect: 0.2,
        parentTaxId: 1224
    )
    alpha.parent = proteobacteria
    proteobacteria.children = [gamma, alpha]

    let enterobacterales = TaxonNode(
        taxId: 91347, name: "Enterobacterales", rank: .order, depth: 4,
        readsDirect: 20, readsClade: 2000, fractionClade: 0.2, fractionDirect: 0.002,
        parentTaxId: 1236
    )
    enterobacterales.parent = gamma

    let pseudomonadales = TaxonNode(
        taxId: 72274, name: "Pseudomonadales", rank: .order, depth: 4,
        readsDirect: 1000, readsClade: 1000, fractionClade: 0.1, fractionDirect: 0.1,
        parentTaxId: 1236
    )
    pseudomonadales.parent = gamma
    gamma.children = [enterobacterales, pseudomonadales]

    let enterobacteriaceae = TaxonNode(
        taxId: 543, name: "Enterobacteriaceae", rank: .family, depth: 5,
        readsDirect: 10, readsClade: 1500, fractionClade: 0.15, fractionDirect: 0.001,
        parentTaxId: 91347
    )
    enterobacteriaceae.parent = enterobacterales

    let yersiniaceae = TaxonNode(
        taxId: 1903411, name: "Yersiniaceae", rank: .family, depth: 5,
        readsDirect: 500, readsClade: 500, fractionClade: 0.05, fractionDirect: 0.05,
        parentTaxId: 91347
    )
    yersiniaceae.parent = enterobacterales
    enterobacterales.children = [enterobacteriaceae, yersiniaceae]

    let escherichia = TaxonNode(
        taxId: 561, name: "Escherichia", rank: .genus, depth: 6,
        readsDirect: 50, readsClade: 1200, fractionClade: 0.12, fractionDirect: 0.005,
        parentTaxId: 543
    )
    escherichia.parent = enterobacteriaceae

    let klebsiella = TaxonNode(
        taxId: 570, name: "Klebsiella", rank: .genus, depth: 6,
        readsDirect: 300, readsClade: 300, fractionClade: 0.03, fractionDirect: 0.03,
        parentTaxId: 543
    )
    klebsiella.parent = enterobacteriaceae
    enterobacteriaceae.children = [escherichia, klebsiella]

    let ecoli = TaxonNode(
        taxId: 562, name: "Escherichia coli", rank: .species, depth: 7,
        readsDirect: 1000, readsClade: 1000, fractionClade: 0.1, fractionDirect: 0.1,
        parentTaxId: 561
    )
    ecoli.parent = escherichia

    let efergusonii = TaxonNode(
        taxId: 564, name: "Escherichia fergusonii", rank: .species, depth: 7,
        readsDirect: 200, readsClade: 200, fractionClade: 0.02, fractionDirect: 0.02,
        parentTaxId: 561
    )
    efergusonii.parent = escherichia
    escherichia.children = [ecoli, efergusonii]

    let bacilli = TaxonNode(
        taxId: 91061, name: "Bacilli", rank: .class, depth: 3,
        readsDirect: 2000, readsClade: 2000, fractionClade: 0.2, fractionDirect: 0.2,
        parentTaxId: 1239
    )
    bacilli.parent = firmicutes
    firmicutes.children = [bacilli]

    return TaxonTree(root: root, unclassifiedNode: nil, totalReads: 10000)
}

/// Creates a ``ClassificationResult`` for testing, wrapping the given tree.
@MainActor
private func makeTestResult(tree: TaxonTree? = nil, provenanceId: UUID? = nil) -> ClassificationResult {
    let tree = tree ?? makeTestTree()
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("taxonomy-vc-test-\(UUID().uuidString)")

    let config = ClassificationConfig(
        inputFiles: [tempDir.appendingPathComponent("reads.fastq")],
        isPairedEnd: false,
        databaseName: "test-db",
        databasePath: tempDir.appendingPathComponent("db"),
        outputDirectory: tempDir
    )

    return ClassificationResult(
        config: config,
        tree: tree,
        reportURL: tempDir.appendingPathComponent("classification.kreport"),
        outputURL: tempDir.appendingPathComponent("classification.kraken"),
        brackenURL: nil,
        runtime: 5.2,
        toolVersion: "2.1.3",
        provenanceId: provenanceId
    )
}

@MainActor
private func makeTaxonomyBlastResult(
    taxonName: String = "Escherichia coli",
    taxId: Int = 562
) -> BlastVerificationResult {
    BlastVerificationResult(
        taxonName: taxonName,
        taxId: taxId,
        readResults: [
            BlastReadResult(
                id: "read-1",
                verdict: .verified,
                topHitOrganism: taxonName,
                topHitAccession: "NC_000001.1",
                percentIdentity: 99.0,
                eValue: 0.0,
                matchesQueriedTaxon: true
            )
        ],
        submittedAt: Date(),
        completedAt: Date(),
        rid: "RID123",
        blastProgram: "megablast",
        database: "core_nt"
    )
}

// MARK: - TaxonomyViewControllerTests

@MainActor
final class TaxonomyViewControllerTests: XCTestCase {

    override func setUpWithError() throws {
        try super.setUpWithError()
        // Opening the BLAST drawer writes its open state to the host defaults, so it goes back after each test
        // (TEST-LEAK-TAXA-COLLECTIONS-DRAWER-OPEN).
        let hostDefaults = HostDefaultsRestorer(keys: ["taxaCollectionsDrawerOpen"])
        addTeardownBlock { hostDefaults.restore() }
    }

    // MARK: - Configuration

    /// VS-TAX review BIO SF-3: a one-sample result keys on its provenance run id, the route a CLI-run classification
    /// takes, so a rerun with the same tree and counts has another key (VS B1), and a result with no run keys as none.
    func testAOneSampleResultKeysOnItsRunRecord() throws {
        let first = UUID()
        let second = UUID()
        func key(_ provenanceId: UUID?) -> String? {
            let vc = TaxonomyViewController()
            isolateLayouts(vc)
            _ = vc.view  // trigger loadView
            vc.configure(result: makeTestResult(provenanceId: provenanceId))
            return vc.viewMemoryDataKey()
        }
        let keyOfFirst = try XCTUnwrap(key(first))
        XCTAssertNotEqual(keyOfFirst, try XCTUnwrap(key(second)), "a rerun with the same counts has another run record")
        XCTAssertEqual(keyOfFirst, key(first), "the same run record gives the same key")
        XCTAssertTrue(try XCTUnwrap(key(nil)).contains("run no run"), "a result with no run record keys as no run")
    }

    func testConfigureWithResult() throws {
        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view  // trigger loadView

        let result = makeTestResult()
        vc.configure(result: result)

        // Verify sunburst got the tree
        XCTAssertNotNil(vc.testSunburstView.tree)
        XCTAssertEqual(vc.testSunburstView.tree?.totalReads, 10000)

        // Verify table got the tree
        XCTAssertNotNil(vc.testTableView.tree)
        XCTAssertEqual(vc.testTableView.tree?.totalReads, 10000)

        // Verify action bar is configured with total reads
        XCTAssertFalse(vc.testActionBar.blastButton.isEnabled)
        XCTAssertTrue(vc.testActionBar.infoLabel.stringValue.contains("Select a taxon"))

        // Verify breadcrumb is at root
        XCTAssertTrue(vc.testBreadcrumbBar.isAtRoot)
    }

    func testDelimitedExportWarningPresenterSeamIsInvoked() throws {
        // Verifies the warningPresenter test seam used by the export
        // write-failure path actually fires when invoked.
        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view

        var warning: (title: String, message: String)?
        vc.warningPresenter = { title, message in
            warning = (title, message)
        }

        vc.testPresentWarning(title: "Export Failed", message: "disk full")

        XCTAssertEqual(warning?.title, "Export Failed")
        XCTAssertEqual(warning?.message, "disk full")
    }

    // MARK: - Summary Bar

    func testSummaryBarCards() throws {
        let summaryBar = TaxonomySummaryBar()
        let tree = makeTestTree()
        summaryBar.update(tree: tree)

        let cards = summaryBar.cards
        XCTAssertEqual(cards.count, 6, "Summary bar should have exactly 6 cards")

        // Verify card labels
        let labels = cards.map(\.label)
        XCTAssertEqual(labels[0], "Total Reads")
        XCTAssertEqual(labels[1], "Classified")
        XCTAssertEqual(labels[2], "Unclassified")
        XCTAssertEqual(labels[3], "Species")
        XCTAssertTrue(labels[4].hasPrefix("Shannon"))
        XCTAssertEqual(labels[5], "Dominant")

        // Verify total reads card value
        XCTAssertEqual(cards[0].value, "10.0K")

        // Verify classified should be 100% (no unclassified node)
        XCTAssertEqual(cards[1].value, "100.0%")
        XCTAssertEqual(cards[2].value, "0.0%")

        // 2 species: E. coli and E. fergusonii
        XCTAssertEqual(cards[3].value, "2")

        // Dominant species should be E. coli
        XCTAssertEqual(cards[5].value, "Escherichia coli")
    }

    func testSummaryBarWithUnclassifiedReads() throws {
        let root = TaxonNode(
            taxId: 1, name: "root", rank: .root, depth: 0,
            readsDirect: 0, readsClade: 7000, fractionClade: 0.7, fractionDirect: 0.0,
            parentTaxId: nil
        )
        let unclassified = TaxonNode(
            taxId: 0, name: "unclassified", rank: .unclassified, depth: 0,
            readsDirect: 3000, readsClade: 3000, fractionClade: 0.3, fractionDirect: 0.3,
            parentTaxId: nil
        )
        let tree = TaxonTree(root: root, unclassifiedNode: unclassified, totalReads: 10000)

        let summaryBar = TaxonomySummaryBar()
        summaryBar.update(tree: tree)

        let cards = summaryBar.cards
        XCTAssertEqual(cards[1].value, "70.0%", "Classified should be 70%")
        XCTAssertEqual(cards[2].value, "30.0%", "Unclassified should be 30%")
    }

    // MARK: - Breadcrumb Bar

    func testBreadcrumbPathFromRoot() throws {
        let bar = TaxonomyBreadcrumbBar(frame: NSRect(x: 0, y: 0, width: 600, height: 28))
        bar.update(zoomNode: nil)

        XCTAssertTrue(bar.isAtRoot)
        XCTAssertEqual(bar.displayPath, "Root")
        XCTAssertEqual(bar.segmentCount, 1)
    }

    func testBreadcrumbPathZoomed() throws {
        let tree = makeTestTree()
        let bar = TaxonomyBreadcrumbBar(frame: NSRect(x: 0, y: 0, width: 600, height: 28))

        // Zoom to Proteobacteria (path: root -> Bacteria -> Proteobacteria)
        let proteo = tree.node(taxId: 1224)!
        bar.update(zoomNode: proteo)

        XCTAssertFalse(bar.isAtRoot)
        XCTAssertEqual(bar.displayPath, "Root > Bacteria > Proteobacteria")
        XCTAssertEqual(bar.segmentCount, 3)
    }

    func testBreadcrumbZoomNavigation() throws {
        let tree = makeTestTree()
        let bar = TaxonomyBreadcrumbBar(frame: NSRect(x: 0, y: 0, width: 600, height: 28))

        // Zoom to Gammaproteobacteria
        let gamma = tree.node(taxId: 1236)!
        bar.update(zoomNode: gamma)
        XCTAssertEqual(bar.segmentCount, 4)  // Root > Bacteria > Proteobacteria > Gamma...

        // After zoom, clicking Root segment should set zoom to nil
        bar.update(zoomNode: nil)
        XCTAssertTrue(bar.isAtRoot)
    }

    func testBreadcrumbDeeplyNestedPath() throws {
        let tree = makeTestTree()
        let bar = TaxonomyBreadcrumbBar(frame: NSRect(x: 0, y: 0, width: 800, height: 28))

        // Zoom to E. coli (deepest)
        let ecoli = tree.node(taxId: 562)!
        bar.update(zoomNode: ecoli)

        // Path: Root > Bacteria > Proteobacteria > Gammaproteobacteria >
        //        Enterobacterales > Enterobacteriaceae > Escherichia > Escherichia coli
        XCTAssertFalse(bar.isAtRoot)
        XCTAssertTrue(bar.displayPath.contains("Escherichia coli"))
        XCTAssertTrue(bar.displayPath.hasPrefix("Root"))
        XCTAssertEqual(bar.segmentCount, 8)
    }

    // MARK: - Selection Sync: Sunburst -> Table

    func testSelectionSyncSunburstToTable() throws {
        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view
        let result = makeTestResult()
        vc.configure(result: result)

        // Simulate sunburst selection by calling the callback
        let ecoli = result.tree.node(taxId: 562)!
        vc.testSunburstView.onNodeSelected?(ecoli)

        // In test context without a live window, the NSOutlineView cannot
        // select rows programmatically, so we verify the sync via the action bar
        // which is updated in the same callback.

        // The action bar should show E. coli info
        XCTAssertTrue(vc.testActionBar.infoLabel.stringValue.contains("Escherichia coli"))
        XCTAssertTrue(vc.testActionBar.blastButton.isEnabled)
    }

    // MARK: - Selection Sync: Table -> Sunburst

    func testSelectionSyncTableToSunburst() throws {
        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view
        let result = makeTestResult()
        vc.configure(result: result)

        // Simulate table selection
        let archaea = result.tree.node(taxId: 2157)!
        vc.testTableView.onNodeSelected?(archaea)

        // The sunburst should now have Archaea selected
        XCTAssertEqual(vc.testSunburstView.selectedNode?.taxId, 2157)

        // The action bar should reflect the selection
        XCTAssertTrue(vc.testActionBar.infoLabel.stringValue.contains("Archaea"))
    }

    // MARK: - Action Bar

    func testActionBarUpdatesOnSelection() throws {
        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view

        let result = makeTestResult()
        vc.configure(result: result)

        // Initially shows placeholder
        XCTAssertFalse(vc.testActionBar.blastButton.isEnabled)
        XCTAssertTrue(vc.testActionBar.infoLabel.stringValue.contains("Select a taxon"))

        // Simulate sunburst selecting E. coli
        let ecoli = result.tree.node(taxId: 562)!
        vc.testSunburstView.onNodeSelected?(ecoli)

        XCTAssertTrue(vc.testActionBar.blastButton.isEnabled)
        XCTAssertTrue(vc.testActionBar.infoLabel.stringValue.contains("Escherichia coli"))
        XCTAssertTrue(vc.testActionBar.infoLabel.stringValue.contains("1,000"))
    }

    /// UX-3E-LABELS R1 and R4 (approved as O86). With no taxon picked the greyed BLAST and Extract buttons lead their
    /// tooltips and their VoiceOver hints with the ruled reasons.
    func testGreyedButtonsCarryTheRowReasonsWithNoRowPicked() throws {
        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view
        vc.configure(result: makeTestResult())

        let bar = vc.testActionBar
        XCTAssertFalse(bar.extractButton.isEnabled)
        XCTAssertEqual(bar.extractButton.toolTip?.hasPrefix(ClassifierActionWords.selectRowsToExtract + " "), true)
        XCTAssertEqual(
            bar.extractButton.accessibilityHelp()?.hasPrefix(ClassifierActionWords.selectRowsToExtract + " "), true
        )
        XCTAssertEqual(bar.blastButton.toolTip?.hasPrefix(ClassifierActionWords.selectRowToVerify + " "), true)
    }

    func testActionBarCallbacks() throws {
        let bar = ClassifierActionBar(frame: NSRect(x: 0, y: 0, width: 600, height: 36))

        var blastCalled = false
        var exportCalled = false
        bar.onBlastVerify = { blastCalled = true }
        bar.onExport = { exportCalled = true }

        // Directly invoke the callbacks to verify wiring
        bar.onBlastVerify?()
        bar.onExport?()

        XCTAssertTrue(blastCalled)
        XCTAssertTrue(exportCalled)
    }

    // MARK: - Context Menu

    func testContextMenuItems() throws {
        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view
        let result = makeTestResult()
        vc.configure(result: result)

        let ecoli = result.tree.node(taxId: 562)!
        let items = vc.contextMenuItems(for: ecoli)

        // Should have: Extract (1), sep, Copy (2), sep, Zoom (2), sep, BLAST (1)
        // = 6 non-separator + 3 separators = 9 items. Phase 5 collapsed the
        // old two "Extract Sequences for X / and Children" items into a
        // single "Extract Reads..." because the unified dialog's resolver
        // handles descendant expansion internally.
        let nonSeparators = items.filter { !$0.isSeparatorItem }
        XCTAssertEqual(nonSeparators.count, 6, "Should have 6 non-separator menu items")
        XCTAssertEqual(items.filter(\.isSeparatorItem).count, 3, "Should have 3 separators")

        // Check specific titles. Indices: 0=Extract Reads, 1=sep, 2=Copy Name,
        // 3=Copy Path, 4=sep, 5=Zoom to, 6=Zoom Out, 7=sep, 8=BLAST
        XCTAssertEqual(items[0].title, "Extract Reads\u{2026}")
        XCTAssertEqual(items[2].title, "Copy Name")
        XCTAssertEqual(items[3].title, "Copy Taxonomy Path")
        XCTAssertTrue(items[5].title.contains("Zoom to"))
        XCTAssertEqual(items[6].title, "Zoom Out to Root")

        // Zoom out to root should be disabled when at root
        XCTAssertFalse(items[6].isEnabled)
    }

    func testContextMenuZoomOutEnabled() throws {
        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view
        let result = makeTestResult()
        vc.configure(result: result)

        // Zoom into bacteria first
        let bacteria = result.tree.node(taxId: 2)!
        vc.testSunburstView.centerNode = bacteria

        let items = vc.contextMenuItems(for: bacteria)
        let zoomOutItem = items.last(where: { $0.title == "Zoom Out to Root" })
        XCTAssertNotNil(zoomOutItem)
        XCTAssertTrue(zoomOutItem!.isEnabled, "Zoom Out to Root should be enabled when zoomed in")

        // "Zoom to" the current zoom root should be disabled
        let zoomToItem = items.first(where: { $0.title.contains("Zoom to") })
        XCTAssertNotNil(zoomToItem)
        XCTAssertFalse(zoomToItem!.isEnabled, "Zoom to current node should be disabled")
    }

    // MARK: - Layout Structure

    func testLayoutStructure() throws {
        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view

        // Summary bar is present
        XCTAssertTrue(vc.view.subviews.contains(vc.testSummaryBar))

        // Breadcrumb bar is present
        XCTAssertTrue(vc.view.subviews.contains(vc.testBreadcrumbBar))

        // Split view is present and vertical
        XCTAssertTrue(vc.view.subviews.contains(vc.testSplitView))
        XCTAssertTrue(vc.testSplitView.isVertical)

        // Action bar is present
        XCTAssertTrue(vc.view.subviews.contains(vc.testActionBar))

        // Split view has two panes
        XCTAssertEqual(vc.testSplitView.arrangedSubviews.count, 2)
    }

    // MARK: - Split View: Sunburst Visibility

    func testSunburstViewIsInSplitViewLeftPane() throws {
        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view

        let splitView = vc.testSplitView

        // The split view should have two arranged subviews (containers)
        XCTAssertEqual(splitView.arrangedSubviews.count, 2)

        // The left container should contain the sunburst view
        let leftContainer = splitView.arrangedSubviews[0]
        XCTAssertTrue(
            leftContainer.subviews.contains(vc.testSunburstView),
            "Sunburst view should be a subview of the left split pane container"
        )

        // The right container should contain the table view
        let rightContainer = splitView.arrangedSubviews[1]
        XCTAssertTrue(
            rightContainer.subviews.contains(vc.testTableView),
            "Table view should be a subview of the right split pane container"
        )
    }

    func testSplitViewContainersUseFrameBasedLayout() throws {
        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view

        let splitView = vc.testSplitView

        // The container views should NOT have translatesAutoresizingMaskIntoConstraints
        // set to false -- NSSplitView manages them with frame-based layout.
        for container in splitView.arrangedSubviews {
            XCTAssertTrue(
                container.translatesAutoresizingMaskIntoConstraints,
                "Split view container should use frame-based layout (translatesAutoresizingMaskIntoConstraints = true)"
            )
        }
    }

    func testSunburstViewUsesAutoresizingMask() throws {
        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view

        // The sunburst view should use autoresizing mask to fill its container
        let sunburst = vc.testSunburstView
        XCTAssertTrue(
            sunburst.autoresizingMask.contains(.width),
            "Sunburst view should have flexible width autoresizing"
        )
        XCTAssertTrue(
            sunburst.autoresizingMask.contains(.height),
            "Sunburst view should have flexible height autoresizing"
        )

        // The table view should use autoresizing mask to fill its container
        let table = vc.testTableView
        XCTAssertTrue(
            table.autoresizingMask.contains(.width),
            "Table view should have flexible width autoresizing"
        )
        XCTAssertTrue(
            table.autoresizingMask.contains(.height),
            "Table view should have flexible height autoresizing"
        )
    }

    func testSunburstTreeIsSetOnConfigure() throws {
        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view

        // Before configuration, sunburst tree should be nil
        XCTAssertNil(vc.testSunburstView.tree)

        let result = makeTestResult()
        vc.configure(result: result)

        // After configuration, sunburst tree should be set
        XCTAssertNotNil(vc.testSunburstView.tree)
        XCTAssertEqual(vc.testSunburstView.tree?.totalReads, 10000)
        XCTAssertEqual(vc.testSunburstView.tree?.root.readsClade, 10000)
    }

    // MARK: - Extract Callback

    func testExtractSequencesCallback() throws {
        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view
        let result = makeTestResult()
        vc.configure(result: result)
        // Clear classificationResult so the action bar uses the direct
        // onExtractSequences path instead of the sheet-based flow
        // (which requires a window that tests do not provide).
        vc.classificationResult = nil

        var extractedNode: TaxonNode?
        var extractedIncludeChildren: Bool?
        vc.onExtractSequences = { node, includeChildren in
            extractedNode = node
            extractedIncludeChildren = includeChildren
        }

        // Simulate selecting a node and action bar extract
        let ecoli = result.tree.node(taxId: 562)!
        vc.testSunburstView.onNodeSelected?(ecoli)

        // Trigger the extraction via the VC's existing extract callback
        vc.onExtractSequences?(ecoli, true)

        XCTAssertEqual(extractedNode?.taxId, 562)
        XCTAssertEqual(extractedIncludeChildren, true)
    }

    func testBlastResultsAreNotOverwrittenByLateLoadingUpdate() throws {
        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view
        vc.configure(result: makeTestResult())

        let result = makeTaxonomyBlastResult()
        vc.showBlastResults(result)

        XCTAssertEqual(vc.testBlastResultsTab?.currentResult?.taxonName, "Escherichia coli")
        XCTAssertTrue(vc.testIsCollectionsDrawerOpen)

        vc.showBlastLoading(phase: .waiting, requestId: nil)

        XCTAssertEqual(
            vc.testBlastResultsTab?.currentResult?.taxonName,
            "Escherichia coli",
            "A stale progress callback after completion must not replace completed BLAST results with loading UI"
        )
        XCTAssertEqual(vc.testCollectionsDrawer?.selectedTab, .blastResults)
        XCTAssertTrue(vc.testIsCollectionsDrawerOpen)
    }

    func testBlastResultFromOlderRunDoesNotReplaceCurrentRun() throws {
        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view
        let classification = makeTestResult()
        vc.configure(result: classification)

        let ecoli = try XCTUnwrap(classification.tree.node(taxId: 562))
        let klebsiella = try XCTUnwrap(classification.tree.node(taxId: 570))
        let olderRun = vc.beginBlastVerification(for: ecoli)
        let currentRun = vc.beginBlastVerification(for: klebsiella)

        vc.showBlastLoading(phase: .waiting, requestId: nil, runID: currentRun)
        vc.showBlastResults(
            makeTaxonomyBlastResult(taxonName: "Escherichia coli", taxId: 562),
            runID: olderRun
        )

        XCTAssertNil(
            vc.testBlastResultsTab?.currentResult,
            "A BLAST result from an older operation must not replace the current run's drawer state"
        )

        vc.showBlastResults(
            makeTaxonomyBlastResult(taxonName: "Klebsiella", taxId: 570),
            runID: currentRun
        )

        XCTAssertEqual(vc.testBlastResultsTab?.currentResult?.taxonName, "Klebsiella")
        XCTAssertEqual(vc.testCollectionsDrawer?.selectedTab, .blastResults)
    }

    // MARK: - Saved BLAST Verifications

    func testSavedVerificationIsRestoredWhenItsTaxonIsSelected() async throws {
        let resultDir = FileManager.default.temporaryDirectory.appendingPathComponent("taxonomy-saved-blast-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: resultDir) }
        try BlastVerificationArchive.save(
            makeTaxonomyBlastResult(taxonName: "Escherichia coli", taxId: 562),
            request: nil,
            in: resultDir,
            toolName: "lungfish-cli",
            toolKind: "cli"
        )

        // A reopened result: a fresh controller with no BLAST state.
        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view
        let classification = makeTestResult()
        vc.configure(result: classification)
        vc.blastVerificationDirectoryResolver = { _ in resultDir }

        let klebsiella = try XCTUnwrap(classification.tree.node(taxId: 570))
        vc.testSunburstView.onNodeSelected?(klebsiella)
        await vc.scheduleSavedBlastVerificationRestore(for: klebsiella)?.value
        XCTAssertNil(vc.lastBlastResult, "Klebsiella has no saved verification")

        vc.testSunburstView.onNodeSelected?(try XCTUnwrap(classification.tree.node(taxId: 562)))
        await waitUntil { vc.lastBlastResult?.taxId == 562 }
        XCTAssertEqual(vc.lastBlastResult?.taxId, 562)
        XCTAssertEqual(vc.lastBlastNode?.taxId, 562, "Re-run BLAST targets the restored taxon")
        XCTAssertFalse(vc.testIsCollectionsDrawerOpen, "restoring never opens the drawer on its own")

        vc.toggleTaxaCollectionsDrawer()
        XCTAssertEqual(
            vc.testBlastResultsTab?.currentResult?.rid,
            "RID123",
            "the BLAST Results tab shows the saved verification once the drawer exists"
        )
    }

    func testSavedVerificationDoesNotReplaceARunInFlight() async throws {
        let resultDir = FileManager.default.temporaryDirectory.appendingPathComponent("taxonomy-saved-blast-inflight-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: resultDir) }
        try BlastVerificationArchive.save(
            makeTaxonomyBlastResult(taxonName: "Escherichia coli", taxId: 562),
            request: nil,
            in: resultDir,
            toolName: "lungfish-cli",
            toolKind: "cli"
        )

        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view
        let classification = makeTestResult()
        vc.configure(result: classification)
        vc.blastVerificationDirectoryResolver = { _ in resultDir }

        let klebsiella = try XCTUnwrap(classification.tree.node(taxId: 570))
        let run = vc.beginBlastVerification(for: klebsiella)
        vc.showBlastLoading(phase: .waiting, requestId: nil, runID: run)

        let ecoli = try XCTUnwrap(classification.tree.node(taxId: 562))
        vc.testSunburstView.onNodeSelected?(ecoli)
        XCTAssertNil(vc.scheduleSavedBlastVerificationRestore(for: ecoli), "no scan starts while a run is in flight")
        XCTAssertNil(vc.lastBlastResult, "a saved result must not replace the loading state of a live run")
        XCTAssertNil(vc.testBlastResultsTab?.currentResult)

        vc.showBlastFailure(message: "network down", runID: run)
        vc.testSunburstView.onNodeSelected?(klebsiella)
        vc.testSunburstView.onNodeSelected?(ecoli)
        await waitUntil { vc.lastBlastResult?.taxId == 562 }
        XCTAssertEqual(vc.lastBlastResult?.taxId, 562, "after the run ends, saved results restore again")
    }

    /// The stale guard of review Fix 6. A scan that ends after the selection moved to another taxon drops its result.
    func testASavedVerificationDoesNotApplyAfterTheSelectionMovedOn() async throws {
        let resultDir = FileManager.default.temporaryDirectory.appendingPathComponent("taxonomy-saved-blast-stale-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: resultDir) }
        try BlastVerificationArchive.save(
            makeTaxonomyBlastResult(taxonName: "Escherichia coli", taxId: 562),
            request: nil,
            in: resultDir,
            toolName: "lungfish-cli",
            toolKind: "cli"
        )

        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view
        let classification = makeTestResult()
        vc.configure(result: classification)
        vc.blastVerificationDirectoryResolver = { _ in resultDir }

        let ecoli = try XCTUnwrap(classification.tree.node(taxId: 562))
        vc.testSunburstView.onNodeSelected?(try XCTUnwrap(classification.tree.node(taxId: 570)))
        let scan = try XCTUnwrap(vc.scheduleSavedBlastVerificationRestore(for: ecoli), "the scan is scheduled")
        await scan.value
        XCTAssertNil(vc.lastBlastResult, "Klebsiella is selected, so E. coli's saved verification is dropped")
        XCTAssertNil(vc.testBlastResultsTab?.currentResult)
    }

    /// Phase 2.12 lane 12.33, review Fix 6 of lane 12.10. Selecting a taxon never lists and decodes a result's saved
    /// searches on the main actor. The selection returns first and the restore applies when the scan ends. This fails
    /// at the base, which restores before the selection call returns.
    func testSelectingATaxonRestoresTheSavedVerificationAfterTheSelectionReturns() async throws {
        let resultDir = FileManager.default.temporaryDirectory.appendingPathComponent("taxonomy-saved-blast-offmain-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: resultDir) }
        try BlastVerificationArchive.save(
            makeTaxonomyBlastResult(taxonName: "Escherichia coli", taxId: 562),
            request: nil,
            in: resultDir,
            toolName: "lungfish-cli",
            toolKind: "cli"
        )

        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view
        let classification = makeTestResult()
        vc.configure(result: classification)
        vc.blastVerificationDirectoryResolver = { _ in resultDir }

        vc.testSunburstView.onNodeSelected?(try XCTUnwrap(classification.tree.node(taxId: 562)))
        XCTAssertNil(
            vc.lastBlastResult,
            "the scan of the saved searches runs off the main actor, so the selection returns before it applies"
        )

        let restored = await waitUntil { vc.lastBlastResult?.taxId == 562 }
        XCTAssertTrue(restored, "the saved verification applies once the scan ends")
        XCTAssertEqual(vc.lastBlastNode?.taxId, 562, "Re-run BLAST targets the restored taxon")
    }

    // MARK: - Breadcrumb Integration

    func testBreadcrumbUpdatesOnSunburstZoom() throws {
        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view
        let result = makeTestResult()
        vc.configure(result: result)

        // Initially at root
        XCTAssertTrue(vc.testBreadcrumbBar.isAtRoot)

        // Simulate double-click zoom into Proteobacteria
        let proteo = result.tree.node(taxId: 1224)!
        vc.testSunburstView.centerNode = proteo
        // The double-click callback triggers breadcrumb update
        vc.testSunburstView.onNodeDoubleClicked?(proteo)

        XCTAssertFalse(vc.testBreadcrumbBar.isAtRoot)
        XCTAssertTrue(vc.testBreadcrumbBar.displayPath.contains("Proteobacteria"))
    }
}

// MARK: - TaxonomyTableView Keyboard Shortcut Tests

@MainActor
final class TaxonomyTableKeyboardTests: XCTestCase {

    // MARK: - Outline View Type

    func testOutlineViewIsCustomSubclass() throws {
        let table = TaxonomyTableView(frame: NSRect(x: 0, y: 0, width: 500, height: 400))
        XCTAssertTrue(
            type(of: table.outlineView) == TaxonomyOutlineView.self,
            "Outline view should be TaxonomyOutlineView subclass"
        )
    }

    func testOutlineViewHasBackReference() throws {
        let table = TaxonomyTableView(frame: NSRect(x: 0, y: 0, width: 500, height: 400))
        let outline = table.outlineView
        XCTAssertTrue(
            outline.taxonomyTableView === table,
            "TaxonomyOutlineView should have back-reference to TaxonomyTableView"
        )
    }

    // MARK: - Expand All

    func testExpandAllExpandsEntireTree() throws {
        let table = TaxonomyTableView(frame: NSRect(x: 0, y: 0, width: 500, height: 400))
        let tree = makeTestTree()
        table.tree = tree

        // Collapse everything first
        table.collapseAll()

        // Now expand all
        table.expandAll()

        // After expandAll, deeply nested items like E. coli should be visible
        // (i.e., its row should be >= 0)
        let ecoli = tree.node(taxId: 562)!
        let row = table.outlineView.row(forItem: ecoli)
        XCTAssertGreaterThanOrEqual(
            row, 0,
            "E. coli should be visible (row >= 0) after expandAll"
        )
    }

    // MARK: - Collapse All

    func testCollapseAllCollapsesTree() throws {
        let table = TaxonomyTableView(frame: NSRect(x: 0, y: 0, width: 500, height: 400))
        let tree = makeTestTree()
        table.tree = tree

        // First expand all
        table.expandAll()

        // Then collapse all
        table.collapseAll()

        // After collapseAll, deeply nested items should not be visible
        // Root is still expanded (collapseAll re-expands root so top-level items are visible)
        let ecoli = tree.node(taxId: 562)!
        let row = table.outlineView.row(forItem: ecoli)
        XCTAssertEqual(
            row, -1,
            "E. coli should not be visible (row == -1) after collapseAll"
        )

        // But root's children (Bacteria, Archaea) should still be visible
        let bacteria = tree.node(taxId: 2)!
        let bacteriaRow = table.outlineView.row(forItem: bacteria)
        XCTAssertGreaterThanOrEqual(
            bacteriaRow, 0,
            "Bacteria should still be visible after collapseAll (root stays expanded)"
        )
    }

    // MARK: - Expand Selected Recursively

    func testExpandSelectedRecursively() throws {
        let table = TaxonomyTableView(frame: NSRect(x: 0, y: 0, width: 500, height: 400))
        let tree = makeTestTree()
        table.tree = tree

        // Collapse everything first, then expand root's top level only
        table.collapseAll()

        // Select Bacteria
        let bacteria = tree.node(taxId: 2)!
        let bacteriaRow = table.outlineView.row(forItem: bacteria)
        XCTAssertGreaterThanOrEqual(bacteriaRow, 0, "Bacteria should be visible")
        table.outlineView.selectRowIndexes(IndexSet(integer: bacteriaRow), byExtendingSelection: false)

        // Expand selected recursively
        table.expandSelectedRecursively()

        // E. coli (deeply nested under Bacteria) should now be visible
        let ecoli = tree.node(taxId: 562)!
        let ecoliRow = table.outlineView.row(forItem: ecoli)
        XCTAssertGreaterThanOrEqual(
            ecoliRow, 0,
            "E. coli should be visible after expanding Bacteria recursively"
        )

        // But Archaea (sibling of Bacteria) should still be collapsed
        let archaea = tree.node(taxId: 2157)!
        let archaeaRow = table.outlineView.row(forItem: archaea)
        XCTAssertGreaterThanOrEqual(
            archaeaRow, 0,
            "Archaea should still be visible (it is a root child)"
        )
        // Archaea has no children, so this is fine -- verify it wasn't expanded
        // by checking that Archaea itself is present but didn't grow the row count
    }

    // MARK: - Expand/Collapse with Nil Tree

    func testExpandAllWithNilTreeDoesNotCrash() throws {
        let table = TaxonomyTableView(frame: NSRect(x: 0, y: 0, width: 500, height: 400))
        table.tree = nil

        // Should not crash
        table.expandAll()
        table.collapseAll()
        table.expandSelectedRecursively()
    }

    // MARK: - Keyboard Event Routing

    func testTaxonomyOutlineViewKeyDownDispatchesCmdShiftRight() throws {
        let table = TaxonomyTableView(frame: NSRect(x: 0, y: 0, width: 500, height: 400))
        let tree = makeTestTree()
        table.tree = tree

        // Collapse everything first
        table.collapseAll()

        // Verify E. coli is not visible
        let ecoli = tree.node(taxId: 562)!
        XCTAssertEqual(
            table.outlineView.row(forItem: ecoli), -1,
            "E. coli should be hidden before keyboard shortcut"
        )

        // Simulate Cmd+Shift+Right Arrow keyDown on the outline view.
        // keyCode 124 = Right Arrow
        let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command, .shift],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: String(Character(UnicodeScalar(NSRightArrowFunctionKey)!)),
            charactersIgnoringModifiers: String(Character(UnicodeScalar(NSRightArrowFunctionKey)!)),
            isARepeat: false,
            keyCode: 124
        )!

        let outline = table.outlineView
        outline.keyDown(with: event)

        // After Cmd+Shift+Right, all items should be expanded
        XCTAssertGreaterThanOrEqual(
            table.outlineView.row(forItem: ecoli), 0,
            "E. coli should be visible after Cmd+Shift+Right (Expand All)"
        )
    }

    func testTaxonomyOutlineViewKeyDownDispatchesCmdShiftLeft() throws {
        let table = TaxonomyTableView(frame: NSRect(x: 0, y: 0, width: 500, height: 400))
        let tree = makeTestTree()
        table.tree = tree

        // Expand all first
        table.expandAll()

        let ecoli = tree.node(taxId: 562)!
        XCTAssertGreaterThanOrEqual(
            table.outlineView.row(forItem: ecoli), 0,
            "E. coli should be visible before collapse"
        )

        // Simulate Cmd+Shift+Left Arrow keyDown
        // keyCode 123 = Left Arrow
        let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command, .shift],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: String(Character(UnicodeScalar(NSLeftArrowFunctionKey)!)),
            charactersIgnoringModifiers: String(Character(UnicodeScalar(NSLeftArrowFunctionKey)!)),
            isARepeat: false,
            keyCode: 123
        )!

        let outline = table.outlineView
        outline.keyDown(with: event)

        // After Cmd+Shift+Left, deeply nested items should be collapsed
        XCTAssertEqual(
            table.outlineView.row(forItem: ecoli), -1,
            "E. coli should be hidden after Cmd+Shift+Left (Collapse All)"
        )

        // Root children should still be visible
        let bacteria = tree.node(taxId: 2)!
        XCTAssertGreaterThanOrEqual(
            table.outlineView.row(forItem: bacteria), 0,
            "Bacteria should still be visible after Collapse All"
        )
    }

    func testTaxonomyOutlineViewKeyDownDispatchesOptionRight() throws {
        let table = TaxonomyTableView(frame: NSRect(x: 0, y: 0, width: 500, height: 400))
        let tree = makeTestTree()
        table.tree = tree

        // Collapse everything, then just show root children
        table.collapseAll()

        // Select Bacteria
        let bacteria = tree.node(taxId: 2)!
        let bacteriaRow = table.outlineView.row(forItem: bacteria)
        table.outlineView.selectRowIndexes(IndexSet(integer: bacteriaRow), byExtendingSelection: false)

        // Verify E. coli is not visible
        let ecoli = tree.node(taxId: 562)!
        XCTAssertEqual(
            table.outlineView.row(forItem: ecoli), -1,
            "E. coli should be hidden before Option+Right"
        )

        // Simulate Option+Right Arrow keyDown
        let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.option],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: String(Character(UnicodeScalar(NSRightArrowFunctionKey)!)),
            charactersIgnoringModifiers: String(Character(UnicodeScalar(NSRightArrowFunctionKey)!)),
            isARepeat: false,
            keyCode: 124
        )!

        let outline = table.outlineView
        outline.keyDown(with: event)

        // After Option+Right on Bacteria, E. coli should be visible
        XCTAssertGreaterThanOrEqual(
            table.outlineView.row(forItem: ecoli), 0,
            "E. coli should be visible after Option+Right on Bacteria"
        )
    }
}

// MARK: - ViewerViewController Taxonomy Integration Tests

@MainActor
final class ViewerViewControllerTaxonomyTests: XCTestCase {

    private func makeTempDir(prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeSingleSampleKrakenDatabase(in resultDir: URL) throws -> Kraken2Database {
        let dbURL = resultDir.appendingPathComponent("kraken2.sqlite")
        let rows = [
            Kraken2ClassificationRow(
                sample: "classification",
                taxonName: "root",
                taxId: 1,
                rank: "R",
                rankDisplayName: "Root",
                readsDirect: 0,
                readsClade: 100,
                percentage: 100.0,
                parentTaxId: nil,
                depth: 0,
                fractionDirect: 0
            ),
            Kraken2ClassificationRow(
                sample: "classification",
                taxonName: "Bacteria",
                taxId: 2,
                rank: "D",
                rankDisplayName: "Domain",
                readsDirect: 0,
                readsClade: 100,
                percentage: 100.0,
                parentTaxId: 1,
                depth: 1,
                fractionDirect: 0
            ),
            Kraken2ClassificationRow(
                sample: "classification",
                taxonName: "Escherichia coli",
                taxId: 562,
                rank: "S",
                rankDisplayName: "Species",
                readsDirect: 100,
                readsClade: 100,
                percentage: 100.0,
                parentTaxId: 2,
                depth: 2,
                fractionDirect: 1.0
            ),
        ]
        return try Kraken2Database.create(
            at: dbURL,
            rows: rows,
            metadata: [
                "total_reads_classification": "100",
                "classified_reads_classification": "100",
                "unclassified_reads_classification": "0",
            ]
        )
    }

    private func makeMultiSampleKrakenDatabase(in resultDir: URL) throws -> Kraken2Database {
        let dbURL = resultDir.appendingPathComponent("kraken2.sqlite")
        let rows = [
            Kraken2ClassificationRow(sample: "S1", taxonName: "root", taxId: 1, rank: "R", rankDisplayName: "Root", readsDirect: 0, readsClade: 100, percentage: 100.0, parentTaxId: nil, depth: 0, fractionDirect: 0),
            Kraken2ClassificationRow(sample: "S1", taxonName: "Viruses", taxId: 10239, rank: "D", rankDisplayName: "Domain", readsDirect: 0, readsClade: 60, percentage: 60.0, parentTaxId: 1, depth: 1, fractionDirect: 0),
            Kraken2ClassificationRow(sample: "S1", taxonName: "Coronaviridae", taxId: 11118, rank: "F", rankDisplayName: "Family", readsDirect: 10, readsClade: 40, percentage: 40.0, parentTaxId: 10239, depth: 2, fractionDirect: 0.1),
            Kraken2ClassificationRow(sample: "S1", taxonName: "Betacoronavirus", taxId: 694002, rank: "G", rankDisplayName: "Genus", readsDirect: 8, readsClade: 20, percentage: 20.0, parentTaxId: 11118, depth: 3, fractionDirect: 0.08),

            Kraken2ClassificationRow(sample: "S2", taxonName: "root", taxId: 1, rank: "R", rankDisplayName: "Root", readsDirect: 0, readsClade: 90, percentage: 100.0, parentTaxId: nil, depth: 0, fractionDirect: 0),
            Kraken2ClassificationRow(sample: "S2", taxonName: "Viruses", taxId: 10239, rank: "D", rankDisplayName: "Domain", readsDirect: 0, readsClade: 40, percentage: 44.4, parentTaxId: 1, depth: 1, fractionDirect: 0),
            Kraken2ClassificationRow(sample: "S2", taxonName: "Influenza A virus", taxId: 11320, rank: "S", rankDisplayName: "Species", readsDirect: 12, readsClade: 12, percentage: 13.3, parentTaxId: 10239, depth: 2, fractionDirect: 0.13),
        ]
        return try Kraken2Database.create(
            at: dbURL,
            rows: rows,
            metadata: [
                "total_reads_S1": "100",
                "classified_reads_S1": "100",
                "unclassified_reads_S1": "0",
                "total_reads_S2": "90",
                "classified_reads_S2": "90",
                "unclassified_reads_S2": "0",
            ]
        )
    }

    func testHideTaxonomyView() throws {
        let viewerVC = ViewerViewController()
        _ = viewerVC.view

        let hostDefaults = HostDefaultsRestorer(keysContaining: "taxonomy-vc-test-")  // the outline's layout key
        XCTAssertNil(viewerVC.taxonomyViewController, "the taxonomy view controller starts as nil")

        defer { hostDefaults.restore() }
        let result = makeTestResult()
        viewerVC.displayTaxonomyResult(result)
        XCTAssertNotNil(viewerVC.taxonomyViewController)

        // Verify viewer components are hidden
        XCTAssertTrue(viewerVC.enhancedRulerView.isHidden)
        XCTAssertTrue(viewerVC.viewerView.isHidden)

        // After hiding, it should be nil and viewer components restored
        viewerVC.clearSurface(ifShowing: .analysis(.kraken2))
        XCTAssertNil(viewerVC.taxonomyViewController)
        XCTAssertFalse(viewerVC.enhancedRulerView.isHidden)
        XCTAssertFalse(viewerVC.viewerView.isHidden)
    }

    // MARK: - Extract Reads wiring (the leaf hands the request up, the App presents the dialog)

    func testDisplayTaxonomyResultWiresTheExtractReadsRequestToTheApp() throws {
        let viewerVC = ViewerViewController()
        _ = viewerVC.view
        let hostDefaults = HostDefaultsRestorer(keysContaining: "taxonomy-vc-test-")  // the outline's layout key
        defer { hostDefaults.restore() }
        viewerVC.displayTaxonomyResult(makeTestResult())
        XCTAssertNotNil(
            viewerVC.taxonomyViewController?.onExtractionRequested,
            "Extract Reads does nothing unless the viewer wires the request to the App dialog"
        )
    }

    func testDisplayTaxonomyFromDatabaseWiresTheExtractReadsRequestToTheApp() throws {
        let resultDir = try makeTempDir(prefix: "KrakenWireDB")
        defer { try? FileManager.default.removeItem(at: resultDir) }
        let db = try makeSingleSampleKrakenDatabase(in: resultDir)
        let viewerVC = ViewerViewController()
        _ = viewerVC.view
        let hostDefaults = HostDefaultsRestorer(keysContaining: "KrakenWireDB")  // the table's layout key holds the folder
        defer { hostDefaults.restore() }
        try viewerVC.displayTaxonomyFromDatabase(db: db, resultURL: resultDir)
        let controller = viewerVC.children.compactMap { $0 as? TaxonomyViewController }.first
        XCTAssertNotNil(
            controller?.onExtractionRequested,
            "Extract Reads does nothing unless the viewer wires the request to the App dialog"
        )
    }

    func testDisplayCzIdResultWiresTheExtractReadsRequestToTheApp() throws {
        let viewerVC = ViewerViewController()
        _ = viewerVC.view
        let controller = CzIdResultViewController()
        try viewerVC.displayCzIdResult(controller)
        XCTAssertNotNil(
            controller.onExtractionRequested,
            "Extract Reads does nothing unless the viewer wires the request to the App dialog"
        )
    }

    // MARK: - BLAST Context Menu

    func testBlastContextMenuItemExists() throws {
        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view
        let result = makeTestResult()
        vc.configure(result: result)

        let ecoli = result.tree.node(taxId: 562)!
        let items = vc.contextMenuItems(for: ecoli)

        // Find the BLAST menu item
        let blastItem = items.first(where: { $0.title == "Verify with BLAST\u{2026}" })
        XCTAssertNotNil(blastItem, "Context menu should contain the Verify with BLAST item")
        XCTAssertNotNil(blastItem?.image, "BLAST item should have an icon")
        XCTAssertTrue(blastItem?.representedObject is TaxonNode, "BLAST item should carry the taxon node")

        // Verify it is the last non-separator item (after NCBI links separator)
        let lastNonSep = items.last(where: { !$0.isSeparatorItem })
        XCTAssertEqual(lastNonSep?.title, blastItem?.title, "BLAST item should be last in menu")
    }

    func testBlastPopoverConfiguration() throws {
        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view
        let result = makeTestResult()
        vc.configure(result: result)

        // Verify the callback property exists and can be set
        var callbackFired = false
        var capturedNode: TaxonNode?
        var capturedCount: Int?
        vc.onBlastVerification = { node, count in
            callbackFired = true
            capturedNode = node
            capturedCount = count
        }

        // Simulate what the popover would do
        let ecoli = result.tree.node(taxId: 562)!
        vc.onBlastVerification?(ecoli, 25)

        XCTAssertTrue(callbackFired, "Blast verification callback should fire")
        XCTAssertEqual(capturedNode?.taxId, 562)
        XCTAssertEqual(capturedNode?.name, "Escherichia coli")
        XCTAssertEqual(capturedCount, 25)
    }

    func testKrakenExtractionDialogCountsTwoRowsGroupedIntoOneSample() throws {
        let resultDir = try makeTempDir(prefix: "KrakenGroupedRows")
        defer { try? FileManager.default.removeItem(at: resultDir) }
        let db = try makeMultiSampleKrakenDatabase(in: resultDir)
        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        let host = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        host.isReleasedWhenClosed = false
        let content = try XCTUnwrap(host.contentView)
        vc.view.frame = content.bounds
        content.addSubview(vc.view)
        defer {
            vc.onExtractionRequested = nil
            vc.view.removeFromSuperview()
            host.close()
        }

        vc.batchURL = resultDir
        vc.configureFromDatabase(db)
        vc.testTableView.expandAll()
        let outline = vc.testTableView.outlineView
        outline.layoutSubtreeIfNeeded()
        let root = try XCTUnwrap(vc.testTableView.tree?.root)
        let sample = try XCTUnwrap(root.children.first { $0.taxId < 0 && $0.name == "S1" })
        let expectedIDs = [11118, 694002]
        var rows = IndexSet()
        for id in expectedIDs {
            let node = try XCTUnwrap(findNode(in: sample, taxId: id))
            let index = outline.row(forItem: node)
            guard index >= 0 else { return XCTFail("Expected a visible S1 row for \(id)") }
            rows.insert(index)
        }
        XCTAssertEqual(rows.count, 2)
        outline.selectRowIndexes(rows, byExtendingSelection: false)
        XCTAssertEqual(outline.selectedRowIndexes, rows)
        XCTAssertEqual(vc.testActionBar.infoLabel.stringValue, "2 rows selected")
        guard vc.testActionBar.extractButton.isEnabled else { return XCTFail("Extract should be enabled") }

        // Capture the app's actual request and presenter context before any sheet or resolver.
        let action = TaxonomyReadExtractionAction.shared
        let previousOnly = action.testingCaptureOnly
        let previousCapture = action.testingCapture
        action.testingCaptureOnly = true
        action.testingCapture = .init()
        defer {
            action.testingCapture = previousCapture
            action.testingCaptureOnly = previousOnly
        }
        var requests: [ClassifierExtractionRequest] = []
        vc.onExtractionRequested = { [weak vc] request in
            requests.append(request)
            vc?.presentClassifierExtractionDialog(request)
        }
        let extract = try XCTUnwrap(vc.testActionBar.onExtractFASTQ)
        extract()

        XCTAssertEqual(requests.count, 1)
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.tool, .kraken2)
        XCTAssertEqual(request.resultPath, resultDir)
        XCTAssertEqual(request.selectors.count, 1)
        let selector = try XCTUnwrap(request.selectors.first)
        XCTAssertEqual(selector.sampleId, "S1")
        XCTAssertEqual(selector.taxIds.sorted(), expectedIDs)
        XCTAssertTrue(selector.accessions.isEmpty)

        XCTAssertEqual(action.testingCapture.presentCount, 1)
        let context = try XCTUnwrap(action.testingCapture.lastContext)
        XCTAssertEqual(context.selections, request.selectors)
        XCTAssertEqual(context.selectedRowCount, request.selectedRowCount)
        let model = ClassifierExtractionDialogViewModel(context: context)
        XCTAssertEqual(model.sourceSampleLabel, "Extract from sample S1")
        XCTAssertEqual(model.selectedLabel, "Selected: 2 rows")
    }

    func testDisplayTaxonomyFromDatabase_singleSampleExtractUsesNilSampleId() throws {
        let resultDir = try makeTempDir(prefix: "KrakenSingleSampleDB")
        defer { try? FileManager.default.removeItem(at: resultDir) }

        let db = try makeSingleSampleKrakenDatabase(in: resultDir)
        let vc = TaxonomyViewController()
        vc.onExtractionRequested = { [weak vc] request in vc?.presentClassifierExtractionDialog(request) }
        isolateLayouts(vc)
        _ = vc.view

        let host = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        host.contentView = NSView(frame: host.frame)
        host.contentView?.addSubview(vc.view)

        TaxonomyReadExtractionAction.shared.testingCaptureOnly = true
        TaxonomyReadExtractionAction.shared.testingCapture = .init()
        defer {
            TaxonomyReadExtractionAction.shared.testingCaptureOnly = false
            TaxonomyReadExtractionAction.shared.testingCapture = .init()
        }

        vc.batchURL = resultDir
        vc.configureFromDatabase(db)

        let node = try XCTUnwrap(vc.testTableView.tree?.node(taxId: 562))
        let extractItem = try XCTUnwrap(
            vc.contextMenuItems(for: node).first(where: { $0.title == "Extract Reads…" })
        )
        _ = vc.perform(extractItem.action, with: extractItem)

        let captured = TaxonomyReadExtractionAction.shared.testingCapture.lastContext
        XCTAssertEqual(captured?.tool, .kraken2)
        XCTAssertEqual(captured?.resultPath, resultDir)
        XCTAssertEqual(captured?.selections.first?.taxIds, [562])
        XCTAssertNil(
            captured?.selections.first?.sampleId,
            "Single-sample DB-backed Kraken2 extraction must not synthesize a sampleId"
        )
    }

    func testConfigureFromDatabaseWithoutExplicitBatchURLStillAllowsExtraction() throws {
        // Regression test for AS12: configureFromDatabase() must be able to
        // resolve a Kraken2 result path on its own, without relying on a
        // caller having set batchURL beforehand. Previously
        // resolveKraken2ResultPath() returned nil in this state, so
        // presentUnifiedExtractionDialog() silently no-opped.
        let resultDir = try makeTempDir(prefix: "KrakenNoExplicitBatchURL")
        defer { try? FileManager.default.removeItem(at: resultDir) }

        let db = try makeSingleSampleKrakenDatabase(in: resultDir)
        let vc = TaxonomyViewController()
        vc.onExtractionRequested = { [weak vc] request in vc?.presentClassifierExtractionDialog(request) }
        isolateLayouts(vc)
        _ = vc.view

        let host = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        host.contentView = NSView(frame: host.frame)
        host.contentView?.addSubview(vc.view)

        TaxonomyReadExtractionAction.shared.testingCaptureOnly = true
        TaxonomyReadExtractionAction.shared.testingCapture = .init()
        defer {
            TaxonomyReadExtractionAction.shared.testingCaptureOnly = false
            TaxonomyReadExtractionAction.shared.testingCapture = .init()
        }

        // Deliberately do NOT set vc.batchURL before calling in.
        XCTAssertNil(vc.batchURL)
        vc.configureFromDatabase(db)
        XCTAssertNotNil(vc.batchURL, "configureFromDatabase should populate batchURL on its own")

        let node = try XCTUnwrap(vc.testTableView.tree?.node(taxId: 562))
        let extractItem = try XCTUnwrap(
            vc.contextMenuItems(for: node).first(where: { $0.title == "Extract Reads…" })
        )
        _ = vc.perform(extractItem.action, with: extractItem)

        let captured = TaxonomyReadExtractionAction.shared.testingCapture.lastContext
        XCTAssertNotNil(captured, "Extract Reads should reach the extraction action even without a pre-set batchURL")
        XCTAssertEqual(captured?.tool, .kraken2)
    }

    func testOwningSampleIdResolvesPerNodeSampleInMergedBatchTree() throws {
        // Regression: BLAST Verify used `currentBatchSampleId` (always the FIRST
        // selected sample) to pick the per-sample sidecar, so a node belonging to
        // the second sample resolved read IDs against the wrong sample's index
        // and failed with "No sequences provided for BLAST verification".
        let resultDir = try makeTempDir(prefix: "KrakenMultiSampleOwner")
        defer { try? FileManager.default.removeItem(at: resultDir) }

        let db = try makeMultiSampleKrakenDatabase(in: resultDir)
        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view

        let host = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        host.contentView = NSView(frame: host.frame)
        host.contentView?.addSubview(vc.view)

        vc.batchURL = resultDir
        vc.configureFromDatabase(db)

        // Merged tree: synthetic root -> one synthetic sample node per sample.
        vc.testTableView.expandAll()
        vc.testTableView.outlineView.layoutSubtreeIfNeeded()

        let tree = try XCTUnwrap(vc.testTableView.tree)

        // Influenza A virus (11320) exists only under S2; Betacoronavirus (694002)
        // only under S1. `currentBatchSampleId` is S1 for both.
        XCTAssertEqual(vc.currentBatchSampleId, "S1")

        let fluNode = try XCTUnwrap(findNode(in: tree.root, taxId: 11320))
        let betacoronaNode = try XCTUnwrap(findNode(in: tree.root, taxId: 694002))

        XCTAssertEqual(
            vc.owningSampleId(for: betacoronaNode),
            "S1",
            "A node under the first sample must resolve to that sample"
        )
        XCTAssertEqual(
            vc.owningSampleId(for: fluNode),
            "S2",
            "A node under the second sample must resolve to its OWN sample, not currentBatchSampleId"
        )
    }

    private func findNode(in node: TaxonNode, taxId: Int) -> TaxonNode? {
        if node.taxId == taxId { return node }
        for child in node.children {
            if let hit = findNode(in: child, taxId: taxId) { return hit }
        }
        return nil
    }

    func testDisplayTaxTriageFromDatabase_wiresBlastCallback() throws {
        let viewerVC = ViewerViewController()
        _ = viewerVC.view

        let dir = try makeTempDir(prefix: "TaxTriageDB")
        defer { try? FileManager.default.removeItem(at: dir) }
        let dbURL = dir.appendingPathComponent("taxtriage.sqlite")
        let row = TaxTriageTaxonomyRow(
            sample: "s1",
            organism: "Influenza A virus",
            taxId: 11320,
            status: nil,
            tassScore: 0.95,
            readsAligned: 56,
            uniqueReads: 56,
            pctReads: nil,
            pctAlignedReads: nil,
            coverageBreadth: nil,
            meanCoverage: nil,
            meanDepth: nil,
            confidence: nil,
            k2Reads: nil,
            parentK2Reads: nil,
            giniCoefficient: nil,
            meanBaseQ: nil,
            meanMapQ: nil,
            mapqScore: nil,
            disparityScore: nil,
            minhashScore: nil,
            diamondIdentity: nil,
            k2DisparityScore: nil,
            siblingsScore: nil,
            breadthWeightScore: nil,
            hhsPercentile: nil,
            isAnnotated: nil,
            annClass: nil,
            microbialCategory: nil,
            highConsequence: nil,
            isSpecies: nil,
            pathogenicSubstrains: nil,
            sampleType: nil,
            bamPath: "minimap2/s1.bam",
            bamIndexPath: "minimap2/s1.bam.bai",
            primaryAccession: "NC_123456.1",
            accessionLength: 1234
        )
        let db = try TaxTriageDatabase.create(at: dbURL, rows: [row], metadata: ["tool": "taxtriage"])

        try viewerVC.displayTaxTriageFromDatabase(db: db, resultURL: dir)

        XCTAssertNotNil(
            viewerVC.taxTriageViewController?.onBlastVerification,
            "DB-backed TaxTriage view must wire BLAST verification"
        )
    }

    /// Lane 13.68 (TT-EXTRACT-NOTICE, review Fix 1). The viewer's `onExtractReadsRequested` closure reads
    /// `extractReadsSelectionSummary` and hands the row count and the left-out line to the dialog. Both
    /// arguments of `presentClassifierExtractionDialog` default to nil, so a closure that drops them still
    /// compiles and the dialog counts selectors again. This test calls the closure that the viewer wired.
    func testDisplayTaxTriageFromDatabase_extractCallbackHandsTheRowCountToTheDialog() throws {
        let viewerVC = ViewerViewController()
        _ = viewerVC.view
        // The dialog opens only from a viewer in a window, since `presentClassifierExtractionDialog` returns
        // at its `guard let window = view.window`.
        let window = NSWindow(contentViewController: viewerVC)
        defer { withExtendedLifetime(window) {} }

        let dir = try makeTempDir(prefix: "TaxTriageDB")
        defer { try? FileManager.default.removeItem(at: dir) }
        let dbURL = dir.appendingPathComponent("taxtriage.sqlite")
        let row = TaxTriageTaxonomyRow(
            sample: "s1",
            organism: "Influenza A virus",
            taxId: 11320,
            status: nil,
            tassScore: 0.95,
            readsAligned: 56,
            uniqueReads: 56,
            pctReads: nil,
            pctAlignedReads: nil,
            coverageBreadth: nil,
            meanCoverage: nil,
            meanDepth: nil,
            confidence: nil,
            k2Reads: nil,
            parentK2Reads: nil,
            giniCoefficient: nil,
            meanBaseQ: nil,
            meanMapQ: nil,
            mapqScore: nil,
            disparityScore: nil,
            minhashScore: nil,
            diamondIdentity: nil,
            k2DisparityScore: nil,
            siblingsScore: nil,
            breadthWeightScore: nil,
            hhsPercentile: nil,
            isAnnotated: nil,
            annClass: nil,
            microbialCategory: nil,
            highConsequence: nil,
            isSpecies: nil,
            pathogenicSubstrains: nil,
            sampleType: nil,
            bamPath: "minimap2/s1.bam",
            bamIndexPath: "minimap2/s1.bam.bai",
            primaryAccession: "NC_123456.1",
            accessionLength: 1234
        )
        let db = try TaxTriageDatabase.create(at: dbURL, rows: [row], metadata: ["tool": "taxtriage"])

        try viewerVC.displayTaxTriageFromDatabase(db: db, resultURL: dir)

        let controller = try XCTUnwrap(viewerVC.taxTriageViewController)
        let action = TaxonomyReadExtractionAction.shared
        let priorCaptureOnly = action.testingCaptureOnly
        let priorCapture = action.testingCapture
        action.testingCaptureOnly = true
        action.testingCapture = TaxonomyReadExtractionAction.TestingCapture()
        defer {
            action.testingCaptureOnly = priorCaptureOnly
            action.testingCapture = priorCapture
        }
        let selector = ClassifierRowSelector(sampleId: "S1", accessions: ["NC_123456.1"], taxIds: [])
        controller.resultActions.onExtractionRequested?(ClassifierExtractionRequest(
            tool: .taxtriage, resultPath: dir, selectors: [selector], suggestedName: "taxtriage_S1_NC_123456.1",
            selectedRowCount: 2, leftOutNotice: "1 selected row is left out."
        ))

        XCTAssertEqual(action.testingCapture.presentCount, 1)
        let summary = (rowCount: 2, leftOutNotice: "1 selected row is left out.")
        XCTAssertEqual(
            action.testingCapture.lastContext?.selectedRowCount, summary.rowCount,
            "the viewer closure must pass the row count on, nil means it dropped the argument"
        )
        XCTAssertEqual(action.testingCapture.lastContext?.leftOutNotice, summary.leftOutNotice)
    }
}

// MARK: - Taxonomy Layout Preference Tests

@MainActor
final class TaxonomyLayoutPreferenceTests: XCTestCase {
    /// The suite the viewer reads its panel layout from, removed when the case ends (VS-LEAK).
    private lazy var layouts = makeTestDefaultsSuite(prefix: "TaxonomyLayoutPreferenceTests")

    private func setLayoutPreference(
        _ layout: MetagenomicsPanelLayout,
        legacyTableOnLeft: Bool
    ) {
        layouts.defaults.set(layout.rawValue, forKey: MetagenomicsPanelLayout.defaultsKey)
        layouts.defaults.set(legacyTableOnLeft, forKey: MetagenomicsPanelLayout.legacyTableOnLeftKey)
    }

    func testTaxonomyViewUsesEnumLayoutPreferenceForStackedMode() {
        setLayoutPreference(.stacked, legacyTableOnLeft: false)

        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        vc.layoutDefaults = layouts.defaults
        _ = vc.view

        XCTAssertFalse(vc.testSplitView.isVertical)
        XCTAssertTrue(vc.testSplitView.arrangedSubviews[0].subviews.contains(vc.testTableView))
        XCTAssertTrue(vc.testSplitView.arrangedSubviews[1].subviews.contains(vc.testSunburstView))
    }
}

// MARK: - TaxonomyTableAccessibilityTests

/// The taxonomy outline's rows publish their context commands to AX clients,
/// the Selection > Table Row items act on the selected row, and the sunburst
/// offers Zoom Into Selected Group and Zoom Out to Parent Group as custom actions.
@MainActor
final class TaxonomyTableAccessibilityTests: XCTestCase {
    /// A pasteboard of this test's own. The general pasteboard is one per
    /// machine, so a copy made by a test running in another process at the
    /// same time would show up here.
    private let pasteboard = NSPasteboard.withUniqueName()

    override func tearDown() {
        pasteboard.releaseGlobally()
        super.tearDown()
    }

    private func makeHostedTable() -> (TaxonomyTableView, TaxonTree, NSWindow) {
        _ = NSApplication.shared
        let table = TaxonomyTableView(frame: NSRect(x: 0, y: 0, width: 700, height: 500))
        table.pasteboard = pasteboard
        let tree = makeTestTree()
        table.tree = tree
        let window = NSWindow(contentRect: table.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = table
        table.expandAll()
        table.layoutSubtreeIfNeeded()
        table.outlineView.layoutSubtreeIfNeeded()
        return (table, tree, window)
    }

    private static let lookUp = ["Open Taxonomy on NCBI", "Open GenBank Record", "Search PubMed"]

    /// A leaf offers neither expand nor collapse, an expanded branch only
    /// Collapse and a collapsed branch only the two Expand commands.
    private static let leafActions = ["Extract Reads\u{2026}", "Verify with BLAST\u{2026}"] + lookUp + ["Copy Name"]
    private static let expandedActions = ["Extract Reads\u{2026}", "Collapse", "Verify with BLAST\u{2026}"] + lookUp + ["Copy Name"]
    private static let collapsedActions = ["Extract Reads\u{2026}", "Expand", "Expand All Below", "Verify with BLAST\u{2026}"] + lookUp + ["Copy Name"]

    func testOutlineRowsPublishOnlyTheCommandsThatApplyOnceAndInParity() throws {
        let (table, tree, window) = makeHostedTable()
        defer { window.close() }
        let ecoli = tree.node(taxId: 562)!
        let ecoliRow = table.outlineView.row(forItem: ecoli)
        let bacteriaRow = table.outlineView.row(forItem: tree.node(taxId: 2)!)
        XCTAssertGreaterThanOrEqual(ecoliRow, 0)

        var rows = AccessibilityRowProbe.outlineRowProxies(of: table.outlineView)
        XCTAssertEqual(rows.count, table.outlineView.numberOfRows)
        XCTAssertEqual(AccessibilityRowProbe.firstCellActionNames(rows[ecoliRow]), Self.leafActions)
        for served in AccessibilityRowProbe.servedCellActionNames(rows[ecoliRow]) {
            XCTAssertEqual(served, Self.leafActions, "the AX server lists each action once")
        }
        XCTAssertEqual(AccessibilityRowProbe.firstCellActionNames(rows[bacteriaRow]), Self.expandedActions)

        // Collapsing refreshes the row's actions in place, without a reload.
        table.outlineView.collapseItem(tree.node(taxId: 2)!)
        table.outlineView.layoutSubtreeIfNeeded()
        rows = AccessibilityRowProbe.outlineRowProxies(of: table.outlineView)
        XCTAssertEqual(AccessibilityRowProbe.firstCellActionNames(rows[bacteriaRow]), Self.collapsedActions)
        table.outlineView.expandItem(tree.node(taxId: 2)!)
        table.outlineView.layoutSubtreeIfNeeded()
        rows = AccessibilityRowProbe.outlineRowProxies(of: table.outlineView)
        XCTAssertEqual(AccessibilityRowProbe.firstCellActionNames(rows[bacteriaRow]), Self.expandedActions)

        // Every context-menu command is reachable on some row.
        ContextMenuParityAssert.assertParity(
            contextMenu: try XCTUnwrap(table.testingContextMenu),
            cellActionNames: Self.expandedActions + Self.collapsedActions,
            mainMenu: MainMenu.createMainMenu()
        )

        // The NCBI commands are flat menu items, the cell actions of the same titles.
        let menuTitles = try XCTUnwrap(table.testingContextMenu).items.map(\.title)
        for title in Self.lookUp {
            XCTAssertTrue(menuTitles.contains(title) && Self.leafActions.contains(title), title)
        }

        table.readLevelActionsAvailable = false
        table.outlineView.reloadData()
        table.outlineView.layoutSubtreeIfNeeded()
        let withoutReads = AccessibilityRowProbe.outlineRowProxies(of: table.outlineView)
        XCTAssertFalse(AccessibilityRowProbe.firstCellActionNames(withoutReads[ecoliRow]).contains("Extract Reads\u{2026}"))
        XCTAssertFalse(AccessibilityRowProbe.firstCellActionNames(withoutReads[ecoliRow]).contains("Verify with BLAST\u{2026}"))
    }

    func testRowActionsReachAnOutOfProcessAXClient() throws {
        try XCTSkipUnless(AXProcessProbe.isAvailable, AXProcessProbe.unavailableReason)
        let (table, tree, window) = makeHostedTable()
        window.orderFront(nil)
        defer { window.close() }
        var ncbi: [String] = []
        table.onNCBITaxonomyRequested = { ncbi.append($0.name) }
        let bacteriaRow = table.outlineView.row(forItem: tree.node(taxId: 2)!)
        let ecoliRow = table.outlineView.row(forItem: tree.node(taxId: 562)!)

        XCTAssertEqual(AXProcessProbe.rowCellActionNames(row: bacteriaRow), Self.expandedActions)
        XCTAssertEqual(AXProcessProbe.rowCellActionNames(row: ecoliRow), Self.leafActions)
        XCTAssertTrue(AXProcessProbe.performRowCellAction("Open Taxonomy on NCBI", row: ecoliRow))
        XCTAssertEqual(ncbi, ["Escherichia coli"])
        XCTAssertTrue(AXProcessProbe.performRowCellAction("Collapse", row: bacteriaRow))
        table.outlineView.layoutSubtreeIfNeeded()
        XCTAssertEqual(AXProcessProbe.rowCellActionNames(row: bacteriaRow), Self.collapsedActions, "performing Collapse refreshes the row's list")
    }

    func testContextMenuExpandAndCollapseFollowTheRowState() throws {
        let (table, tree, window) = makeHostedTable()
        defer { window.close() }
        func item(_ title: String) throws -> NSMenuItem {
            try XCTUnwrap(table.testingContextMenu?.items.first { $0.title == title })
        }
        let bacteriaRow = table.outlineView.row(forItem: tree.node(taxId: 2)!)
        let ecoliRow = table.outlineView.row(forItem: tree.node(taxId: 562)!)
        // Nothing right-clicked here, so the commands follow the selected row.
        table.outlineView.selectRowIndexes(IndexSet(integer: bacteriaRow), byExtendingSelection: false)
        XCTAssertFalse(table.validateMenuItem(try item("Expand")), "an expanded row cannot expand")
        XCTAssertFalse(table.validateMenuItem(try item("Expand All Below")))
        XCTAssertTrue(table.validateMenuItem(try item("Collapse")))
        table.outlineView.selectRowIndexes(IndexSet(integer: ecoliRow), byExtendingSelection: false)
        XCTAssertFalse(table.validateMenuItem(try item("Expand")), "a leaf has nothing to expand")
        XCTAssertFalse(table.validateMenuItem(try item("Collapse")), "a leaf has nothing to collapse")
        table.outlineView.collapseItem(tree.node(taxId: 2)!)
        table.outlineView.selectRowIndexes(IndexSet(integer: bacteriaRow), byExtendingSelection: false)
        XCTAssertTrue(table.validateMenuItem(try item("Expand")))
        XCTAssertTrue(table.validateMenuItem(try item("Expand All Below")))
        XCTAssertFalse(table.validateMenuItem(try item("Collapse")))
    }

    func testCellActionsPerformOnTheRowTheCellShowsNow() throws {
        let (table, tree, window) = makeHostedTable()
        defer { window.close() }
        var ncbi: [String] = []
        table.onNCBITaxonomyRequested = { ncbi.append($0.name) }
        var blasted: [String] = []
        table.onBlastRequested = { blasted.append($0.name) }

        let ecoli = tree.node(taxId: 562)!
        var rows = AccessibilityRowProbe.outlineRowProxies(of: table.outlineView)
        let ecoliRow = table.outlineView.row(forItem: ecoli)
        XCTAssertTrue(AccessibilityRowProbe.performCellAction(named: "Copy Name", in: rows[ecoliRow]))
        XCTAssertEqual(pasteboard.string(forType: .string), "Escherichia coli")
        XCTAssertTrue(AccessibilityRowProbe.performCellAction(named: "Open Taxonomy on NCBI", in: rows[ecoliRow]))
        XCTAssertEqual(ncbi, ["Escherichia coli"])
        XCTAssertTrue(AccessibilityRowProbe.performCellAction(named: "Verify with BLAST\u{2026}", in: rows[ecoliRow]))
        XCTAssertEqual(blasted, ["Escherichia coli"])
        XCTAssertEqual(table.outlineView.selectedRow, ecoliRow, "BLAST selects the row it acts on")

        // Collapse the clade above E. coli: the rows shift, and the action
        // on the row index that now shows Archaea must act on Archaea.
        let bacteria = tree.node(taxId: 2)!
        let bacteriaRow = table.outlineView.row(forItem: bacteria)
        XCTAssertTrue(AccessibilityRowProbe.performCellAction(named: "Collapse", in: rows[bacteriaRow]))
        table.outlineView.layoutSubtreeIfNeeded()
        rows = AccessibilityRowProbe.outlineRowProxies(of: table.outlineView)
        let archaeaRow = table.outlineView.row(forItem: tree.node(taxId: 2157)!)
        XCTAssertEqual(archaeaRow, bacteriaRow + 1)
        XCTAssertTrue(AccessibilityRowProbe.performCellAction(named: "Copy Name", in: rows[archaeaRow]))
        XCTAssertEqual(pasteboard.string(forType: .string), "Archaea")
        XCTAssertTrue(AccessibilityRowProbe.performCellAction(named: "Expand All Below", in: rows[bacteriaRow]))
        XCTAssertGreaterThanOrEqual(table.outlineView.row(forItem: ecoli), 0, "Expand All Below reopens the clade")
    }

    func testMenuBarRowCommandsFollowTheSelectionWithNoClickedRow() throws {
        let (table, tree, window) = makeHostedTable()
        defer { window.close() }
        var pubmed: [String] = []
        table.onNCBIPubMedRequested = { pubmed.append($0.name) }
        var extracted = 0
        table.onExtractReadsRequested = { extracted += 1 }
        func item(_ selector: Selector) -> NSMenuItem { NSMenuItem(title: "", action: selector, keyEquivalent: "") }
        let copyName = item(#selector(ResultRowMenuActions.copySelectedRowName(_:)))
        let blast = item(#selector(ResultRowMenuActions.blastVerifySelectedRow(_:)))
        let extract = item(#selector(ResultRowMenuActions.extractReadsForSelectedRows(_:)))
        let pubmedItem = item(#selector(ResultRowMenuActions.searchPubMedForSelectedRow(_:)))
        let expandAll = item(#selector(OutlineExpandCollapseActions.expandAllOutlineItems(_:)))

        table.outlineView.deselectAll(nil)
        XCTAssertFalse(table.validateMenuItem(copyName))
        XCTAssertFalse(table.validateMenuItem(blast))
        XCTAssertFalse(table.validateMenuItem(extract))
        XCTAssertTrue(table.validateMenuItem(expandAll))

        let ecoliRow = table.outlineView.row(forItem: tree.node(taxId: 562)!)
        table.outlineView.selectRowIndexes(IndexSet(integer: ecoliRow), byExtendingSelection: false)
        XCTAssertTrue(table.validateMenuItem(copyName))
        XCTAssertTrue(table.validateMenuItem(blast))
        XCTAssertTrue(table.validateMenuItem(extract))
        table.copySelectedRowName(nil)
        XCTAssertEqual(pasteboard.string(forType: .string), "Escherichia coli")
        table.searchPubMedForSelectedRow(nil)
        XCTAssertEqual(pubmed, ["Escherichia coli"])
        table.extractReadsForSelectedRows(nil)
        XCTAssertEqual(extracted, 1)

        let fergusoniiRow = table.outlineView.row(forItem: tree.node(taxId: 564)!)
        table.outlineView.selectRowIndexes(IndexSet([ecoliRow, fergusoniiRow]), byExtendingSelection: false)
        XCTAssertFalse(table.validateMenuItem(blast), "BLAST takes one row")
        XCTAssertTrue(table.validateMenuItem(extract))

    }

    func testSunburstOffersZoomInAndZoomOutOnlyWhileTheyApply() throws {
        let sunburst = TaxonomySunburstView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        let tree = makeTestTree()
        sunburst.tree = tree
        XCTAssertNil(sunburst.accessibilityCustomActions(), "at the root with nothing selected")

        sunburst.selectedNode = tree.node(taxId: 562)
        XCTAssertNil(sunburst.accessibilityCustomActions(), "a leaf cannot be zoomed into")

        let bacteria = tree.node(taxId: 2)!
        sunburst.selectedNode = bacteria
        var actions = try XCTUnwrap(sunburst.accessibilityCustomActions())
        XCTAssertEqual(actions.map(\.name), ["Zoom Into Selected Group"])
        var zoomed: [String?] = []
        sunburst.onZoomChanged = { zoomed.append($0?.name) }
        XCTAssertEqual(actions[0].handler?(), true)
        XCTAssertTrue(sunburst.centerNode === bacteria)
        XCTAssertEqual(zoomed, ["Bacteria"])

        actions = try XCTUnwrap(sunburst.accessibilityCustomActions())
        XCTAssertEqual(actions.map(\.name), ["Zoom Out to Parent Group"], "the centre node is not zoomed into again")
        XCTAssertEqual(actions[0].handler?(), true)
        XCTAssertTrue(sunburst.centerNode === tree.root, "Zoom Out steps up one level, to the root node")
        XCTAssertEqual(zoomed, ["Bacteria", "root"])
        actions = try XCTUnwrap(sunburst.accessibilityCustomActions())
        XCTAssertEqual(actions.map(\.name), ["Zoom Into Selected Group", "Zoom Out to Parent Group"], "at the root node the selected domain can be zoomed into again")
        XCTAssertEqual(try XCTUnwrap(actions.first { $0.name == "Zoom Out to Parent Group" }).handler?(), true)
        XCTAssertNil(sunburst.centerNode, "a second Zoom Out leaves the root view")
        XCTAssertEqual(sunburst.accessibilityCustomActions()?.map(\.name), ["Zoom Into Selected Group"])
    }
}
