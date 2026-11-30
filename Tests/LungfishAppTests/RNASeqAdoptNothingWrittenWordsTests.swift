// RNASeqAdoptNothingWrittenWordsTests.swift - The adopt sheet says "Nothing was written." only where nothing was (lane W4-1, RNASEQ-ADOPT-NOTHING-WRITTEN-WORDS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// A refusal and a failure both end in `.refused(words)`, so the sheet cannot tell a command that stopped before it wrote from
// one that stopped after it did, such as "CLI exited with status 1" or a finish that names no result. A Check never writes, so
// a refused Check may say so. A refused Adopt shows the command's words and what to do next, and makes no claim about the
// project.

import SwiftUI
import ViewInspector
import XCTest
@testable import LungfishApp

@MainActor
final class RNASeqAdoptNothingWrittenWordsTests: XCTestCase {
    private static let nextStep = "Change what the message names, then choose Check or Adopt again."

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

    func testAFailedAdoptDoesNotSayNothingWasWritten() throws {
        let words = "CLI exited with status 1"
        let texts = try shown(afterRefusing: words, check: false)
        XCTAssertTrue(texts.contains(words), "the command's own words stay: \(texts)")
        XCTAssertTrue(texts.contains { $0.contains(Self.nextStep) }, "the next step stays: \(texts)")
        XCTAssertFalse(
            texts.contains { $0.contains("Nothing was written") },
            "an Adopt that failed may have written before it stopped: \(texts)"
        )
    }

    func testAFailedCheckStillSaysNothingWasWritten() throws {
        let texts = try shown(afterRefusing: "CLI exited with status 1", check: true)
        XCTAssertTrue(texts.contains { $0.contains("Nothing was written") }, "a Check writes nothing, so it can say so: \(texts)")
        XCTAssertTrue(texts.contains { $0.contains(Self.nextStep) }, "the next step stays: \(texts)")
    }
}
