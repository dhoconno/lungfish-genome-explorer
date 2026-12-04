// RNASeqPseudobulkNoteLevelTests.swift - The level of each note of `lungfish-cli rnaseq pseudobulk` (backlog zero lane W11-3)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The Operations row ends Completed with Warnings when a run logs one warning, so the level of each note decides what the
// orange means (RNASEQ-PSEUDOBULK-NOTES-ALL-WARNINGS, BIO ruling 13). Each case runs the command in process with
// `--format json` on the STARsolo cut of pbmc_1k_v3, one sample of 200 cells, and reads the `log` and `complete` events from
// standard output. A table here labels the first cells of the result in order and lists no other.

import ArgumentParser
import Foundation
import XCTest
import LungfishIO
@testable import LungfishCLI
@testable import LungfishWorkflow

final class RNASeqPseudobulkNoteLevelTests: XCTestCase {
    var scratch: ImportStreamCapture.Scratch!
    static let sample = "starsolo-pbmc_1k_v3"

    override func setUpWithError() throws { scratch = try ImportStreamCapture.Scratch() }
    override func tearDownWithError() throws { scratch.remove() }

    /// The result and its 200 barcodes in the order of its cells.
    func makeResult() throws -> (url: URL, barcodes: [String]) {
        let result = try RNASeqPseudobulkCommandTests.makeSingleCellResult(in: scratch.root)
        let summary = try XCTUnwrap(try RNASeqResultBundle.loadManifest(from: result).cellsSummary)
        let cells = try RNASeqCellsDatabase(url: try RNASeqResultBundle.resolve(summary.path, in: result)).cells(offset: 0, limit: 200)
        XCTAssertEqual(cells.count, 200, "the cut holds 200 cells")
        return (result, cells.map(\.barcode))
    }

    /// A table that gives each label to the next `count` barcodes.
    func table(_ barcodes: [String], _ groups: [(label: String, count: Int)], file: String) throws -> URL {
        var lines = ["barcode\tlabel"]
        var next = 0
        for group in groups {
            lines += barcodes[next..<(next + group.count)].map { "\($0)\t\(group.label)" }
            next += group.count
        }
        return try scratch.write(file, lines.joined(separator: "\n") + "\n")
    }

