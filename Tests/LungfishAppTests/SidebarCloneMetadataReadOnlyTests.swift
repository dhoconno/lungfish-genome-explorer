// SidebarCloneMetadataReadOnlyTests.swift - Clone Metadata asks the project write gate again after its picker
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W3A-16 (backlog zero wave 3), row SIDEBAR-CLONE-METADATA-LOCK-AFTER-SHEET. Clone Metadata asks the project write
// gate, `canWriteSidebarProjectOutputs`, before it shows its picker. Another writer can take the lock while the picker is
// up, so the write that follows the click on Clone asks again, as Merge into New Bundle does (84a771626). The gate here
// answers yes when the picker opens and no when Clone is clicked.

import AppKit
import LungfishCore
@testable import LungfishIO
import LungfishKit
import LungfishTestSupport
import XCTest
@testable import LungfishApp

@MainActor
final class SidebarCloneMetadataReadOnlyTests: XCTestCase {
    private var tempRoot: URL!
    private var projectURL: URL!
    private var readsURL: URL!
    private var sourceURL: URL!
    private var targetURL: URL!
    private var windows: [NSWindow] = []

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("SidebarCloneMetadataReadOnlyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        projectURL = tempRoot.appendingPathComponent("Fixture.lungfish", isDirectory: true)
        _ = try ProjectFile.create(at: projectURL, name: "Fixture")
        readsURL = projectURL.appendingPathComponent("Reads", isDirectory: true)
        try FileManager.default.createDirectory(at: readsURL, withIntermediateDirectories: true)
        sourceURL = try makeFASTQBundle(named: "source")
        targetURL = try makeFASTQBundle(named: "target")
        var metadata = FASTQSampleMetadata(sampleName: "source")
        metadata.sampleType = "Blood"
        try FASTQBundleCSVMetadata.save(metadata.toLegacyCSV(), to: sourceURL)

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

    /// The lock is taken while the picker is up. The click on Clone shows the read-only refusal and writes no target.
    func testALockTakenWhileTheClonePickerIsUpWritesNoTarget() async throws {
        let (sidebar, window) = try makeSidebarWithTheTargetSelected()
        XCTAssertNil(FASTQBundleCSVMetadata.load(from: targetURL), "the target starts with no metadata")

        sidebar.cloneMetadataForSelectedSidebarBundle(nil)
        let sheet = try await clonePicker(on: window)

        try holdTheProjectAsAnotherWriter()
        window.endSheet(sheet, returnCode: .alertFirstButtonReturn)

        _ = await waitUntil(timeout: WaitBudget.standard.duration) {
            self.refusalShown(on: window) || FASTQBundleCSVMetadata.load(from: self.targetURL) != nil
        }
        XCTAssertTrue(refusalShown(on: window), "the click on Clone wrote, and no read-only refusal came after the lock was taken")
        XCTAssertNil(
            FASTQBundleCSVMetadata.load(from: targetURL),
            "Clone Metadata wrote the target after another writer took the lock"
        )
    }

    /// With no lock taken, the click on Clone still writes the target, so the second ask stops only a held project.
    func testTheClickOnCloneWritesTheTargetInAWritableProject() async throws {
        let (sidebar, window) = try makeSidebarWithTheTargetSelected()

        sidebar.cloneMetadataForSelectedSidebarBundle(nil)
        let sheet = try await clonePicker(on: window)
        window.endSheet(sheet, returnCode: .alertFirstButtonReturn)

        let written = await waitUntil(timeout: WaitBudget.standard.duration) {
            FASTQBundleCSVMetadata.load(from: self.targetURL) != nil
        }
        XCTAssertTrue(written, "a writable project got no copy of the metadata")
        let copy = FASTQBundleCSVMetadata.load(from: targetURL).map { FASTQSampleMetadata(from: $0, fallbackName: "target") }
        XCTAssertEqual(copy?.sampleType, "Blood", "the target got the source's metadata")
        XCTAssertFalse(refusalShown(on: window), "a writable project showed the read-only refusal")
    }

    // MARK: - Fixtures

    private func clonePicker(on window: NSWindow) async throws -> NSWindow {
        let shown = await waitUntil(timeout: WaitBudget.standard.duration) { window.attachedSheet != nil }
        XCTAssertTrue(shown, "a writable project showed no Clone Metadata picker")
        let sheet = try XCTUnwrap(window.attachedSheet)
        XCTAssertTrue(sheetWords(sheet).contains("Clone"), "a writable project offers the clone: \(sheetWords(sheet))")
        return sheet
    }

    private func refusalShown(on window: NSWindow) -> Bool {
        window.attachedSheet.map { sheetWords($0).contains(ProjectWriteGatePresenter.title) } ?? false
    }

    private func makeFASTQBundle(named name: String) throws -> URL {
        let bundle = readsURL.appendingPathComponent("\(name).\(FASTQBundle.directoryExtension)", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try "@\(name)_1\nACGTACGTAC\n+\nIIIIIIIIII\n"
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

    private func makeSidebarWithTheTargetSelected() throws -> (SidebarViewController, NSWindow) {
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

        XCTAssertTrue(sidebar.selectItem(forURL: targetURL), "could not select the target bundle")
        XCTAssertEqual(sidebar.selectedItems().count, 1, "only the target bundle is selected")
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
