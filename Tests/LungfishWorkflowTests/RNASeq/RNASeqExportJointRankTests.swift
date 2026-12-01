// RNASeqExportJointRankTests.swift - A batch that the design terms take up together is refused at export (backlog-zero lane X5-5)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// RNASEQ-EXPORT-JOINT-RANK-LATE (`R1-BIO.md:75`). `check_batch_overlap` in both scripts stops when the batch and the design terms
// lose rank together, which the per-term check of the export cannot see, so an export its scripts stop on was written with exit 0.
// The Swift check makes the same test in the scripts' words. The Conformance class runs the scripts' R function on the same table
// with the R of the RNA-seq environment (`LGE_RNASEQ_ENV`). A missing tool is a skip, and a failure with LUNGFISH_REQUIRE_TOOLS=1.

import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

/// A 3 by 3 grid of A and B with the cell (a2, b2) left out. The batch x2 holds exactly the samples at a2 or at b2, so its column
/// is the column of a2 plus the column of b2. The batch and one term alone keep full rank, and no batch is nested in a level.
enum RNASeqExportJointRankFixture {
    static let columns = ["sample_id", "A", "B", "batch"]
    static let rows: [[String]] = [
        ["s1", "a1", "b1", "x1"], ["s2", "a2", "b1", "x2"], ["s3", "a3", "b1", "x1"], ["s4", "a1", "b2", "x2"],
        ["s5", "a3", "b2", "x2"], ["s6", "a1", "b3", "x1"], ["s7", "a2", "b3", "x2"], ["s8", "a3", "b3", "x1"],
    ]
    static var table: RNASeqExportSampleTable { RNASeqExportSampleTable(columns: columns, rows: rows) }
    static var sheetText: String { (["sample\tA\tB\tbatch"] + rows.map { $0.joined(separator: "\t") }).joined(separator: "\n") + "\n" }

    static func settings(
        _ step: RNASeqExportSettings.BatchCorrection, design: [String] = ["A", "B"], contrast: (String, String, String) = ("B", "b2", "b1")
    ) -> RNASeqExportSettings {
        RNASeqExportSettings(
            design: design, contrasts: [.init(factor: contrast.0, numerator: contrast.1, denominator: contrast.2)],
            batch: "batch", batchCorrection: step)
    }

    /// The stop of `check_batch_overlap`, which the refusal repeats word for word.
    static func words(_ step: String) -> String {
        "\(step) cannot run on the batch column batch with the design ~ batch + A + B. "
            + "Together the design terms take up a difference between the batches, so the contrasts cannot be separated from the batch. "
            + "Use a batch that crosses the levels of the design."
    }
}

final class RNASeqExportJointRankTests: RNASeqExportTestCase {
    typealias Fixture = RNASeqExportJointRankFixture

    /// The joint test of the scripts, in Swift: each step is refused at export, in the words of the script's stop.
    func testABatchThatTheDesignTermsTakeUpTogetherIsRefusedInTheScriptsWords() {
        for step in [RNASeqExportSettings.BatchCorrection.combatSeq, .sva] {
            XCTAssertThrowsError(try RNASeqExportDesignCheck.check(Fixture.settings(step), samples: Fixture.table), step.rawValue) { error in
                XCTAssertEqual((error as? RNASeqExportRefusal)?.message, Fixture.words(step.rawValue))
            }
        }
    }

    /// The per-term check passes this table term by term, so the joint test is what refuses it. A batch step off, and a grid that
    /// holds the left-out cell, keep their full rank and export as before.
    func testTheSameTableExportsOneTermAtATimeWithNoStepAndWithTheWholeGrid() {
        XCTAssertNoThrow(try RNASeqExportDesignCheck.check(Fixture.settings(.combatSeq, design: ["A"], contrast: ("A", "a2", "a1")), samples: Fixture.table))
        XCTAssertNoThrow(try RNASeqExportDesignCheck.check(Fixture.settings(.sva, design: ["B"]), samples: Fixture.table))
        let none = RNASeqExportSettings(design: ["A", "B"], contrasts: [.init(factor: "B", numerator: "b2", denominator: "b1")])
        XCTAssertNoThrow(try RNASeqExportDesignCheck.check(none, samples: Fixture.table))
        let whole = RNASeqExportSampleTable(columns: Fixture.columns, rows: Fixture.rows + [["s9", "a2", "b2", "x1"]])
        XCTAssertNoThrow(try RNASeqExportDesignCheck.check(Fixture.settings(.combatSeq), samples: whole))
    }

