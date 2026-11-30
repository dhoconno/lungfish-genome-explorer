// FASTQDrawerCloseNoEditTests.swift - Closing a project window whose FASTQ drawer holds no edit goes on, with no sheet and no write
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W14-3 of backlog-zero 2026-11-29, row FASTQ-DRAWER-CLOSE-NO-CONTROL-TEST (S4, UX, a missing pin). Every test of
// the window's close route types an edit first. None opens the drawer, types nothing and closes. What lets that close
// go on is the `hasWaitingEdit` guard in `keepWaitingFASTQDrawerEditReportingFailure`. Without it the close writes the
// drawer's settings over the dataset's own, and on a folder that cannot be written the close sheet holds the window
// open for an edit nobody made.
//
// The window's own `windowShouldClose` runs. The two sheet presenters only record what they were handed, so no test
// opens a real sheet.

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishIO
import LungfishKit
import LungfishKitTestSupport
import LungfishTestSupport

@MainActor
final class FASTQDrawerCloseNoEditTests: XCTestCase {
    private var root: URL!
    /// The folders and sidecars the test made read-only, made writable again before the test folder goes.
    private var unwritable: [(folder: URL, sidecar: URL)] = []
    private var closeSheets: [NSAlert] = []
    private var selectSheets: [NSAlert] = []

    private struct Scene {
        let delegate: AppDelegate
        let controller: MainWindowController
        let window: NSWindow
        let viewer: ViewerViewController
        let drawer: FASTQMetadataDrawerView
        let sidecar: URL
    }

    override func setUp() async throws {
        try await super.setUp()
        try requireNoPendingAnnotationEditsForTest()
        OperationCenter.useTemporaryFailureReportsForTesting()
        root = try TestTempDirectory.make(prefix: "fastq-drawer-close-no-edit")
        closeSheets = []
        selectSheets = []
    }

