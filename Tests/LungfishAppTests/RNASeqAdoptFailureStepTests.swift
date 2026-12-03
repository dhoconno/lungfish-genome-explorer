// RNASeqAdoptFailureStepTests.swift - A failure that names nothing to change points at the Operations panel's log (lane X9-4, RNASEQ-ADOPT-SHEET-FAILURE-NO-STEP)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// "Change what the message names" has nothing to point at when the command's words are only a status, such as "CLI exited
// with status 1". The sheet then names the log of the run in the Operations panel as the step, and keeps the old step.

import SwiftUI
import ViewInspector
import XCTest
@testable import LungfishApp

@MainActor
final class RNASeqAdoptFailureStepTests: XCTestCase {
    private static let oldStep = "Change what the message names, then choose Check or Adopt again."

    /// Holds the end of a run, which the test finishes by hand.
    @MainActor
    private final class Run { var end: (@MainActor (RNASeqAdoptOutcome) -> Void)? }

    /// Every text of the adopt sheet after its Check or its Adopt ended in `words`.
    private func shown(afterRefusing words: String, check: Bool) throws -> [String] {
        let model = RNASeqAdoptSheetModel(
            folder: URL(fileURLWithPath: "/data/returned/run-1", isDirectory: true),
            projectURL: URL(fileURLWithPath: "/data/Project.lungfish", isDirectory: true)
        )
        let run = Run()
        model.start = { _, end in
            run.end = end
            return UUID()
        }
        if check { model.checkClicked() } else { model.adoptClicked() }
        run.end?(.refused(words))
        return try RNASeqAdoptSheet(model: model).inspect().findAll(ViewType.Text.self).compactMap { try? $0.string() }
    }

    func testAStatusOnlyFailureOfAnAdoptNamesTheOperationsPanelLogAsTheStep() throws {
        let texts = try shown(afterRefusing: "CLI exited with status 1", check: false)
        let step = try XCTUnwrap(texts.first { $0.contains(Self.oldStep) }, "the next step shows: \(texts)")
        XCTAssertTrue(step.contains("Operations panel"), "the step names the Operations panel: \(step)")
        XCTAssertTrue(step.contains("log"), "the step names its log: \(step)")
    }

    func testACheckNamesTheLogToo() throws {
        let texts = try shown(afterRefusing: "CLI exited with status 1", check: true)
        let step = try XCTUnwrap(texts.first { $0.contains(Self.oldStep) }, "the next step shows: \(texts)")
        XCTAssertTrue(step.hasPrefix("Nothing was written. "), "a Check still says it wrote nothing: \(step)")
        XCTAssertTrue(step.contains("Operations panel") && step.contains("log"), "the step names the log: \(step)")
    }
}
