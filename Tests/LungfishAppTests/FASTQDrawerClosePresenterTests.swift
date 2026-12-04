// FASTQDrawerClosePresenterTests.swift - The close sheet's own presenter shows its sheet and closes only after OK
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero wave 2, lane X13-4, row FASTQ-DRAWER-CLOSE-PRESENTER-UNTESTED (tsv:157). The tests of the close route replace
// `ViewerViewController.presentUnkeptFASTQDrawerEditBeforeClose` or watch it from inside a whole project window
// (`FASTQDrawerKeepsEditOnQuitTests` replaces it and calls the recorded close by hand). Here the presenter itself runs,
// alone on a plain window. A presenter whose end handler dropped the close would leave the project window open after OK with
// the edit already marked kept (`MainWindowController+FASTQDrawerKeep.swift`).

import AppKit
import XCTest
import LungfishTestSupport
@testable import LungfishApp

@MainActor
final class FASTQDrawerClosePresenterTests: XCTestCase {
    /// The presenter puts the alert's sheet on the window and does not run the close. The close runs after the person has
    /// pressed OK, once, and the order is read from one list so a close that comes early or never fails the same line.
    func testThePresenterShowsItsSheetOnTheWindowAndRunsTheCloseOnlyAfterOK() async throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 320), styleMask: [.titled, .closable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.makeKeyAndOrderFront(nil)
        addTeardownBlock { @MainActor in
            while let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.close()
        }
        let alert = NSAlert()
        alert.messageText = "The FASTQ drawer's edits for X13-4 were not saved."
        alert.addButton(withTitle: "OK")
        var events: [String] = []

        ViewerViewController.presentUnkeptFASTQDrawerEditBeforeClose(alert, window) { events.append("close") }
        events.append(window.attachedSheet === alert.window ? "sheet on the window" : "no sheet on the window")
        events.append("OK pressed")
        alert.buttons[0].performClick(nil)
        _ = await waitUntil(budget: WaitBudget.standard) { events.contains("close") }

        XCTAssertEqual(events, ["sheet on the window", "OK pressed", "close"],
                       "the presenter did not show its sheet and then run the close after OK")
    }
}
