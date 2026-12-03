// RNASeqAdoptWarningsTests.swift - An adopt's warnings reach the adopt sheet and the Operations row (lane X9-4, RNASEQ-ADOPT-WARNINGS-LOG-ONLY)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// `import rnaseq --adopt` prints each warning it keeps as a log event at the warning level, and the runner puts it in the
// Operations log. Only the log held them. A Check lists them on the sheet, which stays open, and the row of a Check or an
// Adopt carries them in its detail, since the sheet closes on an Adopt. A stand-in `lungfish-cli` prints the events.

import LungfishKit
import SwiftUI
import ViewInspector
import XCTest
@testable import LungfishApp

@MainActor
final class RNASeqAdoptWarningsTests: XCTestCase {
    private static let warning = "The reads of S1 do not look unstranded, so check the library type of the plan."
    private static let bundle = "/data/Project.lungfish/Analyses/run-1.lungfishrnaseq"
    private static let startLine = #"{"event":"start","message":"Starting RNA-seq import","progress":0,"schemaVersion":2}"#
    private static var warningLine: String {
        #"{"event":"log","level":"warning","message":"\#(warning)","schemaVersion":2}"#
    }
    private static var completeLine: String {
        #"{"artifacts":[{"kind":"rnaseq","path":"\#(bundle)","role":"bundle"}],"event":"complete","message":"Adopted 1 sample","output":"\#(bundle)","outputs":["\#(bundle)"],"progress":1,"schemaVersion":2}"#
    }

    private func model() -> RNASeqAdoptSheetModel {
        RNASeqAdoptSheetModel(
            folder: URL(fileURLWithPath: "/data/returned/run-1", isDirectory: true),
            projectURL: URL(fileURLWithPath: "/data/Project.lungfish", isDirectory: true)
        )
    }

    /// A stand-in `lungfish-cli` that prints `lines` and exits 0. `LUNGFISH_CLI_PATH` names it until the test ends.
    private func installStubCLI(printing lines: [String]) throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("adopt-warnings-stub-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let printed = folder.appendingPathComponent("stdout.ndjson")
        try (lines.joined(separator: "\n") + "\n").write(to: printed, atomically: true, encoding: .utf8)
        let cli = folder.appendingPathComponent("lungfish-cli")
        try "#!/bin/sh\ncat '\(printed.path)'\nexit 0\n".write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cli.path)
        let prior = ProcessInfo.processInfo.environment["LUNGFISH_CLI_PATH"]
        setenv("LUNGFISH_CLI_PATH", cli.path, 1)
        addTeardownBlock {
            if let prior { setenv("LUNGFISH_CLI_PATH", prior, 1) } else { unsetenv("LUNGFISH_CLI_PATH") }
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// Runs the adopt as the app does and returns its ended row with the outcome the sheet receives.
    private func run(_ model: RNASeqAdoptSheetModel, dryRun: Bool) async throws -> (row: OperationCenter.Item, outcome: RNASeqAdoptOutcome) {
        let request = try XCTUnwrap(model.request(dryRun: dryRun))
        var started: UUID?
        let outcome: RNASeqAdoptOutcome = await withCheckedContinuation { continuation in
            started = AppDelegate.startRNASeqAdopt(request: request, routeContext: nil) { continuation.resume(returning: $0) }
        }
        let id = try XCTUnwrap(started, "the adopt row did not start")
        let row = try XCTUnwrap(OperationCenter.shared.items.first { $0.id == id })
        return (row, outcome)
    }

    /// Every text the adopt sheet shows.
    private func shown(_ model: RNASeqAdoptSheetModel) throws -> [String] {
        try RNASeqAdoptSheet(model: model).inspect().findAll(ViewType.Text.self).compactMap { try? $0.string() }
    }

    func testACheckListsTheWarningsOnTheSheetAndOnItsRow() async throws {
        try installStubCLI(printing: [Self.startLine, Self.warningLine])
        let model = model()
        let (row, outcome) = try await run(model, dryRun: true)
        model.finish(outcome)

        XCTAssertEqual(row.state, .completed)
        XCTAssertTrue(row.detail.hasPrefix("Checked run-1. Every check passed and nothing was imported."), row.detail)
        XCTAssertTrue(row.detail.contains(Self.warning), "the row's detail holds the warning: \(row.detail)")
        let texts = try shown(model)
        XCTAssertTrue(texts.contains { $0.contains(Self.warning) }, "the sheet lists the warning: \(texts)")
        XCTAssertTrue(
            texts.contains { $0.contains("passed every check") },
            "the sheet keeps the line that says the check passed: \(texts)"
        )
    }

    func testAnAdoptPutsTheWarningsOnItsRowAndStillNamesTheResult() async throws {
        try installStubCLI(printing: [Self.startLine, Self.warningLine, Self.completeLine])
        let (row, outcome) = try await run(model(), dryRun: false)

        XCTAssertEqual(outcome, .adopted(URL(fileURLWithPath: Self.bundle)))
        XCTAssertEqual(row.state, .completed, "a warning does not change how the row ends")
        XCTAssertEqual(row.bundleURLs.map(\.path), [Self.bundle])
        XCTAssertTrue(row.detail.hasPrefix("Adopted run-1 as run-1.lungfishrnaseq"), row.detail)
        XCTAssertTrue(row.detail.contains(Self.warning), "the row's detail holds the warning: \(row.detail)")
    }

    func testAnAdoptWithNoWarningsKeepsTheWordsOfItsRowAndOfItsCheck() async throws {
        try installStubCLI(printing: [Self.startLine, Self.completeLine])
        let (adopted, _) = try await run(model(), dryRun: false)
        XCTAssertEqual(adopted.detail, "Adopted run-1 as run-1.lungfishrnaseq")

        try installStubCLI(printing: [Self.startLine])
        let checkModel = model()
        let (checked, outcome) = try await run(checkModel, dryRun: true)
        checkModel.finish(outcome)
        XCTAssertEqual(checked.detail, "Checked run-1. Every check passed and nothing was imported.")
        XCTAssertEqual(checkModel.note, "Checked. run-1 passed every check, and nothing was imported.")
    }

    func testTheUMIReportNoteIsNotListedAsAWarning() async throws {
        let note = "The per-sample UMI report is in /data/returned/run-1/UMIPlanReport.tsv."
        let noteLine = #"{"event":"log","level":"warning","message":"\#(note)","schemaVersion":2}"#
        try installStubCLI(printing: [Self.startLine, Self.warningLine, noteLine, Self.completeLine])
        let (withWarning, _) = try await run(model(), dryRun: false)
        XCTAssertTrue(withWarning.detail.contains(Self.warning), "a real warning stays: \(withWarning.detail)")
        XCTAssertFalse(withWarning.detail.contains("UMI report"), "a note is not a warning: \(withWarning.detail)")
        try installStubCLI(printing: [Self.startLine, noteLine, Self.completeLine])
        let (clean, _) = try await run(model(), dryRun: false)
        XCTAssertEqual(clean.detail, "Adopted run-1 as run-1.lungfishrnaseq")
    }
}
