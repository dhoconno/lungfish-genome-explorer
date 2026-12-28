// TaxonomyBlastResultsPickTests.swift - A search an Operations row's Results picks stays in the Kraken2 BLAST pane
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W3D-13 (BLAST-RESULTS-NEWS-REPLACES-PICK, BLAST-RESULTS-HIDES-RUNNING-PANE). Results on an Operations row shows an
// older search of a taxon (GH39). Each news post restored the newest search of the taxon over it, and a run of the
// taxon showed its result over it. The pick now holds until the person picks a row or begins a Verify. The newer
// search and the run show on their Operations rows and when the person picks the row again. No search leaves the Mac:
// the searches are files a stand-in wrote.

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow
import LungfishKit
import LungfishTestSupport
@testable import LungfishTaxonomyUI

@MainActor
final class TaxonomyBlastResultsPickTests: XCTestCase {
    private var scratch: URL!
    private var host: NSWindow?
    /// The drawer's open state and height go to this suite, never the standard defaults.
    private var drawerDefaults: TestDefaultsSuite?

    override func setUpWithError() throws {
        scratch = try TestTempDirectory.make(prefix: "kraken2-results-pick")
        let suite = TestDefaultsSuite(prefix: "TaxonomyBlastResultsPickTests")
        drawerDefaults = suite
        TaxaCollectionsDrawerSeams.defaults = suite.defaults
    }

    override func tearDownWithError() throws {
        host?.contentView = nil
        host = nil
        TaxaCollectionsDrawerSeams.defaults = .standard
        drawerDefaults = nil
        TestTempDirectory.cleanup(scratch)
    }

    // MARK: - Cell and selection commands

    func testAXExtractTargetsS1CellWhenOnlyS2IsSelected() throws {
        try checkExtractRoute(cell: "S1", selected: ["S2"], expected: ["S1"])
    }

    func testAXExtractTargetsS2CellWhenOnlyS1IsSelected() throws {
        try checkExtractRoute(cell: "S2", selected: ["S1"], expected: ["S2"])
    }

    func testAXExtractTargetsOnlyTheAddressedMemberOfASelection() throws {
        try checkExtractRoute(cell: "S1", selected: ["S1", "S2"], expected: ["S1"])
    }

    func testAXExtractTargetsTheAddressedTaxonWithinS1() throws {
        try checkExtractRoute(cell: "S1", selected: ["S1-other"], expected: ["S1"])
    }

    func testAXExtractOnSelectedS2KeepsS2() throws {
        try checkExtractRoute(cell: "S2", selected: ["S2"], expected: ["S2"])
    }

    func testAXExtractOnS1WithoutSelectionUsesS1() throws {
        try checkExtractRoute(cell: "S1", selected: [], expected: ["S1"])
    }

    func testAXExtractOnS2WithoutSelectionUsesS2() throws {
        try checkExtractRoute(cell: "S2", selected: [], expected: ["S2"])
    }

    func testBarExtractUsesSelectedS2() throws {
        try checkExtractRoute(cell: nil, selected: ["S2"], expected: ["S2"])
    }

    func testBarExtractUsesBothSelectedSamples() throws {
        try checkExtractRoute(cell: nil, selected: ["S1", "S2"], expected: ["S1", "S2"])
    }

