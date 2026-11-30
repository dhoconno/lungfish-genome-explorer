// SidebarMergeReadOnlyTests.swift - Merge into New Bundle writes nothing into a project another writer holds
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane X1-10 (backlog zero wave 2), row SIDEBAR-MERGE-READONLY-UNGATED, a probe. A project that another session holds is
// open read only, and every other sidebar write command (rename, move, New Folder, Delete Variant Tracks, Import Sample
// Metadata) asks the project write gate, `canWriteSidebarProjectOutputs`, and shows "Project Is Open Read Only". The probe
// holds a project with the lock of another writer, selects two FASTQ bundles, runs Merge into New Bundle the way its menu
// item does, and reads what the window shows and what the project holds afterwards.

import AppKit
import LungfishCore
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishApp

@MainActor
final class SidebarMergeReadOnlyTests: XCTestCase {
    private var tempRoot: URL!
    private var projectURL: URL!
    private var readsURL: URL!
    private var firstURL: URL!
    private var secondURL: URL!
    private var windows: [NSWindow] = []

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("SidebarMergeReadOnlyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        projectURL = tempRoot.appendingPathComponent("Fixture.lungfish", isDirectory: true)
        _ = try ProjectFile.create(at: projectURL, name: "Fixture")
        readsURL = projectURL.appendingPathComponent("Reads", isDirectory: true)
        try FileManager.default.createDirectory(at: readsURL, withIntermediateDirectories: true)
        firstURL = try makeFASTQBundle(named: "first")
        secondURL = try makeFASTQBundle(named: "second")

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
        try? FileManager.default.removeItem(at: tempRoot)
        try await super.tearDown()
    }

    // MARK: - The probe

    /// The action shows the gate's refusal, the same sheet the other sidebar write commands show, and no merge sheet.
    func testMergeIntoNewBundleShowsTheReadOnlyRefusalInAProjectAnotherWriterHolds() async throws {
        let (sidebar, window) = try makeSidebarWithTheTwoBundlesSelected()
        try holdTheProjectAsAnotherWriter()

        sidebar.mergeSelectedSidebarItemsIntoNewBundle(nil)

        let shown = await waitUntil(timeout: WaitBudget.standard.duration) { window.attachedSheet != nil }
        XCTAssertTrue(shown, "Merge into New Bundle showed no sheet at all")
        let words = sheetWords(try XCTUnwrap(window.attachedSheet))
        XCTAssertTrue(
            words.contains(ProjectWriteGatePresenter.title),
            "a project another writer holds is open read only, and the sheet reads \(words) instead of \"\(ProjectWriteGatePresenter.title)\""
        )
        XCTAssertFalse(words.contains("Merge"), "the merge confirmation was offered in a project another writer holds: \(words)")
    }

    /// Answering whatever sheet the action shows, the way a click does, leaves the project with only the two source bundles.
    func testMergeIntoNewBundleWritesNothingIntoAProjectAnotherWriterHolds() async throws {
        let (sidebar, window) = try makeSidebarWithTheTwoBundlesSelected()
        try holdTheProjectAsAnotherWriter()

        sidebar.mergeSelectedSidebarItemsIntoNewBundle(nil)
        _ = await waitUntil(timeout: WaitBudget.standard.duration) { window.attachedSheet != nil }
        if let sheet = window.attachedSheet, sheetWords(sheet).contains("Merge") {
            window.endSheet(sheet, returnCode: .alertFirstButtonReturn)
            _ = await waitUntil(timeout: WaitBudget.standard.duration) { (try? self.bundleNames().count) ?? 0 > 2 }
        }

        XCTAssertEqual(
            try bundleNames(), ["first.lungfishfastq", "second.lungfishfastq"],
            "the merge wrote a bundle into a project another writer holds"
        )
    }

