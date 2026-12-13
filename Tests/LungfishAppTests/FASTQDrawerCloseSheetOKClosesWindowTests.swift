// FASTQDrawerCloseSheetOKClosesWindowTests.swift - OK on the close sheet of an unsaved FASTQ drawer edit closes the window
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// ux-text lane CSA-CLOSE-S2 (walk row CS-a2 of build 14686, S2, ruling UX-CSA-R17). A sample name is being typed in the
// FASTQ drawer, the dataset folder cannot be written, and the person presses the window's close button. The close sheet
// says "The window closes when you press OK." On build 14686 its OK put a second sheet on the window, the select route's,
// and the window stayed open after that sheet's OK too.
//
// Both sheets are AppKit's own, shown by the app's own presenters, which the test only watches. The window is closed by
// a real performClose, OK is pressed on the sheet's button, and the app's own close handler runs on the window.

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishIO
import LungfishKit
import LungfishKitTestSupport
import LungfishTestSupport

/// What the two presenters and the window did, in order.
@MainActor
private final class CloseTimeline {
    var events: [String] = []
    var closeSheets: [NSAlert] = []
    var selectSheets: [NSAlert] = []
    var windowClosed = false
    var hookEnded = false

    func note(_ event: String) { events.append(event) }

    var reading: String { events.joined(separator: " | ") }
}

@MainActor
final class FASTQDrawerCloseSheetOKClosesWindowTests: XCTestCase {
    private var root: URL!
    /// The folders and sidecars the test made read-only, made writable again before the test folder goes.
    private var unwritable: [(folder: URL, sidecar: URL)] = []

    private static let title = "The FASTQ drawer's edits for illumina-reads were not saved."

    private enum Typing {
        /// The name is still in the cell's field editor, as when a person types and then presses the close button.
        case inTheCell
        /// The cell's edit has ended, so the table has handed the name to the drawer.
        case ended
    }

    private struct Scene {
        let delegate: AppDelegate
        let controller: MainWindowController
        let window: NSWindow
        let viewer: ViewerViewController
        let sidecar: URL
        let sidecarBefore: Data
    }