    override func tearDown() async throws {
        for held in unwritable {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: held.folder.path)
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: held.sidecar.path)
        }
        unwritable = []
        if let root { TestTempDirectory.cleanup(root) }
        root = nil
        try await super.tearDown()
    }

    // MARK: - The pin

    /// The folder cannot be written, so a write the close made with no edit to keep would show the close sheet.
    func testClosingWithNoWaitingEditGoesOnWithNoSheetWhenTheFolderCannotBeWritten() async throws {
        let scene = try await makeScene(writable: false)
        let before = try Data(contentsOf: scene.sidecar)
        XCTAssertFalse(scene.drawer.hasWaitingEdit, "Precondition: nothing was typed")

        XCTAssertTrue(scene.controller.windowShouldClose(scene.window), "a window whose drawer holds no edit was held open")
        XCTAssertEqual(closeSheets.map(\.informativeText), [], "the close sheet reported an edit nobody made")
        XCTAssertEqual(selectSheets.map(\.informativeText), [], "the select sheet reported an edit nobody made")
        XCTAssertFalse(scene.viewer.fastqDrawerEditReportedByCloseSheet, "the close marked an edit nobody made as reported")
        XCTAssertEqual(try Data(contentsOf: scene.sidecar), before, "the settings saved earlier changed")
    }

    /// The folder can be written, so the close must leave the sidecar as it was: the same bytes, and no write at all.
    func testClosingWithNoWaitingEditWritesNothingWhenTheFolderCanBeWritten() async throws {
        let scene = try await makeScene(writable: true)
        let before = try Data(contentsOf: scene.sidecar)
        let writtenAt = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: scene.sidecar.path)[.modificationDate] as? Date)
        XCTAssertFalse(scene.drawer.hasWaitingEdit, "Precondition: nothing was typed")

        XCTAssertTrue(scene.controller.windowShouldClose(scene.window), "a window whose drawer holds no edit was held open")
        XCTAssertEqual(closeSheets.count + selectSheets.count, 0, "a sheet came up for an edit nobody made")
        XCTAssertEqual(try Data(contentsOf: scene.sidecar), before, "the settings saved earlier changed")
        let writtenAfter = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: scene.sidecar.path)[.modificationDate] as? Date)
        XCTAssertEqual(writtenAfter, writtenAt, "the close wrote the sidecar again with no edit to keep")
    }

    /// Control: the same folder holds the close once a name is typed, so the first test is not green by a writable folder.
    func testTheSameUnwritableFolderHoldsTheCloseWhenAnEditWaits() async throws {
        let scene = try await makeScene(writable: false)
        let table = try XCTUnwrap(Self.tables(in: scene.drawer).first { $0.tableColumn(withIdentifier: .init("sampleName")) != nil },
                                  "the drawer has no sample table")
        let column = try XCTUnwrap(table.tableColumn(withIdentifier: .init("sampleName")))
        scene.drawer.tableView(table, setObjectValue: "W14-3-typed-name", for: column, row: 0)
        XCTAssertTrue(scene.drawer.hasWaitingEdit, "Precondition: the name was typed")

        XCTAssertFalse(scene.controller.windowShouldClose(scene.window), "the close went on over an edit that could not be saved")
        XCTAssertEqual(closeSheets.count, 1, "the close sheet did not report the edit")
        XCTAssertEqual(selectSheets.count, 0)
        scene.drawer.markSettingsKept()
    }

    // MARK: - Fixture

    /// A project window with the FASTQ drawer open on a dataset that has saved settings. Both presenters are replaced, so
    /// they record what they were handed, and the window's own close handler is the one that runs.
    private func makeScene(writable: Bool) async throws -> Scene {
        if !writable { try XCTSkipIf(geteuid() == 0, "a process run as root writes into a read-only folder") }
        let presentBeforeClose = ViewerViewController.presentUnkeptFASTQDrawerEditBeforeClose
        let presentOnSelect = ViewerViewController.presentUnkeptFASTQDrawerEdit
        // Registered before the window's own teardown, so it runs after it and no real sheet opens while the window closes.
        addTeardownBlock { @MainActor in
            ViewerViewController.presentUnkeptFASTQDrawerEditBeforeClose = presentBeforeClose
            ViewerViewController.presentUnkeptFASTQDrawerEdit = presentOnSelect
        }
        ViewerViewController.presentUnkeptFASTQDrawerEditBeforeClose = { [weak self] alert, _, _ in self?.closeSheets.append(alert) }
        ViewerViewController.presentUnkeptFASTQDrawerEdit = { [weak self] alert, _ in self?.selectSheets.append(alert) }

        let delegate = AppDelegate()
        delegate.projectWindowStateStore = ProjectWindowStateStore(stateURL: root.appendingPathComponent("windows.json"))
        let controller = delegate.createAndShowMainWindow()
        let window = try XCTUnwrap(controller.window, "the project window is gone")
        window.setFrameAutosaveName("")
        window.toolbar?.autosavesConfiguration = false
        window.animationBehavior = .none
        window.isReleasedWhenClosed = false
        addTeardownBlock { @MainActor in
            while let sheet = window.attachedSheet { window.endSheet(sheet) }
            controller.close()
        }
        window.makeKeyAndOrderFront(nil)
        let viewer = try XCTUnwrap(controller.mainSplitViewController?.viewerController, "the project window has no viewer")

        let fastq = try await makeFASTQ()
        let opened = viewer.displayFASTQDataset(
            statistics: .countsOnlyFixture(readCount: 4, baseCount: 400), records: [], fastqURL: fastq
        )
        XCTAssertTrue(opened, "the dashboard of \(fastq.lastPathComponent) did not open")
        viewer.toggleFASTQMetadataDrawer()
        let drawer = try XCTUnwrap(viewer.fastqMetadataDrawerView, "the drawer did not open")

        let sidecar = FASTQMetadataStore.metadataURL(for: fastq)
        if !writable {
            let before = try Data(contentsOf: sidecar)
            let folder = fastq.deletingLastPathComponent()
            try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: sidecar.path)
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
            unwritable.append((folder: folder, sidecar: sidecar))
            XCTAssertThrowsError(try FASTQMetadataStore.write(PersistedFASTQMetadata(), for: fastq),
                                 "Precondition: the folder can be written")
            XCTAssertEqual(try Data(contentsOf: sidecar), before, "Precondition: the probe changed the sidecar")
        }
        return Scene(delegate: delegate, controller: controller, window: window, viewer: viewer, drawer: drawer, sidecar: sidecar)
    }

    /// A FASTQ bundle with cached statistics and a saved sample row.
    private func makeFASTQ() async throws -> URL {
        let (_, fastq) = try await RoutingSafetyNetFixtures.fastqBundle(in: root.appendingPathComponent("First", isDirectory: true))
        var persisted = FASTQMetadataStore.load(for: fastq) ?? PersistedFASTQMetadata()
        persisted.demultiplexMetadata = FASTQDemultiplexMetadata(sampleAssignments: [
            FASTQSampleBarcodeAssignment(sampleID: "bc01", sampleName: "Saved name", forwardBarcodeID: "bc01"),
        ])
        try FASTQMetadataStore.write(persisted, for: fastq)
        return fastq
    }

    private static func tables(in view: NSView) -> [NSTableView] {
        view.subviews.flatMap { subview in (subview as? NSTableView).map { [$0] } ?? tables(in: subview) }
    }
}
