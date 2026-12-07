// OperationsSavedHistoryWordsTests.swift - The words of a project's saved Operations list: footer, drawer and time cell
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Issue 37, lane H-WORDS (plan H14, UX U-O1, U-O2, U-O3, U-O5, U-O7). Each test reads the real panel. A row is saved by
// one launch of the app and restored by the next, whose center is the panel's own, as the app does it.

import AppKit
import Foundation
import XCTest
@testable import LungfishApp
import LungfishCore
import LungfishKit
import LungfishKitTestSupport
import LungfishTestSupport

/// What the tests of this file share: a scratch folder, saved rows, and the panel with its drawer.
@MainActor
final class SavedWordsHarness {
    enum Ending { case completed, failed, quit, crash }

    let scratch: URL
    private var controllers: [OperationsPanelController] = []
    private var attached: [(OperationHistoryRecorder, URL)] = []

    init() throws {
        _ = NSApplication.shared
        scratch = try TestTempDirectory.make(prefix: "saved-history-words")
        OperationCenter.useTemporaryFailureReportsForTesting()
    }

    func tearDown() {
        controllers.forEach { $0.close() }
        controllers = []
        for (recorder, project) in attached { recorder.unloadSavedRows(for: project) }
        attached = []
        RestoredRowFacts.shared.reset()
        TestTempDirectory.cleanup(scratch)
    }

    func makeProject(_ name: String = "A") throws -> URL {
        try OperationHistoryTestFiles.makeProject("\(name).lungfish", in: scratch)
    }

    func route(_ project: URL) -> OperationRouteContext {
        OperationRouteContext(projectURL: project, windowStateScopeID: nil)
    }

    /// A first launch of the app. It begins one row of `project`, logs `logLines` lines, ends it as `ending` says and
    /// saves it. A `.quit` row is stamped as a quit stamps it, and a `.crash` row is left running, as a crash leaves it.
    func saveRow(in project: URL, title: String = "Trim reads", command: String? = "lungfish-cli fastq trim reads.fq",
                 logLines: Int = 1, ending: Ending) async {
        let center = OperationCenter()
        center.failureReportStore = .temporaryForTesting()
        let recorder = OperationHistoryRecorder(center: center, store: .temporaryForTesting(), captureDelay: 3_600)
        await recorder.restoreSavedRows(for: project, routeContext: route(project))
        let id = center.begin(
            title: title, detail: "Starting", operationType: .download, cliCommand: command, routeContext: route(project)
        ).rowID
        for index in 0..<logLines { center.log(id: id, level: .info, message: index == 0 ? "Trimming" : "Trimmed \(index)") }
        switch ending {
        case .completed: _ = center.complete(id: id, detail: "Done")
        case .failed: _ = center.fail(id: id, detail: "Trim failed", errorMessage: "bad quality encoding", errorDetail: "stderr")
        case .quit: recorder.stampFlush(reason: .quit, projectRoot: project)
        case .crash: break
        }
        recorder.flushSynchronously()
    }

    /// A second launch whose center is the panel's own. It restores the saved rows of `project`, tells the row actions
    /// as the app's restore does, and returns the rows.
    func relaunch(_ project: URL, lease: OperationHistoryLeaseSwitch = OperationHistoryLeaseSwitch()) async
        -> (recorder: OperationHistoryRecorder, items: [OperationCenter.Item]) {
        let recorder = OperationHistoryRecorder(
            center: .shared, store: .temporaryForTesting(lease: lease), captureDelay: 3_600)
        let ids = await recorder.restoreSavedRows(for: project, routeContext: route(project))
        attached.append((recorder, project))
        RestoredRowFacts.shared.recorder = recorder
        RestoredRowFacts.shared.noteRestored(ids)
        return (recorder, OperationCenter.shared.items.filter { ids.contains($0.id) })
    }

    func openPanel(scope: OperationsPanelScope = .allProjects) throws -> (OperationsPanelViewController, NSTableView) {
        let controller = OperationsPanelController(scope: scope)
        controllers.append(controller)
        let window = try XCTUnwrap(controller.window)
        let viewController = try XCTUnwrap(window.contentViewController as? OperationsPanelViewController)
        viewController.view.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(find("operations-table", in: viewController.view) as? NSTableView)
        return (viewController, table)
    }

