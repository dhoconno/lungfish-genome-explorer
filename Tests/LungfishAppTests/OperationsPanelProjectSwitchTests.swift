// OperationsPanelProjectSwitchTests.swift - OPERATIONS-PANEL-KEEPS-OLD-PROJECT: a window that opens another project
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
import LungfishCore
@testable import LungfishApp
import LungfishKit
import LungfishKitTestSupport
import LungfishTestSupport
@testable import LungfishOperations

@MainActor
final class OperationsPanelProjectSwitchTests: XCTestCase {

    private func project(named name: String, in root: URL) throws -> URL {
        let url = root.appendingPathComponent(name + ".lungfish")
        let project = try ProjectFile.create(at: url, name: name)
        _ = try project.addSequence(Sequence(name: "invented", alphabet: .dna, bases: "ACGT"))
        try project.save()
        return url
    }

    /// OPERATIONS-PANEL-KEEPS-OLD-PROJECT. A project window shows A's Operations panel, then opens B in place. The
    /// window keeps its scope id, so the registry must hear of the switch: the window's panel lists B, A's panel closes,
    /// and B's panel shows because A's was shown. Before the fix the registry kept A's panel open, listing A's rows.
    func testOpeningAnotherProjectInTheWindowGivesItThatProjectsPanel() async throws {
        _ = NSApplication.shared
        DocumentManager.shared.closeActiveProject()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("OperationsPanelSwitch-\(UUID())")
        defer {
            DocumentManager.shared.closeActiveProject()
            ProjectFilesystemRefreshCoordinator.shared.unregisterAll()
            try? FileManager.default.removeItem(at: root)
        }
        let urlA = try project(named: "A", in: root)
        let urlB = try project(named: "B", in: root)
        let app = makeAppDelegateWithTemporaryState()
        let window = MainWindowController()
        let registry = OperationsPanelRegistry.shared
        let scopeID = window.projectSession.windowStateScope.id
        defer {
            registry.dropPanel(forWindowScopeID: scopeID)
            window.projectSession.closeProject()
            window.close()
        }

        app.openProject(urlA, in: window)
        await app.testingWaitForProjectOpen(in: window)
        await window.mainSplitViewController?.externalDocumentLoadTask?.value
        let panelA = app.operationsPanel(for: window, keyWindow: nil)
        panelA.showWindow(nil)
        let frameA = panelA.window?.frame
        defer { panelA.close() }
        XCTAssertEqual(panelA.scope.projectURL?.path, OperationsPanelScope(projectURL: urlA).projectURL?.path)

        app.openProject(urlB, in: window)
        await app.testingWaitForProjectOpen(in: window)
        await window.mainSplitViewController?.externalDocumentLoadTask?.value

        XCTAssertEqual(window.projectSession.windowStateScope.id, scopeID, "The window keeps its scope id on a switch")
        let panel = registry.panels[scopeID]
        XCTAssertEqual(panel?.scope.projectURL?.path, OperationsPanelScope(projectURL: urlB).projectURL?.path,
                       "The window's panel lists B, the project the window now shows")
        XCTAssertFalse(panelA.window?.isVisible ?? false, "A's panel closes")
        XCTAssertTrue(panel?.window?.isVisible ?? false, "A's panel was shown, so B's panel shows")
        XCTAssertEqual(panel?.window?.frame, frameA, "B's panel takes A's panel's place")
        panel?.close()
    }

    func testLastWindowSwitchSavesAndUnloadsPendingHistoryBeforeReopen() async throws {
        try await checkHistoryOnSwitch(keepingAnotherWindow: false)
    }

    func testSwitchWithAnotherWindowKeepsHistoryAttachedUntilLastClose() async throws {
        try await checkHistoryOnSwitch(keepingAnotherWindow: true)
    }

    func testCancelledSwitchAndSameProjectReopenKeepPendingHistoryAttached() async throws {
        try await checkHistoryOnSwitch(keepingAnotherWindow: false, checkContinuity: true)
    }

