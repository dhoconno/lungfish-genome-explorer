// QuitWithRunningOperationsSheetHostTests.swift - The window that holds Quit's running-operations sheet
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W11-6 of backlog-zero 2026-11-29, row QUIT-NO-WINDOW-CANCELS-OPERATIONS (ruling UX-a). The running-operations
// sheet goes on the window the two edit sheets use, brought into view, and never on a window the person cannot see.
// The real sheet stays a walk row: the seam stands in for it on the window chosen to hold it.

import AppKit
import XCTest
@testable import LungfishApp
import LungfishKit
import LungfishKitTestSupport
import LungfishTestSupport

@MainActor
final class QuitWithRunningOperationsSheetHostTests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        try requireNoPendingAnnotationEditsForTest()
        OperationCenter.useTemporaryFailureReportsForTesting()
        // A project window's split view writes these keys of the host's own defaults, which have no seam.
        restoreHostDefaultsAfterTest(keys: [
            MainSplitViewController.sidebarCollapsedDefaultsKey, MainSplitViewController.inspectorCollapsedDefaultsKey,
            MainSplitViewController.sidebarWidthDefaultsKey, MainSplitViewController.inspectorWidthDefaultsKey,
            "com.lungfish.splitview.autosave.v2.migrated",
        ])
    }

    /// No window is in view, and one run is going. Quit's running-operations sheet goes on the window the host provider
    /// gives the two edit sheets, the project window brought into view, and Don't Quit keeps the app and the run.
    func testWithNoWindowInViewTheRunningOperationsSheetGoesOnTheProvidedHost() async throws {
        let delegate = makeAppDelegateWithTemporaryState()
        let controller = MainWindowController()
        let projectWindow = try XCTUnwrap(controller.window, "the project window did not load")
        projectWindow.setFrameAutosaveName("")
        projectWindow.animationBehavior = .none
        delegate.mainWindowController = controller
        addTeardownBlock { @MainActor in controller.close() }
        XCTAssertFalse(projectWindow.isVisible, "Precondition: the project window is already in view")
        let run = OperationCenter.shared.begin(
            title: "W11-6 host run", detail: "running", operationType: .download, cliCommand: nil, onCancel: {}
        ).rowID
        defer { OperationCenter.shared.fail(id: run, detail: "test cleanup", errorMessage: "test cleanup") }

        var hosts: [(window: NSWindow, inView: Bool)] = []
        delegate.testingQuitWithRunningOperationsSheet = { window in
            hosts.append((window: window, inView: window.isVisible))
            return false  // Don't Quit
        }
        var replies: [Bool] = []
        XCTAssertEqual(delegate.testingApplicationShouldTerminate { replies.append($0) }, .terminateLater)
        _ = await waitUntil(budget: WaitBudget.standard) { !replies.isEmpty }

        XCTAssertEqual(hosts.count, 1, "the running-operations sheet was not asked for (replies \(replies))")
        XCTAssertTrue(hosts.first?.window === projectWindow,
                      "the sheet did not go on the project window (got \(String(describing: hosts.first?.window)))")
        XCTAssertEqual(hosts.first?.inView, true, "the running-operations sheet went on a window that is not in view")
        XCTAssertEqual(replies, [false], "Don't Quit did not keep the app")
        XCTAssertEqual(OperationCenter.shared.items.first { $0.id == run }?.state, .running, "Don't Quit did not keep the run")
    }
}
