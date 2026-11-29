// FASTQDrawerQuitSheetHostTests.swift - The window that holds the FASTQ drawer's Quit sheet
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W1-4 of backlog-zero 2026-11-29, row FASTQ-DRAWER-QUIT-SHEET-HOST-UNTESTED. The Quit tests answer the drawer's
// Quit sheet through `FASTQDrawerEditQuitConfirmation.testingSheetAnswer`, which answers before the host is asked for,
// so no test reached `windowForFASTQDrawerQuitSheet`. These tests call it. The real sheet stays a walk row.

import AppKit
import XCTest
@testable import LungfishApp
import LungfishTestSupport

@MainActor
final class FASTQDrawerQuitSheetHostTests: XCTestCase {
    /// A window that says it is in the Dock until it is asked to come back, so the test needs no Dock animation.
    private final class DockedWindow: NSWindow {
        private(set) var deminiaturizeCount = 0
        private var docked = true
        override var isMiniaturized: Bool { docked }
        override func deminiaturize(_ sender: Any?) {
            deminiaturizeCount += 1
            docked = false
        }
    }

    override func setUp() async throws {
        try await super.setUp()
        // A project window's split view writes these keys of the host's own defaults, which have no seam.
        restoreHostDefaultsAfterTest(keys: [
            MainSplitViewController.sidebarCollapsedDefaultsKey, MainSplitViewController.inspectorCollapsedDefaultsKey,
            MainSplitViewController.sidebarWidthDefaultsKey, MainSplitViewController.inspectorWidthDefaultsKey,
            "com.lungfish.splitview.autosave.v2.migrated",
        ])
    }

    private func edit(in window: NSWindow?) -> UnkeptFASTQDrawerEdit {
        UnkeptFASTQDrawerEdit(
            datasetURL: URL(fileURLWithPath: "/nonexistent/W1-4/reads.fastq"),
            reason: "You don\u{2019}t have permission to save the file.",
            window: window
        )
    }

    /// The project window that holds the drawer is in the Dock. The sheet goes on that window, brought back and in
    /// front, and not the delegate's own project window.
    func testTheWindowThatHoldsTheDrawerComesBackFromTheDockToHoldTheSheet() throws {
        let delegate = makeAppDelegateWithTemporaryState()
        let window = DockedWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        addTeardownBlock { @MainActor in window.orderOut(nil) }
        XCTAssertTrue(window.isMiniaturized, "Precondition: the window is not in the Dock")
        // The delegate has its own project window, so the host is a choice between two windows. Without it the genotype
        // Quit sheet's fallback also finds the window in the Dock, and this test could not tell the two apart.
        let mainController = MainWindowController()
        let mainWindow = try XCTUnwrap(mainController.window, "the delegate's project window did not load")
        mainWindow.setFrameAutosaveName("")
        mainWindow.animationBehavior = .none
        delegate.mainWindowController = mainController
        addTeardownBlock { @MainActor in mainController.close() }
        XCTAssertFalse(mainWindow.isVisible, "Precondition: the delegate's project window is already in view")

        let host = delegate.windowForFASTQDrawerQuitSheet([edit(in: window)])

        XCTAssertTrue(host === window, "the sheet did not go on the window that holds the drawer (got \(String(describing: host)))")
        XCTAssertEqual(window.deminiaturizeCount, 1, "the window that holds the drawer was not brought back from the Dock")
        XCTAssertFalse(window.isMiniaturized, "the window that holds the drawer stayed in the Dock")
        XCTAssertTrue(window.isVisible, "the window that holds the drawer was not ordered in")
        XCTAssertFalse(mainWindow.isVisible, "the delegate's project window was brought forward in place of the drawer's window")
    }

    /// The edit's window has gone. The sheet then goes where the genotype Quit sheet goes, the project window in front.
    func testWithTheEditsWindowGoneTheSheetGoesWhereTheGenotypeQuitSheetGoes() throws {
        let delegate = makeAppDelegateWithTemporaryState()
        let controller = MainWindowController()
        let projectWindow = try XCTUnwrap(controller.window, "the project window did not load")
        projectWindow.setFrameAutosaveName("")
        projectWindow.animationBehavior = .none
        delegate.mainWindowController = controller
        addTeardownBlock { @MainActor in controller.close() }
        XCTAssertFalse(projectWindow.isVisible, "Precondition: the project window is already in view")

        let host = delegate.windowForFASTQDrawerQuitSheet([edit(in: nil)])

        XCTAssertTrue(host === projectWindow,
                      "with the edit's window gone, the sheet did not go on the project window (got \(String(describing: host)))")
        XCTAssertTrue(projectWindow.isVisible, "the project window was not ordered in to hold the sheet")
        XCTAssertTrue(host === delegate.windowForGenotypeQuitSheet(), "the sheet's window is not the genotype Quit sheet's")
    }
}
