// OperationsWriterHandoffTests.swift - pending terminal rows when a reader remains
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
import LungfishCore
@testable import LungfishApp
import LungfishKit
import LungfishKitTestSupport
import LungfishTestSupport

@MainActor
final class OperationsWriterHandoffTests: XCTestCase {
    private enum Survivor { case snapshot, unavailable, fallback, writer, sameWindowReader }

    func testLastWriterSwitchSavesTheEndWhileTheSnapshotKeepsItsLiveRow() async throws {
        try await exercise(.snapshot)
    }

    func testLastWriterSwitchWithAnUnregisteredReadOnlyFilesystemPeer() async throws {
        try await exercise(.fallback)
    }

    func testLastWriterSwitchSavesTheEndWhenThePeerLostItsHandle() async throws {
        try await exercise(.unavailable)
    }

    func testPhysicalCloseSavesTheEndWhenThePeerLostItsHandle() async throws {
        try await exercise(.unavailable, closeWriter: true)
    }

    func testAnotherWriterKeepsTheDebounceAndTheLiveRows() async throws {
        try await exercise(.writer)
    }

    func testSameProjectDowngradeSavesTheEndWithoutUnloading() async throws {
        try await exercise(.sameWindowReader)
    }

    func testPhysicalCloseSavesEndForRegisteredSnapshotWithoutStoppingLiveRows() async throws {
        try await exercise(.snapshot, closeWriter: true)
    }

    func testPhysicalCloseKeepsUnregisteredFallbackRowsAndSavesOnlyTheEnd() async throws {
        try await exercise(.fallback, closeWriter: true)
    }

    func testPhysicalCloseLeavesPendingRowsWithAnotherWriter() async throws {
        try await exercise(.writer, closeWriter: true)
    }