    /// A cell command addresses one row, even within a multiple selection. The bar
    /// addresses the whole selection. The in-process probe does not move the VoiceOver cursor.
    private func checkExtractRoute(cell: String?, selected: [String], expected: [String]) throws {
        let withOtherTaxon = selected.contains("S1-other")
        let display = try makeDisplay(withOtherTaxon: withOtherTaxon)
        let vc = display.controller
        let table = vc.testTableView
        let outline = table.outlineView
        let root = try XCTUnwrap(table.tree).root
        let s2 = try XCTUnwrap(root.children.first { $0.taxId < 0 && $0.name == "S2" })
        let other = try XCTUnwrap(Self.find(10239, in: s2))
        var nodes = ["S1": display.virusesInS1, "S2": other]
        if withOtherTaxon {
            let s1 = try XCTUnwrap(display.virusesInS1.parent)
            nodes["S1-other"] = try XCTUnwrap(Self.find(2, in: s1))
        }
        XCTAssertEqual(vc.samplePickerState.selectedSamples, Set(["S1", "S2"]))
        XCTAssertEqual(vc.owningSampleId(for: other), "S2")
        var requests: [ClassifierExtractionRequest] = []
        var visibleAtDispatch = IndexSet()
        var selectedAtDispatch: Set<ObjectIdentifier> = []
        vc.onExtractionRequested = { request in
            visibleAtDispatch = outline.selectedRowIndexes
            selectedAtDispatch = Set(table.selectedActionableNodesByIdentity().map(ObjectIdentifier.init))
            requests.append(request)
        }
        defer { vc.onExtractionRequested = nil }

        vc.view.layoutSubtreeIfNeeded()
        table.expandAll()
        outline.layoutSubtreeIfNeeded()
        let prior = try selected.map { try XCTUnwrap(nodes[$0]) }
        let indexes = prior.map { outline.row(forItem: $0) }
        guard indexes.allSatisfy({ $0 >= 0 }) else { return XCTFail("Missing selected taxon") }
        outline.selectRowIndexes(IndexSet(indexes), byExtendingSelection: false)
        outline.layoutSubtreeIfNeeded()

        let expectedIndexes: IndexSet
        if let cell {
            let addressed = try XCTUnwrap(nodes[cell])
            let group = try XCTUnwrap(addressed.parent)
            let proxies = AccessibilityRowProbe.outlineRowProxies(of: outline)
            let row = outline.row(forItem: addressed)
            let parent = outline.row(forItem: group)
            guard group.name == cell, group.taxId < 0, proxies.count == outline.numberOfRows,
                  proxies.indices.contains(row), proxies.indices.contains(parent),
                  (outline.item(atRow: row) as? TaxonNode) === addressed,
                  (outline.item(atRow: parent) as? TaxonNode) === group else {
                return XCTFail("Could not match the AX rows to the expanded sample and taxon")
            }
            expectedIndexes = IndexSet(integer: row)
            let action = "Extract Reads\u{2026}"
            XCTAssertEqual(action, ResultRowCommand.extractReads.title)
            guard !AccessibilityRowProbe.performCellAction(named: action, in: proxies[parent]),
                  requests.isEmpty else { return XCTFail("A sample heading must not extract reads") }
            guard AccessibilityRowProbe.firstCellActionNames(proxies[row]).filter({ $0 == action }).count == 1 else {
                return XCTFail("Expected one Extract Reads action on the addressed cell")
            }
            let actual = table.selectedActionableNodesByIdentity()
            guard outline.selectedRowIndexes == IndexSet(indexes), actual.count == prior.count,
                  Set(actual.map(ObjectIdentifier.init)) == Set(prior.map(ObjectIdentifier.init)) else {
                return XCTFail("The prior selection changed before the AX action")
            }
            guard AccessibilityRowProbe.performCellAction(named: action, in: proxies[row]) else {
                return XCTFail("Could not perform the cell's Extract Reads action")
            }
        } else {
            expectedIndexes = IndexSet(indexes)
            XCTAssertEqual(outline.selectedRowIndexes, expectedIndexes)
            XCTAssertTrue(requests.isEmpty)
            guard vc.testActionBar.extractButton.isEnabled else { return XCTFail("Extract is disabled") }
            try XCTUnwrap(vc.testActionBar.onExtractFASTQ)()
        }
        XCTAssertEqual(requests.count, 1)
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.tool, .kraken2)
        XCTAssertEqual(request.resultPath, scratch)
        let selectors = expected.map { ClassifierRowSelector(sampleId: $0, taxIds: [10239]) }
        XCTAssertEqual(request.selectors, selectors, "Prior selection \(selected)")
        XCTAssertEqual(visibleAtDispatch, expectedIndexes)
        let expectedNodes = try expected.map { try XCTUnwrap(nodes[$0]) }
        XCTAssertEqual(selectedAtDispatch, Set(expectedNodes.map(ObjectIdentifier.init)))
    }

    func testSavedResultsExtractTargetsS1FromNoSelection() throws {
        try checkSavedResultsExtract(preselectS2: false)
    }

    func testSavedResultsExtractTargetsS1FromSelectedS2() throws {
        try checkSavedResultsExtract(preselectS2: true)
    }

    func testDimmedSunburstPickReplacesTheOtherSamplesExtractTarget() throws {
        let display = try makeDisplay()
        let vc = display.controller
        let table = vc.testTableView
        let outline = table.outlineView
        let target = display.virusesInS1
        let root = try XCTUnwrap(table.tree).root
        let sample = try XCTUnwrap(root.children.first { $0.taxId < 0 && $0.name == "S2" })
        let other = try XCTUnwrap(Self.find(target.taxId, in: sample))
        table.testingSetFilterText("S2")
        XCTAssertTrue(vc.testSunburstView.isNodeDimmed(target))
        XCTAssertEqual(outline.row(forItem: target), -1)
        let row = outline.row(forItem: other)
        guard row >= 0 else { return XCTFail("S2 must be visible before the click") }
        outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        XCTAssertTrue(table.selectedActionableNodesByIdentity().first === other)

        let pick = try XCTUnwrap(vc.testSunburstView.onNodeSelected)
        pick(target)
        XCTAssertTrue(vc.selectedTaxonNode === target)
        XCTAssertEqual(table.filterText, "S2")
        XCTAssertTrue(table.selectedActionableNodesByIdentity().first === target)
        XCTAssertEqual(outline.selectedRowIndexes.count, 1)
        XCTAssertGreaterThanOrEqual(outline.row(forItem: target), 0)
        XCTAssertTrue(vc.testActionBar.extractButton.isEnabled)
        var requests: [ClassifierExtractionRequest] = []
        vc.onExtractionRequested = { requests.append($0) }
        try XCTUnwrap(vc.testActionBar.onExtractFASTQ)()
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.selectors, [ClassifierRowSelector(sampleId: "S1", taxIds: [10239])])
    }

    /// Capture only the bar's outgoing request. Both checked samples contain the same taxon.
    private func checkSavedResultsExtract(preselectS2: Bool) throws {
        let display = try makeDisplay()
        let vc = display.controller
        let table = vc.testTableView
        let outline = table.outlineView
        let root = try XCTUnwrap(table.tree).root
        let sample = try XCTUnwrap(root.children.first { $0.taxId < 0 && $0.name == "S2" })
        let other = try XCTUnwrap(Self.find(10239, in: sample))
        let saved = try writeSubmitRecord(rid: "RID-S1", savedAt: Self.earlier, folder: "picked")

        table.testingApplyColumnFilter(ColumnFilter(columnId: "reads", op: .lessOrEqual, value: "50"))
        table.testingSetFilterText("S2")
        table.selectAndScrollTo(node: nil)
        let row = outline.row(forItem: other)
        guard row >= 0, outline.row(forItem: display.virusesInS1) == -1 else {
            return XCTFail("Expected only the S2 copy of Viruses to be visible")
        }
        XCTAssertEqual(vc.samplePickerState.selectedSamples, Set(["S1", "S2"]))
        if preselectS2 {
            outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            let selected = table.selectedActionableNodesByIdentity()
            XCTAssertEqual(outline.selectedRowIndexes, IndexSet(integer: row))
            XCTAssertTrue(selected.count == 1 && selected.first === other)
        } else {
            XCTAssertEqual(outline.selectedRow, -1)
            XCTAssertTrue(table.selectedActionableNodesByIdentity().isEmpty)
        }

        guard vc.showSavedBlastSearch(saved.result, taxId: 10239, sample: "S1", in: saved.folder) else {
            return XCTFail("Results declined a checked S1 search")
        }
        XCTAssertEqual(vc.testBlastResultsTab?.currentRecordURL, saved.recordURL)
        XCTAssertEqual(vc.testBlastResultsTab?.currentResult?.rid, "RID-S1")
        XCTAssertTrue(vc.selectedTaxonNode === display.virusesInS1)
        let bar = vc.testActionBar
        XCTAssertTrue(bar.infoLabel.stringValue.contains(" in S1"), bar.infoLabel.stringValue)
        guard bar.extractButton.isEnabled else { return XCTFail("Extract disabled after the S1 pick") }

        var requests: [ClassifierExtractionRequest] = []
        vc.onExtractionRequested = { requests.append($0) }
        let extract = try XCTUnwrap(bar.onExtractFASTQ)
        extract()
        XCTAssertEqual(requests.count, 1)
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.tool, .kraken2)
        XCTAssertEqual(request.resultPath, scratch)
        XCTAssertEqual(request.selectors, [ClassifierRowSelector(sampleId: "S1", taxIds: [10239])])
    }

    // MARK: - Saved accessibility actions

    private struct SavedExtractCell {
        let cell: NSView
        let row: Int
        let action: NSAccessibilityCustomAction

        @MainActor func invoke() throws {
            let handler = try XCTUnwrap(action.handler)
            // The wrapper can return true even when the row vanished. Check the request instead.
            withExtendedLifetime(cell) { _ = handler() }
        }
    }

    private func saveExtractCell(_ node: TaxonNode, in vc: TaxonomyViewController) throws -> SavedExtractCell {
        let outline = vc.testTableView.outlineView
        vc.view.layoutSubtreeIfNeeded()
        outline.layoutSubtreeIfNeeded()
        let row = try XCTUnwrap((0..<outline.numberOfRows).first {
            (outline.item(atRow: $0) as? TaxonNode) === node
        })
        let name = try XCTUnwrap(outline.tableColumns.firstIndex { $0.identifier.rawValue == "name" })
        let cell = try XCTUnwrap(outline.view(atColumn: name, row: row, makeIfNecessary: true))
        XCTAssertTrue((AccessibilityCellActions.currentItem(of: cell) as? TaxonNode) === node)
        let actions = (cell.accessibilityCustomActions() ?? []).filter { $0.name == "Extract Reads\u{2026}" }
        XCTAssertEqual(actions.count, 1)
        return SavedExtractCell(cell: cell, row: row, action: try XCTUnwrap(actions.first))
    }

    private func secondViruses(_ display: Display) throws -> TaxonNode {
        let root = try XCTUnwrap(display.controller.testTableView.tree).root
        let sample = try XCTUnwrap(root.children.first { $0.taxId < 0 && $0.name == "S2" })
        let other = try XCTUnwrap(Self.find(10239, in: sample))
        XCTAssertEqual(display.controller.owningSampleId(for: other), "S2")
        return other
    }

    func testSavedAXExtractIgnoresDetachedCellWhenAnotherSampleTakesItsIndex() throws {
        let display = try makeDisplay()
        let vc = display.controller
        vc.blastVerificationDirectoryResolver = nil
        let table = vc.testTableView
        let outline = table.outlineView
        let other = try secondViruses(display)
        let saved = try saveExtractCell(display.virusesInS1, in: vc)
        var requests: [ClassifierExtractionRequest] = []
        vc.onExtractionRequested = { requests.append($0) }
        table.testingSetFilterText("S2")
        outline.layoutSubtreeIfNeeded()
        let fresh = try saveExtractCell(other, in: vc)
        guard fresh.row == saved.row, fresh.cell !== saved.cell, outline.row(forItem: display.virusesInS1) < 0,
              AccessibilityCellActions.currentRow(of: saved.cell) == nil else {
            return XCTFail("Expected the detached S1 cell's former row to contain the S2 cell")
        }
        outline.selectRowIndexes(IndexSet(integer: fresh.row), byExtendingSelection: false)
        XCTAssertTrue(table.selectedActionableNodesByIdentity().first === other)
        try saved.invoke()
        XCTAssertTrue(requests.isEmpty)
        try fresh.invoke()
        XCTAssertEqual(requests.map(\.selectors), [[ClassifierRowSelector(sampleId: "S2", taxIds: [10239])]])
    }

    func testSavedAXExtractResolvesTheNewIndexOfAStillAttachedCell() throws {
        let display = try makeDisplay()
        let vc = display.controller
        vc.blastVerificationDirectoryResolver = nil
        let table = vc.testTableView
        let outline = table.outlineView
        let other = try secondViruses(display)
        let saved = try saveExtractCell(other, in: vc)
        var requests: [ClassifierExtractionRequest] = []
        vc.onExtractionRequested = { requests.append($0) }
        outline.collapseItem(try XCTUnwrap(display.virusesInS1.parent))
        outline.layoutSubtreeIfNeeded()
        guard saved.row > 0, outline.row(forItem: other) == saved.row - 1,
              (AccessibilityCellActions.currentItem(of: saved.cell) as? TaxonNode) === other,
              table.selectedActionableNodesByIdentity().isEmpty else {
            return XCTFail("Expected the same attached S2 cell one row higher with no selection")
        }
        try saved.invoke()
        XCTAssertEqual(requests.map(\.selectors), [[ClassifierRowSelector(sampleId: "S2", taxIds: [10239])]])
        XCTAssertEqual(outline.selectedRowIndexes, IndexSet(integer: saved.row - 1))
    }

    func testSavedAXExtractChecksReadAvailabilityAgainAtInvocation() throws {
        let display = try makeDisplay()
        let vc = display.controller
        vc.blastVerificationDirectoryResolver = nil
        let saved = try saveExtractCell(display.virusesInS1, in: vc)
        var requests: [ClassifierExtractionRequest] = []
        vc.onExtractionRequested = { requests.append($0) }
        vc.readLevelActionsAvailable = false
        XCTAssertFalse(vc.testTableView.readLevelActionsAvailable)
        XCTAssertTrue((AccessibilityCellActions.currentItem(of: saved.cell) as? TaxonNode) === display.virusesInS1)
        try saved.invoke()
        XCTAssertTrue(requests.isEmpty)
        XCTAssertTrue(vc.testTableView.selectedActionableNodesByIdentity().isEmpty)
    }

    func testSavedAXExtractStopsWhenSelectionCallbackReplacesTheTarget() throws {
        let display = try makeDisplay()
        let vc = display.controller
        vc.blastVerificationDirectoryResolver = nil
        let table = vc.testTableView
        let first = display.virusesInS1
        let other = try secondViruses(display)
        let saved = try saveExtractCell(first, in: vc)
        let original = try XCTUnwrap(table.onNodeSelected)
        defer { table.onNodeSelected = original }
        var requests: [ClassifierExtractionRequest] = []
        vc.onExtractionRequested = { requests.append($0) }
        var swaps = 0
        table.onNodeSelected = { [weak table] node in
            original(node)
            guard let table, node === first, swaps == 0 else { return }
            swaps += 1
            table.selectedNode = other
            XCTAssertTrue(table.selectedActionableNodesByIdentity().first === other)
            XCTAssertEqual(table.outlineView.selectedRow, table.outlineView.row(forItem: other))
        }
        XCTAssertTrue(table.selectedActionableNodesByIdentity().isEmpty)
        try saved.invoke()
        XCTAssertEqual(swaps, 1)
        XCTAssertTrue(requests.isEmpty, "Do not dispatch the replacement selection \(requests.map(\.selectors))")
    }

    /// Row 1. Results on an older search O of Viruses, then a newer saved search N of Viruses and its news post. The pane
    /// keeps O. Picking the row again shows N.
    func testAResultsPickStaysWhenANewerSearchOfItsTaxonArrives() async throws {
        let display = try makeDisplay()
        let vc = display.controller
        let older = try writeSubmitRecord(rid: "RID-O", savedAt: Self.earlier, folder: "older")
        XCTAssertTrue(vc.showSavedBlastSearch(older.result, taxId: 10239, sample: "S1", in: older.folder))
        XCTAssertEqual(vc.lastBlastRecordURL, older.recordURL, "Results shows the older search it picked")

        let newer = try writeSubmitRecord(rid: "RID-N", savedAt: Self.later, folder: "newer")
        await newsArrives(vc)

        XCTAssertEqual(vc.lastBlastRecordURL, older.recordURL, "the news of a newer search leaves the search Results picked")
        XCTAssertEqual(vc.testBlastResultsTab?.currentResult?.rid, "RID-O", "the pane still shows the pick")

        vc.testSunburstView.onNodeSelected?(display.virusesInS1)
        await waitUntil { vc.lastBlastRecordURL == newer.recordURL }
        XCTAssertEqual(vc.lastBlastRecordURL, newer.recordURL, "picking the row again shows the newest search")
        XCTAssertEqual(vc.testBlastResultsTab?.currentResult?.rid, "RID-N")
    }

    /// Clearing search leaves the reads filter in force. S1 was visible only for the Results pick.
    func testEditingSearchDropsSavedResultsContextAndItsExtractTarget() throws {
        let display = try makeDisplay()
        let vc = display.controller
        let table = vc.testTableView
        let outline = table.outlineView
        let s1 = display.virusesInS1
        let root = try XCTUnwrap(table.tree).root
        let branch = try XCTUnwrap(root.children.first { $0.taxId < 0 && $0.name == "S2" })
        let s2 = try XCTUnwrap(Self.find(10239, in: branch))
        let reads = ColumnFilter(columnId: "reads", op: .lessOrEqual, value: "50")
        table.testingApplyColumnFilter(reads)
        let originalCount = table.testingCountLabelText
        table.testingSetFilterText("S2")
        XCTAssertEqual(outline.row(forItem: s1), -1)
        XCTAssertGreaterThanOrEqual(outline.row(forItem: s2), 0)

        let saved = try writeSubmitRecord(rid: "RID-S1", savedAt: Self.earlier, folder: "context")
        XCTAssertTrue(vc.showSavedBlastSearch(saved.result, taxId: 10239, sample: "S1", in: saved.folder))
        XCTAssertEqual(vc.lastBlastRecordURL, saved.recordURL)
        XCTAssertEqual(table.selectedActionableNodesByIdentity(), [s1])
        XCTAssertEqual(table.filterText, "S2")
        XCTAssertFalse(vc.testSunburstView.isNodeDimmed(s1))
        XCTAssertTrue(vc.testActionBar.extractButton.isEnabled)

        table.testingSetFilterText("")
        XCTAssertEqual(table.columnHeaderFilterMenuFilterSet.activeFilters, [reads])
        XCTAssertEqual(table.testingCountLabelText, originalCount)
        XCTAssertEqual(outline.row(forItem: s1), -1)
        XCTAssertTrue(vc.testSunburstView.isNodeDimmed(s1))
        XCTAssertFalse(vc.testSunburstView.isNodeDimmed(s2))
        XCTAssertTrue(outline.selectedRowIndexes.isEmpty)
        XCTAssertTrue(table.selectedActionableNodesByIdentity().isEmpty)
        XCTAssertNil(vc.selectedTaxonNode)
        XCTAssertFalse(vc.testActionBar.extractButton.isEnabled)

        let row = outline.row(forItem: s2)
        guard row >= 0 else { return XCTFail("The reads filter must still show S2") }
        outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        XCTAssertEqual(table.selectedActionableNodesByIdentity(), [s2])
        var requests: [ClassifierExtractionRequest] = []
        vc.onExtractionRequested = { requests.append($0) }
        guard vc.testActionBar.extractButton.isEnabled else { return XCTFail("S2 must enable Extract") }
        let extract = try XCTUnwrap(vc.testActionBar.onExtractFASTQ)
        extract()
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.selectors, [ClassifierRowSelector(sampleId: "S2", taxIds: [10239])])
    }

    /// Row 2. A run L of Viruses goes on while Results shows an older search O. L's updates and its end leave O in the pane.
    /// Picking the row after L ended shows L's result.
    func testAResultsPickStaysThroughARunOfItsTaxonAndItsEnd() async throws {
        let display = try makeDisplay()
        let vc = display.controller
        let older = try writeSubmitRecord(rid: "RID-O", savedAt: Self.earlier, folder: "older")
        let runID = vc.beginBlastVerification(for: display.virusesInS1)
        let running = try startRun(vc, runID: runID)
        XCTAssertTrue(vc.showSavedBlastSearch(older.result, taxId: 10239, sample: "S1", in: older.folder))

        vc.showBlastWaiting(running, runID: runID)
        XCTAssertEqual(vc.lastBlastRecordURL, older.recordURL, "the run's update leaves the search Results picked")

        let ended = try endRun(vc, runID: runID, search: running)
        await newsArrives(vc)

        XCTAssertEqual(vc.lastBlastRecordURL, older.recordURL, "the run's end leaves the search Results picked")
        XCTAssertEqual(vc.testBlastResultsTab?.currentResult?.rid, "RID-O", "the pane still shows the pick")

        vc.testSunburstView.onNodeSelected?(display.virusesInS1)
        await waitUntil { vc.lastBlastRecordURL == ended }
        XCTAssertEqual(vc.lastBlastRecordURL, ended, "picking the row again shows the run's result")
        XCTAssertEqual(vc.testBlastResultsTab?.currentResult?.rid, "RID-L")
    }

    /// Row 2. Picking the row while L runs shows L's waiting pane, which L's updates keep, and L's end shows its result.
    func testPickingTheRowDuringARunShowsItsWaitingPaneThenItsResult() async throws {
        let display = try makeDisplay()
        let vc = display.controller
        let older = try writeSubmitRecord(rid: "RID-O", savedAt: Self.earlier, folder: "older")
        let runID = vc.beginBlastVerification(for: display.virusesInS1)
        let running = try startRun(vc, runID: runID)
        XCTAssertTrue(vc.showSavedBlastSearch(older.result, taxId: 10239, sample: "S1", in: older.folder))
        XCTAssertEqual(vc.testBlastResultsTab?.currentResult?.rid, "RID-O")

        vc.testSunburstView.onNodeSelected?(display.virusesInS1)
        await waitUntil { Self.waitingRIDs(vc) != nil }
        XCTAssertEqual(Self.waitingRIDs(vc), ["RID-L"], "picking the row again shows the run's waiting pane")
        XCTAssertNil(vc.lastBlastResult, "the pick is gone, so the run's updates reach the pane")

        vc.showBlastWaiting(running, runID: runID)
        XCTAssertEqual(Self.waitingRIDs(vc), ["RID-L"], "the run's update keeps its waiting pane")

        let ended = try endRun(vc, runID: runID, search: running)
        XCTAssertEqual(vc.lastBlastRecordURL, ended, "the run's end shows its result")
        XCTAssertEqual(vc.testBlastResultsTab?.currentResult?.rid, "RID-L")
    }

    /// A Results pick must select its sample's actual row even when only another copy of the taxon is visible.
    func testSavedResultsSelectsTheExactSampleUnderTextAndReadsFilters() throws {
        let display = try makeDisplay()
        let vc = display.controller
        let table = vc.testTableView
        let outline = table.outlineView
        let target = display.virusesInS1
        let root = try XCTUnwrap(table.tree).root
        let sample = try XCTUnwrap(root.children.first { $0.taxId < 0 && $0.name == "S2" })
        let other = try XCTUnwrap(Self.find(10239, in: sample))
        XCTAssertEqual(vc.owningSampleId(for: other), "S2")
        let reads = try XCTUnwrap(outline.tableColumns.first { $0.identifier.rawValue == "reads" })
        let title = reads.title
        let filter = ColumnFilter(columnId: "reads", op: .lessOrEqual, value: "50")

        @MainActor func selectedItem() -> TaxonNode? {
            let row = outline.selectedRow
            guard row >= 0, outline.selectedRowIndexes.count == 1 else { return nil }
            return outline.item(atRow: row) as? TaxonNode
        }

        @MainActor func checkVisibleCopy(line: UInt = #line) {
            XCTAssertEqual(table.filteredNodeIDs?.contains(ObjectIdentifier(target)), false, line: line)
            XCTAssertEqual(outline.row(forItem: target), -1, line: line)
            XCTAssertGreaterThanOrEqual(outline.row(forItem: other), 0, line: line)
        }

        // Pick a different record first so a stale pane cannot satisfy the assertions below.
        let newer = try writeSubmitRecord(rid: "RID-N", savedAt: Self.later, folder: "newer")
        let older = try writeSubmitRecord(rid: "RID-O", savedAt: Self.earlier, folder: "older")
        XCTAssertTrue(vc.showSavedBlastSearch(newer.result, taxId: 10239, sample: "S1", in: newer.folder))
        XCTAssertEqual(vc.lastBlastRecordURL, newer.recordURL)
        XCTAssertEqual(vc.testBlastResultsTab?.currentResult?.rid, "RID-N")
        XCTAssertTrue(selectedItem() === target)
        table.selectAndScrollTo(node: nil)
        XCTAssertEqual(outline.selectedRow, -1)
        XCTAssertTrue(table.selectedActionableNodesByIdentity().isEmpty)

        // Each filter alone hides S1 (60 clade reads) while leaving S2 (40) visible.
        table.testingSetFilterText("S2")
        XCTAssertFalse(table.columnHeaderFilterMenuFilterSet.isActive)
        checkVisibleCopy()
        table.testingSetFilterText("")
        XCTAssertTrue(table.searchField.stringValue.isEmpty)
        XCTAssertTrue(table.filterText.isEmpty)
        XCTAssertNil(table.filteredNodeIDs)
        table.testingApplyColumnFilter(filter)
        checkVisibleCopy()
        table.testingSetFilterText("S2")
        checkVisibleCopy()
        XCTAssertEqual(table.searchField.stringValue, "S2")
        XCTAssertEqual(table.filterText, "S2")
        XCTAssertEqual(table.columnHeaderFilterMenuFilterSet.activeFilters, [filter])
        XCTAssertNotEqual(reads.title, title)
        XCTAssertEqual(outline.selectedRow, -1)

        XCTAssertTrue(vc.showSavedBlastSearch(older.result, taxId: 10239, sample: "S1", in: older.folder))
        XCTAssertEqual(vc.lastBlastRecordURL, older.recordURL)
        XCTAssertEqual(vc.testBlastResultsTab?.currentResult?.rid, "RID-O")
        XCTAssertEqual(table.searchField.stringValue, table.filterText)
        let active = table.columnHeaderFilterMenuFilterSet.activeFiltersByColumn()["reads"]
        XCTAssertEqual(reads.title != title, active != nil)
        XCTAssertTrue(selectedItem() === target, "Results must visibly select S1 Viruses even though S2 shares its taxon ID")
    }

    // MARK: - Steps

    /// The news a changed search posts, and the restore the view runs for it, awaited so the test reads what it did.
    private func newsArrives(_ vc: TaxonomyViewController) async {
        NotificationCenter.default.post(name: BlastSearchNews.changed, object: nil)
        await vc.scheduleSavedBlastVerificationRestore(for: vc.selectedTaxonNode, force: true)?.value
    }

    /// The run's search as the stand-in leaves it once it has gone out, and the pane's update for it.
    private func startRun(_ vc: TaxonomyViewController, runID: UUID) throws -> BlastLiveSearch {
        let folder = verifications.appendingPathComponent("running", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = waitingSearchFile()
        try BlastSearchStore(folder: folder).save(file)
        let search = BlastLiveSearch(file: file, folder: folder)
        vc.showBlastWaiting(search, runID: runID)
        guard case .waiting? = vc.testBlastResultsTab?.displayState else {
            XCTFail("the run's pane reads \(String(describing: vc.testBlastResultsTab?.displayState))")
            return search
        }
        return search
    }

    /// The run's end: its record and its finished search in its folder, then its result to the pane.
    /// - Returns: The run's record.
    private func endRun(_ vc: TaxonomyViewController, runID: UUID, search: BlastLiveSearch) throws -> URL {
        let recordURL = try writeRecord(rid: "RID-L", savedAt: Date(), in: search.folder)
        var file = search.file
        file.state = .done
        try BlastSearchStore(folder: search.folder).save(file)
        vc.showBlastResults(Self.verification(rid: "RID-L", at: Date()), recordURL: recordURL, runID: runID)
        return recordURL
    }

    private static func waitingRIDs(_ vc: TaxonomyViewController) -> [String]? {
        guard case .waiting(let state)? = vc.testBlastResultsTab?.displayState else { return nil }
        return state.requestIDs
    }

    /// The LIFO search visits S2 first. A hidden duplicate must never take an S1 pick.
    func testFilteredS2CannotCaptureVisibleS1Results() throws {
        try checkMirroredResultsPick(requested: "S1")
    }

    /// A checked sample excluded only by the table filters is still a valid Results target.
    func testFilteredS2ResultsSelectTheSecondSample() throws {
        try checkMirroredResultsPick(requested: "S2")
    }

    private func checkMirroredResultsPick(requested: String) throws {
        let display = try makeDisplay()
        let vc = display.controller
        let table = vc.testTableView
        let outline = table.outlineView
        let root = try XCTUnwrap(table.tree).root
        let samples = root.children.filter { $0.taxId < 0 }
        XCTAssertEqual(samples.map(\.name), ["S1", "S2"])
        XCTAssertEqual(vc.currentBatchSampleId, "S1")
        let s1 = display.virusesInS1
        let branch = try XCTUnwrap(samples.first { $0.name == "S2" })
        let s2 = try XCTUnwrap(Self.find(10239, in: branch))
        XCTAssertEqual(s1.readsClade, 60)
        XCTAssertEqual(s2.readsClade, 40)
        XCTAssertEqual(vc.owningSampleId(for: s2), "S2")
        let target = requested == "S2" ? s2 : s1
        let control = requested == "S2" ? s1 : s2
        let other = requested == "S2" ? "S1" : "S2"

        // Mirror both disk folder and lineage. Read the same fields as OperationResultNavigation.
        @MainActor func record(_ sample: String) throws -> (file: URL, saved: BlastSubmissionRecord) {
            let directory = scratch.appendingPathComponent(sample, isDirectory: true)
            let folder = BlastVerificationArchive.directoryURL(for: directory)
                .appendingPathComponent("mirror", isDirectory: true)
            let file = try writeRecord(rid: "RID-" + sample, savedAt: Self.earlier, in: folder, sample: sample)
            let saved = try BlastSubmissionRecord.load(file)
            XCTAssertEqual(saved.lineage.sample, sample)
            XCTAssertEqual(saved.lineage.taxId, 10239)
            return (file, saved)
        }
        @MainActor func pick(_ saved: BlastSubmissionRecord, at file: URL) -> Bool {
            vc.showSavedBlastSearch(saved.result, taxId: saved.lineage.taxId ?? saved.result.taxId,
                                    sample: saved.lineage.sample, in: file.deletingLastPathComponent())
        }
        @MainActor func selected() -> TaxonNode? {
            guard outline.selectedRowIndexes.count == 1, let row = outline.selectedRowIndexes.first else { return nil }
            return outline.item(atRow: row) as? TaxonNode
        }

        let prior = try record(other)
        let wanted = try record(requested)
        XCTAssertTrue(pick(prior.saved, at: prior.file))
        XCTAssertTrue(selected() === control)
        XCTAssertTrue(vc.lastBlastNode === control)
        XCTAssertEqual(vc.lastBlastRecordURL, prior.file)
        XCTAssertEqual(vc.testBlastResultsTab?.currentResult?.rid, "RID-" + other)
        XCTAssertFalse(pick(wanted.saved, at: prior.file), "A different sample's directory must fail")
        XCTAssertEqual(vc.lastBlastRecordURL, prior.file)
        XCTAssertTrue(selected() === control)

        table.selectAndScrollTo(node: nil)
        let reads = ColumnFilter(columnId: "reads", op: .greaterOrEqual, value: "50")
        table.testingApplyColumnFilter(reads)
        table.testingSetFilterText("S1")
        XCTAssertEqual(vc.samplePickerState.selectedSamples, Set(["S1", "S2"]))
        XCTAssertTrue(table.selectedActionableNodesByIdentity().isEmpty)
        XCTAssertEqual(outline.selectedRow, -1)
        XCTAssertGreaterThanOrEqual(outline.row(forItem: s1), 0)
        XCTAssertEqual(outline.row(forItem: s2), -1)
        XCTAssertEqual(table.filteredNodeIDs?.contains(ObjectIdentifier(s2)), false)
        XCTAssertEqual(s2.pathFromRoot().first { $0.taxId < 0 }?.name, "S2")
        let hiddenOwner = vc.owningSampleId(for: s2) ?? "nil"

        guard pick(wanted.saved, at: wanted.file) else {
            XCTAssertEqual(vc.lastBlastRecordURL, prior.file)
            return XCTFail("Refused checked \(requested). Hidden S2 owner before pick was \(hiddenOwner)")
        }
        XCTAssertEqual(vc.lastBlastRecordURL, wanted.file)
        XCTAssertEqual(vc.testBlastResultsTab?.currentResult?.rid, "RID-" + requested)
        let summary = try XCTUnwrap(vc.testBlastResultsTab?.summaryLabel.stringValue)
        XCTAssertTrue(summary.contains(requested), summary)
        XCTAssertFalse(summary.contains(other), summary)
        XCTAssertEqual(vc.lastBlastSampleId, requested)
        let bar = vc.testActionBar.infoLabel.stringValue
        XCTAssertTrue(bar.contains(" in " + requested), bar)
        XCTAssertTrue(bar.contains(requested == "S1" ? "60 reads" : "40 reads"), bar)
        XCTAssertTrue(vc.lastBlastNode === target, "Wrong rerun node. Hidden S2 owner was \(hiddenOwner)")
        XCTAssertTrue(vc.selectedTaxonNode === target)
        XCTAssertTrue(vc.testSunburstView.selectedNode === target)
        XCTAssertTrue(selected() === target, "Require the exact visible outline object")
        XCTAssertEqual(table.selectedActionableNodesByIdentity(), [target])
        XCTAssertEqual(vc.owningSampleId(for: target), requested)
        XCTAssertGreaterThanOrEqual(outline.row(forItem: s1), 0)
        XCTAssertEqual(table.searchField.stringValue, "S1")
        XCTAssertEqual(table.filterText, "S1")
        XCTAssertEqual(table.columnHeaderFilterMenuFilterSet.activeFilters, [reads])
        XCTAssertEqual(vc.samplePickerState.selectedSamples, Set(["S1", "S2"]))
    }

    // MARK: - Fixtures

    private static let earlier = Date(timeIntervalSince1970: 1_790_000_000)
    private static let later = earlier.addingTimeInterval(60)

    private struct Display {
        let controller: TaxonomyViewController
        let virusesInS1: TaxonNode
    }

    private struct Saved {
        let folder: URL
        let recordURL: URL
        let result: BlastVerificationResult
    }

    /// The folder every row of sample S1 keeps its searches in.
    private var verifications: URL {
        BlastVerificationArchive.directoryURL(for: scratch.appendingPathComponent("S1", isDirectory: true))
    }

    /// A merged two-sample display with Viruses under both samples, a resolver that maps a row to its sample's folder and
    /// an open BLAST tab to read.
    private func makeDisplay(withOtherTaxon: Bool = false) throws -> Display {
        let database = try makeMultiSampleDatabase(withOtherTaxon: withOtherTaxon)
        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: window.frame)
        window.contentView?.addSubview(vc.view)
        host = window
        vc.batchURL = scratch
        vc.configureFromDatabase(database)
        vc.testTableView.expandAll()
        vc.testTableView.outlineView.layoutSubtreeIfNeeded()
        let scratch = scratch!
        vc.blastVerificationDirectoryResolver = { [unowned vc] node in
            scratch.appendingPathComponent(vc.owningSampleId(for: node) ?? "none", isDirectory: true)
        }
        vc.toggleTaxaCollectionsDrawer()

        let root = try XCTUnwrap(vc.testTableView.tree).root
        let sampleNode = try XCTUnwrap(root.children.first { $0.taxId < 0 && $0.name == "S1" }, "sample S1")
        let viruses = try XCTUnwrap(Self.find(10239, in: sampleNode), "Viruses in S1")
        XCTAssertEqual(vc.owningSampleId(for: viruses), "S1")
        return Display(controller: vc, virusesInS1: viruses)
    }

    private static func find(_ taxId: Int, in node: TaxonNode) -> TaxonNode? {
        if node.taxId == taxId { return node }
        for child in node.children {
            if let hit = find(taxId, in: child) { return hit }
        }
        return nil
    }

    /// A search of Viruses from S1 with no result, as `blast submit` leaves it while its send waits.
    private func waitingSearchFile() -> BlastSearchFile {
        let request = BlastVerificationRequest(
            taxonName: "Viruses", taxId: 10239, sequences: [(id: "read_1", sequence: "ACGT")], database: "nt"
        )
        var file = BlastSearchFile(
            origin: .standIn, createdAt: Date(), submitArgv: [], facts: BlastSearchFile.Facts(request),
            query: BlastSubmissionRecord.Query(fileName: "query.fasta", sha256: "x", sequenceCount: 1), formSHA256: "x"
        )
        file.state = .waiting
        file.copies[0].rid = "RID-L"
        file.copies[0].state = .live
        file.spentAt = Date()
        file.lineage = BlastSubmissionRecord.Lineage(
            sourceResult: scratch.path, sample: "S1", taxId: 10239, contig: nil
        )
        return file
    }

    /// The folder `blast submit` writes for a finished search of Viruses from S1, with only the record the pane reads.
    private func writeSubmitRecord(rid: String, savedAt: Date, folder: String) throws -> Saved {
        let directory = verifications.appendingPathComponent(folder, isDirectory: true)
        let recordURL = try writeRecord(rid: rid, savedAt: savedAt, in: directory)
        return Saved(folder: directory, recordURL: recordURL, result: Self.verification(rid: rid, at: savedAt))
    }

    private func writeRecord(rid: String, savedAt: Date, in directory: URL, sample: String = "S1") throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let request = BlastVerificationRequest(
            taxonName: "Viruses", taxId: 10239, sequences: [(id: "read_1", sequence: "ACGTACGTAC")],
            database: BlastDatabaseID.coreNT.rawValue
        )
        let record = BlastSubmissionRecord(
            savedAt: savedAt,
            query: .init(fileName: BlastSubmissionRecord.queryFileName, sha256: String(repeating: "0", count: 64), sequenceCount: 1),
            lineage: .init(sourceResult: scratch.path, sample: sample, taxId: 10239, subsampleCount: 1, subsampleSeed: 0),
            search: .init(request),
            result: Self.verification(rid: rid, at: savedAt)
        )
        let url = directory.appendingPathComponent(BlastSubmissionRecord.recordFileName)
        try BlastSubmissionRecord.encoder.encode(record).write(to: url)
        return url
    }

    private static func verification(rid: String, at date: Date) -> BlastVerificationResult {
        BlastVerificationResult(
            taxonName: "Viruses",
            taxId: 10239,
            readResults: [
                BlastReadResult(
                    id: "read_1", verdict: .verified, topHitOrganism: "Viruses", topHitAccession: "NC_000001.1",
                    percentIdentity: 99.0, eValue: 0.0, matchesQueriedTaxon: true
                )
            ],
            submittedAt: date,
            completedAt: date,
            rid: rid,
            blastProgram: "megablast",
            database: "core_nt"
        )
    }

    /// S1 and S2 each hold Viruses.
    private func makeMultiSampleDatabase(withOtherTaxon: Bool) throws -> Kraken2Database {
        var rows = [
            Kraken2ClassificationRow(sample: "S1", taxonName: "root", taxId: 1, rank: "R", rankDisplayName: "Root", readsDirect: 0, readsClade: 100, percentage: 100.0, parentTaxId: nil, depth: 0, fractionDirect: 0),
            Kraken2ClassificationRow(sample: "S1", taxonName: "Viruses", taxId: 10239, rank: "D", rankDisplayName: "Domain", readsDirect: 60, readsClade: 60, percentage: 60.0, parentTaxId: 1, depth: 1, fractionDirect: 0.6),
            Kraken2ClassificationRow(sample: "S2", taxonName: "root", taxId: 1, rank: "R", rankDisplayName: "Root", readsDirect: 0, readsClade: 90, percentage: 100.0, parentTaxId: nil, depth: 0, fractionDirect: 0),
            Kraken2ClassificationRow(sample: "S2", taxonName: "Viruses", taxId: 10239, rank: "D", rankDisplayName: "Domain", readsDirect: 40, readsClade: 40, percentage: 44.4, parentTaxId: 1, depth: 1, fractionDirect: 0.44),
        ]
        if withOtherTaxon {
            rows.append(Kraken2ClassificationRow(
                sample: "S1", taxonName: "Bacteria", taxId: 2, rank: "D", rankDisplayName: "Domain",
                readsDirect: 40, readsClade: 40, percentage: 40.0, parentTaxId: 1, depth: 1, fractionDirect: 0.4
            ))
        }
        return try Kraken2Database.create(
            at: scratch.appendingPathComponent("kraken2.sqlite"),
            rows: rows,
            metadata: [
                "total_reads_S1": "100", "classified_reads_S1": "100", "unclassified_reads_S1": "0",
                "total_reads_S2": "90", "classified_reads_S2": "90", "unclassified_reads_S2": "0",
            ]
        )
    }
}
