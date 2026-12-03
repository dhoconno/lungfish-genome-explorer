// RNASeqPlanWarningsOnSheetTests.swift - The plan sheet shows the warnings of the plan's JSON summary (lane X9-4, RNASEQ-QUANT-PLAN-JSON-LACKS-WARNINGS, sheet half)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// `rnaseq quant --write-plan --format json` prints one summary line that holds a `warnings` array of sentences, and the sheet
// ran that argv and read none of it, so Check said every check passed beside a raw JSON line in the log. The runner keeps the
// last line that starts with `{` and reads `warnings` from it. A Check lists each sentence on its own line under the note, and
// the row of a Check or a written plan carries them in its detail. A summary with no warnings changes nothing, and a summary the
// sheet cannot read is never a failure.

import LungfishKit
import LungfishKitTestSupport
import XCTest
@testable import LungfishApp

@MainActor
final class RNASeqPlanWarningsOnSheetTests: XCTestCase {
    private static let layout = "The single-end sample S1 reads only r1, so check that no r2 cell of the sample sheet is empty."
    private static let memory = "The job asks for 4096 MiB, and the memory column of the sheet changed nothing."
    private static let checkedNote = "Checked. Every check passed and no folder was written. Choose Write Plan to write the plan."
    private static let checkedDetail = "Checked plan-1. Every check passed and no folder was written."

    /// A command that prints its lines, as the plan prints its one summary line.
    private struct PrintingRunner: RNASeqPlanCommandRunning {
        let lines: [String]
        func run(argv: [String], cancellation: CLIRunCancellation, log: @escaping @Sendable (String) -> Void) async throws {
            lines.forEach(log)
        }
    }

    private static func summary(warnings: [String]?) throws -> String {
        var object: [String: Any] = ["planFolder": "/data/out/plan-1", "samples": 1]
        if let warnings { object["warnings"] = warnings }
        return String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
    }

    private func run(
        dryRun: Bool, lines: [String]
    ) async throws -> (model: RNASeqPlanSheetModel, outcome: RNASeqPlanOutcome, reporter: RecordingOperationReporter) {
        let model = RNASeqPlanSheetFixtures.bulkModel()
        let reporter = RecordingOperationReporter()
        let request = try XCTUnwrap(model.request(dryRun: dryRun))
        let outcome: RNASeqPlanOutcome = await withCheckedContinuation { continuation in
            let id = AppDelegate.startRNASeqPlan(
                request: request, routeContext: nil, reporter: reporter, runner: PrintingRunner(lines: lines)
            ) { continuation.resume(returning: $0) }
            if id == nil { continuation.resume(returning: .refused("the row was refused")) }
        }
        return (model, outcome, reporter)
    }

    func testACheckListsEachWarningOfTheSummaryOnItsOwnLineOfTheNoteAndInTheRowsDetail() async throws {
        let summary = try Self.summary(warnings: [Self.layout, Self.memory])
        let (model, outcome, reporter) = try await run(dryRun: true, lines: ["Checking the plan", summary])
        model.finish(outcome)

        let note = try XCTUnwrap(model.note)
        XCTAssertTrue(note.hasPrefix(Self.checkedNote), "the note keeps its line first: \(note)")
        let lines = note.components(separatedBy: "\n")
        XCTAssertTrue(lines.contains { $0.contains(Self.layout) }, "the layout warning has its own line: \(lines)")
        XCTAssertTrue(lines.contains { $0.contains(Self.memory) }, "the memory warning has its own line: \(lines)")
        XCTAssertEqual(lines.count, 3, "the note line and one line each: \(lines)")
        let detail = try XCTUnwrap(reporter.items.last).detail
        XCTAssertTrue(detail.hasPrefix(Self.checkedDetail), detail)
        XCTAssertTrue(detail.contains(Self.layout) && detail.contains(Self.memory), "the row's detail holds both: \(detail)")
        XCTAssertEqual(reporter.items.last?.state, .completed, "a warning does not change how the row ends")
    }

    func testAWrittenPlanPutsTheWarningsInItsRowsDetailAndStillCloses() async throws {
        let summary = try Self.summary(warnings: [Self.layout, Self.memory])
        let (_, outcome, reporter) = try await run(dryRun: false, lines: [summary])

        XCTAssertEqual(outcome, .written(RNASeqPlanSheetFixtures.plans))
        let detail = try XCTUnwrap(reporter.items.last).detail
        XCTAssertTrue(detail.hasPrefix("Plan written to plan-1"), detail)
        XCTAssertTrue(detail.contains(Self.layout) && detail.contains(Self.memory), "the row's detail holds both: \(detail)")
        XCTAssertEqual(reporter.items.last?.state, .completed)
    }

    func testTheLastLineThatStartsWithABraceHoldsTheWarnings() async throws {
        let early = try Self.summary(warnings: ["An earlier line."])
        let last = try Self.summary(warnings: [Self.memory])
        let (model, outcome, _) = try await run(dryRun: true, lines: [early, "Checked 1 sample", last])
        model.finish(outcome)

        let note = try XCTUnwrap(model.note)
        XCTAssertTrue(note.contains(Self.memory), note)
        XCTAssertFalse(note.contains("An earlier line."), note)
    }

    func testASummaryWithNoWarningsOrOneThatCannotBeReadChangesNothingAndNeverFails() async throws {
        let unreadable = [
            try Self.summary(warnings: nil), try Self.summary(warnings: []), #"{"warnings": ["#, #"{"warnings": "not an array"}"#,
            #"{"warnings": [1, 2]}"#, "no summary at all",
        ]
        for line in unreadable {
            let (model, outcome, reporter) = try await run(dryRun: true, lines: [line])
            model.finish(outcome)
            XCTAssertNil(model.failure, "a summary the sheet cannot read is not a failure: \(line)")
            XCTAssertEqual(model.note, Self.checkedNote, "\(line)")
            XCTAssertEqual(reporter.items.last?.detail, Self.checkedDetail, "\(line)")
            XCTAssertEqual(reporter.items.last?.state, .completed, "\(line)")
        }
    }
}