    /// The other writer can take the lock while the merge sheet is up. The write that follows the click asks again.
    func testALockTakenWhileTheMergeSheetIsUpStillWritesNothing() async throws {
        let (sidebar, window) = try makeSidebarWithTheTwoBundlesSelected()

        sidebar.mergeSelectedSidebarItemsIntoNewBundle(nil)
        let shown = await waitUntil(timeout: WaitBudget.standard.duration) { window.attachedSheet != nil }
        XCTAssertTrue(shown, "a writable project showed no merge sheet")
        let sheet = try XCTUnwrap(window.attachedSheet)
        XCTAssertTrue(sheetWords(sheet).contains("Merge"), "a writable project offers the merge: \(sheetWords(sheet))")

        try holdTheProjectAsAnotherWriter()
        window.endSheet(sheet, returnCode: .alertFirstButtonReturn)

        let refused = await waitUntil(timeout: WaitBudget.standard.duration) {
            window.attachedSheet.map { self.sheetWords($0).contains(ProjectWriteGatePresenter.title) } ?? false
        }
        XCTAssertTrue(refused, "the click on Merge ran the merge, and no read-only refusal came after the lock was taken")
        XCTAssertEqual(
            try bundleNames(), ["first.lungfishfastq", "second.lungfishfastq"],
            "the merge wrote a bundle after another writer took the lock"
        )
    }

    /// The decision the other sidebar write commands share: the item stays enabled in a project another writer holds,
    /// and the action answers with the read-only sheet. A grayed item would give no words.
    func testMergeIntoNewBundleItemStaysEnabledInAProjectAnotherWriterHolds() throws {
        let (sidebar, _) = try makeSidebarWithTheTwoBundlesSelected()
        try holdTheProjectAsAnotherWriter()

        let command = try XCTUnwrap(
            SidebarItemAction.command(for: #selector(SidebarViewController.mergeSelectedSidebarItemsIntoNewBundle(_:))),
            "the merge selector maps to a sidebar command")
        XCTAssertTrue(
            sidebar.canPerformSidebarItemAction(command),
            "Merge into New Bundle stays enabled in a project another writer holds, as Rename, Move, New Folder, Delete Variant Tracks and Import Sample Metadata do; its action shows the read-only sheet")
    }

    // MARK: - Fixtures

    private func makeFASTQBundle(named name: String) throws -> URL {
        let bundle = readsURL.appendingPathComponent("\(name).\(FASTQBundle.directoryExtension)", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try "@\(name)_1\nACGTACGTAC\n+\nIIIIIIIIII\n@\(name)_2\nTTGACCGTAA\n+\nIIIIIIIIII\n"
            .write(to: bundle.appendingPathComponent("reads.fastq"), atomically: true, encoding: .utf8)
        return bundle
    }

    /// The lock record of a writer that is not this window, written where the project keeps its lock.
    private func holdTheProjectAsAnotherWriter() throws {
        let other = ProjectLockRecord.current(
            projectURL: projectURL, mode: "write", toolName: "invented other writer", appVersion: "test")
        try JSONEncoder().encode(other).write(to: ProjectLockManager.lockURL(for: projectURL), options: .atomic)
        XCTAssertTrue(ProjectOpenWarningState.evaluate(projectURL: projectURL).isReadOnlyRecommended)
    }

    private func makeSidebarWithTheTwoBundlesSelected() throws -> (SidebarViewController, NSWindow) {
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
        sidebar.outlineView.expandItem(nil, expandChildren: true)
        sidebar.view.layoutSubtreeIfNeeded()
        sidebar.outlineView.layoutSubtreeIfNeeded()

        XCTAssertTrue(sidebar.selectItem(forURL: firstURL), "could not select the first bundle")
        let rowA = sidebar.outlineView.selectedRow
        XCTAssertTrue(sidebar.selectItem(forURL: secondURL), "could not select the second bundle")
        let rowB = sidebar.outlineView.selectedRow
        sidebar.outlineView.selectRowIndexes(IndexSet([rowA, rowB]), byExtendingSelection: false)
        XCTAssertEqual(sidebar.selectedItems().count, 2, "both FASTQ bundles are selected")
        return (sidebar, window)
    }

    private func bundleNames() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: readsURL.path)
            .filter { $0.hasSuffix(".\(FASTQBundle.directoryExtension)") }
            .sorted()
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