    /// Selects the row and opens the drawer with the row's own Log button. With the drawer open, the selection alone
    /// shows the row (a second click on Log would close it).
    func openDrawer(on id: UUID, in viewController: OperationsPanelViewController, table: NSTableView) throws {
        let row = try XCTUnwrap(viewController.items.firstIndex { $0.id == id }, "the panel lists the row")
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        if viewController.inspector.isHidden {
            let column = try XCTUnwrap(table.tableColumns.firstIndex { $0.identifier.rawValue == "title" })
            let cell = try XCTUnwrap(table.view(atColumn: column, row: row, makeIfNecessary: true))
            try XCTUnwrap(cell.viewWithTag(102) as? NSButton).performClick(nil)
        }
        viewController.view.layoutSubtreeIfNeeded()
    }

    func find(_ identifier: String, in root: NSView) -> NSView? {
        if root.accessibilityIdentifier() == identifier { return root }
        for child in root.subviews { if let found = find(identifier, in: child) { return found } }
        return nil
    }

    func infoButton(labelled label: String, in root: NSView) -> LungfishInfoButton? {
        if let button = root as? LungfishInfoButton, button.accessibilityLabel() == label { return button }
        for child in root.subviews { if let found = infoButton(labelled: label, in: child) { return found } }
        return nil
    }

    func text(_ identifier: String, in view: NSView) throws -> NSTextField {
        try XCTUnwrap(find(identifier, in: view) as? NSTextField, "no \(identifier) in the panel")
    }
}

@MainActor
final class OperationsSavedHistoryWordsTests: XCTestCase {
    private var harness: SavedWordsHarness!

    override func setUp() async throws {
        try await super.setUp()
        harness = try SavedWordsHarness()
    }

    override func tearDown() async throws {
        harness.tearDown()
        harness = nil
        try await super.tearDown()
    }

    // MARK: - The save state in the footer (S2, UX U-O1)

    private func footerLine(of project: URL?, recorder: OperationHistoryRecorder) throws -> NSTextField? {
        RestoredRowFacts.shared.recorder = recorder
        let scope = project.map { OperationsPanelScope(projectURL: $0) } ?? .allProjects
        let (viewController, _) = try harness.openPanel(scope: scope)
        return harness.find("operations-save-state-line", in: viewController.view) as? NSTextField
    }

    func testAReadOnlyProjectShowsTheReadOnlyLineInTheFooter() async throws {
        let project = try harness.makeProject()
        let lease = OperationHistoryLeaseSwitch()
        lease.isHeld = false
        let recorder = OperationHistoryRecorder(
            center: OperationCenter(), store: .temporaryForTesting(lease: lease), captureDelay: 3_600)
        await recorder.restoreSavedRows(for: project, routeContext: harness.route(project))
        XCTAssertEqual(recorder.saveState(for: project), .readOnly)

        let line = try XCTUnwrap(try footerLine(of: project, recorder: recorder), "the footer has a save state line")
        XCTAssertEqual(line.stringValue, "This project is read-only, so this list is not saved.")
        XCTAssertFalse(line.isHiddenOrHasHiddenAncestor, "the line is in view, not in a help tag")
        let all = try footerLine(of: nil, recorder: recorder)
        XCTAssertTrue(all?.isHiddenOrHasHiddenAncestor ?? true, "the All projects panel shows no save state")
    }

    func testAFailedSaveShowsTheSaveFailedLineInTheFooter() async throws {
        let project = try harness.makeProject()
        let elsewhere = try harness.makeProject("Elsewhere")
        try FileManager.default.createSymbolicLink(
            at: project.appendingPathComponent(".lungfish"), withDestinationURL: elsewhere)
        let recorder = OperationHistoryRecorder(
            center: OperationCenter(), store: .temporaryForTesting(), captureDelay: 3_600)
        await recorder.restoreSavedRows(for: project, routeContext: harness.route(project))
        XCTAssertEqual(recorder.saveState(for: project), .failed)

        let line = try XCTUnwrap(try footerLine(of: project, recorder: recorder), "the footer has a save state line")
        XCTAssertEqual(
            line.stringValue,
            "Lungfish could not save this list in the project. Check that the disk is connected and not full.")
        XCTAssertFalse(line.isHiddenOrHasHiddenAncestor)

        let saving = try harness.makeProject("Saving")
        await recorder.restoreSavedRows(for: saving, routeContext: harness.route(saving))
        XCTAssertEqual(recorder.saveState(for: saving), .saving)
        let quiet = try footerLine(of: saving, recorder: recorder)
        XCTAssertTrue(quiet?.isHiddenOrHasHiddenAncestor ?? true, "nothing shows while saving works")
    }

