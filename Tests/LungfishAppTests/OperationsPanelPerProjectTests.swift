// OperationsPanelPerProjectTests.swift - GH37-2: one Operations panel per project window
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishKit

/// The table of an Operations panel's view.
@MainActor
func gh37OperationsTable(in view: NSView) -> NSTableView? {
    if let table = view as? NSTableView, table.accessibilityIdentifier() == "operations-table" { return table }
    for subview in view.subviews {
        if let table = gh37OperationsTable(in: subview) { return table }
    }
    return nil
}

/// The ids of the rows `panel` lists, in order, read through its selection. The selection is put back.
@MainActor
func gh37PanelRowIDs(_ panel: OperationsPanelViewController) throws -> [UUID] {
    let table = try XCTUnwrap(gh37OperationsTable(in: panel.view))
    let selection = table.selectedRowIndexes
    defer { table.selectRowIndexes(selection, byExtendingSelection: false) }
    return (0..<table.numberOfRows).compactMap { row in
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        return panel.selectedItem?.id
    }
}

/// The ids of the rows a new panel of `scope` lists.
@MainActor
func gh37PanelRowIDs(_ scope: OperationsPanelScope) throws -> [UUID] {
    let controller = OperationsPanelController(scope: scope)
    let panel = try XCTUnwrap(controller.window?.contentViewController as? OperationsPanelViewController)
    return try gh37PanelRowIDs(panel)
}

@MainActor
final class OperationsPanelPerProjectTests: XCTestCase {

