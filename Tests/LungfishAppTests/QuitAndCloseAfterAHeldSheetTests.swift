// QuitAndCloseAfterAHeldSheetTests.swift - Quit and window close after a sheet that did not let them go on
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Probe lane PROBE-S of backlog-zero 2026-11-29, row CSA-CLOSE-KEPT-BEFORE-CLOSE-THAT-DOES-NOT-GO-ON (ruling UX-CSA-R17
// item 1). The test states what the app should do, so it is red at base 1081e2316. The fix lane reuses it. Fix lane F2
// adds the Quit that skipped the running-operations sheet after a Quit that did not go on
// (QUIT-CONFIRM-FLAG-NEVER-RESET).

import AppKit
import CoreServices
import XCTest
@testable import LungfishApp
@testable import LungfishGenotypeUI
@testable import LungfishIO
import LungfishKit
import LungfishKitTestSupport
import LungfishTestSupport

@MainActor
final class QuitAndCloseAfterAHeldSheetTests: XCTestCase {
    private var root: URL!
    /// The folders and sidecars the test made read-only, made writable again before the test folder goes.
    private var unwritable: [(folder: URL, sidecar: URL)] = []

    private struct Scene {
        let delegate: AppDelegate
        let window: NSWindow
        let viewer: ViewerViewController
    }

    override func setUp() async throws {
        try await super.setUp()
        try requireNoPendingAnnotationEditsForTest()
        OperationCenter.useTemporaryFailureReportsForTesting()
        root = try TestTempDirectory.make(prefix: "quit-close-after-held-sheet")
    }

    override func tearDown() async throws {
        for held in unwritable {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: held.folder.path)
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: held.sidecar.path)
        }
        unwritable = []
        if let root { TestTempDirectory.cleanup(root) }
        root = nil
        try await super.tearDown()
    }

    /// UX-CSA-R17 item 1 names the S1 condition: "an edit stays drawn in the drawer marked kept while Quit goes on with
    /// no question". The person presses the close button over a drawer edit that cannot be saved and presses OK on the
    /// close sheet. A run of this project holds the close, and the person answers Don't Close. The window and the drawer
    /// stay. Quit must still ask about the edit.
    func testQuitStillAsksAboutTheDrawerEditAfterACloseThatARunningOperationHeld() async throws {
        try await assertQuitStillAsksAfterAHeldClose(offScreenAtOK: false)
    }

    /// Lane F2's review (Codex): a window that is not on screen when OK runs, ordered out or in a hidden app, has not
    /// closed. When a run holds its close, the edit still waits, and Quit must still ask about it.
    func testQuitStillAsksAfterAHeldCloseOfAWindowThatWasOffScreenAtOK() async throws {
        try await assertQuitStillAsksAfterAHeldClose(offScreenAtOK: true)
    }

    /// Lane F2's review (Codex): the close sheet's mark is up from the moment the sheet goes up, so it cannot tell the
    /// close that OK retries from any other. A close request while the sheet still waits for OK must not go on.
    func testACloseRequestWhileTheCloseSheetWaitsForOKDoesNotGoOn() async throws {
        let scene = try await sceneWithAnEditThatCannotBeSaved()
        var closeSheets = 0
        let present = ViewerViewController.presentUnkeptFASTQDrawerEditBeforeClose
        ViewerViewController.presentUnkeptFASTQDrawerEditBeforeClose = { _, _, _ in closeSheets += 1 }
        defer { ViewerViewController.presentUnkeptFASTQDrawerEditBeforeClose = present }
        scene.window.performClose(nil)
        XCTAssertEqual(closeSheets, 1, "Precondition: the close showed the drawer's close sheet")
        XCTAssertTrue(scene.viewer.fastqDrawerEditReportedByCloseSheet, "Precondition: the close sheet's mark is up")

        let mayClose = scene.window.delegate?.windowShouldClose?(scene.window)
        XCTAssertEqual(mayClose, false, "a close request went on over the edit while the close sheet waited for OK")
        XCTAssertTrue(scene.window.isVisible, "the window closed before OK")
        // Round 3 (Codex): the close request waits for the sheet already up, and no second sheet queues behind it.
        XCTAssertEqual(closeSheets, 1, "a second close sheet queued behind the one still waiting for OK")
    }

    private func assertQuitStillAsksAfterAHeldClose(offScreenAtOK: Bool) async throws {
        let scene = try await sceneWithAnEditThatCannotBeSaved()
        let operationID = OperationCenter.shared.begin(
            title: "PROBE-S running op", detail: "running", operationType: .download, cliCommand: nil
        ).rowID
        defer { OperationCenter.shared.fail(id: operationID, detail: "test cleanup", errorMessage: "test cleanup") }

        var closeSheets: [(alert: NSAlert, close: @MainActor () -> Void)] = []
        let present = ViewerViewController.presentUnkeptFASTQDrawerEditBeforeClose
        ViewerViewController.presentUnkeptFASTQDrawerEditBeforeClose = { alert, _, close in closeSheets.append((alert, close)) }
        defer { ViewerViewController.presentUnkeptFASTQDrawerEditBeforeClose = present }

        scene.window.performClose(nil)
        XCTAssertEqual(closeSheets.count, 1, "Precondition: the close showed the drawer's close sheet")
        // OK on the close sheet, with the window off screen for the second case.
        if offScreenAtOK { scene.window.orderOut(nil) }
        closeSheets.first?.close()
        if offScreenAtOK { scene.window.makeKeyAndOrderFront(nil) }
        let held = await waitUntil(budget: WaitBudget.standard) { scene.window.attachedSheet != nil }
        XCTAssertTrue(held, "Precondition: the running operation's sheet did not hold the close (off screen \(offScreenAtOK))")
        if let sheet = scene.window.attachedSheet {
            // Don't Close.
            scene.window.endSheet(sheet, returnCode: .alertSecondButtonReturn)
        }
        _ = await waitUntil(budget: WaitBudget.standard) { scene.window.attachedSheet == nil }
        XCTAssertTrue(scene.window.isVisible, "Precondition: the close went on")
        XCTAssertNotNil(scene.viewer.fastqMetadataDrawerView, "Precondition: the drawer is gone")
        OperationCenter.shared.fail(id: operationID, detail: "finished", errorMessage: "finished")

        var asked: [[UnkeptFASTQDrawerEdit]] = []
        FASTQDrawerEditQuitConfirmation.testingSheetAnswer = { _, unkept in asked.append(unkept); return false }
        defer { FASTQDrawerEditQuitConfirmation.testingSheetAnswer = nil }
        var replies: [Bool] = []
        let immediate = scene.delegate.testingApplicationShouldTerminate { replies.append($0) }
        if immediate == .terminateLater { _ = await waitUntil(budget: WaitBudget.standard) { !replies.isEmpty } }
        XCTAssertEqual(asked.count, 1,
                       "the drawer still shows the edit, which is marked kept (hasWaitingEdit "
                           + "\(scene.viewer.fastqMetadataDrawerView?.hasWaitingEdit == true)), and Quit asked nothing "
                           + "(reply \(immediate == .terminateNow ? "terminateNow" : "\(replies)"))")
    }

    /// QUIT-CONFIRM-FLAG-NEVER-RESET (lane F2). The person quits while a run goes on and chooses Cancel Operations and
    /// Quit, then Don't Quit on the drawer's Quit sheet that follows, so the app stays. At the next Quit, a run that is
    /// going must be asked about again, not ended with no question.
    func testQuitAsksAboutRunningOperationsAgainAfterAQuitThatDidNotGoOn() async throws {
        let scene = try await sceneWithAnEditThatCannotBeSaved()
        let first = OperationCenter.shared.begin(
            title: "F2 first run", detail: "running", operationType: .download, cliCommand: nil
        ).rowID
        defer { OperationCenter.shared.fail(id: first, detail: "test cleanup", errorMessage: "test cleanup") }
        var operationsAsked: [[String]] = []
        // Cancel Operations and Quit on the first running-operations sheet, and Don't Quit on any later one.
        scene.delegate.testingQuitWithRunningOperationsAnswer = { operations in
            operationsAsked.append(operations.map(\.title))
            return operationsAsked.count == 1
        }
        var drawerAsked = 0
        FASTQDrawerEditQuitConfirmation.testingSheetAnswer = { _, _ in drawerAsked += 1; return false }
        defer { FASTQDrawerEditQuitConfirmation.testingSheetAnswer = nil }

        var replies: [Bool] = []
        XCTAssertEqual(scene.delegate.testingApplicationShouldTerminate { replies.append($0) }, .terminateLater)
        _ = await waitUntil(budget: WaitBudget.standard) { !replies.isEmpty }
        XCTAssertEqual(operationsAsked.count, 1, "Precondition: the first Quit did not ask about the running run")
        XCTAssertEqual(drawerAsked, 1, "Precondition: the first Quit did not show the drawer's Quit sheet")
        XCTAssertEqual(replies, [false], "Precondition: Don't Quit on the drawer's Quit sheet did not keep the app")

        let second = OperationCenter.shared.begin(
            title: "F2 second run", detail: "running", operationType: .download, cliCommand: nil
        ).rowID
        defer { OperationCenter.shared.fail(id: second, detail: "test cleanup", errorMessage: "test cleanup") }
        replies = []
        XCTAssertEqual(scene.delegate.testingApplicationShouldTerminate { replies.append($0) }, .terminateLater)
        _ = await waitUntil(budget: WaitBudget.standard) { !replies.isEmpty }
        XCTAssertEqual(operationsAsked.count, 2,
                       "the second Quit skipped the running-operations sheet, so Quit would end the run with no question "
                           + "(drawer sheet asked \(drawerAsked) times, replies \(replies))")
        XCTAssertTrue(operationsAsked.last?.contains("F2 second run") == true, "\(operationsAsked)")
        XCTAssertEqual(replies, [false], "Don't Quit on the running-operations sheet did not keep the app")
    }

    /// Lane F2 finding 5. While a `.terminateLater` reply waits, AppKit ends the app on a second Quit and never asks the
    /// delegate (`build/lane/terminate_second.log`). So a Quit that must ask is cancelled with AppKit and asked about
    /// after the delegate returns, a second Quit while it asks is cancelled too, and Don't Quit keeps the app. Only
    /// Don't Quit is answered here, since this Quit's sender is the test process's own NSApplication.
    func testAQuitThatMustAskLeavesNoAppKitWaitSoASecondQuitIsCancelled() async throws {
        let scene = try await sceneWithAnEditThatCannotBeSaved()
        var asked = 0
        var answer: CheckedContinuation<Bool, Never>?
        func answerTheSheet(_ quit: Bool) { answer?.resume(returning: quit); answer = nil }
        FASTQDrawerEditQuitConfirmation.testingSheetAnswer = { _, _ in
            asked += 1
            return await withCheckedContinuation { answer = $0 }
        }
        defer { FASTQDrawerEditQuitConfirmation.testingSheetAnswer = nil }
        defer { answerTheSheet(false) }

        XCTAssertEqual(scene.delegate.applicationShouldTerminate(NSApplication.shared), .terminateCancel,
                       "a Quit that must ask left AppKit waiting, so a second Quit would end the app without asking")
        _ = await waitUntil(budget: WaitBudget.standard) { answer != nil }
        XCTAssertEqual(asked, 1, "Precondition: the Quit did not show the drawer's Quit sheet")
        XCTAssertEqual(scene.delegate.applicationShouldTerminate(NSApplication.shared), .terminateCancel,
                       "a second Quit while the first one asks was not cancelled")
        XCTAssertEqual(asked, 1, "the second Quit asked again while the first sheet waited")

        answerTheSheet(false)  // Don't Quit
        FASTQDrawerEditQuitConfirmation.testingSheetAnswer = { _, _ in asked += 1; return false }
        let ended = await scene.delegate.testingWaitForManualHaplotypeTermination(timeout: WaitBudget.standard.duration)
        XCTAssertTrue(ended, "Precondition: the first Quit's sheets did not end")
        XCTAssertEqual(scene.delegate.applicationShouldTerminate(NSApplication.shared), .terminateCancel)
        _ = await waitUntil(budget: WaitBudget.standard) { asked == 2 }
        XCTAssertEqual(asked, 2, "after Don't Quit, the next Quit did not ask again")
    }

    /// Lane F2 finding 5, the Quit answer. A second Quit comes while the first one asks, then the person answers Quit
    /// Anyway. One fresh Quit follows, and it goes on at once with no sheet. The fresh Quit is what AppKit's
    /// `terminate:` would do: it calls the gate again, so this test needs no real terminate.
    func testTheQuitAnswerAfterASecondQuitSendsOneFreshQuitThatGoesOn() async throws {
        let scene = try await sceneWithAnEditThatCannotBeSaved()
        var asked = 0
        var answer: CheckedContinuation<Bool, Never>?
        func answerTheSheet(_ quit: Bool) { answer?.resume(returning: quit); answer = nil }
        FASTQDrawerEditQuitConfirmation.testingSheetAnswer = { _, _ in
            asked += 1
            return await withCheckedContinuation { answer = $0 }
        }
        defer { FASTQDrawerEditQuitConfirmation.testingSheetAnswer = nil }
        defer { answerTheSheet(false) }
        let delegate = scene.delegate
        var freshQuits: [NSApplication.TerminateReply] = []
        func quit() -> NSApplication.TerminateReply { delegate.applicationShouldTerminate(freshQuit: { freshQuits.append(quit()) }) }

        XCTAssertEqual(quit(), .terminateCancel, "the Quit that must ask left AppKit waiting")
        _ = await waitUntil(budget: WaitBudget.standard) { answer != nil }
        XCTAssertEqual(quit(), .terminateCancel, "a second Quit while the first one asks was not cancelled")
        answerTheSheet(true)  // Quit Anyway
        _ = await waitUntil(budget: WaitBudget.standard) { !freshQuits.isEmpty }
        XCTAssertEqual(freshQuits, [.terminateNow], "Quit Anyway did not send one fresh Quit that goes on at once")
        XCTAssertEqual(asked, 1, "the drawer's Quit sheet was asked more than once")
    }

    /// Lane F2 round 4 (Codex): the one-use pass is set just before the fresh Quit. When that Quit never reaches the
    /// gate, as when its sender has gone, the pass must not stay armed: a later Quit with a run going must still ask.
    func testTheOneUsePassEndsWithItsFreshQuitEvenWhenThatQuitNeverArrives() async throws {
        let scene = try await sceneWithAnEditThatCannotBeSaved()
        FASTQDrawerEditQuitConfirmation.testingSheetAnswer = { _, _ in true }  // Quit Anyway
        defer { FASTQDrawerEditQuitConfirmation.testingSheetAnswer = nil }
        var operationsAsked = 0
        scene.delegate.testingQuitWithRunningOperationsAnswer = { _ in operationsAsked += 1; return false }
        var freshQuits = 0
        XCTAssertEqual(scene.delegate.applicationShouldTerminate(freshQuit: { freshQuits += 1 }), .terminateCancel)
        _ = await waitUntil(budget: WaitBudget.standard) { freshQuits == 1 }
        XCTAssertEqual(freshQuits, 1, "Precondition: Quit Anyway did not send its fresh Quit")

        let run = OperationCenter.shared.begin(
            title: "F2 later run", detail: "running", operationType: .download, cliCommand: nil
        ).rowID
        defer { OperationCenter.shared.fail(id: run, detail: "test cleanup", errorMessage: "test cleanup") }
        XCTAssertEqual(scene.delegate.applicationShouldTerminate(freshQuit: { freshQuits += 1 }), .terminateCancel,
                       "a later Quit went on at once on the pass of a fresh Quit that never arrived, and ended the run")
        _ = await waitUntil(budget: WaitBudget.standard) { operationsAsked == 1 }
        XCTAssertEqual(operationsAsked, 1, "the later Quit did not ask about the running run")
    }

    /// QUIT-NO-WINDOW-CANCELS-OPERATIONS (lane W11-6, ruling UX-a). No run is cancelled until every Quit sheet has
    /// answered. The person chooses Cancel Operations and Quit, then Don't Quit on the drawer's Quit sheet, so the app
    /// stays, and the run must still be going.
    func testDontQuitAfterCancelOperationsAndQuitLeavesTheRunGoing() async throws {
        let scene = try await sceneWithAnEditThatCannotBeSaved()
        let run = OperationCenter.shared.begin(
            title: "W11-6 run", detail: "running", operationType: .download, cliCommand: nil, onCancel: {}
        ).rowID
        defer { OperationCenter.shared.fail(id: run, detail: "test cleanup", errorMessage: "test cleanup") }
        scene.delegate.testingQuitWithRunningOperationsAnswer = { _ in true }  // Cancel Operations and Quit
        var drawerAsked = 0
        FASTQDrawerEditQuitConfirmation.testingSheetAnswer = { _, _ in drawerAsked += 1; return false }  // Don't Quit
        defer { FASTQDrawerEditQuitConfirmation.testingSheetAnswer = nil }

        var replies: [Bool] = []
        XCTAssertEqual(scene.delegate.testingApplicationShouldTerminate { replies.append($0) }, .terminateLater)
        _ = await waitUntil(budget: WaitBudget.standard) { !replies.isEmpty }
        XCTAssertEqual(drawerAsked, 1, "Precondition: the Quit did not show the drawer's Quit sheet")
        XCTAssertEqual(replies, [false], "Precondition: Don't Quit on the drawer's Quit sheet did not keep the app")
        let state = OperationCenter.shared.items.first { $0.id == run }?.state
        XCTAssertEqual(state, .running, "Don't Quit kept the app, but the run was already cancelled (state \(String(describing: state)))")
    }

    /// The control for the test above: Quit Anyway on the drawer's Quit sheet lets the Quit go on, and the run is
    /// cancelled before the reply that ends the app.
    func testQuitAnywayAfterCancelOperationsAndQuitCancelsTheRunBeforeTheReply() async throws {
        let scene = try await sceneWithAnEditThatCannotBeSaved()
        let run = OperationCenter.shared.begin(
            title: "W11-6 run", detail: "running", operationType: .download, cliCommand: nil, onCancel: {}
        ).rowID
        defer { OperationCenter.shared.fail(id: run, detail: "test cleanup", errorMessage: "test cleanup") }
        scene.delegate.testingQuitWithRunningOperationsAnswer = { _ in true }  // Cancel Operations and Quit
        FASTQDrawerEditQuitConfirmation.testingSheetAnswer = { _, _ in true }  // Quit Anyway
        defer { FASTQDrawerEditQuitConfirmation.testingSheetAnswer = nil }

        var replies: [Bool] = []
        var stateAtReply: OperationCenter.Item.State?
        XCTAssertEqual(scene.delegate.testingApplicationShouldTerminate { allowed in
            replies.append(allowed)
            stateAtReply = OperationCenter.shared.items.first { $0.id == run }?.state
        }, .terminateLater)
        _ = await waitUntil(budget: WaitBudget.standard) { !replies.isEmpty }
        XCTAssertEqual(replies, [true], "Quit Anyway did not let the Quit go on")
        XCTAssertNotEqual(stateAtReply, .running, "the Quit went on with the run not cancelled")
    }

    // MARK: - A run that starts while a Quit's edit sheet waits (lane X7-5, QUIT-EDIT-SHEET-RUN-CANCELLED-UNASKED)

    /// No run is going when the person quits, so no sheet asks about one. A run starts while the drawer's Quit sheet
    /// waits, and the person chooses Quit Anyway. The fresh Quit that follows must ask about that run, and Don't Quit
    /// there keeps the app and the run. At the base the fresh Quit went on at once, and Quit ended the run unasked.
    func testARunThatStartsWhileTheDrawerQuitSheetWaitsIsAskedAboutBeforeQuitEndsIt() async throws {
        let scene = try await sceneWithAnEditThatCannotBeSaved()
        var late: UUID?
        defer { if let late { OperationCenter.shared.fail(id: late, detail: "test cleanup", errorMessage: "test cleanup") } }
        FASTQDrawerEditQuitConfirmation.testingSheetAnswer = { _, _ in
            late = OperationCenter.shared.begin(
                title: "X7-5 late run", detail: "running", operationType: .download, cliCommand: nil, onCancel: {}
            ).rowID
            return true  // Quit Anyway
        }
        defer { FASTQDrawerEditQuitConfirmation.testingSheetAnswer = nil }
        var asked: [[String]] = []
        scene.delegate.testingQuitWithRunningOperationsAnswer = { operations in
            asked.append(operations.map(\.title))
            return false  // Don't Quit
        }
        let delegate = scene.delegate
        var freshQuits: [NSApplication.TerminateReply] = []
        func quit() -> NSApplication.TerminateReply { delegate.applicationShouldTerminate(freshQuit: { freshQuits.append(quit()) }) }

        XCTAssertEqual(quit(), .terminateCancel, "Precondition: the Quit that must ask left AppKit waiting")
        _ = await waitUntil(budget: WaitBudget.standard) { !freshQuits.isEmpty }
        XCTAssertEqual(freshQuits, [.terminateCancel],
                       "the fresh Quit went on with a run going and asked nothing (raw replies \(freshQuits.map(\.rawValue)), 0 is cancel, 1 is go on)")
        if freshQuits == [.terminateCancel] { _ = await waitUntil(budget: WaitBudget.standard) { !asked.isEmpty } }
        XCTAssertEqual(asked.count, 1, "the run that started while the sheet waited was not asked about")
        XCTAssertTrue(asked.first?.contains("X7-5 late run") == true, "\(asked)")
        let state = OperationCenter.shared.items.first { $0.id == late }?.state
        XCTAssertEqual(state, .running, "Don't Quit kept the app, but the run was ended (state \(String(describing: state)))")
    }

    /// The same, for the Quit that began with a run going. The person chooses Cancel Operations and Quit for it, a
    /// second run starts while the drawer's Quit sheet waits, and the person chooses Quit Anyway. The reply ends only
    /// the runs the person was asked about, so the second run stays going for the fresh Quit to ask about.
    func testARunThatStartsAfterCancelOperationsAndQuitIsNotEndedByTheReply() async throws {
        let scene = try await sceneWithAnEditThatCannotBeSaved()
        let first = OperationCenter.shared.begin(
            title: "X7-5 first run", detail: "running", operationType: .download, cliCommand: nil, onCancel: {}
        ).rowID
        defer { OperationCenter.shared.fail(id: first, detail: "test cleanup", errorMessage: "test cleanup") }
        var late: UUID?
        defer { if let late { OperationCenter.shared.fail(id: late, detail: "test cleanup", errorMessage: "test cleanup") } }
        scene.delegate.testingQuitWithRunningOperationsAnswer = { _ in true }  // Cancel Operations and Quit
        FASTQDrawerEditQuitConfirmation.testingSheetAnswer = { _, _ in
            late = OperationCenter.shared.begin(
                title: "X7-5 late run", detail: "running", operationType: .download, cliCommand: nil, onCancel: {}
            ).rowID
            return true  // Quit Anyway
        }
        defer { FASTQDrawerEditQuitConfirmation.testingSheetAnswer = nil }

        var replies: [Bool] = []
        var lateAtReply: OperationCenter.Item.State?
        XCTAssertEqual(scene.delegate.testingApplicationShouldTerminate { allowed in
            replies.append(allowed)
            lateAtReply = OperationCenter.shared.items.first { $0.id == late }?.state
        }, .terminateLater)
        _ = await waitUntil(budget: WaitBudget.standard) { !replies.isEmpty }
        XCTAssertEqual(replies, [true], "Precondition: Quit Anyway did not let the Quit go on")
        XCTAssertEqual(lateAtReply, .running,
                       "the reply ended a run that started after the person's answer and was never asked about (state \(String(describing: lateAtReply)))")
    }

    /// X7-5 review B1. A run with no cancel stays running after Cancel Operations and Quit, so the fresh Quit must go on
    /// and not ask about it again, without end.
    func testCancelOperationsAndQuitWithARunThatHasNoCancelGoesOnAfterOneQuestion() async throws {
        let scene = try plainScene()
        let run = OperationCenter.shared.begin(
            title: "X7-5 run with no cancel", detail: "running", operationType: .download, cliCommand: nil
        ).rowID
        defer { OperationCenter.shared.fail(id: run, detail: "test cleanup", errorMessage: "test cleanup") }
        var asked = 0
        scene.delegate.testingQuitWithRunningOperationsAnswer = { _ in asked += 1; return true }  // Cancel Operations and Quit
        let delegate = scene.delegate
        var freshQuits: [NSApplication.TerminateReply] = []
        func quit() -> NSApplication.TerminateReply {
            delegate.applicationShouldTerminate(freshQuit: { freshQuits.append(freshQuits.count < 3 ? quit() : .terminateCancel) })
        }
        XCTAssertEqual(quit(), .terminateCancel, "Precondition: the Quit did not ask")
        _ = await waitUntil(budget: WaitBudget.standard) { !freshQuits.isEmpty }
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(freshQuits.map(\.rawValue), [NSApplication.TerminateReply.terminateNow.rawValue],
                       "the fresh Quit asked again about a run the person agreed to end (raw replies \(freshQuits.map(\.rawValue)))")
        XCTAssertEqual(asked, 1, "Cancel Operations and Quit was asked \(asked) times for one run with no cancel")
    }

    /// X7-5 review SF1. As above, a run starts while the drawer's Quit sheet waits and the person chooses Quit Anyway,
    /// but now the person agrees to Cancel Operations and Quit for that run. The fresh Quit asks about the run once,
    /// the next goes on with the drawer sheet not asked again, and the run is cancelled.
    func testARunThatStartsWhileTheDrawerQuitSheetWaitsIsCancelledWhenThePersonAgrees() async throws {
        let scene = try await sceneWithAnEditThatCannotBeSaved()
        var late: UUID?
        defer { if let late { OperationCenter.shared.fail(id: late, detail: "test cleanup", errorMessage: "test cleanup") } }
        var drawerSheets = 0
        FASTQDrawerEditQuitConfirmation.testingSheetAnswer = { _, _ in
            drawerSheets += 1
            if late == nil {
                late = OperationCenter.shared.begin(
                    title: "X7-5 late run", detail: "running", operationType: .download, cliCommand: nil, onCancel: {}
                ).rowID
            }
            return true  // Quit Anyway
        }
        defer { FASTQDrawerEditQuitConfirmation.testingSheetAnswer = nil }
        var asked = 0
        scene.delegate.testingQuitWithRunningOperationsAnswer = { _ in asked += 1; return true }  // Cancel Operations and Quit
        let delegate = scene.delegate
        var freshQuits: [NSApplication.TerminateReply] = []
        func quit() -> NSApplication.TerminateReply {
            delegate.applicationShouldTerminate(freshQuit: { freshQuits.append(freshQuits.count < 3 ? quit() : .terminateCancel) })
        }

        XCTAssertEqual(quit(), .terminateCancel, "Precondition: the Quit that must ask left AppKit waiting")
        _ = await waitUntil(budget: WaitBudget.standard) { freshQuits.count >= 2 }
        for _ in 0..<20 { await Task.yield() }
        let expected: [NSApplication.TerminateReply] = [.terminateCancel, .terminateNow]
        XCTAssertEqual(freshQuits.map(\.rawValue), expected.map(\.rawValue),
                       "one fresh Quit should ask and the next go on (raw replies \(freshQuits.map(\.rawValue)), 0 is cancel, 1 is go on)")
        XCTAssertEqual(drawerSheets, 1, "the drawer's Quit sheet was asked \(drawerSheets) times")
        XCTAssertEqual(asked, 1, "Cancel Operations and Quit was asked \(asked) times for the late run")
        let state = OperationCenter.shared.items.first { $0.id == late }?.state
        XCTAssertEqual(state, .cancelling, "the person agreed, but the late run was not cancelled (state \(String(describing: state)))")
    }

    // MARK: - A Quit while the close sheet is up (lane X7-5, FASTQ-DRAWER-QUIT-DURING-CLOSE-SHEET, a probe)

    /// Cmd-Q comes while the close route's sheet is up on the project window, so the drawer's Quit sheet queues behind
    /// it. OK on the close sheet closes the window. The Quit must still answer, since a Quit that never answers leaves
    /// `isAskingBeforeQuit` set and every later Quit cancelled with no words. The sheets are real, and the test presses
    /// the Quit sheet's Don't Quit if it comes up before the window goes.
    func testAQuitWhileTheCloseSheetIsUpStillAnswersWhenOKClosesTheWindow() async throws {
        let scene = try await sceneWithAnEditThatCannotBeSaved()
        scene.window.performClose(nil)  // the default presenter, a real sheet
        let closeSheetUp = await waitUntil(budget: WaitBudget.standard) { scene.window.attachedSheet != nil }
        let closeSheet = try XCTUnwrap(closeSheetUp ? scene.window.attachedSheet : nil, "Precondition: the close showed no sheet")

        var replies: [Bool] = []
        XCTAssertEqual(scene.delegate.testingApplicationShouldTerminate { replies.append($0) }, .terminateLater,
                       "Precondition: the Quit did not ask about the drawer's edit")
        for _ in 0..<5 { await Task.yield() }  // the Quit's sheet goes on the window, behind the close sheet
        XCTAssertTrue(replies.isEmpty, "Precondition: the Quit answered before the close sheet ended")
        scene.window.endSheet(closeSheet, returnCode: .alertFirstButtonReturn)  // OK, which closes the window

        // PROBE (X7-5 review B2): not reproduced. At 61ffb2e56 plus B1's fix, one sheet was pressed after OK, and the
        // window and that sheet were both on screen when it was pressed. Its Don't Quit gave the Quit's reply, so it was the
        // Quit's own sheet, one the person could see, and no Quit is left asking.
        var visibleWhenPressed: [Bool] = []
        let answered = await waitUntil(budget: WaitBudget.standard) {
            if let sheet = scene.window.attachedSheet {
                visibleWhenPressed.append(scene.window.isVisible && sheet.isVisible)
                scene.window.endSheet(sheet, returnCode: .alertSecondButtonReturn)  // Don't Quit
            }
            return !replies.isEmpty
        }
        XCTAssertTrue(answered, "the Quit never answered after OK on the close sheet (window visible \(scene.window.isVisible))")
        XCTAssertEqual(replies, [false], "the Quit's answer was not Don't Quit")
        XCTAssertEqual(visibleWhenPressed, [true],
                       "the Quit's sheet was not one the person could see when it was answered (pressed \(visibleWhenPressed))")
    }

    // MARK: - A Quit that stopped a log out (lane X7-5, QUIT-LOGOUT-SENTENCE-ON-FOUR-SHEETS)

    private static let logOutSentence = "Lungfish stopped the log out to ask this, so log out again after you answer."

    /// A quit event as loginwindow sends it, with the reason as AERegistry.h names it (`kAEQuitReason`), as a parameter
    /// or as an attribute.
    private static func quitEvent(_ reason: OSType, asAttribute: Bool = false) -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEQuitApplication), targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID)
        )
        let code = NSAppleEventDescriptor(enumCode: reason)
        if asAttribute {
            event.setAttribute(code, forKeyword: AEKeyword(kAEQuitReason))
        } else {
            event.setParam(code, forKeyword: AEKeyword(kAEQuitReason))
        }
        return event
    }

    func testTheStoppedSentenceNamesTheLogOutTheRestartAndTheShutdownAndNothingElse() {
        XCTAssertEqual(AppDelegate.quitStoppedSentence(for: Self.quitEvent(kAEReallyLogOut)), Self.logOutSentence)
        XCTAssertEqual(AppDelegate.quitStoppedSentence(for: Self.quitEvent(kAERestart, asAttribute: true)),
                       "Lungfish stopped the restart to ask this, so restart again after you answer.")
        XCTAssertEqual(AppDelegate.quitStoppedSentence(for: Self.quitEvent(kAEShutDown)),
                       "Lungfish stopped the shutdown to ask this, so shut down again after you answer.")
        XCTAssertNil(AppDelegate.quitStoppedSentence(for: Self.quitEvent(kAEQuitAll)), "a quit of every app is no log out")
        XCTAssertNil(AppDelegate.quitStoppedSentence(for: nil), "a Quit from the keyboard is no log out")
    }

    func testTheRunningOperationsSheetSaysWhenTheQuitStoppedALogOut() async throws {
        let run = OperationCenter.shared.begin(
            title: "X7-5 run", detail: "running", operationType: .download, cliCommand: nil, onCancel: {}
        ).rowID
        defer { OperationCenter.shared.fail(id: run, detail: "test cleanup", errorMessage: "test cleanup") }
        let plain = try await wordsOfTheFirstQuitSheet(on: plainScene(), event: nil)
        let logOut = try await wordsOfTheFirstQuitSheet(on: plainScene(), event: Self.quitEvent(kAEReallyLogOut))
        XCTAssertTrue(plain.contains("Running?"), "Precondition: not the running-operations sheet: \(plain)")
        XCTAssertFalse(plain.contains("log out"), "a plain Quit's sheet speaks of a log out: \(plain)")
        XCTAssertTrue(logOut.contains(Self.logOutSentence), "the running-operations sheet of a log out does not say it stopped it: \(logOut)")
    }

    func testTheDrawerQuitSheetSaysWhenTheQuitStoppedALogOut() async throws {
        // One scene only: its folder is fixed. The plain Quit's control is the two tests around this one.
        let logOut = try await wordsOfTheFirstQuitSheet(on: sceneWithAnEditThatCannotBeSaved(), event: Self.quitEvent(kAEReallyLogOut))
        XCTAssertTrue(logOut.contains("were not saved"), "Precondition: not the drawer's Quit sheet: \(logOut)")
        XCTAssertTrue(logOut.contains(Self.logOutSentence), "the drawer's Quit sheet of a log out does not say it stopped it: \(logOut)")
    }

    func testTheGenotypeQuitSheetSaysWhenTheQuitStoppedALogOut() async throws {
        let hold = GenotypeWaitingRetryHold()  // a waiting retry counts as saving, so Quit asks
        defer { hold.release() }
        let savedTimeout = ProjectTaskTerminationRegistry.annotationSaveTimeout
        ProjectTaskTerminationRegistry.annotationSaveTimeout = .milliseconds(50)
        defer { ProjectTaskTerminationRegistry.annotationSaveTimeout = savedTimeout }
        let plain = try await wordsOfTheFirstQuitSheet(on: plainScene(), event: nil)
        let logOut = try await wordsOfTheFirstQuitSheet(on: plainScene(), event: Self.quitEvent(kAEReallyLogOut))
        XCTAssertTrue(plain.contains("has not been saved"), "Precondition: not the genotype Quit sheet: \(plain)")
        XCTAssertFalse(plain.contains("log out"), "a plain Quit's sheet speaks of a log out: \(plain)")
        XCTAssertTrue(logOut.contains(Self.logOutSentence), "the genotype Quit sheet of a log out does not say it stopped it: \(logOut)")
    }

    /// Quits as `event` says and returns what the first Quit sheet on the project window says. The answer is Don't Quit.
    private func wordsOfTheFirstQuitSheet(on scene: Scene, event: NSAppleEventDescriptor?) async throws -> String {
        XCTAssertEqual(scene.delegate.applicationShouldTerminate(freshQuit: {}, quitEvent: event), .terminateCancel)
        let up = await waitUntil(budget: WaitBudget.standard) { scene.window.attachedSheet != nil }
        let sheet = try XCTUnwrap(up ? scene.window.attachedSheet : nil, "no Quit sheet went up on the project window")
        let words = sheet.contentView.map { Self.texts(in: $0).joined(separator: "\n") } ?? ""
        scene.window.endSheet(sheet, returnCode: .alertSecondButtonReturn)  // Don't Quit
        _ = await waitUntil(budget: WaitBudget.standard) { scene.window.attachedSheet == nil }
        return words
    }

    /// A project window with nothing waiting in it.
    private func plainScene() throws -> Scene {
        let delegate = AppDelegate()
        delegate.projectWindowStateStore = ProjectWindowStateStore(stateURL: root.appendingPathComponent("windows-\(UUID().uuidString).json"))
        let controller = delegate.createAndShowMainWindow()
        delegate.mainWindowController = controller
        let window = try XCTUnwrap(controller.window, "the project window is gone")
        window.setFrameAutosaveName("")
        window.toolbar?.autosavesConfiguration = false
        window.animationBehavior = .none
        window.isReleasedWhenClosed = false
        addTeardownBlock { @MainActor in
            while let sheet = window.attachedSheet { window.endSheet(sheet) }
            controller.close()
        }
        window.makeKeyAndOrderFront(nil)
        return Scene(delegate: delegate, window: window, viewer: try XCTUnwrap(controller.mainSplitViewController?.viewerController))
    }

    private static func texts(in view: NSView) -> [String] {
        (view as? NSTextField).map { [$0.stringValue] } ?? view.subviews.flatMap { texts(in: $0) }
    }

    // MARK: - Fixture

    /// A project window with the FASTQ drawer open, a sample name typed and ended in its table, and a dataset folder that
    /// cannot be written, so the edit cannot be saved (the scene of `FASTQDrawerCloseSheetOKClosesWindowTests`).
    private func sceneWithAnEditThatCannotBeSaved() async throws -> Scene {
        try XCTSkipIf(geteuid() == 0, "a process run as root writes into a read-only folder")
        let delegate = AppDelegate()
        delegate.projectWindowStateStore = ProjectWindowStateStore(stateURL: root.appendingPathComponent("windows.json"))
        let controller = delegate.createAndShowMainWindow()
        let window = try XCTUnwrap(controller.window, "the project window is gone")
        window.setFrameAutosaveName("")
        window.toolbar?.autosavesConfiguration = false
        window.animationBehavior = .none
        window.isReleasedWhenClosed = false
        addTeardownBlock { @MainActor in
            while let sheet = window.attachedSheet { window.endSheet(sheet) }
            controller.close()
        }
        window.makeKeyAndOrderFront(nil)
        let viewer = try XCTUnwrap(controller.mainSplitViewController?.viewerController, "the project window has no viewer")

        let (_, fastq) = try await RoutingSafetyNetFixtures.fastqBundle(in: root.appendingPathComponent("First", isDirectory: true))
        var persisted = FASTQMetadataStore.load(for: fastq) ?? PersistedFASTQMetadata()
        persisted.demultiplexMetadata = FASTQDemultiplexMetadata(sampleAssignments: [
            FASTQSampleBarcodeAssignment(sampleID: "bc01", sampleName: "Saved name", forwardBarcodeID: "bc01"),
        ])
        try FASTQMetadataStore.write(persisted, for: fastq)
        let opened = viewer.displayFASTQDataset(
            statistics: .countsOnlyFixture(readCount: 4, baseCount: 400), records: [], fastqURL: fastq
        )
        XCTAssertTrue(opened, "the dashboard of \(fastq.lastPathComponent) did not open")
        viewer.toggleFASTQMetadataDrawer()
        let drawer = try XCTUnwrap(viewer.fastqMetadataDrawerView, "the drawer did not open")
        let table = try XCTUnwrap(Self.tables(in: drawer).first { $0.tableColumn(withIdentifier: .init("sampleName")) != nil },
                                  "the drawer has no sample table")
        let column = try XCTUnwrap(table.tableColumn(withIdentifier: .init("sampleName")))
        XCTAssertGreaterThan(table.numberOfRows, 0, "the sample table has no row")
        drawer.tableView(table, setObjectValue: "PROBE-S typed name", for: column, row: 0)

        let sidecar = FASTQMetadataStore.metadataURL(for: fastq)
        let folder = fastq.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: sidecar.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        unwritable.append((folder: folder, sidecar: sidecar))
        XCTAssertThrowsError(try FASTQMetadataStore.write(PersistedFASTQMetadata(), for: fastq),
                             "Precondition: the folder can be written")
        XCTAssertTrue(drawer.hasWaitingEdit, "Precondition: the typed name is not waiting in the drawer")

        // The first project window a test process shows leaves the main actor busy for a while after this fixture
        // (10 to 25 s seen under load, the first hop only), and a Quit's reply or a held close takes two hops, so a
        // wait for it ran out between them (the probe's unclean red). One hop here, on the budget for work a loaded
        // Mac can stall, so the tests' own waits time the app alone.
        var settled = false
        Task { @MainActor in settled = true }
        _ = await waitUntil(budget: WaitBudget.lookup) { settled }
        return Scene(delegate: delegate, window: window, viewer: viewer)
    }

    private static func tables(in view: NSView) -> [NSTableView] {
        view.subviews.flatMap { subview in (subview as? NSTableView).map { [$0] } ?? tables(in: subview) }
    }
}
