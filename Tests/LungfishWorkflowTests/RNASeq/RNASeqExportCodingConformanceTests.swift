// RNASeqExportCodingConformanceTests.swift - The column each exported fit tests, run by the real R (lane R3 fix round)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// `RNASeqExportDesignTests` pins the generated lines and is the default. This class runs those lines, cut from the scripts as the
// export writes them, with the R of the RNA-seq environment (`LGE_RNASEQ_ENV`, else /Volumes/lge_scratch/lge/rnaseq/env). A
// missing tool is a skip, and a failure with LUNGFISH_REQUIRE_TOOLS=1.
//
// Codex R3 item 1: under options(contrasts = c("contr.sum", "contr.poly")) the column taken by its assign index was a deviation from
// the mean, so levels x, y and z with means 1, 4 and 7 gave -3 for the requested y over x of +3. Item 2: on designs with no name
// clash, the column each fit tests is the one paste0(factor, level) names among the fitted coefficients, for limma and, when
// variancePartition is installed, for dream with a random animal.

import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

final class RNASeqExportCodingConformanceTests: RNASeqExportTestCase {
    private var rscript: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["LGE_RNASEQ_ENV"] ?? "/Volumes/lge_scratch/lge/rnaseq/env", isDirectory: true)
            .appendingPathComponent("bin/Rscript")
    }

    /// An export of `~ batch + a` that tests y over x, so the edgeR script holds the check, the edgeR loop and the dream loop.
    private var script: String {
        RNASeqExportTemplates.edgerLimmaDream(RNASeqExportSettings(
            design: ["batch", "a"], contrasts: [.init(factor: "a", numerator: "y", denominator: "x")], batch: "batch", batchCorrection: .combatSeq))
    }

    private var lines: [String] {
        script.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// The generated lines from the last `cd <- coldata` before `last` up to `last`, which is left out unless `through` is set.
    /// `occurrence` 1 takes the second such line. Lines that need the counts, the dream fit's own, are left out with `dropping`.
    private func cut(endingAt last: String, through: Bool, occurrence: Int = 0, dropping: [String] = []) throws -> String {
        let ends = lines.indices.filter { lines[$0].hasPrefix(last) }
        XCTAssertGreaterThan(ends.count, occurrence, last)
        guard ends.count > occurrence else { return "" }
        let end = ends[occurrence]
        let start = try XCTUnwrap(lines[..<end].lastIndex(of: "cd <- coldata"), last)
        return lines[start..<(through ? end + 1 : end)].filter { line in !dropping.contains { line.hasPrefix($0) } }.joined(separator: "\n")
    }

    private var helper: String {
        // contrast_column and with_treatment, the two helpers every generated fit line may call.
        get throws {
            try ["contrast_column <- function(", "with_treatment <- function("].map { prefix in try XCTUnwrap(lines.first { $0.hasPrefix(prefix) }, prefix) }
                .joined(separator: "\n")
        }
    }

    private var fitLines: String {
        get throws { try cut(endingAt: "coef <- contrast_column(design, unique(model_terms), cn, cd)", through: true) }
    }

    private var dreamLines: String {
        get throws {
            // The second coef line is the dream loop's, matched by its start so the wrapper around its model matrix may change.
            try cut(endingAt: "coef <- contrast_column(", through: true, occurrence: 1, dropping: ["yk <-", "vobj <-", "fit <-"])
        }
    }

    private func runR(_ text: String, name: String) throws -> (status: Int32, output: String) {
        guard FileManager.default.isExecutableFile(atPath: rscript.path) else {
            try ToolAvailability.skipOrFail("No Rscript at \(rscript.path). Set LGE_RNASEQ_ENV to the RNA-seq environment.")
        }
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: folder.appendingPathComponent("coding.R"))
        let log = folder.appendingPathComponent("rscript.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close() }
        let process = Process()
        process.executableURL = rscript
        process.arguments = ["--vanilla", "coding.R"]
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

    /// Under sum coding the check, the edgeR and limma loop and the dream loop each take the column ay, and its estimate is the
    /// requested difference y - x = +3, not the deviation of x from the mean (-3).
    func testUnderSumCodingTheCheckAndEveryFitTestTheRequestedDifference() throws {
        let check = try cut(endingAt: "cost <- variance(terms, cn, cd) / variance(others, cn, cd)", through: false)
        let (contrastColumn, fit, dream) = (try helper, try fitLines, try dreamLines)
        let text = """
        options(contrasts = c("contr.sum", "contr.poly"))
        \(contrastColumn)
        coldata <- data.frame(batch = factor(rep(c("1", "2"), 6)), a = factor(rep(c("x", "y", "z"), each = 4)))
        cn <- c("a", "y", "x")
        y <- unname(c(x = 1, y = 4, z = 7)[as.character(coldata$a)] + c("1" = 0, "2" = 2)[as.character(coldata$batch)])
        report <- function(part, x, column) cat(sprintf("%s %s %.4f\\n", part, colnames(x)[column], lm.fit(x, y)$coefficients[column]))
        \(check)
        x <- model.matrix(~ batch + a, cd)
        report("check", x, contrast_column(x, c("batch", "a"), cn, cd))
        model_terms <- c("batch", "a")
        design_formula <- ~ batch + a
        \(fit)
        report("fit", design, coef)
        \(dream)
        report("dream", model.matrix(design_formula, cd), coef)

        """
        let run = try runR(text, name: "sum")
        XCTAssertEqual(run.status, 0, run.output)
        for part in ["check", "fit", "dream"] {
            XCTAssertTrue(run.output.contains("\(part) ay 3.0000\n"), "\(part):\n\(run.output)")
        }
    }

    /// The real dream fit under sum coding, with no random term and with a random animal. At d982aed83 the coding set on the
    /// factor did not reach dream's own model, and an end-to-end run gave 66 up and 79 down where the truth is 83 up and 70 down
    /// (cor -0.970). The generated dream section runs from the line after dream_formula to the topTable line, and the estimate of
    /// the tested column must be near the true log2 fold change of y over x, 1, under the column name ay.
    func testUnderSumCodingTheRealDreamFitEstimatesTheRequestedDifference() throws {
        let from = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("dream_formula <- as.formula(") }) + 1
        let to = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("report(data.frame(gene_id = rownames(td), td,") })
        let section = lines[from..<to].joined(separator: "\n")
        let contrastColumn = try helper
        let text = """
        options(contrasts = c("contr.sum", "contr.poly"))
        if (!requireNamespace("variancePartition", quietly = TRUE) || !requireNamespace("edgeR", quietly = TRUE)) {
        cat("dream skipped\\n")
        quit(status = 0)
        }
        suppressPackageStartupMessages({ library(edgeR); library(limma); library(variancePartition) })
        \(contrastColumn)
        set.seed(3)
        coldata <- data.frame(animal = factor(rep(paste0("m", 1:6), each = 2)), batch = factor(rep(c("1", "2"), 6)), a = factor(rep(c("x", "y", "z"), 4)))
        # g1-g10 change with a (log2 0, 1 and 2 at x, y and z), and g11-g30 do not. A change shared by every gene would leave with
        # the library size, so the estimate is that of g1-g10 against g21-g30, 1 for y over x.
        mu <- 500 * 2^outer(rep(c(1, 0), c(10, 20)), c(x = 0, y = 1, z = 2)[as.character(coldata$a)])
        counts <- matrix(rnbinom(30 * 12, mu = mu, size = 50), 30, 12, dimnames = list(paste0("g", 1:30), paste0("s", 1:12)))
        y <- DGEList(counts)
        keep <- rep(TRUE, nrow(counts))
        contrasts <- list(c("a", "y", "x"))
        model_terms <- c("batch", "a")
        design_formula <- ~ batch + a
        for (dream_formula in list(~ batch + a, ~ batch + a + (1 | animal))) {
        \(section)
        cat(sprintf("dream %s %.3f\\n", colnames(fit$coefficients)[coef], mean(fit$coefficients[1:10, coef]) - mean(fit$coefficients[21:30, coef])))
        }
        }

        """
        let run = try runR(text, name: "dream")
        print("R dream run:\n\(run.output)")
        if run.output.contains("dream skipped") {
            try ToolAvailability.skipOrFail("variancePartition or edgeR is missing at \(rscript.path). Set LGE_RNASEQ_ENV to an environment with both.")
        }
        XCTAssertEqual(run.status, 0, run.output)
        let fits = run.output.split(separator: "\n").filter { $0.hasPrefix("dream ") }.map { $0.split(separator: " ") }
        XCTAssertEqual(fits.count, 2, run.output)
        for fit in fits where fit.count == 3 {
            XCTAssertEqual(fit[1], "ay", run.output)
            XCTAssertGreaterThan(Double(fit[2]) ?? -9, 0.5, run.output)
        }
    }

    /// Codex R3-2: a session contrast that gives a three-level batch one column. At 7e38105fe dream fitted under treatment coding
    /// but took its index from a model matrix built under the session's contrast, so it reported batchb3 as ay, and edgeR and limma
    /// fitted ~ batch + a with one batch column. Through the generated lines, the edgeR and limma design must keep all 5 columns of
    /// ~ batch + a and test ay. dream, with no random term and with a random animal, must test ay among 5 columns with an estimate
    /// near 1. The session's setting must come back afterwards.
    func testUnderAContrastThatGivesTheBatchOneColumnEveryFitKeepsTheModelAndTheColumn() throws {
        let from = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("dream_formula <- as.formula(") }) + 1
        let to = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("report(data.frame(gene_id = rownames(td), td,") })
        let section = lines[from..<to].joined(separator: "\n")
        let (helpers, fitCut) = (try helper, try fitLines)
        let text = """
        contr.one <- function(n, contrasts = TRUE, sparse = FALSE) {
        levs <- if (is.numeric(n) && length(n) == 1L) as.character(seq_len(n)) else n
        matrix(seq_along(levs) - 1, ncol = 1, dimnames = list(levs, NULL))
        }
        options(contrasts = c("contr.one", "contr.poly"))
        if (!requireNamespace("variancePartition", quietly = TRUE) || !requireNamespace("edgeR", quietly = TRUE)) {
        cat("dream skipped\\n")
        quit(status = 0)
        }
        suppressPackageStartupMessages({ library(edgeR); library(limma); library(variancePartition) })
        \(helpers)
        set.seed(3)
        coldata <- data.frame(animal = factor(rep(paste0("m", 1:6), each = 2)), batch = factor(rep(c("b1", "b2", "b3"), 4)), a = factor(rep(c("x", "y", "z"), each = 4)))
        mu <- 500 * 2^outer(rep(c(1, 0), c(10, 20)), c(x = 0, y = 1, z = 2)[as.character(coldata$a)])
        counts <- matrix(rnbinom(30 * 12, mu = mu, size = 50), 30, 12, dimnames = list(paste0("g", 1:30), paste0("s", 1:12)))
        y <- DGEList(counts)
        keep <- rep(TRUE, nrow(counts))
        cn <- c("a", "y", "x")
        contrasts <- list(cn)
        model_terms <- c("batch", "a")
        design_formula <- ~ batch + a
        \(fitCut)
        cat(sprintf("fit %s %d\\n", colnames(design)[coef], ncol(design)))
        for (dream_formula in list(~ batch + a, ~ batch + a + (1 | animal))) {
        \(section)
        cat(sprintf("dream %s %d %.3f\\n", colnames(fit$coefficients)[coef], ncol(fit$coefficients), mean(fit$coefficients[1:10, coef]) - mean(fit$coefficients[21:30, coef])))
        }
        }
        cat(sprintf("session %s\\n", getOption("contrasts")[1]))

        """
        let run = try runR(text, name: "one-column")
        print("R one-column run:\n\(run.output)")
        if run.output.contains("dream skipped") {
            try ToolAvailability.skipOrFail("variancePartition or edgeR is missing at \(rscript.path). Set LGE_RNASEQ_ENV to an environment with both.")
        }
        XCTAssertEqual(run.status, 0, run.output)
        XCTAssertTrue(run.output.contains("fit ay 5\n"), run.output)
        XCTAssertTrue(run.output.contains("session contr.one\n"), run.output)
        let fits = run.output.split(separator: "\n").filter { $0.hasPrefix("dream ") }.map { $0.split(separator: " ") }
        XCTAssertEqual(fits.count, 2, run.output)
        for fit in fits where fit.count == 4 {
            XCTAssertEqual(fit[1], "ay", run.output)
            XCTAssertEqual(fit[2], "5", run.output)
            XCTAssertGreaterThan(Double(fit[3]) ?? -9, 0.5, run.output)
        }
    }

    /// On designs with no name clash, in either term order and with either level as the reference, the index the fit loop takes
    /// is the place of paste0(factor, level) among limma's fitted coefficients, and the dream loop's is that among dream's.
    func testTheTestedIndexIsTheNamedColumnOfTheFittedCoefficients() throws {
        let (contrastColumn, fit, dream) = (try helper, try fitLines, try dreamLines)
        let text = """
        \(contrastColumn)
        set.seed(1)
        coldata <- data.frame(animal = factor(rep(paste0("m", 1:6), each = 2)), b = factor(rep(c("q", "p"), 6)), a = factor(rep(c("x", "y", "z"), 4)))
        E <- matrix(rnorm(20 * 12), 20, 12, dimnames = list(paste0("g", 1:20), paste0("s", 1:12)))
        has_limma <- requireNamespace("limma", quietly = TRUE)
        has_dream <- requireNamespace("variancePartition", quietly = TRUE)
        cases <- list(list(c("b", "a"), c("a", "y", "z")), list(c("a", "b"), c("a", "x", "y")), list(c("a", "b"), c("b", "q", "p")), list(c("b", "a"), c("a", "z", "x")))
        for (case in cases) {
        model_terms <- case[[1]]
        cn <- case[[2]]
        design_formula <- as.formula(paste("~", paste(model_terms, collapse = " + ")))
        expected <- paste0(cn[1], cn[2])
        label <- paste(paste(model_terms, collapse = "+"), paste(cn, collapse = "_"))
        \(fit)
        fitted <- if (has_limma) colnames(limma::lmFit(E, design)$coefficients) else rownames(lm.fit(design, t(E))$coefficients)
        cat(sprintf("%s %s: %s\\n", if (has_limma) "limma" else "lm", label, if (identical(which(fitted == expected), coef)) "holds" else "MOVED"))
        if (has_dream) {
        \(dream)
        dream_formula <- as.formula(paste("~", paste(c(model_terms, "(1|animal)"), collapse = " + ")))
        fitted <- colnames(suppressMessages(suppressWarnings(variancePartition::dream(E, dream_formula, cd)))$coefficients)
        cat(sprintf("dream %s: %s\\n", label, if (identical(which(fitted == expected), coef)) "holds" else "MOVED"))
        }
        }
        if (!has_dream) cat("dream skipped, variancePartition is not installed\\n")

        """
        let run = try runR(text, name: "pin")
        print("R pin run:\n\(run.output)")   // the log shows which fits ran
        XCTAssertEqual(run.status, 0, run.output)
        XCTAssertFalse(run.output.contains("MOVED"), run.output)
        XCTAssertEqual(run.output.components(separatedBy: ": holds\n").count - 1, run.output.contains("dream skipped") ? 4 : 8, run.output)
    }
}