    // MARK: - The drawer's lines (UX U-O2, U-O5)

    func testAPrunedReportShowsThePrunedLine() async throws {
        let project = try harness.makeProject()
        await harness.saveRow(in: project, ending: .failed)
        let (_, items) = await harness.relaunch(project)
        let item = try XCTUnwrap(items.first)
        if let report = item.failureReportURL { try? FileManager.default.removeItem(at: report) }
        await RestoredRowFacts.shared.waitForChecks()

        let (viewController, table) = try harness.openPanel()
        try harness.openDrawer(on: item.id, in: viewController, table: table)
        let notes = try harness.text("operations-inspector-row-notes", in: viewController.view)
        XCTAssertFalse(notes.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(notes.stringValue.contains("The failure report is no longer in Lungfish's Logs folder."), notes.stringValue)
    }

    func testASavedLogReadsLoadingThenItsLines() async throws {
        let project = try harness.makeProject()
        await harness.saveRow(in: project, logLines: 3, ending: .completed)
        let (_, items) = await harness.relaunch(project)
        let item = try XCTUnwrap(items.first)
        XCTAssertTrue(item.logEntries.isEmpty, "a saved log is read when the drawer opens")

        let (viewController, table) = try harness.openPanel()
        try harness.openDrawer(on: item.id, in: viewController, table: table)
        let latest = try harness.text("operations-inspector-latest", in: viewController.view)
        XCTAssertEqual(latest.stringValue, "Loading the saved log…")
        await RestoredRowFacts.shared.savedLogAction?.value
        XCTAssertTrue(latest.stringValue.contains("Trimmed 2"), "the latest line is the last saved line: \(latest.stringValue)")
        let log = try XCTUnwrap(harness.find("operations-inspector-log-text", in: viewController.view) as? NSTextView)
        XCTAssertTrue(log.string.contains("Trimming"), "the drawer holds the saved lines")
    }

    func testAnUnreadableSavedLogReadsCouldNotRead() async throws {
        let project = try harness.makeProject()
        await harness.saveRow(in: project, ending: .completed)
        for name in OperationHistoryTestFiles.names(project) where name.hasSuffix(".log.json") {
            try FileManager.default.removeItem(at: OperationHistoryTestFiles.folder(project).appendingPathComponent(name))
        }
        let (_, items) = await harness.relaunch(project)
        let item = try XCTUnwrap(items.first)

        let (viewController, table) = try harness.openPanel()
        try harness.openDrawer(on: item.id, in: viewController, table: table)
        await RestoredRowFacts.shared.savedLogAction?.value
        let latest = try harness.text("operations-inspector-latest", in: viewController.view)
        XCTAssertEqual(latest.stringValue, "Lungfish could not read the saved log for this operation.")
        XCTAssertFalse(latest.stringValue.contains("No captured log output yet"))
    }

    func testASavedLogWithNoLinesReadsNoLogOutputWasCaptured() async throws {
        let project = try harness.makeProject()
        await harness.saveRow(in: project, title: "Stopped", ending: .quit)
        await harness.saveRow(in: project, title: "Quiet", logLines: 0, ending: .completed)
        let (_, items) = await harness.relaunch(project)
        let (viewController, table) = try harness.openPanel()
        for title in ["Stopped", "Quiet"] {
            let item = try XCTUnwrap(items.first { $0.title == title })
            try harness.openDrawer(on: item.id, in: viewController, table: table)
            await RestoredRowFacts.shared.savedLogAction?.value
            let latest = try harness.text("operations-inspector-latest", in: viewController.view)
            XCTAssertEqual(latest.stringValue, "No log output was captured.", title)
        }
    }

    // MARK: - The time cell (UX U-O3)

    func testARowWithNoFinishTimeReadsTimeNotRecorded() async throws {
        let project = try harness.makeProject()
        await harness.saveRow(in: project, title: "Crashed", ending: .crash)
        await harness.saveRow(in: project, title: "Finished", ending: .completed)
        let (_, items) = await harness.relaunch(project)
        let crashed = try XCTUnwrap(items.first { $0.title == "Crashed" })
        let finished = try XCTUnwrap(items.first { $0.title == "Finished" })
        XCTAssertNil(crashed.finishedAt, "a crash leaves no finish time")

        let (viewController, table) = try harness.openPanel()
        let column = try XCTUnwrap(table.tableColumns.firstIndex { $0.identifier.rawValue == "elapsed" })
        func timeCell(_ id: UUID) throws -> String {
            let row = try XCTUnwrap(viewController.items.firstIndex { $0.id == id })
            let cell = try XCTUnwrap(table.view(atColumn: column, row: row, makeIfNecessary: true))
            return try XCTUnwrap(cell.viewWithTag(400) as? NSTextField).stringValue
        }
        XCTAssertEqual(try timeCell(crashed.id), "Time not recorded")
        XCTAssertTrue(try timeCell(finished.id).hasPrefix("Took "), "a row with a finish time keeps its time")
    }

    // MARK: - About saved logs (UX U-O7)

    func testTheAboutSavedLogsButtonNamesEveryPlaceholderForm() async throws {
        let (viewController, _) = try harness.openPanel()
        let button = try XCTUnwrap(
            harness.infoButton(labelled: "About saved logs", in: viewController.view), "the drawer has an About saved logs button")
        let words = button.popoverController.text
        // Built from the constants, so a renamed placeholder trips this test (H-WORDS review SF1).
        let forms: [String] = [PortablePath.projectPrefix, PortablePath.externalPlaceholder, PortablePath.workspacePlaceholder,
                               PortablePath.bundlePlaceholder, PortablePath.toolRootPlaceholder,
                               PortablePath.storageRootPlaceholder, PortablePath.volumePlaceholder,
                               PortablePath.accountPlaceholder, PortablePath.hostPlaceholder, PortablePath.redactedPlaceholder]
        for form in forms {
            XCTAssertTrue(words.contains(form), "the words name \(form)")
        }
        XCTAssertTrue(words.contains("private details are removed"), "the words say why the project can be shared")
        XCTAssertTrue(words.contains("read a log before you share the project"), "the words state the limit")
        XCTAssertTrue(words.contains("password printed on its own"), "the words name the password the sanitizer cannot see")
    }
}

@MainActor
final class OperationsLogInspectorTests: XCTestCase {
    private var harness: SavedWordsHarness!

