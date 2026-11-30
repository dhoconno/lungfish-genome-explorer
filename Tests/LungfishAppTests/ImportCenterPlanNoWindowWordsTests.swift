// ImportCenterPlanNoWindowWordsTests.swift - A plan card with no window says to open a window, not a project (lane W4-1, IMPORT-CENTER-PLAN-NO-WINDOW-WORDS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The two plan cards open their sheet on a window of the app and need no project, since a plan imports nothing. With no
// window the Import Center said "Open a writable project window before configuring this import.", which sent a person to open
// a project they do not need.

import AppKit
import XCTest
@testable import LungfishApp

@MainActor
final class ImportCenterPlanNoWindowWordsTests: XCTestCase {
    func testAPlanCardWithNoWindowSaysToOpenAWindowAndNotAProject() throws {
        _ = NSApplication.shared
        let delegate = makeAppDelegateWithTemporaryState()
        let previous = NSApp.delegate
        NSApp.delegate = delegate
        addTeardownBlock { @MainActor in NSApp.delegate = previous }
        XCTAssertNil(delegate.activeMainWindowController(), "this case needs an app with no window")
        let words = "Open a window of the app before planning."
        for id in ["rnaseq-bulk-plan", "rnaseq-tenx-plan"] {
            let model = ImportCenterViewModel()
            let card = try XCTUnwrap(model.allCards.first { $0.id == id }, id)
            model.performImport(for: card)
            XCTAssertEqual(model.dispatchMessage, words, "\(id) gives the plan's words")
            XCTAssertEqual(model.lastDispatchOutcome, ImportDispatchOutcome.rejected(words), "\(id) is rejected with the plan's words")
        }
    }
}
