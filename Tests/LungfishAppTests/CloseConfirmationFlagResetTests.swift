// CloseConfirmationFlagResetTests.swift - One Cancel Operations and Close covers the one close it retries
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane CCF, row CLOSE-CONFIRM-FLAG-NEVER-RESET (backlog-zero 2026-11-29, S3). Choosing Cancel Operations and Close on
// the running-operations sheet sets a flag, so the close that choice retries does not show the sheet a second time.
// Nothing took the flag down again. When the retried close did not go on, for instance because the person cancelled the
// manual haplotype prompt, the next close of that window skipped the sheet and went on over a run that had started
// since. Quit had the same fault and was fixed as QUIT-CONFIRM-FLAG-NEVER-RESET (lane F2).

import AppKit
import XCTest
@testable import LungfishApp
import LungfishKit
import LungfishKitTestSupport
import LungfishTestSupport

@MainActor
final class CloseConfirmationFlagResetTests: XCTestCase {
    /// A row an earlier test left running would open the sheet this class looks for, so fail at once and name the rows
    /// (the guard of `GenotypeManualHaplotypeTransitionTests`).
    override func setUp() async throws {
        try await super.setUp()
        try OperationCenter.shared.requireNoActiveOperationsForTest()
        try requireNoPendingAnnotationEditsForTest()
        OperationCenter.useTemporaryFailureReportsForTesting()
    }

    /// The person chose Cancel Operations and Close. The close that choice retries is the one the confirmation covers,
    /// so it goes on without the sheet, and it uses the confirmation up.
    func testTheCloseThatAConfirmationRetriesUsesUpTheConfirmation() throws {
        let (controller, window) = try closableWindow()
        defer { withExtendedLifetime(controller) {} }
        controller.hasConfirmedCloseWithRunningOperations = true

        XCTAssertTrue(controller.windowShouldClose(window), "the close the person confirmed was held")
        XCTAssertFalse(controller.hasConfirmedCloseWithRunningOperations,
                       "the confirmation outlived the close it covered, so the next close of this window skips the running-operations sheet")
    }

    /// What the person meets. The retried close did not go on, so the window is still open, and a run starts. The next
    /// close must ask about that run and not go on over it. `windowShouldClose` is called directly, so the window stays,
    /// and the second call stands for the person's next close request.
    func testTheNextCloseAsksAboutARunThatStartedAfterAConfirmedClose() async throws {
        let (controller, window) = try closableWindow()
        defer { withExtendedLifetime(controller) {} }
        controller.hasConfirmedCloseWithRunningOperations = true
        XCTAssertTrue(controller.windowShouldClose(window), "Precondition: the close the person confirmed was held")

        let run = OperationCenter.shared.begin(
            title: "CCF run that started after the confirmation", detail: "running", operationType: .download, cliCommand: nil
        ).rowID
        defer { OperationCenter.shared.fail(id: run, detail: "test cleanup", errorMessage: "test cleanup") }

        guard !controller.windowShouldClose(window) else {
            XCTFail("the next close went on over a run that started after the confirmation, with no question")
            return
        }
        let asked = await waitUntil(budget: WaitBudget.standard) { window.attachedSheet != nil }
        XCTAssertTrue(asked, "the next close did not show the running-operations sheet")
        // Don't Close, so no sheet stays up.
        if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .alertSecondButtonReturn) }
    }

    // MARK: - Fixture

    /// A project window of its own controller, with no project, no drawer edit and no manual haplotype draft, so the
    /// running-operations check is the only thing that can hold its close. Its frame and toolbar are not saved.
    private func closableWindow() throws -> (MainWindowController, NSWindow) {
        let controller = MainWindowController()
        let window = try XCTUnwrap(controller.window, "the project window is gone")
        window.setFrameAutosaveName("")
        window.toolbar?.autosavesConfiguration = false
        window.animationBehavior = .none
        window.isReleasedWhenClosed = false
        // The running-operations sheet makes the window visible and key. Ordered out in the teardown, it leaves no
        // visible key window behind for the test state observer to report.
        addTeardownBlock { @MainActor in window.orderOut(nil) }
        return (controller, window)
    }
}
