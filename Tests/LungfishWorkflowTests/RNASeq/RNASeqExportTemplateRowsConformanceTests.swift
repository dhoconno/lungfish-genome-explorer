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
}
