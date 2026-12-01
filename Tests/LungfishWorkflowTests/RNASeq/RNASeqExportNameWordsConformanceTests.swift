// RNASeqExportNameWordsConformanceTests.swift - R reads a column name in a formula only in the batch step (backlog-zero lane X5-5)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The claim behind the words of `RNASeqExportNameWordsTests`, run with base R only, on the generated blocks of both scripts. The
// two scripts share every block these tests run. With no batch step the model formula is built from the internal names, so a column
// named `time point` or `if` builds a model. In the batch step the raw name reaches `as.formula`, and R's parser stops.
// The R of the RNA-seq environment is `LGE_RNASEQ_ENV`. A missing tool is a skip, and a failure with LUNGFISH_REQUIRE_TOOLS=1.

import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

final class RNASeqExportNameWordsConformanceTests: RNASeqExportTestCase {
    private var rscript: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["LGE_RNASEQ_ENV"] ?? "/Volumes/lge_scratch/lge/rnaseq/env", isDirectory: true)
            .appendingPathComponent("bin/Rscript")
    }

    private func runR(_ script: String, name: String) throws -> (status: Int32, output: String) {
        guard FileManager.default.isExecutableFile(atPath: rscript.path) else {
            try ToolAvailability.skipOrFail("No Rscript at \(rscript.path). Set LGE_RNASEQ_ENV to the RNA-seq environment.")
        }
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let counts = "gene_id\t" + NameFixture.rows.map { $0[0] }.joined(separator: "\t") + "\n"
            + (1...20).map { gene in "g\(gene)\t" + NameFixture.rows.indices.map { "\(10 * gene + $0)" }.joined(separator: "\t") + "\n" }.joined()
        let files = [
            "counts.tsv": counts,
            "genes.tsv": "gene_id\tnot_host\n" + (1...20).map { "g\($0)\tfalse\n" }.joined(),
            "samples.tsv": ([NameFixture.columns.joined(separator: "\t")] + NameFixture.rows.map { $0.joined(separator: "\t") }).joined(separator: "\n") + "\n",
            "run.R": script,
        ]
        for (file, text) in files { try Data(text.utf8).write(to: folder.appendingPathComponent(file)) }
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

    /// The blocks both scripts run, in their order, up to the model formula of the fit.
    private func noStep(design: String, levels: (String, String)) throws -> String {
        let settings = NameFixture.settings(design: design, levels: levels, step: .none)
        let script = """
        \(RNASeqExportTemplates.settingsBlock(settings))
        \(RNASeqExportTemplates.readBlock)
        model_terms <- design_terms
        \(RNASeqExportTemplates.internalBlock)
        design_formula <- as.formula(paste("~", paste(unique(model_terms), collapse = " + ")))
        mm <- model.matrix(design_formula, coldata)
        cat("FORMULA:", deparse(design_formula), "\\n")
        cat("COLUMNS:", paste(colnames(mm), collapse = ","), "\\n")
        cat("LABEL:", label(contrasts[[1]]), "\\n")
        """
        let run = try runR(script, name: "none-\(design.replacingOccurrences(of: " ", with: "-"))")
        print("R no batch step, design column \(design):\n\(run.output)")
        XCTAssertEqual(run.status, 0, run.output)
        return run.output
    }

    /// The blocks both scripts run in the batch step, up to the first fit.
    private func batchStep(design: String, levels: (String, String), step: RNASeqExportSettings.BatchCorrection, batch: String) throws -> (status: Int32, output: String) {
        let settings = NameFixture.settings(design: design, levels: levels, step: step, batch: batch)
        let script = """
        \(RNASeqExportTemplates.settingsBlock(settings))
        \(RNASeqExportTemplates.readBlock)
        model_terms <- design_terms
        \(RNASeqExportTemplates.checkBlock)
        \(RNASeqExportTemplates.overlapBlock)
        check_batch_design(coldata, design_terms, batch_column, batch_step)
        check_batch_overlap(coldata, design_terms, batch_column, contrasts, batch_step)
        cat("NO STOP\\n")
        """
        let run = try runR(script, name: "step-\(design.replacingOccurrences(of: " ", with: "-"))-\(batch)")
        print("R \(step.rawValue), design column \(design), batch column \(batch):\n\(run.output)")
        return run
    }

    func testWithNoBatchStepAColumnNamedTimePointBuildsTheModelUnderInternalNames() throws {
        let output = try noStep(design: "time point", levels: ("t2", "t1"))
        XCTAssertTrue(output.contains("FORMULA: ~F1_"), output)
        XCTAssertTrue(output.contains("COLUMNS: (Intercept),F1_t2"), output)
        XCTAssertTrue(output.contains("LABEL: time point_t2_t1"), output)
    }

    func testWithNoBatchStepAColumnNamedIfBuildsTheModelUnderInternalNames() throws {
        let output = try noStep(design: "if", levels: ("y", "n"))
        XCTAssertTrue(output.contains("FORMULA: ~F1_"), output)
        XCTAssertTrue(output.contains("COLUMNS: (Intercept),F1_y"), output)
        XCTAssertTrue(output.contains("LABEL: if_y_n"), output)
    }

    func testInTheBatchStepRStopsOnADesignColumnNamedTimePointOrIfAndOnABatchColumnNamedIf() throws {
        for (design, levels, step, batch) in [
            ("time point", ("t2", "t1"), RNASeqExportSettings.BatchCorrection.combatSeq, "batch"),
            ("if", ("y", "n"), .sva, "batch"),
            ("group", ("g2", "g1"), .sva, "if"),
        ] {
            let run = try batchStep(design: design, levels: levels, step: step, batch: batch)
            XCTAssertEqual(run.status, 1, run.output)
            XCTAssertTrue(run.output.contains("unexpected"), run.output)
            XCTAssertFalse(run.output.contains("NO STOP"), run.output)
        }
    }
}