    override func setUp() async throws {
        try await super.setUp()
        try requireNoPendingAnnotationEditsForTest()
        OperationCenter.useTemporaryFailureReportsForTesting()
        root = try TestTempDirectory.make(prefix: "fastq-drawer-close-sheet-ok")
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

    // MARK: - CS-a2

    /// The walk's row CS-a2. While the close sheet shows, the dashboard under the drawer is taken away, as a refresh of
    /// the selected dataset takes it (the drawer was gone behind the walk's second sheet, the dashboard and the sidebar
    /// row were not). Then the person presses OK once. The window closes, and no second sheet shows.
    func testOneOKClosesTheWindowWhenTheDashboardWentWhileTheCloseSheetShowed() async throws {
        try await assertOneOKClosesTheWindow(typing: .inTheCell, removal: .whileTheSheetShows)
    }

    /// The dashboard goes in the turn after OK, before the close sheet's hook has run.
    func testOneOKClosesTheWindowWhenTheDashboardWentBeforeTheOKHookRan() async throws {
        try await assertOneOKClosesTheWindow(typing: .ended, removal: .beforeTheOKHookRuns)
    }

    /// Control: the name is still being typed in the cell when the person presses the close button, then OK once.
    func testOneOKOnTheCloseSheetClosesTheWindowWhileTheNameIsStillInTheCell() async throws {
        try await assertOneOKClosesTheWindow(typing: .inTheCell, removal: .none)
    }

    /// Control: the same close after the cell's edit has ended.
    func testOneOKOnTheCloseSheetClosesTheWindowAfterTheCellEditEnded() async throws {
        try await assertOneOKClosesTheWindow(typing: .ended, removal: .none)
    }

    /// CS-c, and UX-CSA-R17 section 3 item 6: Quit's path never reads the close sheet's mark.
    func testQuitStillAsksWhileTheCloseSheetShows() async throws {
        let scene = try await sceneWithAnEditThatCannotBeSaved(typing: .ended)
        let timeline = CloseTimeline()
        let stopWatching = watch(scene, into: timeline)
        defer { stopWatching() }
        scene.window.performClose(nil)
        XCTAssertEqual(timeline.closeSheets.count, 1)
        XCTAssertTrue(scene.viewer.fastqDrawerEditReportedByCloseSheet, "Precondition: the close sheet's mark is up")
        var asked: [[UnkeptFASTQDrawerEdit]] = []
        FASTQDrawerEditQuitConfirmation.testingSheetAnswer = { _, unkept in asked.append(unkept); return false }
        defer { FASTQDrawerEditQuitConfirmation.testingSheetAnswer = nil }
        var replies: [Bool] = []
        XCTAssertEqual(scene.delegate.testingApplicationShouldTerminate { replies.append($0) }, .terminateLater,
                       "Quit went on over an edit the close sheet had reported")
        _ = await waitUntil(budget: WaitBudget.standard) { !replies.isEmpty }
        XCTAssertEqual(asked.count, 1, "Quit did not ask while the close sheet showed")
        XCTAssertEqual(replies, [false])
    }

    /// The mark ends with a close that did not go on, so a second edit is warned of again.
    func testASecondEditAfterACloseThatDidNotGoOnStillGetsTheSelectSheet() async throws {
        let scene = try await sceneWithAnEditThatCannotBeSaved(typing: .ended)
        let timeline = CloseTimeline()
        let stopWatching = watch(scene, into: timeline)
        defer { stopWatching() }
        scene.window.performClose(nil)
        let sheet = try XCTUnwrap(timeline.closeSheets.first)
        // Another sheet queues behind the close sheet and attaches when it ends, so the OK hook's performClose leaves the window open.
        let other = NSAlert()
        other.messageText = "Another sheet"
        other.beginSheetModal(for: scene.window) { _ in }
        sheet.buttons[0].performClick(nil)
        _ = await waitUntil(budget: WaitBudget.standard) { timeline.hookEnded }
        XCTAssertTrue(scene.window.isVisible, "Precondition: the close did not go on")
        XCTAssertFalse(scene.viewer.fastqDrawerEditReportedByCloseSheet, "a close that did not go on left the mark up")
        while let attached = scene.window.attachedSheet { scene.window.endSheet(attached) }
        let drawer = try XCTUnwrap(scene.viewer.fastqMetadataDrawerView)
        let table = try XCTUnwrap(Self.tables(in: drawer).first { $0.tableColumn(withIdentifier: .init("sampleName")) != nil })
        let column = try XCTUnwrap(table.tableColumn(withIdentifier: .init("sampleName")))
        drawer.tableView(table, setObjectValue: "CS-second-edit", for: column, row: 0)
        scene.viewer.clearSurface(ifShowing: .bundle(.fastq))
        XCTAssertEqual(timeline.selectSheets.count, 1, "the second edit was dropped with no sheet")
    }

    /// FASTQ-DRAWER-CLOSE-SECOND-SHEET (backlog-zero lane W2-5, a confirming case). The selected dataset is shown again
    /// while the close sheet shows, which refreshes the drawer through the select route's keep step
    /// (`ViewerViewController+FASTQ.swift:127-129`). One OK still closes the window, with no second sheet.
    func testOneOKClosesTheWindowWhenTheDrawerRefreshedWhileTheCloseSheetShowed() async throws {
        try await assertOneOKClosesTheWindow(typing: .ended, removal: .refreshWhileTheSheetShows)
    }

    /// CSA-CLOSE-TEST-REFRESH-ROUTE-NO-CASE (backlog-zero lane X7-6, tsv:223). The selected dataset is shown again through
    /// `displayFASTQDataset` while the close sheet shows. The show clears the old dashboard first, so the drawer's keep
    /// step runs from the teardown, where the case above calls the refresh by hand. One OK still closes the window, with
    /// no second sheet.
    func testOneOKClosesTheWindowWhenTheDatasetWasShownAgainWhileTheCloseSheetShowed() async throws {
        try await assertOneOKClosesTheWindow(typing: .ended, removal: .shownAgainWhileTheSheetShows)
    }

    // MARK: - FASTQ-DRAWER-CLOSE-VETO-MARKS-KEPT (backlog-zero lane X7-6, tsv:145)

    /// OK on the close sheet retries the close, and the retry can still be refused after the drawer's keep step let it
    /// through, as when a run of this project holds the close. The person answers Don't Close. The window stays and the
    /// edit stays with it, still waiting and still unsaved, so a later way out of the drawer is asked about it
    /// again. The edit is marked kept only by the close that goes on (`windowWillClose`).
    func testARunningOperationThatHoldsTheRetriedCloseLeavesTheEditWaiting() async throws {
        let scene = try await sceneWithAnEditThatCannotBeSaved(typing: .ended)
        let timeline = CloseTimeline()
        let stopWatching = watch(scene, into: timeline)
        defer { stopWatching() }
        let operationID = OperationCenter.shared.begin(
            title: "X7-6 running op", detail: "running", operationType: .download, cliCommand: nil
        ).rowID
        defer { OperationCenter.shared.fail(id: operationID, detail: "test cleanup", errorMessage: "test cleanup") }

        scene.window.performClose(nil)
        let sheet = try XCTUnwrap(timeline.closeSheets.first, "the close dropped the edit with no sheet")
        XCTAssertTrue(OperationCenter.shared.activeItems.contains { $0.id == operationID })
        XCTAssertTrue(scene.window.attachedSheet === sheet.window)
        XCTAssertTrue(sheet.buttons[0].isEnabled)
        // Let the real button action return before timing the handoff. Present
        // the fixture without implicit AppKit animations, as for its host.
        await NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            sheet.buttons[0].performClick(nil)
        }
        let held = await waitUntil(budget: WaitBudget.standard) {
            timeline.hookEnded && scene.window.attachedSheet != nil && scene.window.attachedSheet !== sheet.window
        }
        XCTAssertTrue(held, "Precondition: the running operation did not hold the retried close. Timeline: \(timeline.reading)")
        let operationsSheet = try XCTUnwrap(scene.window.attachedSheet)
        scene.window.endSheet(operationsSheet, returnCode: .alertSecondButtonReturn)  // Don't Close
        _ = await waitUntil(budget: WaitBudget.standard) { scene.window.attachedSheet == nil }

        XCTAssertFalse(timeline.windowClosed, "the window closed over a close the person refused. Timeline: \(timeline.reading)")
        XCTAssertTrue(scene.window.isVisible, "Precondition: the window is gone after Don't Close")
        let drawer = try XCTUnwrap(scene.viewer.fastqMetadataDrawerView, "the drawer went with a close that did not go on")
        XCTAssertTrue(drawer.hasWaitingEdit,
                      "the vetoed close marked the edit kept, so nothing will ask about it. Timeline: \(timeline.reading)")
        XCTAssertFalse(scene.viewer.fastqDrawerEditReportedByCloseSheet, "a close that did not go on left the mark up")
        XCTAssertEqual(try Data(contentsOf: scene.sidecar), scene.sidecarBefore, "the settings saved earlier changed")
        // The edit is still the person's to hear of when they leave the dataset, so the select route's sheet shows once.
        scene.viewer.clearSurface(ifShowing: .bundle(.fastq))
        XCTAssertEqual(timeline.selectSheets.count, 1, "the edit that was never saved was dropped with no sheet")
    }

