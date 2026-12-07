// FinderLaunchOperationsHistoryTests.swift - A project a Finder launch opens still saves its Operations rows
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Issue 37, lane H-FINDER (H-RESTORE-SWIFT backlog 5, BACKLOG-SWEEP M2). On a Finder launch AppKit sends
// `application(_:openFile:)` after `applicationWillFinishLaunching` and before `applicationDidFinishLaunching`. The open
// reaches the sidebar's restore, which reads `ProjectOperationsRestore.shared` when it runs, so the saved Operations
// list must be attached by the first of those two calls. With none attached a project saves nothing, with no words.

import AppKit
import XCTest
import LungfishCore
@testable import LungfishApp
@testable import LungfishKit
import LungfishKitTestSupport
import LungfishTestSupport

@MainActor
final class FinderLaunchOperationsHistoryTests: XCTestCase {
    /// The launch order a Finder launch uses, driven through the delegate's own handlers: will-finish, then the open
    /// event, and `applicationDidFinishLaunching` never sent (it starts tool installs and shows the Welcome window).
    func testAnOpenDeliveredBeforeDidFinishLaunchingStillSavesTheProjectsRows() async throws {
        _ = NSApplication.shared
        let scratch = try TestTempDirectory.make(prefix: "FinderLaunchHistory")
        let project = scratch.resolvingSymlinksInPath().appendingPathComponent("Finder.lungfish", isDirectory: true)
        _ = try DocumentManager.shared.createProject(at: project, name: "Finder")
        let app = makeAppDelegateWithTemporaryState()
        let previousRestore = ProjectOperationsRestore.shared
        let previousMenu = NSApp.mainMenu
        ProjectOperationsRestore.shared = nil // process start: nothing is attached yet
        RestoredRowFacts.shared.reset()
        defer {
            ProjectOperationsRestore.shared = previousRestore
            RestoredRowFacts.shared.reset()
            NSApp.mainMenu = previousMenu
            DocumentManager.shared.closeActiveProject()
            TestTempDirectory.cleanup(scratch)
        }

        app.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification))
        XCTAssertTrue(app.application(NSApplication.shared, openFile: project.path), "The open from Finder is taken")
        let restore = ProjectOperationsRestore.shared
        XCTAssertNotNil(restore, "The saved Operations list is attached before the open is handled")
        await app.testingWaitForProjectRestoration()

        // The open's own restore ends by handing the recorder to the row actions (ProjectOperationsRestore.restore).
        var polls = 0
        while RestoredRowFacts.shared.recorder == nil, polls < 100 {
            try await Task.sleep(nanoseconds: 50_000_000)
            polls += 1
        }
        XCTAssertNotNil(RestoredRowFacts.shared.recorder, "The open's restore ran with the saved Operations list attached")

        let center = OperationCenter.shared
        let id = center.begin(title: "Classify reads", detail: "Starting", operationType: .workflow,
                              cliCommand: "lungfish-cli classify x", routeContext: SavedOperationsFixture.route(project), onCancel: {}).rowID
        _ = center.complete(id: id, detail: "Done")
        restore?.recorder.flushSynchronously()
        XCTAssertFalse(OperationHistoryTestFiles.names(project).isEmpty,
                       "A row of the project the launch opened is saved in the project")
    }
}
