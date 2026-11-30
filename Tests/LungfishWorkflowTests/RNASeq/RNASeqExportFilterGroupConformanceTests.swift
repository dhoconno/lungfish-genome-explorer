// RNASeqExportFilterGroupConformanceTests.swift - edgeR's gene filter of the export on two contrasted factors, run by the real R
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X1-8, RNASEQ-EXPORT-FILTER-INTERACTION-SMALL-CELL (`R1-BIO.md:73`). `RNASeqExportFilterGroupTests` reads the
// generated filter line and is the default. The Conformance class runs that line with the R of the RNA-seq environment
// (`LGE_RNASEQ_ENV`, else /Volumes/lge_scratch/lge/rnaseq/env). A missing tool is a skip, and a failure with LUNGFISH_REQUIRE_TOOLS=1.

import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

/// The generated filter line of an export whose contrasts test the factors a and b.
private func filterLine() -> String? {
    let twoFactors = RNASeqExportSettings(
        design: ["a", "b"], contrasts: [.init(factor: "a", numerator: "y", denominator: "x"), .init(factor: "b", numerator: "q", denominator: "p")])
    return RNASeqExportTemplates.edgerLimmaDream(twoFactors).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { $0.hasPrefix("keep <- ") }
}

final class RNASeqExportFilterGroupTests: XCTestCase {
    /// The filter takes each contrasted factor in turn as the group, so the interaction of two factors never sets the bar.
    func testEdgersGeneFilterTakesEachContrastedFactorInTurn() throws {
        let line = try XCTUnwrap(filterLine())
        XCTAssertFalse(line.contains("interaction("), line)
        XCTAssertTrue(line.contains("filterByExpr(y, group = coldata[[f]])"), line)
    }
}

final class RNASeqExportFilterGroupConformanceTests: RNASeqExportTestCase {
    private var rscript: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["LGE_RNASEQ_ENV"] ?? "/Volumes/lge_scratch/lge/rnaseq/env", isDirectory: true)
            .appendingPathComponent("bin/Rscript")
    }

    private func runR(_ text: String, name: String) throws -> (status: Int32, output: String) {
        guard FileManager.default.isExecutableFile(atPath: rscript.path) else {
            try ToolAvailability.skipOrFail("No Rscript at \(rscript.path). Set LGE_RNASEQ_ENV to the RNA-seq environment.")
        }
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: folder.appendingPathComponent("filter.R"))
        let log = folder.appendingPathComponent("rscript.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close() }
        let process = Process()
        process.executableURL = rscript
        process.arguments = ["--vanilla", "filter.R"]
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

    /// With contrasts on a (5 x, 5 y) and b (6 p, 4 q) the cell x:q holds one sample. The filter took the interaction as its
    /// group, so a gene seen only in that sample passed. The generated line must drop it and keep a gene seen in the 4 q samples,
    /// the smallest group a contrast compares.
    func testAGeneSeenInTheOneSampleOfACellIsNotKept() throws {
        let filter = try XCTUnwrap(filterLine())
        let text = """
        if (!requireNamespace("edgeR", quietly = TRUE)) {
        cat("edgeR skipped\\n")
        quit(status = 0)
        }
        suppressPackageStartupMessages(library(edgeR))
        set.seed(7)
        coldata <- data.frame(a = factor(rep(c("x", "y"), each = 5)), b = factor(c("p", "p", "p", "p", "q", "p", "p", "q", "q", "q")))
        contrasts <- list(c("a", "y", "x"), c("b", "q", "p"))
        counts <- matrix(rnbinom(100 * 10, mu = 100, size = 10), 100, 10, dimnames = list(sprintf("g%03d", 1:100), paste0("s", 1:10)))
        counts <- rbind(counts, one = c(0, 0, 0, 0, 500, 0, 0, 0, 0, 0), q_only = ifelse(coldata$b == "q", 200, 0))
        host <- rep(TRUE, nrow(counts))
        y <- DGEList(counts)
        \(filter)
        cat(sprintf("smallest cell %d\\n", min(table(interaction(coldata$a, coldata$b)))))
        cat(sprintf("one-sample gene kept %s\\n", keep[rownames(counts) == "one"]))
        cat(sprintf("q-only gene kept %s\\n", keep[rownames(counts) == "q_only"]))
        cat(sprintf("other genes kept %d\\n", sum(keep[1:100])))

        """
        let run = try runR(text, name: "filter-cell")
        print("R filter cell run:\n\(run.output)")
        if run.output.contains("edgeR skipped") {
            try ToolAvailability.skipOrFail("edgeR is missing at \(rscript.path). Set LGE_RNASEQ_ENV to an environment with it.")
        }
        XCTAssertEqual(run.status, 0, run.output)
        for line in ["smallest cell 1\n", "one-sample gene kept FALSE\n", "q-only gene kept TRUE\n", "other genes kept 100\n"] {
            XCTAssertTrue(run.output.contains(line), "\(line)\(run.output)")
        }
    }

    /// With one contrasted factor the filter keeps exactly the genes of the ruled filter, the interaction of that one column
    /// (`rulings/RNASEQ-S1.md:107`), so the results of a single-factor export do not move. Two contrasts on a, b uncontrasted.
    /// X1-8 review SF2: a pin, not a red test, since it passes before row 4 as well.
    func testOneContrastedFactorKeepsTheGenesOfTheRuledFilter() throws {
        let oneFactor = RNASeqExportSettings(
            design: ["b", "a"], contrasts: [.init(factor: "a", numerator: "y", denominator: "x"), .init(factor: "a", numerator: "z", denominator: "x")])
        let filter = try XCTUnwrap(RNASeqExportTemplates.edgerLimmaDream(oneFactor).split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }.first { $0.hasPrefix("keep <- ") })
        let text = """
        if (!requireNamespace("edgeR", quietly = TRUE)) {
        cat("edgeR skipped\\n")
        quit(status = 0)
        }
        suppressPackageStartupMessages(library(edgeR))
        set.seed(7)
        coldata <- data.frame(a = factor(c(rep("x", 6), rep("y", 4), rep("z", 2))), b = factor(rep(c("p", "q"), 6)))
        contrasts <- list(c("a", "y", "x"), c("a", "z", "x"))
        counts <- matrix(rnbinom(100 * 12, mu = 100, size = 10), 100, 12, dimnames = list(sprintf("g%03d", 1:100), paste0("s", 1:12)))
        extra <- t(sapply(1:12, function(k) c(rep(300, k), rep(0, 12 - k))))
        dimnames(extra) <- list(paste0("k", 1:12), colnames(counts))
        counts <- rbind(counts, extra)
        host <- rep(TRUE, nrow(counts))
        y <- DGEList(counts)
        \(filter)
        ruled <- filterByExpr(y, group = interaction(coldata[, "a", drop = FALSE], drop = TRUE)) | !host
        cat(sprintf("one factor same as ruled %s\\n", identical(keep, ruled)))
        cat(sprintf("genes kept %d of %d\\n", sum(keep), length(keep)))

        """
        let run = try runR(text, name: "filter-one-factor")
        print("R filter one factor run:\n\(run.output)")
        if run.output.contains("edgeR skipped") {
            try ToolAvailability.skipOrFail("edgeR is missing at \(rscript.path). Set LGE_RNASEQ_ENV to an environment with it.")
        }
        XCTAssertEqual(run.status, 0, run.output)
        XCTAssertTrue(run.output.contains("one factor same as ruled TRUE\n"), run.output)
    }
}