    // MARK: - CSA-CLOSE-MARK-CLEARED-AFTER-PERFORMCLOSE (backlog-zero lane X7-6, tsv:222, not rated)

    /// UX-CSA-R17 section 1, cause A. The window's own close marks the edit kept, and the drawer's live settings can
    /// differ from that snapshot again (`currentSettings()` carries the live demux plan). A removal of the dashboard
    /// that runs after the close, as the closing window's sidebar can cause, then finds a waiting edit. The close
    /// sheet has already told the person, so that removal shows no second sheet. The mark is therefore not cleared
    /// before the retried `performClose`, and it is not cleared when the window went.
    func testAnEditThatWaitsAgainAfterTheOKCloseShowsNoSecondSheetFromALateRemoval() async throws {
        let scene = try await sceneWithAnEditThatCannotBeSaved(typing: .ended)
        let timeline = CloseTimeline()
        let stopWatching = watch(scene, into: timeline)
        defer { stopWatching() }

        scene.window.performClose(nil)
        let sheet = try XCTUnwrap(timeline.closeSheets.first, "the close dropped the edit with no sheet")
        sheet.buttons[0].performClick(nil)
        _ = await waitUntil(budget: WaitBudget.standard) { timeline.hookEnded && timeline.windowClosed && !scene.window.isVisible }
        XCTAssertTrue(timeline.windowClosed, "Precondition: OK did not close the window. Timeline: \(timeline.reading)")
        let drawer = try XCTUnwrap(scene.viewer.fastqMetadataDrawerView, "Precondition: no route clears the viewer as the window closes")
        XCTAssertFalse(drawer.hasWaitingEdit, "Precondition: the window's close did not mark the edit kept")

        let table = try XCTUnwrap(Self.tables(in: drawer).first { $0.tableColumn(withIdentifier: .init("sampleName")) != nil })
        let column = try XCTUnwrap(table.tableColumn(withIdentifier: .init("sampleName")))
        drawer.tableView(table, setObjectValue: "CS-drifted-name", for: column, row: 0)
        XCTAssertTrue(drawer.hasWaitingEdit, "Precondition: the live settings do not differ from the snapshot")
        scene.viewer.clearSurface(ifShowing: .bundle(.fastq))

        XCTAssertEqual(timeline.selectSheets.count, 0,
                       "a removal after the close showed a second sheet for an edit the close sheet had reported. Timeline: \(timeline.reading)")
        XCTAssertEqual(timeline.closeSheets.count, 1, "one OK showed the close sheet again. Timeline: \(timeline.reading)")
    }

