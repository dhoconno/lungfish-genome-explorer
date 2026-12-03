// RNASeqPlanCancelRowWordsTests.swift - A plan that finished under a Cancel is recorded as written (lane X9-4, RNASEQ-PLAN-CANCEL-ROW-WORDS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// A plan command that exited 0 had written its folder before the Cancel reached it, and the sheet closes as written. The row
// read `Cancelled by user` with no folder link. It now settles Completed with the folder link and says the command finished
// before the Cancel took effect, as the viewer export does. A command that stopped under the Cancel still ends Cancelled.

import LungfishKit
import XCTest
@testable import LungfishApp

@MainActor
final class RNASeqPlanCancelRowWordsTests: XCTestCase {
    /// A command that finishes by itself, as one does that exited 0 before the Cancel reached it.
    private struct FinishingRunner: RNASeqPlanCommandRunning {
        let end: RNASeqPlanRunError?
        func run(argv: [String], cancellation: CLIRunCancellation, log: @escaping @Sendable (String) -> Void) async throws {
            log("planned")
            if let end { throw end }
        }
    }

    /// Starts the plan on the real Operations center and asks the row to cancel before the run begins, so the row is
    /// cancelling when the command ends.
    private func runUnderACancel(
        dryRun: Bool, end: RNASeqPlanRunError? = nil
    ) async throws -> (row: OperationCenter.Item, outcome: RNASeqPlanOutcome, folder: URL) {
        let model = RNASeqPlanSheetFixtures.bulkModel()
        let request = try XCTUnwrap(model.request(dryRun: dryRun))
        var started: UUID?
        let outcome: RNASeqPlanOutcome = await withCheckedContinuation { continuation in
            started = AppDelegate.startRNASeqPlan(
                request: request, routeContext: nil, reporter: OperationCenter.shared, runner: FinishingRunner(end: end)
            ) { continuation.resume(returning: $0) }
            if let started { OperationCenter.shared.cancel(id: started) } else { continuation.resume(returning: .refused("the row was refused")) }
        }
        let id = try XCTUnwrap(started, "the plan row did not start")
        let row = try XCTUnwrap(OperationCenter.shared.items.first { $0.id == id })
        return (row, outcome, request.planFolder)
    }

    func testAPlanThatFinishedUnderACancelIsRecordedAsWrittenWithItsFolderLink() async throws {
        let (row, outcome, folder) = try await runUnderACancel(dryRun: false)

        XCTAssertEqual(outcome, .written(folder), "the sheet closes as written")
        XCTAssertEqual(row.state, .completed, "the row reads \"\(row.detail)\" and must agree with the sheet")
        XCTAssertEqual(row.outputURLs, [folder], "the row links the folder the command wrote")
        XCTAssertEqual(row.detail, "Finished before Cancel took effect")
    }

    func testACheckThatFinishedUnderACancelIsRecordedAsCompleted() async throws {
        let (row, _, _) = try await runUnderACancel(dryRun: true)

        XCTAssertEqual(row.state, .completed, "the row reads \"\(row.detail)\"")
        XCTAssertEqual(row.outputURLs, [], "a check writes no folder")
        XCTAssertEqual(row.detail, "Finished before Cancel took effect")
    }

    func testAPlanThatStoppedUnderACancelStillEndsCancelledWithNoLink() async throws {
        let (row, outcome, _) = try await runUnderACancel(dryRun: false, end: .cancelled)

        XCTAssertEqual(outcome, .cancelled)
        XCTAssertEqual(row.state, .cancelled)
        XCTAssertEqual(row.outputURLs, [])
    }
}
