// MappingOpenPickAndReloadTests.swift - A mapping result's open, a click on its first row, and its loading words
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lanes W7-7 and W7-7b of backlog zero 2026-11-29. A mapping result whose All Alignments rows carry one read predicate
// opens on its own first contig after the Inspector's first payload, and one with two predicates opens on no row
// (MAPPING-OPENS-ALL-ALIGNMENTS-FIRST-PLACEHOLDER, VS-MAPPING-OPENS-WITH-NO-ROW). A plain click on the selected first
// row of the open, before the late restore, is a pick (VS-MAP-CLICK-ON-SELECTED-FIRST-ROW-MARKS-NO-PICK). Extract says
// the evidence is loading while its hash runs (EVIDENCE-LOADING-WORDS). Every store lives under a `TestTempDirectory`.

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishKit
@testable import LungfishWorkflow
import LungfishTestSupport

@MainActor
final class MappingOpenPickAndReloadTests: XCTestCase {
    private typealias Chromosome = MappingRoutingFixture.Chromosome
    private static let two: [Chromosome] = [.init(name: "chr1", length: 5_000), .init(name: "chr2", length: 3_000)]
    private static let three: [Chromosome] = two + [.init(name: "chr3", length: 2_000)]
    private static let trackID = "minimap2-track"
    private static let secondTrackID = "minimap2-track-2"
    private static let loadingWords = "The alignment evidence is loading. Try again in a moment."