    private func makeProjectWindow(named name: String, in root: URL, delegate: AppDelegate) throws -> MainWindowController {
        let session = ProjectSession()
        _ = try session.createProject(at: root.appendingPathComponent("\(name).lungfish", isDirectory: true), name: name)
        let controller = delegate.createAndShowMainWindow(projectSession: session)
        controller.window?.setFrameAutosaveName("")
        return controller
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("OperationsPanelPerProjectTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    /// Lets the panel take every change the center has sent: the panel reads them on the main queue.
    private func drainMainQueue() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    /// GH37-PANEL-SCOPE. Show Operations Panel from a project window shows that window's panel and makes it once. A second
    /// project window gets a second panel, and closing a project window closes its panel.
    func testShowOperationsPanelMakesOnePanelPerProjectWindowAndClosesItWithTheWindow() throws {
        _ = NSApplication.shared
        let delegate = makeAppDelegateWithTemporaryState()
        let root = try makeRoot()
        let windowA = try makeProjectWindow(named: "A", in: root, delegate: delegate)
        let windowB = try makeProjectWindow(named: "B", in: root, delegate: delegate)

        let fromA = delegate.operationsPanel(for: windowA, keyWindow: nil)
        fromA.showWindow(nil)
        addTeardownBlock { @MainActor in fromA.close() }
        XCTAssertTrue(delegate.operationsPanel(for: windowA, keyWindow: nil) === fromA,
                      "Show Operations Panel twice from A gives one window")
        let fromB = delegate.operationsPanel(for: windowB, keyWindow: nil)
        addTeardownBlock { @MainActor in fromB.close() }
        XCTAssertFalse(fromA === fromB, "Show Operations Panel from B gives a second window")
        XCTAssertEqual(fromA.scope.projectURL?.path, windowA.projectSession.projectURL?.standardizedFileURL.path)
        XCTAssertEqual(fromB.scope.projectURL?.path, windowB.projectSession.projectURL?.standardizedFileURL.path)
        XCTAssertTrue(delegate.operationsPanel(for: windowB, keyWindow: fromA.window) === fromA,
                      "Show Operations Panel with A's panel in front keeps A's panel")
        XCTAssertTrue(fromA.window?.title.hasPrefix("Operations") == true, "UI tests find a panel by its title's prefix")

        XCTAssertTrue(fromA.window?.isVisible == true)
        windowA.close()
        XCTAssertFalse(fromA.window?.isVisible ?? false, "Closing A's project window closes A's panel")
        XCTAssertNil(OperationsPanelRegistry.shared.panels[windowA.projectSession.windowStateScope.id],
                     "A's panel is dropped with its window")
        XCTAssertTrue(OperationsPanelRegistry.shared.panels[windowB.projectSession.windowStateScope.id] === fromB)
    }

    /// With no project window open, Show Operations Panel shows the one panel of every row, titled "Operations".
    func testShowOperationsPanelWithNoProjectWindowShowsThePanelOfEveryRow() {
        _ = NSApplication.shared
        let delegate = makeAppDelegateWithTemporaryState()
        let panel = delegate.operationsPanel(for: nil, keyWindow: nil)
        XCTAssertTrue(panel === delegate.operationsPanelController)
        XCTAssertTrue(delegate.operationsPanel(for: nil, keyWindow: nil) === panel)
        XCTAssertNil(panel.scope.projectURL)
        XCTAssertEqual(panel.window?.title, "Operations")
    }

    /// GH37-PANEL-SCOPE. A project window that opens another project in place gets that project's panel, and the
    /// old project's panel closes.
    func testPanelOfAWindowThatOpensAnotherProjectListsTheNewProject() {
        _ = NSApplication.shared
        let registry = OperationsPanelRegistry.shared
        let scopeID = UUID()
        let projectWindow = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        projectWindow.isReleasedWhenClosed = false
        addTeardownBlock { @MainActor in registry.dropPanel(forWindowScopeID: scopeID) }
        let scopeA = OperationsPanelScope(projectURL: URL(fileURLWithPath: "/tmp/gh37-switch/A.lungfish"))
        let scopeB = OperationsPanelScope(projectURL: URL(fileURLWithPath: "/tmp/gh37-switch/B.lungfish"))
        let panelA = registry.panel(forWindowScopeID: scopeID, scope: scopeA, projectWindow: projectWindow)
        panelA.showWindow(nil)
        let panelB = registry.panel(forWindowScopeID: scopeID, scope: scopeB, projectWindow: projectWindow)
        XCTAssertEqual(panelB.scope, scopeB, "The window's panel lists the project the window now shows")
        XCTAssertFalse(panelA === panelB)
        XCTAssertFalse(panelA.window?.isVisible ?? false, "The old project's panel closes")
        XCTAssertTrue(registry.panel(forWindowScopeID: scopeID, scope: scopeB, projectWindow: projectWindow) === panelB,
                      "Asking again gives the same panel")
    }

    /// GH37-PANEL-SUBTITLE (manager SF on the GH37-2 review). A project's panel is titled "Operations: <project>", so the
    /// Window menu tells two projects' panels apart (OPERATIONS-PANEL-TITLE-NO-PROJECT), and the UI tests find it by the
    /// prefix. Its subtitle names the project it lists, and says "All projects" for the one panel of every row.
    func testEachPanelWindowNamesItsProjectInItsSubtitle() {
        _ = NSApplication.shared
        let projectPanel = OperationsPanelController(
            scope: OperationsPanelScope(projectURL: URL(fileURLWithPath: "/tmp/gh37-subtitle/A.lungfish")))
        XCTAssertEqual(projectPanel.window?.title, "Operations: A", "The Window menu names a project's panel by its project")
        XCTAssertEqual(projectPanel.window?.subtitle, "A", "A project's panel names its project")
        let sharedPanel = OperationsPanelController()
        XCTAssertEqual(sharedPanel.window?.title, "Operations")
        // OPERATIONS-PANEL-NO-PROJECT-STAYS (W3-UX-A ruling): the panel of every row lists every project's rows, so its
        // subtitle says so at all times, and a project's panel keeps its project's name.
        XCTAssertEqual(OperationsPanelController(scope: .allProjects).window?.subtitle, "All projects")
        XCTAssertEqual(sharedPanel.window?.subtitle, "All projects", "The one panel of every row says it lists every project")
    }

    /// GH37-PANEL-SCOPE. A row of project B, inserted, updated and finished while A's panel is shown, moves no row of A's
    /// panel and keeps its selection.
    func testAnotherProjectsRowLeavesThePanelsRowCountAndSelection() async throws {
        let shared = OperationCenter.shared
        let urlA = URL(fileURLWithPath: "/tmp/gh37-panel/A.lungfish")
        let urlB = URL(fileURLWithPath: "/tmp/gh37-panel/B.lungfish")
        let idA = shared.begin(title: "GH37 row of project A", detail: "", operationType: .download, cliCommand: nil,
                               routeContext: OperationRouteContext(projectURL: urlA, windowStateScopeID: nil)).rowID
        shared.complete(id: idA, detail: "done", finishedAt: Date())
        defer { shared.clearItem(id: idA) }

        let controller = OperationsPanelController(scope: OperationsPanelScope(projectURL: urlA))
        let panel = try XCTUnwrap(controller.window?.contentViewController as? OperationsPanelViewController)
        let table = try XCTUnwrap(gh37OperationsTable(in: panel.view))
        let rowA = try XCTUnwrap(try gh37PanelRowIDs(panel).firstIndex(of: idA))
        table.selectRowIndexes(IndexSet(integer: rowA), byExtendingSelection: false)
        let rowCount = table.numberOfRows

        let idB = shared.begin(title: "GH37 row of project B", detail: "", operationType: .download, cliCommand: nil,
                               routeContext: OperationRouteContext(projectURL: urlB, windowStateScopeID: nil)).rowID
        defer { shared.clearItem(id: idB) }
        await drainMainQueue()
        XCTAssertEqual(table.numberOfRows, rowCount, "Inserting B's row leaves A's row count")
        XCTAssertEqual(table.selectedRow, rowA, "Inserting B's row leaves A's selection")
        XCTAssertEqual(panel.selectedItem?.id, idA)

        _ = shared.update(id: idB, progress: 0.5, detail: "halfway")
        shared.complete(id: idB, detail: "done", finishedAt: Date())
        await drainMainQueue()
        XCTAssertEqual(table.numberOfRows, rowCount, "Updating and finishing B's row leaves A's row count")
        XCTAssertEqual(panel.selectedItem?.id, idA, "Updating and finishing B's row leaves A's selection")
        XCTAssertFalse(try gh37PanelRowIDs(panel).contains(idB))
    }

    private func clearCompletedButton(in controller: OperationsPanelController) throws -> NSButton {
        func find(_ view: NSView) -> NSButton? {
            if let button = view as? NSButton, button.accessibilityIdentifier() == "operations-clear-completed-button" {
                return button
            }
            return view.subviews.lazy.compactMap(find).first
        }
        return try XCTUnwrap(find(try XCTUnwrap(controller.window?.contentView)))
    }

    /// GH37-PANEL-CLEAR. Clear Completed in A's panel clears A's finished row and the finished install row it lists, and
    /// leaves B's finished row.
    func testClearCompletedInAsPanelLeavesBsFinishedRow() throws {
        let shared = OperationCenter.shared
        let urlA = URL(fileURLWithPath: "/tmp/gh37-clear/A.lungfish")
        let urlB = URL(fileURLWithPath: "/tmp/gh37-clear/B.lungfish")
        let idA = shared.begin(title: "GH37 clear row of project A", detail: "", operationType: .download, cliCommand: nil,
                               routeContext: OperationRouteContext(projectURL: urlA, windowStateScopeID: nil)).rowID
        let idB = shared.begin(title: "GH37 clear row of project B", detail: "", operationType: .download, cliCommand: nil,
                               routeContext: OperationRouteContext(projectURL: urlB, windowStateScopeID: nil)).rowID
        let idInstall = shared.begin(title: "GH37 clear install row", detail: "", operationType: .download,
                                     cliCommand: nil).rowID
        for id in [idA, idB, idInstall] { shared.complete(id: id, detail: "done", finishedAt: Date()) }
        defer { for id in [idA, idB, idInstall] { shared.clearItem(id: id) } }

        let controller = OperationsPanelController(scope: OperationsPanelScope(projectURL: urlA))
        try clearCompletedButton(in: controller).performClick(nil)

        let kept = Set(shared.items.map(\.id))
        XCTAssertTrue(kept.contains(idB), "Clear Completed in A's panel leaves B's finished row")
        XCTAssertFalse(kept.contains(idA), "Clear Completed in A's panel clears A's finished row")
        XCTAssertFalse(kept.contains(idInstall), "Clear Completed in A's panel clears the finished install row it lists")
    }

    /// GH37-PANEL-CLEAR. Operations > Clear Completed Operations acts on the project window in front: it is on when that
    /// window's panel lists a finished row, and it clears only the rows that panel lists.
    func testClearCompletedOperationsMenuClearsOnlyTheFrontProjectWindowsRows() throws {
        _ = NSApplication.shared
        let delegate = makeAppDelegateWithTemporaryState()
        let root = try makeRoot()
        let windowB = try makeProjectWindow(named: "B", in: root, delegate: delegate)
        let windowA = try makeProjectWindow(named: "A", in: root, delegate: delegate)
        windowA.window?.makeKeyAndOrderFront(nil)
        delegate.mainWindowController = windowA
        let shared = OperationCenter.shared
        let idB = shared.begin(title: "GH37 menu clear row of project B", detail: "", operationType: .download,
                               cliCommand: nil, routeContext: delegate.currentOperationRouteContext(for: windowB)).rowID
        let idA = shared.begin(title: "GH37 menu clear row of project A", detail: "", operationType: .download,
                               cliCommand: nil, routeContext: delegate.currentOperationRouteContext(for: windowA)).rowID
        for id in [idA, idB] { shared.complete(id: id, detail: "done", finishedAt: Date()) }
        defer { for id in [idA, idB] { shared.clearItem(id: id) } }

        let menuItem = NSMenuItem(title: "Clear Completed Operations",
                                  action: #selector(AppDelegate.clearCompletedOperations(_:)), keyEquivalent: "")
        XCTAssertTrue(delegate.validateMenuItem(menuItem), "A's window lists a finished row, so the item is on")
        delegate.clearCompletedOperations(menuItem)

        let kept = Set(shared.items.map(\.id))
        XCTAssertFalse(kept.contains(idA), "Clear Completed Operations from A's window clears A's finished row")
        XCTAssertTrue(kept.contains(idB), "Clear Completed Operations from A's window leaves B's finished row")
    }
}
