// OperationsPanelProjectSwitchTests.swift - OPERATIONS-PANEL-KEEPS-OLD-PROJECT: a window that opens another project
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
import LungfishCore
@testable import LungfishApp
import LungfishKit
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
}
