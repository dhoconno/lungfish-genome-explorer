// OpenedReadOnlySheetWordsTests.swift - The words of the Opened Read Only sheet for a project folder with no store
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W11-6 of backlog-zero 2026-11-29, row OPENED-READ-ONLY-SHEET-NO-STORE-STEP (ruling UX-b, probe PR-13 row 1).
// No app or CLI step adds a store to a project folder built only with lungfish-cli, and New Project refuses a folder
// that exists, so the sheet must not send the person to such a step. It names the step that works instead.

import AppKit
import XCTest
@testable import LungfishApp
import LungfishCore
import LungfishTestSupport

@MainActor
final class OpenedReadOnlySheetWordsTests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        // A project window's split view writes these keys of the host's own defaults, which have no seam.
        restoreHostDefaultsAfterTest(keys: [
            MainSplitViewController.sidebarCollapsedDefaultsKey, MainSplitViewController.inspectorCollapsedDefaultsKey,
            MainSplitViewController.sidebarWidthDefaultsKey, MainSplitViewController.inspectorWidthDefaultsKey,
            "com.lungfish.splitview.autosave.v2.migrated",
        ])
    }

    func testTheSheetSaysLungfishCannotYetAddAStoreAndToImportTheFilesIntoANewProject() async throws {
        let delegate = makeAppDelegateWithTemporaryState()
        let temp = try TestTempDirectory.make(prefix: "opened-read-only-words")
        addTeardownBlock { TestTempDirectory.cleanup(temp) }
        // A project folder with its metadata and no store, as lungfish-cli leaves it.
        let folder = temp.appendingPathComponent("CLI Built.lungfish", isDirectory: true)
        _ = try ProjectFile.create(at: folder, name: "CLI Built", description: nil, author: nil)
        for name in [".project.db", ".project.db-wal", ".project.db-shm"] {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(".project.db").path),
                       "Precondition: the project folder still has its store")
        let controller = MainWindowController(projectSession: ProjectSession())
        let window = try XCTUnwrap(controller.window, "the project window did not load")
        window.setFrameAutosaveName("")
        window.toolbar?.autosavesConfiguration = false
        window.animationBehavior = .none
        window.isReleasedWhenClosed = false
        addTeardownBlock { @MainActor in
            while let sheet = window.attachedSheet { window.endSheet(sheet) }
            controller.close()
        }
        window.makeKeyAndOrderFront(nil)

        delegate.testingOpenProject(folder, in: controller)
        await delegate.testingWaitForProjectOpen(in: controller)
        // The first project window a test process shows can hold the main actor for a while (lane F2 finding 3).
        _ = await waitUntil(budget: WaitBudget.lookup) { window.attachedSheet != nil }
        let sheet = try XCTUnwrap(window.attachedSheet, "Precondition: no sheet went on the project window")
        let words = Self.texts(in: sheet.contentView).joined(separator: "\n")
        XCTAssertTrue(words.contains("Opened Read Only"), "Precondition: the sheet is not Opened Read Only: \(words)")

        XCTAssertTrue(
            words.contains("Lungfish cannot yet add a store to a project built only with lungfish-cli, so to change its "
                + "files, make a project in Lungfish and import them."),
            "the sheet does not say that Lungfish cannot yet add a store, and what to do instead: \(words)"
        )
        XCTAssertFalse(words.contains("until it is created in the app"),
                       "the sheet still sends the person to a step that does not exist: \(words)")
    }

    private static func texts(in view: NSView?) -> [String] {
        guard let view else { return [] }
        let own = (view as? NSTextField).map { [$0.stringValue] } ?? []
        return own + view.subviews.flatMap { texts(in: $0) }
    }
}
