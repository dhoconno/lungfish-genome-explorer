// QuitAndCloseAfterAHeldSheetTests.swift - Quit and window close after a sheet that did not let them go on
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Probe lane PROBE-S of backlog-zero 2026-11-29, row CSA-CLOSE-KEPT-BEFORE-CLOSE-THAT-DOES-NOT-GO-ON (ruling UX-CSA-R17
// item 1). The test states what the app should do, so it is red at base 1081e2316. The fix lane reuses it.

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishIO
import LungfishKit
import LungfishKitTestSupport
import LungfishTestSupport

@MainActor
final class QuitAndCloseAfterAHeldSheetTests: XCTestCase {
    private var root: URL!
    /// The folders and sidecars the test made read-only, made writable again before the test folder goes.
    private var unwritable: [(folder: URL, sidecar: URL)] = []

    private struct Scene {
        let delegate: AppDelegate
        let window: NSWindow
        let viewer: ViewerViewController
    }

    override func setUp() async throws {
        try await super.setUp()
        try requireNoPendingAnnotationEditsForTest()
        OperationCenter.useTemporaryFailureReportsForTesting()
        root = try TestTempDirectory.make(prefix: "quit-close-after-held-sheet")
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

    /// UX-CSA-R17 item 1 names the S1 condition: "an edit stays drawn in the drawer marked kept while Quit goes on with
    /// no question". The person presses the close button over a drawer edit that cannot be saved and presses OK on the
    /// close sheet. A run of this project holds the close, and the person answers Don't Close. The window and the drawer
    /// stay. Quit must still ask about the edit.
    func testQuitStillAsksAboutTheDrawerEditAfterACloseThatARunningOperationHeld() async throws {
        let scene = try await sceneWithAnEditThatCannotBeSaved()
        let operationID = OperationCenter.shared.begin(
            title: "PROBE-S running op", detail: "running", operationType: .download, cliCommand: nil
        ).rowID
        defer { OperationCenter.shared.fail(id: operationID, detail: "test cleanup", errorMessage: "test cleanup") }

        var closeSheets: [(alert: NSAlert, close: @MainActor () -> Void)] = []
        let present = ViewerViewController.presentUnkeptFASTQDrawerEditBeforeClose
        ViewerViewController.presentUnkeptFASTQDrawerEditBeforeClose = { alert, _, close in closeSheets.append((alert, close)) }
        defer { ViewerViewController.presentUnkeptFASTQDrawerEditBeforeClose = present }

        scene.window.performClose(nil)
        XCTAssertEqual(closeSheets.count, 1, "Precondition: the close showed the drawer's close sheet")
        // OK on the close sheet.
        closeSheets.first?.close()
        let held = await waitUntil(budget: WaitBudget.standard) { scene.window.attachedSheet != nil }
        XCTAssertTrue(held, "Precondition: the running operation's sheet did not hold the close")
        if let sheet = scene.window.attachedSheet {
            // Don't Close.
            scene.window.endSheet(sheet, returnCode: .alertSecondButtonReturn)
        }
        _ = await waitUntil(budget: WaitBudget.standard) { scene.window.attachedSheet == nil }
        XCTAssertTrue(scene.window.isVisible, "Precondition: the close went on")
        XCTAssertNotNil(scene.viewer.fastqMetadataDrawerView, "Precondition: the drawer is gone")
        OperationCenter.shared.fail(id: operationID, detail: "finished", errorMessage: "finished")

        var asked: [[UnkeptFASTQDrawerEdit]] = []
        FASTQDrawerEditQuitConfirmation.testingSheetAnswer = { _, unkept in asked.append(unkept); return false }
        defer { FASTQDrawerEditQuitConfirmation.testingSheetAnswer = nil }
        var replies: [Bool] = []
        let immediate = scene.delegate.testingApplicationShouldTerminate { replies.append($0) }
        if immediate == .terminateLater { _ = await waitUntil(budget: WaitBudget.standard) { !replies.isEmpty } }
        XCTAssertEqual(asked.count, 1,
                       "the drawer still shows the edit, which is marked kept (hasWaitingEdit "
                           + "\(scene.viewer.fastqMetadataDrawerView?.hasWaitingEdit == true)), and Quit asked nothing "
                           + "(reply \(immediate == .terminateNow ? "terminateNow" : "\(replies)"))")
    }

    // MARK: - Fixture

    /// A project window with the FASTQ drawer open, a sample name typed and ended in its table, and a dataset folder that
    /// cannot be written, so the edit cannot be saved (the scene of `FASTQDrawerCloseSheetOKClosesWindowTests`).
    private func sceneWithAnEditThatCannotBeSaved() async throws -> Scene {
        try XCTSkipIf(geteuid() == 0, "a process run as root writes into a read-only folder")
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

        let (_, fastq) = try await RoutingSafetyNetFixtures.fastqBundle(in: root.appendingPathComponent("First", isDirectory: true))
        var persisted = FASTQMetadataStore.load(for: fastq) ?? PersistedFASTQMetadata()
        persisted.demultiplexMetadata = FASTQDemultiplexMetadata(sampleAssignments: [
            FASTQSampleBarcodeAssignment(sampleID: "bc01", sampleName: "Saved name", forwardBarcodeID: "bc01"),
        ])
        try FASTQMetadataStore.write(persisted, for: fastq)
        let opened = viewer.displayFASTQDataset(
            statistics: .countsOnlyFixture(readCount: 4, baseCount: 400), records: [], fastqURL: fastq
        )
        XCTAssertTrue(opened, "the dashboard of \(fastq.lastPathComponent) did not open")
        viewer.toggleFASTQMetadataDrawer()
        let drawer = try XCTUnwrap(viewer.fastqMetadataDrawerView, "the drawer did not open")
        let table = try XCTUnwrap(Self.tables(in: drawer).first { $0.tableColumn(withIdentifier: .init("sampleName")) != nil },
                                  "the drawer has no sample table")
        let column = try XCTUnwrap(table.tableColumn(withIdentifier: .init("sampleName")))
        XCTAssertGreaterThan(table.numberOfRows, 0, "the sample table has no row")
        drawer.tableView(table, setObjectValue: "PROBE-S typed name", for: column, row: 0)

        let sidecar = FASTQMetadataStore.metadataURL(for: fastq)
        let folder = fastq.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: sidecar.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        unwritable.append((folder: folder, sidecar: sidecar))
        XCTAssertThrowsError(try FASTQMetadataStore.write(PersistedFASTQMetadata(), for: fastq),
                             "Precondition: the folder can be written")
        XCTAssertTrue(drawer.hasWaitingEdit, "Precondition: the typed name is not waiting in the drawer")
        return Scene(delegate: delegate, window: window, viewer: viewer)
    }

    private static func tables(in view: NSView) -> [NSTableView] {
        view.subviews.flatMap { subview in (subview as? NSTableView).map { [$0] } ?? tables(in: subview) }
    }
}
