// QuitGenotypeSheetKeepsOpensTests.swift - Quit cancels no project open or load until the person agrees to quit
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane X7-5 of backlog-zero 2026-11-29, row QUIT-GENOTYPE-SHEET-CANCELS-OPENS-FIRST. The tests state what the app
// should do, so the first is red at base fea0fced5. A pending project open or document load is cancelled only after the
// genotype Quit sheet is answered Quit Anyway, so Don't Quit leaves it going.

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishGenotypeUI
import LungfishKitTestSupport
import LungfishTestSupport

@MainActor
final class QuitGenotypeSheetKeepsOpensTests: XCTestCase {
    private var savedTimeout: Duration = .seconds(15)

    override func setUp() async throws {
        try await super.setUp()
        try requireNoPendingAnnotationEditsForTest()
        savedTimeout = ProjectTaskTerminationRegistry.annotationSaveTimeout
        ProjectTaskTerminationRegistry.annotationSaveTimeout = .milliseconds(50)
    }

    override func tearDown() async throws {
        ProjectTaskTerminationRegistry.annotationSaveTimeout = savedTimeout
        GenotypeEditQuitConfirmation.testingAnswer = nil
        try await super.tearDown()
    }

    /// A genotype comment waits for its workbook, a project open is pending, and the person quits. The sheet asks, and
    /// the open must still be going when it does. Don't Quit keeps the app and the open.
    func testDontQuitOnTheGenotypeSheetLeavesAPendingLoadGoing() async throws {
        let delegate = makeAppDelegateWithTemporaryState()
        let load = ProjectTaskTerminationRegistry.start { while !Task.isCancelled { await Task.yield() } }
        addTeardownBlock { @MainActor in load.cancel() }
        let hold = GenotypeWaitingRetryHold()  // a waiting retry counts as saving, so Quit asks
        defer { hold.release() }
        var cancelledWhenAsked: Bool?
        GenotypeEditQuitConfirmation.testingAnswer = { cancelledWhenAsked = load.isCancelled; return false }  // Don't Quit

        var replies: [Bool] = []
        XCTAssertEqual(delegate.testingApplicationShouldTerminate { replies.append($0) }, .terminateLater)
        _ = await waitUntil(budget: WaitBudget.standard) { !replies.isEmpty }

        XCTAssertEqual(replies, [false], "Precondition: Don't Quit did not keep the app")
        XCTAssertEqual(cancelledWhenAsked, false, "a pending project load was cancelled before the genotype Quit sheet answered")
        XCTAssertFalse(load.isCancelled, "Don't Quit kept the app, but the pending project load was already cancelled")
    }

    /// The control for the test above: Quit Anyway lets the Quit go on, and the pending load is cancelled before the
    /// reply that ends the app.
    func testQuitAnywayOnTheGenotypeSheetCancelsThePendingLoadBeforeTheReply() async throws {
        let delegate = makeAppDelegateWithTemporaryState()
        let load = ProjectTaskTerminationRegistry.start { while !Task.isCancelled { await Task.yield() } }
        addTeardownBlock { @MainActor in load.cancel() }
        let hold = GenotypeWaitingRetryHold()
        defer { hold.release() }
        GenotypeEditQuitConfirmation.testingAnswer = { true }  // Quit Anyway

        var replies: [Bool] = []
        var cancelledAtReply: Bool?
        XCTAssertEqual(delegate.testingApplicationShouldTerminate { allowed in
            replies.append(allowed)
            cancelledAtReply = load.isCancelled
        }, .terminateLater)
        _ = await waitUntil(budget: WaitBudget.standard) { !replies.isEmpty }

        XCTAssertEqual(replies, [true], "Quit Anyway did not let the Quit go on")
        XCTAssertEqual(cancelledAtReply, true, "the Quit went on with the pending load not cancelled")
    }
}
