import XCTest
import AppKit
import LungfishKit
import LungfishKitTestSupport
import LungfishTestSupport
@testable import LungfishApp

/// Found live with Computer Use: after the user chose
/// "Cancel Operations and Quit", the re-run of the termination gates returned
/// `.terminateNow` but the result was discarded, so AppKit (already told
/// `.terminateLater`) never received a reply and the app never quit.
@MainActor
final class QuitWithRunningOperationsTests: XCTestCase {
    /// A genotype comment or review that an earlier test left saving or waiting for its workbook makes the second
    /// Quit open a sheet that waits for a click. Fail at once instead.
    override func setUp() async throws {
        try await super.setUp()
        try requireNoPendingAnnotationEditsForTest()
        OperationCenter.useTemporaryFailureReportsForTesting()
    }

    func testConfirmingQuitWithRunningOperationRepliesTrue() async throws {
        let delegate = AppDelegate()
        let operationID = OperationCenter.shared.begin(
            title: "Long running test op",
            detail: "running",
            operationType: .download,
            cliCommand: nil
        ).rowID
        defer { OperationCenter.shared.fail(id: operationID, detail: "test cleanup", errorMessage: "test cleanup") }

        var presented: [String] = []
        delegate.testingQuitWithRunningOperationsAnswer = { operations in
            presented = operations.map(\.title)
            return true
        }

        var replies: [Bool] = []
        let immediate = delegate.testingApplicationShouldTerminate { replies.append($0) }
        XCTAssertEqual(immediate, .terminateLater)

        let deadline = Date().addingTimeInterval(5)
        while replies.isEmpty, Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(presented.contains(where: { $0 == "Long running test op" }))
        XCTAssertEqual(replies, [true], "confirming must always reach the pending terminate reply")
    }

    func testDeclinedQuitWithRunningOperationRepliesFalse() async throws {
        let delegate = AppDelegate()
        let operationID = OperationCenter.shared.begin(
            title: "Another running test op",
            detail: "running",
            operationType: .download,
            cliCommand: nil
        ).rowID
        defer { OperationCenter.shared.fail(id: operationID, detail: "test cleanup", errorMessage: "test cleanup") }
        delegate.testingQuitWithRunningOperationsAnswer = { _ in false }

        var replies: [Bool] = []
        XCTAssertEqual(delegate.testingApplicationShouldTerminate { replies.append($0) }, .terminateLater)
        let deadline = Date().addingTimeInterval(5)
        while replies.isEmpty, Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(replies, [false])
    }

    // MARK: - The saved Operations list across a quit and a crash (issue 37, plan H8, walk row W4)

    func testARowRunningAtQuitComesBackInterruptedOnce() async throws {
        let scratch = try TestTempDirectory.make(prefix: "QuitSavedOperations")
        defer { TestTempDirectory.cleanup(scratch) }
        let project = try OperationHistoryTestFiles.makeProject("A.lungfish", in: scratch)
        let lease = OperationHistoryLeaseSwitch()
        let quitAt = Date(timeIntervalSince1970: 1_800_000_000)
        let run = try SavedOperationsFixture.makeRun(in: project)
        do {
            let (center, restore) = SavedOperationsFixture.launch(lease: lease)
            await restore.restore(projectURL: project, routeContext: SavedOperationsFixture.route(project))
            _ = SavedOperationsFixture.beginTrackedRow(center, restore, in: project, run: run)
            center.cancelAll() // the quit's cancel leaves the row cancelling
            restore.flushForQuit(at: quitAt)
        }
        let (center, restore) = SavedOperationsFixture.launch(lease: lease)
        let listed = await restore.restoreThenDiscover(projectURL: project, routeContext: SavedOperationsFixture.route(project))

        XCTAssertEqual(listed, [], "No second row from discovery")
        XCTAssertEqual(center.items.count, 1)
        let item = try XCTUnwrap(center.items.first)
        XCTAssertEqual(item.state, .interrupted)
        XCTAssertEqual(item.detail, "Stopped when Lungfish quit")
        XCTAssertEqual(item.finishedAt, quitAt, "The quit time is the finish time")
        XCTAssertEqual(item.interruptedRunDirectory?.standardizedFileURL.path, run.standardizedFileURL.path)
    }

    func testARowLeftRunningByACrashReadsQuitUnexpectedly() async throws {
        let scratch = try TestTempDirectory.make(prefix: "CrashSavedOperations")
        defer { TestTempDirectory.cleanup(scratch) }
        let project = try OperationHistoryTestFiles.makeProject("A.lungfish", in: scratch)
        let lease = OperationHistoryLeaseSwitch()
        let run = try SavedOperationsFixture.makeRun(in: project)
        do {
            // The begin is saved with the folder its run tracks, and then Lungfish is killed: no quit, no flush stamp.
            let (center, restore) = SavedOperationsFixture.launch(lease: lease)
            await restore.restore(projectURL: project, routeContext: SavedOperationsFixture.route(project))
            _ = SavedOperationsFixture.beginTrackedRow(center, restore, in: project, run: run)
        }
        let (center, restore) = SavedOperationsFixture.launch(lease: lease)
        let listed = await restore.restoreThenDiscover(projectURL: project, routeContext: SavedOperationsFixture.route(project))

        XCTAssertEqual(listed, [])
        XCTAssertEqual(center.items.map(\.detail), ["Stopped when Lungfish quit unexpectedly"])
        XCTAssertEqual(center.items.first?.state, .interrupted)
        XCTAssertNil(center.items.first?.finishedAt, "A crash records no finish time")
        XCTAssertEqual(center.items.first?.interruptedRunDirectory?.standardizedFileURL.path, run.standardizedFileURL.path)
    }

    /// No test runs the app's launch, quit and close with a store attached, and a lease release is a switch in the
    /// fixture, so the order of the saves is pinned in the source (H-RESTORE review SF2). A call moved below a lease
    /// release would drop the history with no error.
    func testTheQuitAndTheCloseSaveTheOperationsListBeforeAnyLeaseIsReleased() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Sources/LungfishApp/App/AppDelegate.swift"), encoding: .utf8)
        func order(_ first: String, before second: String, in function: String) throws -> Bool {
            let body = source[try XCTUnwrap(source.range(of: function), function).upperBound...]
            return try XCTUnwrap(body.range(of: first), first).lowerBound < XCTUnwrap(body.range(of: second), second).lowerBound
        }
        XCTAssertTrue(try order("attachOperationsHistory()", before: "func applicationDidFinishLaunching", in: "func applicationWillFinishLaunching"),
                      "attach in willFinish, before any open: a Finder launch sends openFile before didFinish (H-FINDER)")
        XCTAssertTrue(try order("cancelAllAndSaveOperationsForQuit()", before: "projectSession.closeProject()", in: "func applicationWillTerminate"),
                      "the quit saves while each lease is held")
        XCTAssertTrue(try order("saveOperations(beforeClosing:", before: "projectSession.closeProject()", in: "func windowWillClose"),
                      "the close saves before its lease is released")
    }
}