    /// The export itself refuses before it writes, so no folder and no stage is left.
    func testTheExportRefusesTheBatchAndWritesNothing() throws {
        let url = try make(.init(name: "joint", samples: Fixture.rows.map { $0[0] }))
        let sheet = root.appendingPathComponent("sheet.tsv")
        try Fixture.sheetText.write(to: sheet, atomically: true, encoding: .utf8)
        let output = root.appendingPathComponent("out", isDirectory: true)
        XCTAssertThrowsError(try RNASeqExport.run(results: [url], sheet: sheet, settings: Fixture.settings(.combatSeq), output: output, argv: ["rnaseq", "export"])) { error in
            XCTAssertEqual((error as? RNASeqExportRefusal)?.message, Fixture.words("combat-seq"))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path), "a refused export writes no folder")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix("out") }, [], "and no stage beside it")
    }

    /// The script's stop and the refusal are one text. The Conformance class below runs the script's function in R.
    func testTheScriptsStopHoldsTheSentencesOfTheRefusal() {
        for sentence in [
            "Together the design terms take up a difference between the batches, so the contrasts cannot be separated from the batch. ",
            "Use a batch that crosses the levels of the design.",
        ] {
            XCTAssertTrue(RNASeqExportTemplates.overlapBlock.contains(sentence), sentence)
            XCTAssertTrue(Fixture.words("combat-seq").contains(sentence), sentence)
        }
    }
}

/// The scripts' own function in R, on the table of the Swift tests above.
final class RNASeqExportJointRankConformanceTests: RNASeqExportTestCase {
    private var rscript: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["LGE_RNASEQ_ENV"] ?? "/Volumes/lge_scratch/lge/rnaseq/env", isDirectory: true)
            .appendingPathComponent("bin/Rscript")
    }

    private func runR(_ script: String, files: [String: String], name: String) throws -> (status: Int32, output: String) {
        guard FileManager.default.isExecutableFile(atPath: rscript.path) else {
            try ToolAvailability.skipOrFail("No Rscript at \(rscript.path). Set LGE_RNASEQ_ENV to the RNA-seq environment.")
        }
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (file, text) in files.merging(["run.R": script], uniquingKeysWith: { $1 }) {
            try Data(text.utf8).write(to: folder.appendingPathComponent(file))
        }
        let log = folder.appendingPathComponent("rscript.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close() }
        let process = Process()
        process.executableURL = rscript
        process.arguments = ["--vanilla", "run.R"]
        process.currentDirectoryURL = folder
        process.standardOutput = handle
        process.standardError = handle
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        if finished.wait(timeout: .now() + WaitBudget.lookup.seconds) == .timedOut {
            process.terminate()
            _ = finished.wait(timeout: .now() + WaitBudget.standard.seconds)
        }
        return (process.terminationStatus, try String(contentsOf: log, encoding: .utf8))
    }

    private func overlap(_ rows: [[String]], name: String) throws -> String {
        let samples = ([RNASeqExportJointRankFixture.columns.joined(separator: "\t")] + rows.map { $0.joined(separator: "\t") }).joined(separator: "\n") + "\n"
        let script = """
        \(RNASeqExportTemplates.overlapBlock)
        coldata <- read.delim("samples.tsv", check.names = FALSE, colClasses = "character")
        for (term in c("A", "B", "batch")) coldata[[term]] <- factor(coldata[[term]])
        stopped <- tryCatch({
          check_batch_overlap(coldata, c("A", "B"), "batch", list(c("B", "b2", "b1")), "combat-seq")
          "R did not stop"
        }, error = function(e) conditionMessage(e))
        cat("RESULT:", stopped, "\\n")
        """
        let run = try runR(script, files: ["samples.tsv": samples], name: name)
        print("R joint rank \(name) run:\n\(run.output)")
        XCTAssertEqual(run.status, 0, run.output)
        return run.output
    }

    /// `check_batch_overlap` stops on the table the Swift check now refuses, in the words the Swift check gives, and it does not
    /// stop on the grid that holds the left-out cell.
    func testRStopsOnTheSameTableInTheSameWords() throws {
        let stopped = try overlap(RNASeqExportJointRankFixture.rows, name: "joint")
        XCTAssertTrue(stopped.contains("RESULT: " + RNASeqExportJointRankFixture.words("combat-seq")), stopped)
        let whole = try overlap(RNASeqExportJointRankFixture.rows + [["s9", "a2", "b2", "x1"]], name: "whole")
        XCTAssertTrue(whole.contains("RESULT: R did not stop"), whole)
    }
}