    private func exercise(_ survivor: Survivor, closeWriter: Bool = false) async throws {
        _ = NSApplication.shared
        let scratch = try TestTempDirectory.make(prefix: "OperationsWriterHandoff")
        defer { TestTempDirectory.cleanup(scratch) }
        let root = scratch.resolvingSymlinksInPath()
        let a = root.appendingPathComponent("A.lungfish")
        let b = root.appendingPathComponent("B.lungfish")
        for url in [a, b] {
            let project = try ProjectFile.create(at: url, name: url.deletingPathExtension().lastPathComponent)
            try project.save()
        }
        ProjectStore.flushDeferredCleanup()
        let delegate = makeAppDelegateWithTemporaryState()
        @MainActor func makeWindow() -> MainWindowController {
            let controller = MainWindowController()
            controller.window?.setFrameAutosaveName("")
            controller.window?.toolbar?.autosavesConfiguration = false
            return controller
        }
        let switching = makeWindow()
        let other = survivor == .sameWindowReader ? nil : makeWindow()
        let windows = [switching] + (other.map { [$0] } ?? [])
        delegate.testingSetMainWindowControllers(windows)
        let center = OperationCenter()
        center.failureReportStore = .temporaryForTesting()
        let recorder = OperationHistoryRecorder(center: center, store: OperationHistoryStore(debounce: 3_600),
                                                captureDelay: 3_600)
        let restore = ProjectOperationsRestore(recorder: recorder)
        let savedRestore = ProjectOperationsRestore.shared
        let facts = RestoredRowFacts.shared.recorder
        let change = RestoredRowFacts.shared.onChange
        ProjectOperationsRestore.shared = restore
        defer {
            let remaining = closeWriter ? delegate.testingMainWindowControllers : windows
            for window in remaining {
                window.mainSplitViewController?.sidebarController?.closeProject()
                window.projectSession.closeProject()
                window.close()
            }
            delegate.testingSetMainWindowControllers([])
            delegate.mainWindowController = nil
            DocumentManager.shared.closeActiveProject()
            ProjectStore.flushDeferredCleanup()
            recorder.flushSynchronously()
            ProjectOperationsRestore.shared = savedRestore
            RestoredRowFacts.shared.reset()
            RestoredRowFacts.shared.recorder = facts
            RestoredRowFacts.shared.onChange = change
        }

        @MainActor func open(_ url: URL, _ window: MainWindowController, readOnly: Bool = false) async throws {
            let split = try XCTUnwrap(window.mainSplitViewController)
            let prepare = split.projectPreparation
            defer { split.projectPreparation = prepare }
            if readOnly {
                // Force the supported read-only snapshot without an external lock or a dialog.
                split.projectPreparation = { path in
                    await Task.detached {
                        Result { try ProjectSession.prepareProject(at: path, access: .readOnly, deferCleanup: true) }
                    }.value
                }
            }
            delegate.openProject(url, in: window)
            await delegate.testingWaitForProjectOpen(in: window)
            await split.externalDocumentLoadTask?.value
            let session = window.projectSession
            XCTAssertEqual(session.projectURL?.path, url.path)
            XCTAssertEqual(session.project?.accessMode, readOnly ? .readOnly : .writable)
            await restore.restore(projectURL: url, routeContext: SavedOperationsFixture.route(
                url, window: session.windowStateScope.id))
        }

        if let other {
            if survivor == .fallback {
                other.projectSession.openReadOnlyFilesystemFallback(at: a)
                XCTAssertTrue(other.projectSession.isReadOnlyFilesystemFallback)
            } else {
                try await open(a, other, readOnly: survivor == .snapshot)
                if survivor == .unavailable {
                    other.projectSession.markFilesystemUnavailable(at: a)
                    ProjectStore.flushDeferredCleanup()
                    XCTAssertTrue(other.projectSession.isFilesystemUnavailable)
                    XCTAssertNil(other.projectSession.project)
                    XCTAssertEqual(other.projectSession.projectURL?.path, a.path)
                }
            }
            XCTAssertEqual(ProjectStore.ownsWriterLease(at: a), survivor == .writer)
        }
        try await open(a, switching)
        XCTAssertTrue(ProjectStore.ownsWriterLease(at: a))
        let route = SavedOperationsFixture.route(a, window: switching.projectSession.windowStateScope.id)
        let active = center.begin(title: "Still running", detail: "Busy", operationType: .workflow,
                                  cliCommand: nil, routeContext: route).rowID
        let done = center.begin(title: "Done in A", detail: "Busy", operationType: .workflow,
                                cliCommand: nil, routeContext: route).rowID
        center.log(id: done, level: .info, message: "writer marker")
        XCTAssertTrue(center.complete(id: done, detail: "Done"))
        XCTAssertTrue(OperationHistoryTestFiles.names(a).isEmpty)

        if closeWriter {
            let peer = try XCTUnwrap(other)
            let window = try XCTUnwrap(switching.window)
            XCTAssertTrue(delegate.mainWindowController === switching)
            XCTAssertEqual(delegate.testingMainWindowControllers.count, 2)
            // Exercise the accepted close via AppKit. Observe just this window without app-wide launch setup.
            let notifications = NotificationCenter.default
            let name = NSWindow.willCloseNotification
            notifications.addObserver(delegate, selector: NSSelectorFromString("windowWillClose:"),
                                      name: name, object: window)
            defer { notifications.removeObserver(delegate, name: name, object: window) }
            window.close()
            XCTAssertNil(switching.projectSession.projectURL)
            XCTAssertEqual(delegate.testingMainWindowControllers.count, 1)
            XCTAssertTrue(delegate.testingMainWindowControllers.first === peer)
            XCTAssertTrue(delegate.mainWindowController === peer)
            XCTAssertEqual(peer.projectSession.projectURL?.path, a.path)
            if survivor == .fallback {
                XCTAssertTrue(peer.projectSession.isReadOnlyFilesystemFallback)
                XCTAssertNil(peer.projectSession.project)
            } else if survivor == .unavailable {
                XCTAssertTrue(peer.projectSession.isFilesystemUnavailable)
                XCTAssertNil(peer.projectSession.project)
            } else {
                XCTAssertEqual(peer.projectSession.project?.accessMode, survivor == .writer ? .writable : .readOnly)
            }
        } else if survivor == .sameWindowReader {
            try await open(a, switching, readOnly: true)
        } else {
            try await open(b, switching)
        }
        ProjectStore.flushDeferredCleanup()
        XCTAssertEqual(ProjectStore.ownsWriterLease(at: a), survivor == .writer)
        XCTAssertTrue(OperationHistoryTestFiles.names(b).isEmpty)
        XCTAssertTrue(OperationsPanelScope(projectURL: b).items(in: center.items).isEmpty)
        let rows = OperationsPanelScope(projectURL: a).items(in: center.items)
        XCTAssertEqual(Set(rows.map(\.id)), Set([active, done]))
        XCTAssertEqual(rows.first { $0.id == active }?.state, .running)
        XCTAssertEqual(rows.first { $0.id == done }?.state, .completed)
        if survivor == .writer {
            XCTAssertTrue(OperationHistoryTestFiles.names(a).isEmpty)
            if closeWriter {
                XCTAssertTrue(center.complete(id: active, detail: "Finished with the surviving writer"))
                recorder.flushSynchronously()
                XCTAssertEqual(OperationHistoryTestFiles.names(a), [active, done].flatMap {
                    [PersistedOperationRecord.fileName(for: $0), PersistedOperationRecord.logFileName(for: $0)]
                }.sorted())
            }
            return
        }
        XCTAssertEqual(OperationHistoryTestFiles.names(a),
                       [PersistedOperationRecord.fileName(for: done), PersistedOperationRecord.logFileName(for: done)].sorted())
        let (fresh, reopened) = SavedOperationsFixture.launch(lease: OperationHistoryLeaseSwitch(held: false))
        let ids = await reopened.recorder.restoreSavedRows(for: a, routeContext: SavedOperationsFixture.route(a))
        XCTAssertEqual(ids.count, 1)
        let id = try XCTUnwrap(ids.first)
        XCTAssertNotEqual(id, done)
        let loaded = await reopened.recorder.loadSavedLog(id: id)
        XCTAssertTrue(loaded)
        XCTAssertEqual(fresh.items.first?.state, .completed)
        XCTAssertTrue(fresh.items.first?.logEntries.contains { $0.message == "writer marker" } == true)
    }
}