    private func checkHistoryOnSwitch(keepingAnotherWindow: Bool, checkContinuity: Bool = false) async throws {
        _ = NSApplication.shared
        let scratch = try TestTempDirectory.make(prefix: "SwitchPendingHistory")
        defer { TestTempDirectory.cleanup(scratch) }
        let root = scratch.resolvingSymlinksInPath()
        let a = try project(named: "A", in: root)
        let b = try project(named: "B", in: root)
        let output = a.appendingPathComponent("marker.txt")
        try Data("Only A".utf8).write(to: output)
        // Seed B independently. Only the recorder under test must use the real project lease.
        await SavedOperationsFixture.saveFinishedRow(in: b, title: "B control", lease: OperationHistoryLeaseSwitch())
        let bHistory = OperationHistoryTestFiles.folder(b)
        let control = OperationHistoryTestFiles.digest(bHistory)
        XCTAssertFalse(control.isEmpty)
        ProjectStore.flushDeferredCleanup()

        let app = makeAppDelegateWithTemporaryState()
        @MainActor func makeWindow() -> MainWindowController {
            let controller = MainWindowController()
            controller.window?.setFrameAutosaveName("")
            controller.window?.toolbar?.autosavesConfiguration = false
            return controller
        }
        let switching = makeWindow()
        let survivor = keepingAnotherWindow ? makeWindow() : nil
        let windows = [switching] + (survivor.map { [$0] } ?? [])
        app.testingSetMainWindowControllers(windows)
        app.mainWindowController = switching
        let center = OperationCenter()
        center.failureReportStore = .temporaryForTesting()
        // Exercise the application delegate with normal timers. Hold writes in the direct
        // switch controls so a delayed save cannot conceal a missing handoff.
        let useOpenEvent = !keepingAnotherWindow && !checkContinuity
        let recorder = useOpenEvent
            ? OperationHistoryRecorder(center: center, store: OperationHistoryStore())
            : OperationHistoryRecorder(center: center, store: OperationHistoryStore(debounce: 3_600),
                                       captureDelay: 3_600)
        let restore = ProjectOperationsRestore(recorder: recorder)
        let previous = ProjectOperationsRestore.shared
        let previousFacts = RestoredRowFacts.shared.recorder
        let previousChange = RestoredRowFacts.shared.onChange
        ProjectOperationsRestore.shared = restore
        defer {
            recorder.flushSynchronously() // Teardown only. Cancel the held-begin task after the assertions.
            for window in windows {
                window.mainSplitViewController?.sidebarController?.closeProject()
                window.projectSession.closeProject()
                window.close()
            }
            app.testingSetMainWindowControllers([])
            app.mainWindowController = nil
            ProjectOperationsRestore.shared = previous
            RestoredRowFacts.shared.reset()
            RestoredRowFacts.shared.recorder = previousFacts
            RestoredRowFacts.shared.onChange = previousChange
            DocumentManager.shared.closeActiveProject()
            ProjectStore.flushDeferredCleanup()
        }

        @MainActor func open(_ url: URL, in window: MainWindowController) async throws {
            if url == b && useOpenEvent {
                XCTAssertTrue(app.application(NSApp, openFile: url.path))
                XCTAssertTrue(app.mainWindowController === switching)
            } else {
                app.openProject(url, in: window)
            }
            await app.testingWaitForProjectOpen(in: window)
            await window.mainSplitViewController?.externalDocumentLoadTask?.value
            let actual = try XCTUnwrap(window.projectSession.projectURL)
            XCTAssertEqual(OperationHistoryStore.canonicalKey(actual), OperationHistoryStore.canonicalKey(url))
            XCTAssertTrue(ProjectStore.ownsWriterLease(at: url))
            // Join any pending sidebar restore without a delay or an extra flush.
            await restore.restore(projectURL: url, routeContext: SavedOperationsFixture.route(
                url, window: window.projectSession.windowStateScope.id))
        }

        @MainActor func finish(_ title: String, in window: MainWindowController) -> UUID {
            let route = SavedOperationsFixture.route(a, window: window.projectSession.windowStateScope.id)
            let id = center.begin(title: title, detail: "Starting", operationType: .workflow,
                                  cliCommand: nil, routeContext: route).rowID
            center.log(id: id, level: .info, message: "Only A")
            XCTAssertTrue(center.complete(id: id, detail: "Done", outputURLs: [output]))
            return id
        }

        for window in windows { try await open(a, in: window) }
        let first = finish("Pending A", in: switching)
        var expected = [first]
        XCTAssertTrue(OperationHistoryTestFiles.names(a).isEmpty)
        let scopeA = OperationsPanelScope(projectURL: a)
        XCTAssertEqual(scopeA.items(in: center.items).map(\.id), [first])

        if checkContinuity {
            let session = switching.projectSession
            let original = ObjectIdentifier(try XCTUnwrap(session.project))
            do {
                let split = try XCTUnwrap(switching.mainSplitViewController)
                let prepare = split.projectPreparation
                defer { split.projectPreparation = prepare }
                split.projectPreparation = { _ in .failure(CancellationError()) }
                app.openProject(b, in: switching)
                let task = try XCTUnwrap(split.projectOpenTask)
                await task.value
            }
            XCTAssertEqual(ObjectIdentifier(try XCTUnwrap(session.project)), original)
            XCTAssertTrue(ProjectStore.ownsWriterLease(at: a))
            XCTAssertEqual(scopeA.items(in: center.items).map(\.id), [first])
            XCTAssertTrue(OperationHistoryTestFiles.names(a).isEmpty)

            try await open(URL(fileURLWithPath: a.path, isDirectory: true), in: switching)
            XCTAssertNotEqual(ObjectIdentifier(try XCTUnwrap(session.project)), original)
            XCTAssertEqual(scopeA.items(in: center.items).map(\.id), [first])
            XCTAssertTrue(OperationHistoryTestFiles.names(a).isEmpty)
        }

        try await open(b, in: switching)
        XCTAssertEqual(OperationsPanelScope(projectURL: b).items(in: center.items).map(\.title), ["B control"])
        if let survivor {
            XCTAssertTrue(ProjectStore.ownsWriterLease(at: a))
            XCTAssertEqual(scopeA.items(in: center.items).map(\.id), [first])
            // A second operation must still be recorded by the surviving session.
            expected.append(finish("Surviving A", in: survivor))
            let closing = try XCTUnwrap(survivor.window)
            _ = app.perform(NSSelectorFromString("windowWillClose:"),
                            with: NSNotification(name: NSWindow.willCloseNotification, object: closing))
            XCTAssertNil(survivor.projectSession.projectURL)
        }

        ProjectStore.flushDeferredCleanup()
        XCTAssertFalse(ProjectStore.ownsWriterLease(at: a), "The former project should have no writer window or lease")
        XCTAssertEqual(try Data(contentsOf: output), Data("Only A".utf8))
        let savedNames = expected.flatMap {
            [PersistedOperationRecord.fileName(for: $0), PersistedOperationRecord.logFileName(for: $0)]
        }.sorted()
        XCTAssertEqual(OperationHistoryTestFiles.names(a), savedNames, "The write must precede the final quit flush")
        XCTAssertEqual(recorder.saveState(for: a), .saving, "Writer refused completed history after switch")
        recorder.flushSynchronously() // Even a final quit flush should leave the completed record intact.
        XCTAssertEqual(try Data(contentsOf: output), Data("Only A".utf8))
        XCTAssertTrue(scopeA.items(in: center.items).isEmpty, "No A window remains")
        XCTAssertEqual(OperationHistoryTestFiles.names(a), savedNames)
        XCTAssertEqual(OperationHistoryTestFiles.digest(bHistory), control)

        let (fresh, reopened) = SavedOperationsFixture.launch(lease: OperationHistoryLeaseSwitch(held: false))
        let ids = await reopened.recorder.restoreSavedRows(for: a, routeContext: SavedOperationsFixture.route(a))
        XCTAssertEqual(ids.count, expected.count)
        XCTAssertTrue(Set(ids).isDisjoint(with: expected))
        let titles = keepingAnotherWindow ? ["Pending A", "Surviving A"] : ["Pending A"]
        XCTAssertEqual(fresh.items.map(\.title).sorted(), titles)
        for id in ids {
            let loaded = await reopened.recorder.loadSavedLog(id: id)
            XCTAssertTrue(loaded)
            let row = try XCTUnwrap(fresh.items.first { $0.id == id })
            XCTAssertEqual(row.state, .completed)
            XCTAssertTrue(scopeA.shows(row))
            XCTAssertEqual(row.routeContext?.projectURL?.path, a.path)
            XCTAssertEqual(row.outputURLs.map(\.path), [output.path])
            XCTAssertTrue(row.logEntries.contains { $0.message == "Only A" })
        }
    }
}
