// OperationsPanelCancelAllPendingTests.swift - The Operations panel's Cancel All Pending button (F-OPSCANCEL)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishKit
import LungfishKitTestSupport
import LungfishTestSupport

/// Owner direction 2026-12-15: "We should also add a 'Cancel all pending' button to the operations panel." The footer
/// holds Cancel All Pending beside Clear Completed. It is on only while the panel lists a row a person could cancel, and
/// after a sheet it cancels each such row the way the row's own Cancel does. That is never the quit path, and never a
/// row of a project the panel does not list.
@MainActor
final class OperationsPanelCancelAllPendingTests: XCTestCase {
    private static let buttonIdentifier = "operations-cancel-all-pending-button"

    /// The rows this test began, ended and cleared in `tearDown`.
    private var rows: [UUID] = []
    /// A folder name of this test alone, so no other test's row shares a project with its panels.
    private let token = UUID().uuidString

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        orderOutWindowsOpenedDuringTest()
        let leftovers = OperationCenter.shared.items.filter { $0.isCancellable && $0.routeContext?.projectURL == nil }
        XCTAssertEqual(leftovers.map(\.title), [], "another test left rows of no project running; every project's panel lists them, so this suite's counts and its Cancel would take them in")
    }

    override func tearDown() async throws {
        let center = OperationCenter.shared
        for id in rows {
            switch center.items.first(where: { $0.id == id })?.state {
            case .running?: _ = center.complete(id: id, detail: "test cleanup")
            case .waiting?:
                center.reopen(id: id, detail: "test cleanup")
                _ = center.complete(id: id, detail: "test cleanup")
            case .cancelling?: _ = center.acknowledgeCancellation(id: id)
            default: break
            }
            center.clearItem(id: id)
        }
        rows = []
        try await super.tearDown()
    }

    // MARK: - Enabled state

    /// With no row, the panel has the button, named in the owner's words, and it is off.
    func testTheButtonSaysCancelAllPendingAndIsOffWithNoRow() async throws {
        let controller = makePanel(for: project("A"))
        let button = try cancelAllPendingButton(in: controller)
        await drainMainQueue()
        XCTAssertEqual(button.title, "Cancel All Pending")
        XCTAssertFalse(button.isEnabled, "the panel lists no row, so there is nothing to cancel")
    }

    /// A running row with a Cancel turns the button on, and the row's end turns it off again.
    func testTheButtonIsOnWhileARunningRowCanBeCancelledAndOffOnceItEnds() async throws {
        let controller = makePanel(for: project("A"))
        let button = try cancelAllPendingButton(in: controller)
        let id = begin("running row of A", in: project("A"))
        await drainMainQueue()
        XCTAssertTrue(button.isEnabled, "a running row with a Cancel turns the button on")

        _ = OperationCenter.shared.complete(id: id, detail: "done")
        await drainMainQueue()
        XCTAssertFalse(button.isEnabled, "the row ended, so the button is off again")
    }

    /// A waiting row with a Cancel, such as a BLAST search parked at NCBI, turns the button on. A waiting row with no
    /// Cancel, a running row with no Cancel and an ended row leave it off.
    func testTheButtonIsOnForAWaitingRowWithACancelAndOffForRowsNoOneCanCancel() async throws {
        let controller = makePanel(for: project("A"))
        let button = try cancelAllPendingButton(in: controller)
        let center = OperationCenter.shared
        let waitingWithoutCancel = begin("waiting row of A with no Cancel", in: project("A"), cancellable: false)
        XCTAssertTrue(center.park(id: waitingWithoutCancel, detail: "Waiting"))
        _ = begin("running row of A with no Cancel", in: project("A"), cancellable: false)
        let ended = begin("ended row of A", in: project("A"))
        _ = center.complete(id: ended, detail: "done")
        await drainMainQueue()
        XCTAssertFalse(button.isEnabled, "no row the panel lists has a Cancel")

        let waiting = begin("waiting row of A", in: project("A"))
        XCTAssertTrue(center.park(id: waiting, detail: "Waiting at NCBI"))
        await drainMainQueue()
        XCTAssertTrue(button.isEnabled, "a waiting row with a Cancel turns the button on")
    }

    /// Another project's running row leaves A's button off.
    func testAnotherProjectsRowLeavesTheButtonOff() async throws {
        let controller = makePanel(for: project("A"))
        let button = try cancelAllPendingButton(in: controller)
        _ = begin("running row of B", in: project("B"))
        await drainMainQueue()
        XCTAssertFalse(button.isEnabled, "A's panel does not list B's row")
    }

    // MARK: - What it cancels

    /// After the sheet, A's running and waiting rows go to Cancelling through the row's own Cancel, not as a quit. B's
    /// row, A's row with no Cancel and A's ended row are left as they were.
    func testCancelAllPendingCancelsThePanelsRowsAsAPersonsCancel() async throws {
        let center = OperationCenter.shared
        let calls = CancelCalls()
        let aRunning = begin("running row of A", in: project("A"), calls: calls)
        let aWaiting = begin("waiting row of A", in: project("A"), calls: calls)
        XCTAssertTrue(center.park(id: aWaiting, detail: "Waiting at NCBI"))
        let aStuck = begin("running row of A with no Cancel", in: project("A"), cancellable: false)
        let aDone = begin("ended row of A", in: project("A"))
        _ = center.complete(id: aDone, detail: "done")
        let bCalls = CancelCalls()
        let bRunning = begin("running row of B", in: project("B"), calls: bCalls)

        let controller = makePanel(for: project("A"), shown: true)
        let button = try cancelAllPendingButton(in: controller)
        await drainMainQueue()
        XCTAssertTrue(button.isEnabled)
        button.performClick(nil)

        let window = try XCTUnwrap(controller.window)
        let texts = await sheetTexts(on: window)
        XCTAssertTrue(texts.contains("Cancel 2 operations that have not finished?"), "\(texts)")
        try clickSheetButton(titled: "Cancel Operations", on: window)

        await waitUntil(budget: .standard) { calls.count == 2 }
        XCTAssertEqual(calls.count, 2, "the Cancel of each of A's two rows ran")
        XCTAssertEqual(state(of: aRunning), .cancelling)
        XCTAssertEqual(state(of: aWaiting), .cancelling)
        XCTAssertFalse(OperationCenter.wasCancelledByAQuit(id: aRunning), "a person's cancel is not a quit")
        XCTAssertFalse(OperationCenter.wasCancelledByAQuit(id: aWaiting), "a person's cancel is not a quit")
        XCTAssertEqual(state(of: bRunning), .running, "B's row is not A's panel's to cancel")
        XCTAssertEqual(bCalls.count, 0, "B's Cancel did not run")
        XCTAssertEqual(state(of: aStuck), .running, "a row with no Cancel is left")
        XCTAssertEqual(state(of: aDone), .completed, "an ended row is left")
        await drainMainQueue()
        XCTAssertFalse(button.isEnabled, "nothing the panel lists is left to cancel")
    }

    /// A row that starts while the sheet is up was not counted, so Cancel Operations leaves it running.
    func testARowBegunWhileTheSheetIsUpIsLeftRunning() async throws {
        let calls = CancelCalls()
        let first = begin("running row of A", in: project("A"), calls: calls)
        let controller = makePanel(for: project("A"), shown: true)
        let button = try cancelAllPendingButton(in: controller)
        await drainMainQueue()
        button.performClick(nil)
        let window = try XCTUnwrap(controller.window)
        let texts = await sheetTexts(on: window)
        XCTAssertTrue(texts.contains("Cancel 1 operation that has not finished?"), "\(texts)")
        let lateCalls = CancelCalls()
        let late = begin("row of A begun while the sheet is up", in: project("A"), calls: lateCalls)
        try clickSheetButton(titled: "Cancel Operations", on: window)
        await waitUntil(budget: .standard) { calls.count == 1 }
        XCTAssertEqual(state(of: first), .cancelling)
        XCTAssertEqual(state(of: late), .running, "the sheet counted one row, so it cancels that one")
        XCTAssertEqual(lateCalls.count, 0)
    }

    /// Keep Running ends the sheet and cancels nothing.
    func testKeepRunningCancelsNothing() async throws {
        let calls = CancelCalls()
        let id = begin("running row of A", in: project("A"), calls: calls)
        let controller = makePanel(for: project("A"), shown: true)
        let button = try cancelAllPendingButton(in: controller)
        await drainMainQueue()
        button.performClick(nil)

        let window = try XCTUnwrap(controller.window)
        let texts = await sheetTexts(on: window)
        XCTAssertTrue(texts.contains("Cancel 1 operation that has not finished?"), "\(texts)")
        try clickSheetButton(titled: "Keep Running", on: window)
        await drainMainQueue()

        XCTAssertNil(window.attachedSheet, "Keep Running ends the sheet")
        XCTAssertEqual(state(of: id), .running)
        XCTAssertEqual(calls.count, 0)
    }

    /// A row that ends before the panel hears of it leaves nothing to cancel, so the click shows no sheet.
    func testNoSheetWhenNothingIsLeftToCancel() async throws {
        let id = begin("running row of A", in: project("A"))
        let controller = makePanel(for: project("A"), shown: true)
        let button = try cancelAllPendingButton(in: controller)
        await drainMainQueue()
        XCTAssertTrue(button.isEnabled)

        _ = OperationCenter.shared.complete(id: id, detail: "done")
        button.performClick(nil)
        await drainMainQueue()
        XCTAssertNil(controller.window?.attachedSheet, "nothing is left to cancel, so no sheet asks")
    }

    // MARK: - The sheet

    /// The sheet asks one plain sentence with the count. "Cancel Operations" is destructive and lets go of Return, which
    /// "Keep Running" takes, so a stray Return cancels nothing.
    func testTheSheetAsksOneSentenceWithTheCountAndKeepRunningIsTheDefault() {
        let alert = OperationsPanelViewController.cancelAllPendingAlert(count: 3)
        XCTAssertEqual(alert.messageText, "Cancel 3 operations that have not finished?")
        XCTAssertEqual(
            alert.informativeText,
            "A BLAST search waiting at NCBI is stopped there and its results will not arrive. A cancelled operation that left files behind offers Remove Partial Output on its row."
        )
        XCTAssertEqual(alert.alertStyle, .warning)
        XCTAssertEqual(alert.buttons.map(\.title), ["Cancel Operations", "Keep Running"])
        XCTAssertTrue(alert.buttons[0].hasDestructiveAction, "Cancel Operations is drawn as destructive")
        XCTAssertEqual(alert.buttons[0].keyEquivalent, "", "Return does not cancel")
        XCTAssertEqual(alert.buttons[1].keyEquivalent, "\r", "Keep Running is the default")
        XCTAssertEqual(
            OperationsPanelViewController.cancelAllPendingAlert(count: 1).messageText,
            "Cancel 1 operation that has not finished?"
        )
    }

    // MARK: - Helpers

    /// The Cancel callbacks that have run, which OperationCenter runs off the main thread.
    private final class CancelCalls: @unchecked Sendable {
        private let lock = NSLock()
        private var calls = 0

        var count: Int { lock.withLock { calls } }

        func add() { lock.withLock { calls += 1 } }
    }

    private func project(_ name: String) -> URL {
        URL(fileURLWithPath: "/tmp/opscancel-\(token)/\(name).lungfish")
    }

    /// Begins a running row of `project`. A cancellable row gets a Cancel that counts its runs in `calls`.
    private func begin(_ title: String, in project: URL, cancellable: Bool = true, calls: CancelCalls? = nil) -> UUID {
        var onCancel: (@Sendable () -> Void)?
        if cancellable { onCancel = { calls?.add() } }
        let id = OperationCenter.shared.begin(
            title: title, detail: "", operationType: .download, cliCommand: nil,
            routeContext: OperationRouteContext(projectURL: project, windowStateScopeID: nil), onCancel: onCancel
        ).rowID
        rows.append(id)
        return id
    }

    private func state(of id: UUID) -> OperationCenter.Item.State? {
        OperationCenter.shared.items.first { $0.id == id }?.state
    }

    /// A panel of `project`. A `shown` panel is on screen, as it is when a person clicks its button, since AppKit attaches
    /// no sheet to a deferred window that was never shown.
    private func makePanel(for project: URL, shown: Bool = false) -> OperationsPanelController {
        let controller = OperationsPanelController(scope: OperationsPanelScope(projectURL: project))
        if shown { controller.window?.orderFront(nil) }
        addTeardownBlock { @MainActor in
            if let window = controller.window, let sheet = window.attachedSheet { window.endSheet(sheet) }
            controller.close()
        }
        return controller
    }

    private func cancelAllPendingButton(in controller: OperationsPanelController) throws -> NSButton {
        let content = try XCTUnwrap(controller.window?.contentView)
        let button = Self.buttons(in: content).first { $0.accessibilityIdentifier() == Self.buttonIdentifier }
        return try XCTUnwrap(button, "the Operations panel's footer has no Cancel All Pending button")
    }

    /// Lets the panel take every change the center has sent: the panel reads them on the main queue.
    private func drainMainQueue() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    /// The words of the sheet on `window`, once it is there.
    private func sheetTexts(on window: NSWindow) async -> [String] {
        let appeared = await waitUntil(budget: .standard) { window.attachedSheet != nil }
        XCTAssertTrue(appeared, "no sheet appeared")
        return Self.textFields(in: window.attachedSheet?.contentView)
    }

    private func clickSheetButton(titled title: String, on window: NSWindow) throws {
        let button = Self.buttons(in: window.attachedSheet?.contentView).first { $0.title == title }
        try XCTUnwrap(button, "the sheet has no \(title) button").performClick(nil)
    }

    private static func textFields(in view: NSView?) -> [String] {
        guard let view else { return [] }
        var found: [String] = []
        if let field = view as? NSTextField, !field.stringValue.isEmpty { found.append(field.stringValue) }
        for subview in view.subviews { found.append(contentsOf: textFields(in: subview)) }
        return found
    }

    private static func buttons(in view: NSView?) -> [NSButton] {
        guard let view else { return [] }
        var found: [NSButton] = []
        if let button = view as? NSButton { found.append(button) }
        for subview in view.subviews { found.append(contentsOf: buttons(in: subview)) }
        return found
    }
}