    override func setUp() async throws {
        try await super.setUp()
        harness = try SavedWordsHarness()
    }

    override func tearDown() async throws {
        harness.tearDown()
        harness = nil
        try await super.tearDown()
    }

    /// R-UX-CLEAR item 3 (H-ROWS-UX SF3): a stopped row that holds its run folder offers no Clear, so the drawer says why.
    func testAStoppedRowWithItsFolderOnDiskExplainsWhyItStays() async throws {
        let project = try harness.makeProject()
        let run = try SavedOperationsFixture.makeRun(in: project)
        let lease = OperationHistoryLeaseSwitch()
        do {
            let (center, restore) = SavedOperationsFixture.launch(lease: lease)
            await restore.restore(projectURL: project, routeContext: harness.route(project))
            let id = SavedOperationsFixture.beginTrackedRow(center, restore, in: project, run: run)
            center.cancel(id: id) // a person's Stop, not a quit
            _ = center.acknowledgeCancellation(id: id)
            restore.recorder.flushSynchronously()
        }
        await harness.saveRow(in: project, title: "Failed row", ending: .failed)
        let recorder = OperationHistoryRecorder(
            center: .shared, store: .temporaryForTesting(lease: lease), captureDelay: 3_600)
        let restore = ProjectOperationsRestore(recorder: recorder)
        await restore.restoreThenDiscover(projectURL: project, routeContext: harness.route(project))
        defer { recorder.unloadSavedRows(for: project) }
        let kept = try XCTUnwrap(OperationCenter.shared.items.first { $0.state == .cancelled && $0.interruptedRunDirectory != nil })
        let failed = try XCTUnwrap(OperationCenter.shared.items.first { $0.title == "Failed row" })
        XCTAssertNil(failed.interruptedRunDirectory)

        let stays = "This row stays until you remove its partial output."
        let (viewController, table) = try harness.openPanel()
        try harness.openDrawer(on: kept.id, in: viewController, table: table)
        let notes = try harness.text("operations-inspector-row-notes", in: viewController.view)
        XCTAssertFalse(notes.isHiddenOrHasHiddenAncestor, "the line is in view with the drawer open")
        XCTAssertTrue(notes.stringValue.contains(stays), notes.stringValue)
        try harness.openDrawer(on: failed.id, in: viewController, table: table)
        XCTAssertFalse(notes.stringValue.contains(stays), "a row with no run folder clears, so it says nothing")
    }
}
