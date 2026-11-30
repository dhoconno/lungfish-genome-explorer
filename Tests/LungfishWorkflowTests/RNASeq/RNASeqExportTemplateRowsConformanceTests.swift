// RNASeqExportTemplateRowsConformanceTests.swift - The read, an edited batch step and the edgeR filter of the export scripts, run by the real R
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X1-8. `RNASeqExportTemplateRowsTests` pins the generated lines and is the default. The Conformance class runs
// them, as the export writes them, with the R of the RNA-seq environment (`LGE_RNASEQ_ENV`, else /Volumes/lge_scratch/lge/rnaseq/env).
// A missing tool is a skip, and a failure with LUNGFISH_REQUIRE_TOOLS=1.

import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

/// The generated lines of the lane's rows, read with no R.
final class RNASeqExportTemplateRowsTests: XCTestCase {
    private func lines(_ text: String) -> [String] {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private var reads: [String] { lines(RNASeqExportTemplates.readBlock).filter { $0.contains("read.delim(") } }

    /// RNASEQ-EXPORT-NAMES-IN-R: the three tables are read with no quote character, so a `"` in a name is part of the name.
    func testTheThreeTablesAreReadWithNoQuoteCharacter() {
        XCTAssertEqual(reads.count, 3, RNASeqExportTemplates.readBlock)
        for line in reads { XCTAssertTrue(line.contains(#"quote = """#), line) }
    }

    /// RNASEQ-EXPORT-NA-ANIMAL: the three tables keep a cell NA as written, so an animal NA is the animal the Swift check counted.
    func testTheThreeTablesKeepACellNAAsWritten() {
        XCTAssertEqual(reads.count, 3, RNASeqExportTemplates.readBlock)
        for line in reads { XCTAssertTrue(line.contains(#"na.strings = """#), line) }
    }

    /// RNASEQ-EXPORT-BATCH-STEP-NONE-SILENT: after the branch of a batch that design_terms holds, both scripts stop on a
    /// batch_column that no step and no design term uses.
    func testBothScriptsStopOnABatchColumnThatNoStepOrTermUses() throws {
        let settings = RNASeqExportSettings(
            design: ["condition"], contrasts: [.init(factor: "condition", numerator: "T", denominator: "B")], batch: "batch", batchCorrection: .combatSeq)
        for text in [RNASeqExportTemplates.deseq2(settings), RNASeqExportTemplates.edgerLimmaDream(settings)] {
            let all = lines(text)
            let held = try XCTUnwrap(all.firstIndex(of: "} else if (!is.null(batch_column) && batch_column %in% design_terms) {"), text)
            let unused = try XCTUnwrap(all.firstIndex(of: "} else if (!is.null(batch_column)) {"), text)
            XCTAssertLessThan(held, unused, text)
            XCTAssertTrue(all[unused...].contains { $0.hasPrefix(#"stop("batch_column names ", batch_column, ", the column a batch step corrects"#) }, text)
        }
    }
}

final class RNASeqExportTemplateRowsConformanceTests: RNASeqExportTestCase {
    private var rscript: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["LGE_RNASEQ_ENV"] ?? "/Volumes/lge_scratch/lge/rnaseq/env", isDirectory: true)
            .appendingPathComponent("bin/Rscript")
    }

    /// Writes `files` and `script` into a new folder and runs the script there with Rscript --vanilla.
    private func runR(_ script: String, files: [String: String] = [:], name: String) throws -> (status: Int32, output: String, folder: URL) {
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
        return (process.terminationStatus, try String(contentsOf: log, encoding: .utf8), folder)
    }

    /// RNASEQ-EXPORT-NAMES-IN-R (`PR-1.md` row 8): with R's default quote a `"` in a name took the rest of the file as one field,
    /// so counts.tsv read as one row and the read stopped at setequal. The generated read block must keep every row and every
    /// name as the export wrote it, for a sample ctrl"1 and a gene g"1.
    func testTheReadBlockKeepsNamesThatHoldADoubleQuote() throws {
        let files = [
            "counts.tsv": "gene_id\tctrl\"1\tctrl2\ttreat1\ttreat2\ng\"1\t5\t6\t7\t8\ng2\t9\t10\t11\t12\n",
            "genes.tsv": "gene_id\tnot_host\ng\"1\tfalse\ng2\ttrue\n",
            "samples.tsv": "sample_id\tcondition\nctrl\"1\tctrl\nctrl2\tctrl\ntreat1\ttreat\ntreat2\ttreat\n",
        ]
        let text = """
        design_terms <- "condition"
        batch_column <- NULL
        contrasts <- list(c("condition", "treat", "ctrl"))
        \(RNASeqExportTemplates.readBlock)
        cat(sprintf("counts %d %d\\n", nrow(counts), ncol(counts)))
        cat(sprintf("samples %s\\n", paste(rownames(coldata), collapse = " ")))
        cat(sprintf("genes %s\\n", paste(rownames(counts), collapse = " ")))
        cat(sprintf("not host %s\\n", paste(rownames(counts)[!host], collapse = " ")))

        """
        let run = try runR(text, files: files, name: "quotes")
        print("R quotes run:\n\(run.output)")
        XCTAssertEqual(run.status, 0, run.output)
        for line in ["counts 2 4\n", "samples ctrl\"1 ctrl2 treat1 treat2\n", "genes g\"1 g2\n", "not host g2\n"] {
            XCTAssertTrue(run.output.contains(line), "\(line)\(run.output)")
        }
    }

    /// The R lines that write counts.tsv for the given samples: 200 genes, the first 20 four times higher in the `raised` samples.
    private func countsLines(_ ids: [String], raised: [Int]) -> String {
        """
        set.seed(3)
        ids <- c(\(ids.map { "\"\($0)\"" }.joined(separator: ", ")))
        mu <- matrix(100, 200, length(ids))
        mu[1:20, c(\(raised.map(String.init).joined(separator: ", ")))] <- 400
        counts <- matrix(rnbinom(length(mu), mu = mu, size = 10), 200, length(ids), dimnames = list(sprintf("g%03d", 1:200), ids))
        write.table(data.frame(gene_id = rownames(counts), counts, check.names = FALSE), "counts.tsv", sep = "\\t", quote = FALSE, row.names = FALSE)

        """
    }

    private var genesFile: String { "gene_id\tnot_host\n" + (1...200).map { String(format: "g%03d\tfalse\n", $0) }.joined() }

    /// RNASEQ-EXPORT-NA-ANIMAL (`W3-4.md:162`): R read the animal NA as a missing value, so a pseudobulk export that the Swift check
    /// passed stopped in R as having no animal. The generated deseq2.R must count NA as an animal, as Swift does, and fit.
    func testAPseudobulkExportWithAnAnimalNamedNAFitsInR() throws {
        let settings = RNASeqExportSettings(design: ["group"], contrasts: [.init(factor: "group", numerator: "T", denominator: "B")])
        let rows = ["B", "T"].flatMap { group in ["NA", "A2", "A3"].map { ["\($0)_\(group)", $0, group] } }
        XCTAssertNoThrow(try RNASeqExportDesignCheck.checkAnimals(settings, samples: RNASeqExportSampleTable(columns: ["sample_id", "animal", "group"], rows: rows)))
        let files = ["genes.tsv": genesFile, "samples.tsv": (["sample_id\tanimal\tgroup"] + rows.map { $0.joined(separator: "\t") }).joined(separator: "\n") + "\n"]
        let script = countsLines(rows.map { $0[0] }, raised: [4, 5, 6]) + RNASeqExportTemplates.deseq2(settings, minimumAnimals: RNASeqExportDesignCheck.minimumAnimals)
        let run = try runR(script, files: files, name: "na-animal")
        print("R NA animal run:\n\(run.output)")
        XCTAssertEqual(run.status, 0, run.output)
        XCTAssertTrue(run.output.contains("group_T_B: "), run.output)
        XCTAssertTrue(FileManager.default.fileExists(atPath: run.folder.appendingPathComponent("deseq2-results/group_T_B.tsv").path), run.output)
    }

    /// RNASEQ-EXPORT-BATCH-STEP-NONE-SILENT (`R1-BIO.md:72`): a combat-seq export edited to batch_step "none", with batch_column
    /// still set and the batch not in design_terms, fitted with no batch and said nothing. Both generated scripts must stop
    /// before any fit, in words that name both settings and the edits that fix it.
    func testAnExportEditedToNoBatchStepWithItsBatchColumnSetStopsInWords() throws {
        let settings = RNASeqExportSettings(
            design: ["condition"], contrasts: [.init(factor: "condition", numerator: "T", denominator: "B")], batch: "batch", batchCorrection: .combatSeq)
        let ids = (1...8).map { "S\($0)" }
        let rows = ids.indices.map { [ids[$0], $0 % 2 == 0 ? "b1" : "b2", $0 < 4 ? "B" : "T"] }
        let files = ["genes.tsv": genesFile, "samples.tsv": (["sample_id\tbatch\tcondition"] + rows.map { $0.joined(separator: "\t") }).joined(separator: "\n") + "\n"]
        let words = #"batch_column names batch, the column a batch step corrects, and batch_step is "none", so no step runs and the model leaves batch out. "#
            + #"Set batch_step to "combat-seq" or "sva", or add batch to design_terms so the model holds the batch. Then run this script again."#
        let scripts = [("deseq2", RNASeqExportTemplates.deseq2(settings), "deseq2-results"), ("edger", RNASeqExportTemplates.edgerLimmaDream(settings), "edger-limma-dream-results")]
        for (name, text, results) in scripts {
            let edited = text.replacingOccurrences(of: #"batch_step <- "combat-seq""#, with: #"batch_step <- "none""#)
            XCTAssertNotEqual(edited, text, name)
            let run = try runR(countsLines(ids, raised: [5, 6, 7, 8]) + edited, files: files, name: "batch-none-\(name)")
            print("R batch none \(name) run:\n\(run.output)")
            XCTAssertEqual(run.status, 1, "\(name): \(run.output)")
            XCTAssertTrue(run.output.contains(words), "\(name): \(run.output)")
            XCTAssertFalse(run.output.contains("batch_column to NULL"), "\(name): \(run.output)")
            XCTAssertFalse(FileManager.default.fileExists(atPath: run.folder.appendingPathComponent(results).path), "\(name): \(run.output)")
        }
    }

    /// RNASEQ-EXPORT-DREAM-CLASH-WORDS (`R3.md:91`), a probe: on ~ a + ab with a at bc and ab at c two model columns were named abc,
    /// and dream stopped in variancePartition's words "Contrast names must be unique". The whole generated edger-limma-dream.R
    /// must fit dream on that design, with and without a random term. It needs variancePartition, which
    /// /Volumes/lge_scratch/lge/rnaseq/env-r-dream holds.
    func testTheWholeScriptFitsDreamOnADesignWhoseColumnNamesClash() throws {
        let settings = RNASeqExportSettings(design: ["a", "ab"], contrasts: [.init(factor: "ab", numerator: "c", denominator: "b0")])
        let ids = (1...12).map { "s\($0)" }
        let rows = ids.indices.map { [ids[$0], "m\($0 / 2 + 1)", $0 < 6 ? "a0" : "bc", $0 % 2 == 0 ? "b0" : "c"] }
        let files = ["genes.tsv": genesFile, "samples.tsv": (["sample_id\tanimal\ta\tab"] + rows.map { $0.joined(separator: "\t") }).joined(separator: "\n") + "\n"]
        for random in [false, true] {
            var script = countsLines(ids, raised: [2, 4, 6, 8, 10, 12]) + RNASeqExportTemplates.edgerLimmaDream(settings)
            if random { script = script.replacingOccurrences(of: "random_terms <- character()", with: #"random_terms <- "animal""#) }
            XCTAssertEqual(script.contains(#"random_terms <- "animal""#), random)
            let run = try runR(script, files: files, name: "dream-clash-\(random)")
            print("R dream clash run, random term \(random):\n\(run.output)")
            if run.output.contains("variancePartition is not installed") {
                try ToolAvailability.skipOrFail("variancePartition is missing at \(rscript.path). Set LGE_RNASEQ_ENV to /Volumes/lge_scratch/lge/rnaseq/env-r-dream.")
            }
            XCTAssertEqual(run.status, 0, run.output)
            XCTAssertFalse(run.output.contains("Contrast names must be unique"), run.output)
            XCTAssertTrue(run.output.contains("dream_ab_c_b0: "), run.output)
        }
    }
}