    // MARK: - CSA-CLOSE-MARK-ONE-BOOL-NOT-DRAWER-KEYED (backlog-zero lane X7-6, tsv:225, not rated)

    /// The close sheet spoke of one drawer's edit. When the viewer then shows another dataset, the mark goes with the
    /// first drawer, and an edit made in the next one that cannot be saved is reported by the select route's sheet.
    func testTheCloseSheetsMarkDoesNotCarryToTheDatasetShownNext() async throws {
        let scene = try await sceneWithAnEditThatCannotBeSaved(typing: .ended)
        let timeline = CloseTimeline()
        let stopWatching = watch(scene, into: timeline)
        defer { stopWatching() }
        scene.window.performClose(nil)
        XCTAssertEqual(timeline.closeSheets.count, 1, "Precondition: the close showed the close sheet")
        XCTAssertTrue(scene.viewer.fastqDrawerEditReportedByCloseSheet, "Precondition: the close sheet's mark is up")

        // Another dataset is shown while the sheet waits for OK, as a finished load does. Its drawer holds an edit that cannot be saved.
        let second = try await makeFASTQ(named: "Second")
        let opened = scene.viewer.displayFASTQDataset(
            statistics: .countsOnlyFixture(readCount: 4, baseCount: 400), records: [], fastqURL: second
        )
        XCTAssertTrue(opened, "Precondition: the dashboard of the second dataset did not open")
        XCTAssertEqual(timeline.selectSheets.count, 0, "Precondition: leaving the first dataset showed a sheet for the edit the close sheet reported")
        XCTAssertFalse(scene.viewer.fastqDrawerEditReportedByCloseSheet,
                       "the first drawer's mark was still up after the viewer showed another dataset")
        scene.viewer.toggleFASTQMetadataDrawer()
        let drawer = try XCTUnwrap(scene.viewer.fastqMetadataDrawerView, "the second dataset's drawer did not open")
        let table = try XCTUnwrap(Self.tables(in: drawer).first { $0.tableColumn(withIdentifier: .init("sampleName")) != nil })
        let column = try XCTUnwrap(table.tableColumn(withIdentifier: .init("sampleName")))
        drawer.tableView(table, setObjectValue: "CS-second-edit", for: column, row: 0)
        try makeUnwritable(second)
        XCTAssertTrue(drawer.hasWaitingEdit, "Precondition: the second dataset's edit is not waiting")

        scene.viewer.clearSurface(ifShowing: .bundle(.fastq))
        XCTAssertEqual(timeline.selectSheets.count, 1,
                       "the second dataset's edit was dropped with no sheet. Timeline: \(timeline.reading)")
    }

    private enum Removal { case none, whileTheSheetShows, beforeTheOKHookRuns, refreshWhileTheSheetShows, shownAgainWhileTheSheetShows }

