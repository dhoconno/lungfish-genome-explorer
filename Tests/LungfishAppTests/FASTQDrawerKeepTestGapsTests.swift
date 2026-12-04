// FASTQDrawerKeepTestGapsTests.swift - The FASTQ drawer keeps a cell still being typed in and each kind of edit it holds
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero wave 2, lane X13-4, row FASTQ-DRAWER-KEEP-TEST-GAPS (tsv:143). The keep tests typed a sample name through the
// table's data source, so none held a cell open. A name still in the cell's field editor reaches the drawer only when
// `endCellEditing` ends the edit, which the leave route (`keepWaitingFASTQDrawerEditReportingFailure`) and Save
// (`saveClicked`) each call. The tests also pinned a sample name and a plan only, so a kit, the preferred set or the
// primer-trim settings could drop out of `hasWaitingEdit` with no test failing. Each case here leaves the dataset, or
// presses Save, and reads the sidecar the drawer wrote. Every write succeeds, so no sheet opens.

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

@MainActor
final class FASTQDrawerKeepTestGapsTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "fastq-drawer-keep-gaps")
    }

    override func tearDown() async throws {
        if let root { TestTempDirectory.cleanup(root) }
        root = nil
        try await super.tearDown()
    }

    // MARK: - A cell still open

    /// The person types a new name in the sample table, does not press Return or Tab, and selects another dataset. The
    /// keep step ends the cell's edit first, so the name is in the first dataset's sidecar.
    func testANameStillBeingTypedInItsCellIsKeptWhenAnotherDatasetIsSelected() async throws {
        let scene = try await openDrawer()
        defer { scene.harness.close() }
        _ = try typeAndStayInTheCell("Typed in the cell", scene)
        XCTAssertEqual(savedSampleName(of: scene.first), "Saved name", "Precondition: the typed name is already saved")

        try show(scene.second, in: scene.viewer)

        XCTAssertEqual(savedSampleName(of: scene.first), "Typed in the cell",
                       "the name still being typed in its cell was lost when another dataset was selected")
    }

    /// The same cell, still open when the person presses Save. Save ends the edit before it reads the rows.
    func testANameStillBeingTypedInItsCellIsSavedWhenSaveIsPressed() async throws {
        let scene = try await openDrawer()
        defer { scene.harness.close() }
        let table = try typeAndStayInTheCell("Typed in the cell", scene)
        let save = try XCTUnwrap(Self.buttons(in: scene.drawer).first { $0.action == Selector(("saveClicked:")) },
                                 "the drawer has no Save")

        save.performClick(nil)

        XCTAssertEqual(table.editedRow, -1, "Save left the name's cell open for editing")
        XCTAssertEqual(savedSampleName(of: scene.first), "Typed in the cell",
                       "Save wrote the rows without the name still being typed in its cell")
    }

    // MARK: - The other edits the drawer holds

    /// A custom kit removed in the drawer is gone from the sidecar once the dataset is left, and the other custom kit stays.
    /// Removing the kit also moves the plan's kit, so this case pins the route, and the kit list is read from the file.
    func testRemovingACustomKitIsKeptWhenAnotherDatasetIsSelected() async throws {
        let removed = Self.customKit(id: "x13-4-kit-removed", name: "X13 removed kit")
        let stays = Self.customKit(id: "x13-4-kit-stays", name: "X13 kit that stays")
        let assignment = Self.assignment("Saved name")
        let plan = DemultiplexPlan(
            steps: [DemultiplexStep(label: "Demux", barcodeKitID: removed.id, sampleAssignments: [assignment], ordinal: 0)],
            compositeSampleNames: [:]
        )
        let planJSON = String(decoding: try JSONEncoder().encode(plan), as: UTF8.self)
        let scene = try await openDrawer(saved: FASTQDemultiplexMetadata(
            sampleAssignments: [assignment], customBarcodeSets: [removed, stays], preferredBarcodeSetID: nil,
            demuxPlanJSON: planJSON, primerTrimConfigJSON: nil
        ))
        defer { scene.harness.close() }
        let remove = try XCTUnwrap(Self.buttons(in: scene.drawer).first { $0.action == Selector(("removeCurrentCustomKitClicked:")) },
                                   "the drawer has no Remove Custom Kit")
        XCTAssertEqual(savedMetadata(of: scene.first)?.customBarcodeSets.map { $0.id }, [removed.id, stays.id],
                       "Precondition: the sidecar does not hold both kits")

        remove.performClick(nil)
        XCTAssertEqual(scene.drawer.currentMetadata().customBarcodeSets.map { $0.id }, [stays.id],
                       "Precondition: the removal did not reach the drawer")
        try show(scene.second, in: scene.viewer)

        XCTAssertEqual(savedMetadata(of: scene.first)?.customBarcodeSets.map { $0.id }, [stays.id],
                       "the kit removed in the drawer was lost when another dataset was selected")
    }

    /// A Preferred Set picked in the drawer is in the sidecar once the dataset is left. Nothing else of the drawer changes.
    func testAnEditToThePreferredSetIsKeptWhenAnotherDatasetIsSelected() async throws {
        let scene = try await openDrawer()
        defer { scene.harness.close() }
        let popup = try XCTUnwrap(Self.popups(in: scene.drawer).first { $0.action == Selector(("preferredSetChanged:")) },
                                  "the drawer has no Preferred Set popup")
        XCTAssertGreaterThan(popup.numberOfItems, 1, "Precondition: the popup has one set to pick")
        let chosen = BarcodeKitRegistry.builtinKits()[1].id
        XCTAssertNotEqual(savedMetadata(of: scene.first)?.preferredBarcodeSetID, chosen, "Precondition: the set is already saved")

        popup.selectItem(at: 1)
        _ = popup.sendAction(popup.action, to: popup.target)
        XCTAssertEqual(scene.drawer.currentMetadata().preferredBarcodeSetID, chosen, "Precondition: the pick did not reach the drawer")
        try show(scene.second, in: scene.viewer)

        XCTAssertEqual(savedMetadata(of: scene.first)?.preferredBarcodeSetID, chosen,
                       "the Preferred Set picked in the drawer was lost when another dataset was selected")
    }

    /// A primer-trim setting changed in the drawer is in the sidecar once the dataset is left.
    func testAnEditToThePrimerTrimSettingsIsKeptWhenAnotherDatasetIsSelected() async throws {
        let scene = try await openDrawer()
        defer { scene.harness.close() }
        // The Mode popup is the one primer-trim popup with four choices: 5' Primer, 3' Primer, Linked 5'+3' and Paired R1/R2.
        let mode = try XCTUnwrap(
            Self.popups(in: scene.drawer).first { $0.action == Selector(("primerTrimControlChanged:")) && $0.numberOfItems == 4 },
            "the drawer has no primer-trim Mode popup"
        )
        XCTAssertNil(savedMetadata(of: scene.first)?.primerTrimConfigJSON, "Precondition: a primer-trim setting is already saved")

        mode.selectItem(at: 1)
        _ = mode.sendAction(mode.action, to: mode.target)
        XCTAssertNotNil(scene.drawer.currentMetadata().primerTrimConfigJSON, "Precondition: the change did not reach the drawer")
        try show(scene.second, in: scene.viewer)

        let json = try XCTUnwrap(savedMetadata(of: scene.first)?.primerTrimConfigJSON,
                                 "the primer-trim setting changed in the drawer was lost when another dataset was selected")
        let kept = try JSONDecoder().decode(FASTQPrimerTrimConfiguration.self, from: Data(json.utf8))
        XCTAssertEqual(kept.mode, .threePrime, "the kept primer-trim mode is not the one picked")
    }

    // MARK: - Fixture

    private struct Scene {
        let harness: ViewSwitchWindowHarness
        let viewer: ViewerViewController
        let drawer: FASTQMetadataDrawerView
        let first: URL
        let second: URL
    }

    /// The project window shown, a dataset with its drawer open (its saved settings are `saved`, or one sample named
    /// "Saved name"), and a second dataset to select next.
    private func openDrawer(saved: FASTQDemultiplexMetadata? = nil) async throws -> Scene {
        let harness = try ViewSwitchWindowHarness()
        do {
            harness.window.makeKeyAndOrderFront(nil)
            let viewer = try XCTUnwrap(harness.split.viewerController)
            let first = try await fastq(
                named: "First", metadata: saved ?? FASTQDemultiplexMetadata(sampleAssignments: [Self.assignment("Saved name")])
            )
            let second = try await fastq(named: "Second", metadata: nil)
            try show(first, in: viewer)
            viewer.toggleFASTQMetadataDrawer()
            let drawer = try XCTUnwrap(viewer.fastqMetadataDrawerView, "the drawer did not open")
            return Scene(harness: harness, viewer: viewer, drawer: drawer, first: first, second: second)
        } catch {
            harness.close()
            throw error
        }
    }

    /// Starts an edit in the first sample name cell and types into its field editor, as a person does who has not yet
    /// pressed Return or Tab. The drawer does not hold the name until the cell's edit ends.
    private func typeAndStayInTheCell(_ text: String, _ scene: Scene) throws -> NSTableView {
        let table = try XCTUnwrap(Self.views(in: scene.drawer).compactMap { $0 as? NSTableView }
            .first { $0.tableColumn(withIdentifier: .init("sampleName")) != nil }, "the drawer has no sample table")
        XCTAssertGreaterThan(table.numberOfRows, 0, "the sample table has no row")
        table.editColumn(table.column(withIdentifier: .init("sampleName")), row: 0, with: nil, select: true)
        let editor = try XCTUnwrap(scene.harness.window.firstResponder as? NSTextView, "the sample name cell did not start an edit")
        editor.insertText(text, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
        XCTAssertEqual(table.editedRow, 0, "Precondition: the name is still being typed in its cell")
        XCTAssertEqual(scene.drawer.currentMetadata().sampleAssignments.first?.sampleName, "Saved name",
                       "Precondition: the drawer already holds the typed name")
        return table
    }

    private static func assignment(_ name: String) -> FASTQSampleBarcodeAssignment {
        FASTQSampleBarcodeAssignment(sampleID: "bc01", sampleName: name, forwardBarcodeID: "bc01")
    }

    private static func customKit(id: String, name: String) -> BarcodeKitDefinition {
        BarcodeKitDefinition(
            id: id, displayName: name, platform: .illumina, isDualIndexed: true, pairingMode: .fixedDual,
            barcodes: [BarcodeEntry(id: "A", i7Sequence: "ACGTACGT", i5Sequence: "TGCATGCA")]
        )
    }

    /// A FASTQ bundle with cached statistics and, when given, `metadata` saved as its drawer settings.
    private func fastq(named name: String, metadata: FASTQDemultiplexMetadata?) async throws -> URL {
        let (_, fastq) = try await RoutingSafetyNetFixtures.fastqBundle(in: root.appendingPathComponent(name, isDirectory: true))
        guard let metadata else { return fastq }
        var persisted = FASTQMetadataStore.load(for: fastq) ?? PersistedFASTQMetadata()
        persisted.demultiplexMetadata = metadata
        try FASTQMetadataStore.write(persisted, for: fastq)
        return fastq
    }

    private func show(_ fastq: URL, in viewer: ViewerViewController, file: StaticString = #filePath, line: UInt = #line) throws {
        let opened = viewer.displayFASTQDataset(
            statistics: .countsOnlyFixture(readCount: 4, baseCount: 400), records: [], fastqURL: fastq
        )
        XCTAssertTrue(opened, "the dashboard of \(fastq.lastPathComponent) did not open", file: file, line: line)
    }

    private func savedMetadata(of fastq: URL) -> FASTQDemultiplexMetadata? {
        FASTQMetadataStore.load(for: fastq)?.demultiplexMetadata
    }

    private func savedSampleName(of fastq: URL) -> String? {
        savedMetadata(of: fastq)?.sampleAssignments.first?.sampleName
    }

    private static func views(in view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { views(in: $0) }
    }

    private static func buttons(in view: NSView) -> [NSButton] {
        views(in: view).compactMap { $0 as? NSButton }
    }

    private static func popups(in view: NSView) -> [NSPopUpButton] {
        views(in: view).compactMap { $0 as? NSPopUpButton }
    }
}
