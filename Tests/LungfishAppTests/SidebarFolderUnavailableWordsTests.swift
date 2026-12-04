// SidebarFolderUnavailableWordsTests.swift - A sidebar write in an unavailable project folder says why at the action (lane W3D-14)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row SIDEBAR-FOLDER-UNAVAILABLE-NO-WORDS. When the project folder was moved away, `canWriteSidebarProjectOutputs`
// returned false and showed nothing, so a Rename or a New Folder did nothing at all. The banner at the top of the
// sidebar held the only words, away from the action.

import AppKit
import LungfishCore
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishApp
@testable import LungfishOperations

@MainActor
final class SidebarFolderUnavailableWordsTests: XCTestCase {
    private var tempRoot: URL!
    private var projectURL: URL!
    private var windows: [NSWindow] = []

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("SidebarFolderUnavailableWordsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        projectURL = tempRoot.appendingPathComponent("Fixture.lungfish", isDirectory: true)
        _ = try ProjectFile.create(at: projectURL, name: "Fixture")

        // The sidebar's gate reads `AppDelegate.shared`, which is `NSApp.delegate`. Without one it lets every write through.
        let app = makeAppDelegateWithTemporaryState()
        let previousDelegate = NSApp.delegate
        NSApp.delegate = app
        addTeardownBlock { @MainActor in NSApp.delegate = previousDelegate }
    }

    override func tearDown() async throws {
        for window in windows {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.orderOut(nil)
        }
        windows.removeAll()
        ProjectFilesystemRefreshCoordinator.shared.unregisterAll()
        try? FileManager.default.removeItem(at: tempRoot)
        try await super.tearDown()
    }

    func testAWriteInAnUnavailableProjectFolderShowsOneSheetWithTheReasonAndTheStep() async throws {
        let (sidebar, window) = makeSidebar()
        ProjectFilesystemRefreshCoordinator.shared.testingSimulateRootChanged(projectURL: projectURL)
        let reason = try XCTUnwrap(sidebar.projectFilesystemUnavailableReason, "the moved folder set no reason")

        XCTAssertFalse(sidebar.canWriteSidebarProjectOutputs(workflowName: "Rename"), "a write went through in a folder that is gone")

        let shown = await waitUntil(timeout: WaitBudget.standard.duration) { window.attachedSheet != nil }
        XCTAssertTrue(shown, "the write was refused with no words at the action")
        XCTAssertEqual(window.sheets.count, 1, "the refusal showed \(window.sheets.count) sheets, not one")
        let words = sheetWords(try XCTUnwrap(window.attachedSheet))
        XCTAssertTrue(words.contains("LGE cannot change this project now."), "the sheet's title reads \(words)")
        XCTAssertTrue(
            words.contains("\(reason) Use Retry or Locate… in the sidebar, then try Rename again."),
            "the sheet's message reads \(words)"
        )
    }

    func testAWriteInAnAvailableProjectFolderShowsNoSheet() async throws {
        let (sidebar, window) = makeSidebar()
        XCTAssertNil(sidebar.projectFilesystemUnavailableReason)

        XCTAssertTrue(sidebar.canWriteSidebarProjectOutputs(workflowName: "Rename"), "a write was refused in a folder that is there")

        let shown = await waitUntil(timeout: WaitBudget.standard.duration) { window.attachedSheet != nil }
        XCTAssertFalse(shown, "a sheet showed for a write that went through: \(window.attachedSheet.map(sheetWords) ?? [])")
    }

    // MARK: - Fixtures

    private func makeSidebar() -> (SidebarViewController, NSWindow) {
        let sidebar = SidebarViewController()
        sidebar.loadViewIfNeeded()
        sidebar.view.frame = NSRect(x: 0, y: 0, width: 320, height: 560)
        let window = NSWindow(
            contentRect: sidebar.view.frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = sidebar.view
        windows.append(window)
        window.makeKeyAndOrderFront(nil)
        sidebar.openProject(at: projectURL)
        return (sidebar, window)
    }

    /// Each label and button title on a sheet, which is how an `NSAlert` shows its message, its text and its choices.
    private func sheetWords(_ sheet: NSWindow) -> [String] {
        var found: [String] = []
        func walk(_ view: NSView) {
            if let field = view as? NSTextField { found.append(field.stringValue) }
            if let button = view as? NSButton { found.append(button.title) }
            view.subviews.forEach(walk)
        }
        if let content = sheet.contentView { walk(content) }
        return found
    }
}