    private func assertOneOKClosesTheWindow(
        typing: Typing, removal: Removal, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let scene = try await sceneWithAnEditThatCannotBeSaved(typing: typing)
        let timeline = CloseTimeline()
        let stopWatching = watch(scene, into: timeline)
        defer { stopWatching() }

        scene.window.performClose(nil)
        let sheet = try XCTUnwrap(timeline.closeSheets.first, "the close dropped the edit with no sheet", file: file, line: line)
        XCTAssertEqual(timeline.closeSheets.count, 1, file: file, line: line)
        XCTAssertFalse(timeline.windowClosed, "the window closed over words nobody saw", file: file, line: line)
        XCTAssertEqual(sheet.messageText, Self.title, file: file, line: line)
        XCTAssertEqual(sheet.buttons.map(\.title), ["OK"], file: file, line: line)
        XCTAssertTrue(sheet.informativeText.contains("The window closes when you press OK."), sheet.informativeText,
                      file: file, line: line)
        XCTAssertTrue(scene.window.attachedSheet === sheet.window, "the close sheet is not on the window", file: file, line: line)
        XCTAssertEqual(timeline.selectSheets.count, 0, "the close button showed the select route's sheet as well",
                       file: file, line: line)

        if removal == .whileTheSheetShows {
            timeline.note("dashboard removed")
            scene.viewer.clearSurface(ifShowing: .bundle(.fastq))
        }
        if removal == .refreshWhileTheSheetShows {
            timeline.note("drawer refreshed")
            scene.viewer.refreshFASTQMetadataDrawerContent()
        }
        if removal == .shownAgainWhileTheSheetShows {
            timeline.note("dataset shown again")
            let shown = try XCTUnwrap(scene.viewer.currentFASTQDatasetURL, "Precondition: no dataset is shown", file: file, line: line)
            let opened = scene.viewer.displayFASTQDataset(
                statistics: .countsOnlyFixture(readCount: 4, baseCount: 400), records: [], fastqURL: shown
            )
            XCTAssertTrue(opened, "the dashboard did not open again", file: file, line: line)
        }
        timeline.note("OK pressed")
        sheet.buttons[0].performClick(nil)
        if removal == .beforeTheOKHookRuns {
            timeline.note("dashboard removed")
            scene.viewer.clearSurface(ifShowing: .bundle(.fastq))
        }
        _ = await waitUntil(budget: WaitBudget.standard) {
            timeline.hookEnded && ((timeline.windowClosed && !scene.window.isVisible)
                || (scene.window.attachedSheet != nil && scene.window.attachedSheet !== sheet.window))
        }

        XCTAssertEqual(timeline.selectSheets.count, 0,
                       "one OK on the close sheet showed a second sheet: \(timeline.selectSheets.first?.informativeText ?? ""). "
                       + "Timeline: \(timeline.reading)", file: file, line: line)
        XCTAssertEqual(timeline.closeSheets.count, 1, "one OK showed the close sheet again. Timeline: \(timeline.reading)",
                       file: file, line: line)
        // As the walk did, a second sheet is answered too, and the window must be gone after it.
        if let second = scene.window.attachedSheet, second !== sheet.window, let ok = second.contentView.flatMap({ Self.buttons(in: $0) })?.first {
            timeline.note("OK pressed on the second sheet")
            ok.performClick(nil)
            _ = await waitUntil(budget: WaitBudget.standard) { timeline.windowClosed && !scene.window.isVisible }
        }
        XCTAssertTrue(timeline.windowClosed, "the window did not close after OK. Timeline: \(timeline.reading)",
                      file: file, line: line)
        XCTAssertFalse(scene.window.isVisible, "the window is still on screen after OK. Timeline: \(timeline.reading)",
                       file: file, line: line)
        // UX-CSA-R17 section 3 item 4: the drawer is gone, or holds no edit that still waits.
        XCTAssertNotEqual(scene.viewer.fastqMetadataDrawerView?.hasWaitingEdit, true,
                          "the drawer still holds the edit after the window closed. Timeline: \(timeline.reading)",
                          file: file, line: line)
        let after = try Data(contentsOf: scene.sidecar)
        XCTAssertEqual(after, scene.sidecarBefore, "the settings saved earlier changed", file: file, line: line)
        XCTAssertFalse(String(decoding: after, as: UTF8.self).contains("CS-typed-name"), "the sidecar holds the typed name",
                       file: file, line: line)
    }

    // MARK: - Fixture