    private var root: URL!

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "MappingOpenPickReload")
    }

    override func tearDown() async throws {
        if let root { TestTempDirectory.cleanup(root) }
        root = nil
        try await super.tearDown()
    }

    // MARK: - Row 1: the open's first contig after the Inspector's first payload

    /// A mapping result with an alignment track, on a fresh store, wired to an Inspector whose block has no track picked,
    /// as `wireMappingReferenceViewportInspectorUpdates` wires it. The Inspector's first payload names All Alignments,
    /// whose rows here carry one read predicate (one track, one sample), so the list selects its first contig as a click
    /// does: the row's track applies, the viewer shows the contig and the record's summary stays.
    func testAMappingResultOnAFreshStoreSettlesOnItsFirstContigWithNoPlaceholder() async throws {
        let bundle = try bundle("First", Self.two, tracks: 1)
        let viewport = try start(mapping: bundle, store: makeStore())
        let inspector = InspectorViewController()
        _ = inspector.view
        viewport.onEmbeddedReferenceBundleLoaded = { [weak viewport] loaded in
            inspector.updateMappingAlignmentSection(from: loaded) { viewport?.applyEmbeddedReadDisplaySettings($0) }
        }
        viewport.notifyEmbeddedReferenceBundleLoadedIfAvailable()
        let viewer = viewport.testEmbeddedViewerController
        let settled = await waitUntil(budget: .lookup) {
            viewer.viewMemoryIsSettled && viewport.mappingRowsRefreshTask == nil
        }
        XCTAssertTrue(settled, "the open settled")
        XCTAssertEqual(viewport.contigTableView.tableView.selectedRow, 0, "contig row 1 is selected")
        XCTAssertEqual(viewport.testSelectedContigName, "chr1", "the result's own first contig")
        XCTAssertFalse(viewer.view.isHidden, "the viewer shows, not the placeholder")
        XCTAssertEqual(viewer.referenceFrame?.chromosome, "chr1", "the viewer shows the first contig")
        let first = viewport.contigTableView.displayedRows.first
        XCTAssertEqual(first?.alignmentTrackID, Self.trackID, "row 1 is the track's row")
        XCTAssertEqual(viewport.testVisibleAlignmentTrackID, first?.alignmentTrackID, "row 1's track applies, as a click's")
        XCTAssertEqual(viewport.testSummaryText, "minimap2 Mapping — 9 / 10 reads mapped (90.0%)", "the record's summary")
    }

    /// Two alignment tracks give All Alignments two read predicates, so which one to inspect is the person's choice: the
    /// open settles with no row and the placeholder words, and the viewer keeps every track.
    func testAMappingResultWithTwoReadPredicatesSettlesOnNoRow() async throws {
        let bundle = try bundle("Two", Self.two, tracks: 2)
        let viewport = try start(mapping: bundle, store: makeStore())
        let inspector = InspectorViewController()
        _ = inspector.view
        viewport.onEmbeddedReferenceBundleLoaded = { [weak viewport] loaded in
            inspector.updateMappingAlignmentSection(from: loaded) { viewport?.applyEmbeddedReadDisplaySettings($0) }
        }
        viewport.notifyEmbeddedReferenceBundleLoadedIfAvailable()
        let viewer = viewport.testEmbeddedViewerController
        let settled = await waitUntil(budget: .lookup) {
            viewer.viewMemoryIsSettled && viewport.mappingRowsRefreshTask == nil
                && !viewport.contigTableView.displayedRows.isEmpty
        }
        XCTAssertTrue(settled, "the open settled on the All Alignments rows")
        XCTAssertEqual(
            Set(viewport.contigTableView.displayedRows.compactMap(\.alignmentTrackID)), [Self.trackID, Self.secondTrackID],
            "the rows carry both tracks")
        XCTAssertEqual(viewport.contigTableView.tableView.selectedRow, -1, "no row is selected")
        XCTAssertEqual(viewport.testDetailPlaceholderMessage, "Select a mapped contig to inspect mapped reads.")
        XCTAssertTrue(viewer.view.isHidden, "the placeholder shows, not the viewer")
        XCTAssertNil(viewport.testVisibleAlignmentTrackID, "the viewer keeps every track")
    }

    // MARK: - Row 2: a plain click on the selected first row before the late restore

    /// Visit 1 keeps chr3. Visit 2 opens on chr1, and a plain click on that selected row, before the read lands, sends
    /// no selection change, only the table's action, as NSTableView sends it. That click is the person's pick, so the
    /// late restore of chr3 does not replace it.
    func testAPlainClickOnTheSelectedFirstContigBeforeTheRestoreKeepsIt() async throws {
        let store = makeStore()
        let first = try bundle("First", Self.three, tracks: 0)
        var viewport = try await open(mapping: first, store: store)
        pick("chr3", in: viewport)
        viewport.testEmbeddedViewerController.zoomIn() // a user event handler, which marks the view changed
        viewport.testEmbeddedViewerController.clearBundleDisplay()

        viewport = try start(mapping: first, store: store)
        let viewer = viewport.testEmbeddedViewerController
        XCTAssertEqual(selectedContig(in: viewport), "chr1", "the open selects its first row by itself")
        let table: NSTableView = viewport.contigTableView.tableView
        let click = ClickedRowStandIn(clickedRow: table.selectedRow)
        let sent = table.action.map { NSApplication.shared.sendAction($0, to: table.target, from: click) } ?? false
        XCTAssertTrue(sent, "the click on the open's list reaches the table's target")
        XCTAssertFalse(viewer.viewMemoryIsSettled, "the click came before the restore")
        let settled = await waitUntil(budget: .lookup) {
            viewer.currentBundleURL?.standardizedFileURL == first.standardizedFileURL && viewer.viewMemoryIsSettled
        }
        XCTAssertTrue(settled, "the restore ran")
        XCTAssertEqual(selectedContig(in: viewport), "chr1", "the person's click on the first row, not the kept chr3")
    }

    // MARK: - REF-RELOAD-OPENING: a return after an Inspector reload

    /// An Inspector change that reloads the viewer shows the bundle again and configures the viewport with the picked
    /// row as the preferred one. The reload continues the visit, so the row the person picked is still kept for the
    /// item. A return finds it, and a second return after the leave finds it again.
    func testAReturnAfterAnInspectorReloadFindsThePickedRow() async throws {
        let store = makeStore()
        let first = try bundle("First", Self.three, tracks: 0)
        var viewport = try await open(mapping: first, store: store)
        pick("chr3", in: viewport)
        var viewer = viewport.testEmbeddedViewerController
        let visit = viewer.viewMemory
        try viewport.reloadViewerBundleForInspectorChanges()
        let reloaded = await waitUntil(budget: .lookup) { viewer.viewMemory !== visit && viewer.viewMemoryIsSettled }
        XCTAssertTrue(reloaded, "the reload's display settled")
        XCTAssertEqual(selectedContig(in: viewport), "chr3", "the reload carries the pick")
        viewer.clearBundleDisplay()

        for turn in ["first", "second"] {
            viewport = try await open(mapping: first, store: store)
            XCTAssertEqual(selectedContig(in: viewport), "chr3", "the return after the reload, \(turn) turn")
            viewer = viewport.testEmbeddedViewerController
            viewer.clearBundleDisplay()
        }
    }

    /// X8-3 review SF1. The test above opens each return in a fresh viewport. The main window keeps its viewport when it shows
    /// another mapping result, so here one viewport leaves for another item and returns twice after the reload. A pin: the
    /// fix reads the start's selection at the settle, so it does not depend on a new viewport.
    func testASecondReturnInTheSameViewportAfterAnInspectorReloadFindsThePickedRow() async throws {
        let store = makeStore()
        let first = try bundle("First", Self.three, tracks: 0)
        let second = try bundle("Second", Self.two, tracks: 0)
        let viewport = try await open(mapping: first, store: store)
        pick("chr3", in: viewport)
        let viewer = viewport.testEmbeddedViewerController
        let visit = viewer.viewMemory
        try viewport.reloadViewerBundleForInspectorChanges()
        let reloaded = await waitUntil(budget: .lookup) { viewer.viewMemory !== visit && viewer.viewMemoryIsSettled }
        XCTAssertTrue(reloaded, "the reload's display settled")
        XCTAssertEqual(selectedContig(in: viewport), "chr3", "the reload carries the pick")

        for turn in ["first", "second"] {
            try await show(mapping: second, in: viewport)
            try await show(mapping: first, in: viewport)
            XCTAssertEqual(selectedContig(in: viewport), "chr3", "the same-viewport return after the reload, \(turn) turn")
        }
    }

    // MARK: - Row 3: the words while the evidence hash runs

    /// A pick starts the row's context task. While it runs, Extract Selected Region and the Inspector's consensus line say
    /// the evidence is loading. A build that fails leaves "Alignment evidence is unavailable.", never the loading words.
    func testExtractWhileTheEvidenceHashRunsSaysItIsLoading() async throws {
        let first = try bundle("First", Self.two, tracks: 0)
        let viewport = try await open(mapping: first, store: makeStore())
        let viewer = viewport.testEmbeddedViewerController
        try writeAlignmentFiles(forMapping: first)
        pick("chr2", in: viewport)
        XCTAssertNotNil(viewport.alignmentActionContextTask, "the pick starts the row's context task")
        XCTAssertNil(viewer.alignmentActionContext, "and its hash still runs")
        XCTAssertEqual(extractRegionAlert(in: viewer), Self.loadingWords, "Extract Selected Region while it loads")
        XCTAssertEqual(viewport.consensusScopeState().unavailableMessage, Self.loadingWords, "the Inspector while it loads")
        await viewport.testAwaitAlignmentActionContext()
        XCTAssertNotNil(viewer.alignmentActionContext, "the hash ended")
        XCTAssertNil(viewer.alignmentEvidenceCue, "no words once the evidence is in")

        try FileManager.default.removeItem(at: try resultFolder(of: first).appendingPathComponent("sample.sorted.bam"))
        pick("chr1", in: viewport)
        await viewport.testAwaitAlignmentActionContext()
        XCTAssertNil(viewer.alignmentActionContext, "a build with no BAM fails")
        XCTAssertEqual(
            extractRegionAlert(in: viewer), AlignmentScientificActionError.contextUnavailable.localizedDescription,
            "a failed build says the evidence is unavailable")
    }

    // MARK: - Row 4: a display change after a hash that failed (EVIDENCE-NO-RETRY)

    /// A hash that failed leaves the row with no evidence. A display change that touches no filter, as the Inspector's
    /// block sends for a toggle, builds it again, so the evidence returns with no second pick.
    func testADisplayOnlyChangeBuildsAFailedEvidenceHashAgain() async throws {
        let first = try bundle("Retry", Self.two, tracks: 0)
        let viewport = try await open(mapping: first, store: makeStore())
        let viewer = viewport.testEmbeddedViewerController
        try writeAlignmentFiles(forMapping: first)
        let alignment = try resultFolder(of: first).appendingPathComponent("sample.sorted.bam")
        try FileManager.default.removeItem(at: alignment)
        pick("chr2", in: viewport)
        await viewport.testAwaitAlignmentActionContext()
        XCTAssertNil(viewer.alignmentActionContext, "a build with no BAM fails")

        try Data("BAM stand-in".utf8).write(to: alignment)
        let display = try XCTUnwrap(viewport.shownReadFilters, "the viewer shows its filters").payload
        viewport.applyEmbeddedReadDisplaySettings(display)
        await viewport.testAwaitAlignmentActionContext()
        XCTAssertNotNil(viewer.alignmentActionContext, "a display change that touches no filter builds the hash again")
    }

    // MARK: - Support

    /// The message of the Extract Selected Region alert as the viewer shows it now.
    private func extractRegionAlert(in viewer: ViewerViewController) -> String? {
        var messages: [String] = []
        viewer.extractionFailureAlertPresenter = { _, message in messages.append(message) }
        viewer.extractReadsInSelectedAlignmentRegion()
        return messages.first
    }

    /// Stand-in alignment and index files for the mapping result on `bundle`, so a pick can build its context.
    private func writeAlignmentFiles(forMapping bundle: URL) throws {
        let result = try resultFolder(of: bundle)
        try Data("BAM stand-in".utf8).write(to: result.appendingPathComponent("sample.sorted.bam"))
        try Data("BAI stand-in".utf8).write(to: result.appendingPathComponent("sample.sorted.bam.bai"))
    }

    private func makeStore() -> ViewMemoryStore {
        ViewMemoryStore(root: root.appendingPathComponent("view-memory-\(UUID().uuidString)", isDirectory: true))
    }

    /// The bundle named `name` under the root, written in place so its folder keeps its identity. It holds `tracks`
    /// alignment tracks (at most two) with no stats database, as a minimap2 result's viewer bundle holds one, so All
    /// Alignments rebuilds the list through the stand-in summary builder, one read predicate a track.
    private func bundle(_ name: String, _ sequences: [Chromosome], tracks: Int) throws -> URL {
        let url = try MappingRoutingFixture.makeReferenceBundle(name: name, chromosomes: sequences, in: root)
        guard tracks > 0 else { return url }
        let alignments = url.appendingPathComponent("alignments", isDirectory: true)
        try FileManager.default.createDirectory(at: alignments, withIntermediateDirectories: true)
        let files = [(Self.trackID, "sample.sorted.bam"), (Self.secondTrackID, "second.sorted.bam")].prefix(tracks)
        for (_, file) in files {
            try Data("BAM stand-in".utf8).write(to: alignments.appendingPathComponent(file))
            try Data("BAI stand-in".utf8).write(to: alignments.appendingPathComponent(file + ".bai"))
        }
        let manifest = try BundleManifest.load(from: url)
        try BundleManifest(
            name: manifest.name, identifier: manifest.identifier, source: manifest.source, genome: manifest.genome,
            variants: manifest.variants,
            alignments: files.map { id, file in
                AlignmentTrackInfo(
                    id: id, name: id == Self.trackID ? "minimap2" : "minimap2 second", sourcePath: "alignments/\(file)",
                    indexPath: "alignments/\(file).bai", mappedReadCount: 170, unmappedReadCount: 30)
            }
        ).save(to: url)
        return url
    }

    /// The mapping result's own folder, which is the item the store keeps the view for.
    private func resultFolder(of bundle: URL) throws -> URL {
        root.appendingPathComponent("mapping-\(try BundleManifest.load(from: bundle).name)", isDirectory: true)
    }

    private static func contigs(of manifest: BundleManifest) -> [MappingContigSummary] {
        (manifest.genome?.chromosomes ?? []).enumerated().map { index, sequence in
            MappingContigSummary(
                contigName: sequence.name, contigLength: Int(sequence.length), mappedReads: 90 - index * 10,
                mappedReadPercent: Double(90 - index * 10), meanDepth: 2, coverageBreadth: 0.5, medianMAPQ: 60,
                meanIdentity: 0.99)
        }
    }

    private func open(mapping bundle: URL, store: ViewMemoryStore) async throws -> ReferenceBundleViewportController {
        let viewport = try start(mapping: bundle, store: store)
        let viewer = viewport.testEmbeddedViewerController
        let shown = await waitUntil(budget: .lookup) {
            viewer.currentBundleURL?.standardizedFileURL == bundle.standardizedFileURL && viewer.viewMemoryIsSettled
        }
        XCTAssertTrue(shown, "\(bundle.lastPathComponent) was not shown.")
        return viewport
    }

    /// The open's first step, before the read lands: the viewport configured on the mapping result in the folder
    /// `mapping-<name>`, its first contig shown and the viewer's visit started. The summary builder stands in for
    /// samtools and measures each sequence of the bundle.
    private func start(mapping bundle: URL, store: ViewMemoryStore) throws -> ReferenceBundleViewportController {
        let viewport = ReferenceBundleViewportController()
        _ = viewport.view
        viewport.testEmbeddedViewerController.viewMemoryStore = store
        try configure(viewport, mapping: bundle)
        return viewport
    }

    /// The mapping result's configure step, on a viewport that is new or that already shows another item.
    private func configure(_ viewport: ReferenceBundleViewportController, mapping bundle: URL) throws {
        let contigs = Self.contigs(of: try BundleManifest.load(from: bundle))
        viewport.setAlignmentTrackSummaryBuilderForTesting { _, _, _ in contigs }
        let result = try resultFolder(of: bundle)
        try FileManager.default.createDirectory(at: result, withIntermediateDirectories: true)
        viewport.configureForTesting(
            result: MappingRoutingFixture.makeMappingResult(resultDirectory: result, viewerBundleURL: bundle, contigs: contigs),
            resultDirectoryURL: result)
    }

    /// Shows `bundle` in a viewport that already shows another item, as the main window does when it keeps its viewport: the
    /// viewer is cleared first, as `MainSplitViewController+ContentDisplay.swift:66` does for an item that is not a reference
    /// bundle (the leave that keeps the pick), then the result is configured and the viewer's settle awaited.
    private func show(mapping bundle: URL, in viewport: ReferenceBundleViewportController) async throws {
        let viewer = viewport.testEmbeddedViewerController
        viewer.clearBundleDisplay()
        try configure(viewport, mapping: bundle)
        let shown = await waitUntil(budget: .lookup) {
            viewer.currentBundleURL?.standardizedFileURL == bundle.standardizedFileURL && viewer.viewMemoryIsSettled
        }
        XCTAssertTrue(shown, "\(bundle.lastPathComponent) was not shown.")
    }

    /// A person's pick of the contig `name`, through the table's selection as a click makes it.
    private func pick(_ name: String, in viewport: ReferenceBundleViewportController) {
        guard let row = viewport.contigTableView.displayedRows.map(\.contigName).firstIndex(of: name) else {
            return XCTFail("no row names \(name)")
        }
        viewport.contigTableView.tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    }

    private func selectedContig(in viewport: ReferenceBundleViewportController) -> String? {
        let row = viewport.contigTableView.tableView.selectedRow
        return row >= 0 ? viewport.contigTableView.displayedRows[row].contigName : nil
    }
}

/// The sender a click on a table row hands its action: a table whose clicked row is the row clicked. NSTableView sets
/// `clickedRow` only while it tracks a real mouse press, which a test cannot deliver to the table's action.
@MainActor
private final class ClickedRowStandIn: NSTableView {
    private let row: Int

    init(clickedRow: Int) {
        row = clickedRow
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var clickedRow: Int { row }
}