    /// The `log` events of one run as `level: message`, and the message of its `complete` event.
    func runPseudobulk(_ result: URL, labels: URL, output: String) async throws -> (logs: [String], complete: String) {
        let out = scratch.root.appendingPathComponent("Analyses/\(output).lungfishrnaseq", isDirectory: true)
        let command = try RNASeqPseudobulkSubcommand.parse([result.path, "--labels", labels.path, "--output", out.path, "--format", "json"])
        let captured = try await ImportStreamCapture.capture(in: scratch) { try await command.run() }
        XCTAssertNil(captured.thrown, "the run ends without an error")
        var logs: [String] = []
        var complete = ""
        for line in captured.standardOutput {
            let event = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], line)
            switch event["event"] as? String {
            case "log": logs.append("\(event["level"] as? String ?? ""): \(event["message"] as? String ?? "")")
            case "complete": complete = event["message"] as? String ?? ""
            default: break
            }
        }
        return (logs, complete)
    }

    /// A table that leaves 3 of the 200 cells with no label ends Completed, with one info line and no warning.
    func testThreeCellsWithNoLabelLogAtInfoAndLeaveNoWarning() async throws {
        let (result, barcodes) = try makeResult()
        let run = try await runPseudobulk(result, labels: try table(barcodes, [("T", 100), ("B", 97)], file: "three.tsv"), output: "three")
        XCTAssertEqual(run.logs, ["info: 3 cells of sample \(Self.sample) have no label and are left out."])
        XCTAssertEqual(run.complete, "Summed 197 cells into 2 groups of three")
    }

    /// The fixture's table holds a group of 9 cells and leaves 30 cells (15 percent of the sample) with no label. The group warns,
    /// so the row ends with warnings, and the 30 cells inform.
    func testAGroupUnderTenCellsLogsAtWarningAndTheCellsWithNoLabelAtInfo() async throws {
        let (result, _) = try makeResult()
        let run = try await runPseudobulk(result, labels: RNASeqPseudobulkCommandTests.labels, output: "fixture")
        XCTAssertEqual(run.logs, [
            "warning: Group \(Self.sample) nine holds 9 cells, under 10, and is left out.",
            "info: 30 cells of sample \(Self.sample) have no label and are left out.",
        ])
    }

    /// The step and the likely reason that a note which warns gives (PSEUDOBULK-UNLABELLED-NOTE-NO-STEP, backlog zero lane X5-7).
    static let barcodeStep = " That is half or more of its cells, so the table may have been made for other barcodes. "
        + "Check that it was made for this result and that its barcodes are written as the result's are, "
        + "a STARsolo barcode bare and a 10x barcode ending in -1."

    /// Cells with no label warn when they are half or more of their sample's cells, which a table made for other barcodes leaves,
    /// and inform below that. The note that warns gives the likely reason and a step, and the one that informs does not.
    func testCellsWithNoLabelWarnOnlyWhenTheyAreHalfOrMoreOfTheSamplesCells() async throws {
        let (result, barcodes) = try makeResult()
        let half = try await runPseudobulk(result, labels: try table(barcodes, [("T", 100)], file: "half.tsv"), output: "half")
        XCTAssertEqual(half.logs, ["warning: 100 cells of sample \(Self.sample) have no label and are left out." + Self.barcodeStep], "100 of 200 is half")
        let under = try await runPseudobulk(result, labels: try table(barcodes, [("T", 101)], file: "under.tsv"), output: "under")
        XCTAssertEqual(under.logs, ["info: 99 cells of sample \(Self.sample) have no label and are left out."], "99 of 200 is under half")
    }

    /// The `log` messages among the lines of standard output of an event run.
    func loggedMessages(_ lines: [String]) throws -> [String] {
        try lines.compactMap { line -> String? in
            let event = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], line)
            return event["event"] as? String == "log" ? event["message"] as? String : nil
        }
    }

    /// With events on, each note is its `log` event only. A copy on standard error would reach the Operations log again as
    /// INFO, since the app's transport logs every standard error line (OPS-LOG-WARNING-DOUBLED, X9-8 review SF-1). The
    /// closing line stays on standard error.
    func testAnEventRunLogsEachNoteOnceAndEchoesNoneOnStandardError() async throws {
        let (result, barcodes) = try makeResult()
        let labels = try table(barcodes, [("T", 100)], file: "once.tsv")
        let out = scratch.root.appendingPathComponent("Analyses/once.lungfishrnaseq", isDirectory: true)
        let command = try RNASeqPseudobulkSubcommand.parse([result.path, "--labels", labels.path, "--output", out.path, "--format", "json"])
        let captured = try await ImportStreamCapture.capture(in: scratch) { try await command.run() }
        XCTAssertNil(captured.thrown)
        let logged = try loggedMessages(captured.standardOutput)
        XCTAssertFalse(logged.isEmpty, "the run logs its note")
        XCTAssertEqual(captured.standardError.filter { logged.contains($0) }, [], "no note is repeated on standard error")
        XCTAssertTrue(captured.standardError.contains { $0.hasPrefix("Summed ") }, "the closing line stays on standard error")
    }

    /// With events off, a person still reads each note on standard output.
    func testARunWithoutEventsPrintsEachNoteOnStandardOutput() async throws {
        let (result, barcodes) = try makeResult()
        let labels = try table(barcodes, [("T", 100)], file: "plain.tsv")
        let out = scratch.root.appendingPathComponent("Analyses/plain.lungfishrnaseq", isDirectory: true)
        let command = try RNASeqPseudobulkSubcommand.parse([result.path, "--labels", labels.path, "--output", out.path])
        let captured = try await ImportStreamCapture.capture(in: scratch) {
            try await command.run()
            fflush(stdout)
        }
        XCTAssertNil(captured.thrown)
        XCTAssertTrue(captured.standardOutput.contains("100 cells of sample \(Self.sample) have no label and are left out." + Self.barcodeStep),
                      "\(captured.standardOutput)")
    }

    /// The notes, the warnings and the record's `cellsWithNoLabel` give one text, so the person who opens the record reads the step too,
    /// and the command logs the note at warning because its words equal the warning's.
    func testTheRecordAndTheNotesGiveTheWordsOfTheNoteThatWarns() throws {
        let (result, barcodes) = try makeResult()
        let outcome = try RNASeqPseudobulk.sum(result: result, labels: try table(barcodes, [("T", 100)], file: "half.tsv"), name: "half")
        let words = "100 cells of sample \(Self.sample) have no label and are left out." + Self.barcodeStep
        XCTAssertEqual(outcome.notes, [words])
        XCTAssertEqual(outcome.warnings, [words])
        guard case .array(let rows)? = outcome.facts["cellsWithNoLabel"], case .dictionary(let row)? = rows.first else {
            return XCTFail("the record holds no cellsWithNoLabel fact")
        }
        XCTAssertEqual(row["words"], .string(words))
    }
}