    /// Watches both presenters, which still show AppKit's own sheets, and the window's sheets and close. Runs the app's
    /// own close handler on the window: the test's delegate never ran applicationDidFinishLaunching, which registers it.
    private func watch(_ scene: Scene, into timeline: CloseTimeline) -> @MainActor () -> Void {
        let presentBeforeClose = ViewerViewController.presentUnkeptFASTQDrawerEditBeforeClose
        let presentOnSelect = ViewerViewController.presentUnkeptFASTQDrawerEdit
        let window = scene.window
        let viewer = scene.viewer
        ViewerViewController.presentUnkeptFASTQDrawerEditBeforeClose = { alert, sheetWindow, close in
            timeline.note("close sheet")
            timeline.closeSheets.append(alert)
            // Match the fixture window. AppKit still presents the real alert.
            alert.window.animationBehavior = .none
            presentBeforeClose(alert, sheetWindow) {
                timeline.note("OK hook starts (sheet attached \(window.attachedSheet != nil), "
                    + "drawer edit waits \(viewer.fastqMetadataDrawerView?.hasWaitingEdit == true))")
                close()
                timeline.hookEnded = true
                timeline.note("OK hook ends (window visible \(window.isVisible), drawer \(viewer.fastqMetadataDrawerView != nil))")
            }
        }
        ViewerViewController.presentUnkeptFASTQDrawerEdit = { alert, sheetWindow in
            timeline.note("select sheet (window visible \(window.isVisible), closed \(timeline.windowClosed), "
                + "sheet attached \(window.attachedSheet != nil))")
            timeline.selectSheets.append(alert)
            presentOnSelect(alert, sheetWindow)
        }
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            NSWindow.willBeginSheetNotification, NSWindow.didEndSheetNotification, NSWindow.willCloseNotification,
        ]
        let tokens = names.map { name in
            center.addObserver(forName: name, object: window, queue: nil) { _ in
                MainActor.assumeIsolated {
                    if name == NSWindow.willCloseNotification { timeline.windowClosed = true }
                    timeline.note(name.rawValue)
                }
            }
        }
        center.addObserver(scene.delegate, selector: NSSelectorFromString("windowWillClose:"),
                           name: NSWindow.willCloseNotification, object: window)
        return {
            ViewerViewController.presentUnkeptFASTQDrawerEditBeforeClose = presentBeforeClose
            ViewerViewController.presentUnkeptFASTQDrawerEdit = presentOnSelect
            tokens.forEach { center.removeObserver($0) }
            center.removeObserver(scene.delegate, name: NSWindow.willCloseNotification, object: window)
        }
    }

    private func sceneWithAnEditThatCannotBeSaved(typing: Typing) async throws -> Scene {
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

        let fastq = try await makeFASTQ(named: "First")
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
        switch typing {
        case .inTheCell:
            table.editColumn(table.column(withIdentifier: .init("sampleName")), row: 0, with: nil, select: true)
            let editor = try XCTUnwrap(window.firstResponder as? NSTextView, "the sample name cell did not start an edit")
            editor.insertText("CS-typed-name", replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
            XCTAssertEqual(table.editedRow, 0, "Precondition: the name is still being typed in the cell")
        case .ended:
            drawer.tableView(table, setObjectValue: "CS-typed-name", for: column, row: 0)
        }

        let sidecar = FASTQMetadataStore.metadataURL(for: fastq)
        let before = try Data(contentsOf: sidecar)
        let folder = fastq.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: sidecar.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        unwritable.append((folder: folder, sidecar: sidecar))
        XCTAssertThrowsError(try FASTQMetadataStore.write(PersistedFASTQMetadata(), for: fastq),
                             "Precondition: the folder can be written")
        XCTAssertEqual(try Data(contentsOf: sidecar), before, "Precondition: the probe changed the sidecar")
        return Scene(delegate: delegate, controller: controller, window: window, viewer: viewer,
                     sidecar: sidecar, sidecarBefore: before)
    }

    /// A FASTQ bundle with cached statistics and a saved sample row, in a folder named `name`.
    private func makeFASTQ(named name: String) async throws -> URL {
        let (_, fastq) = try await RoutingSafetyNetFixtures.fastqBundle(in: root.appendingPathComponent(name, isDirectory: true))
        var persisted = FASTQMetadataStore.load(for: fastq) ?? PersistedFASTQMetadata()
        persisted.demultiplexMetadata = FASTQDemultiplexMetadata(sampleAssignments: [
            FASTQSampleBarcodeAssignment(sampleID: "bc01", sampleName: "Saved name", forwardBarcodeID: "bc01"),
        ])
        try FASTQMetadataStore.write(persisted, for: fastq)
        return fastq
    }

    /// Makes the dataset's sidecar and folder read-only, so an edit made in its drawer cannot be saved.
    private func makeUnwritable(_ fastq: URL) throws {
        let sidecar = FASTQMetadataStore.metadataURL(for: fastq)
        let folder = fastq.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: sidecar.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        unwritable.append((folder: folder, sidecar: sidecar))
    }

    private static func buttons(in view: NSView) -> [NSButton] {
        view.subviews.flatMap { subview in (subview as? NSButton).map { [$0] } ?? buttons(in: subview) }
            .filter { $0.title == "OK" }
    }

    private static func tables(in view: NSView) -> [NSTableView] {
        view.subviews.flatMap { subview in (subview as? NSTableView).map { [$0] } ?? tables(in: subview) }
    }
}
