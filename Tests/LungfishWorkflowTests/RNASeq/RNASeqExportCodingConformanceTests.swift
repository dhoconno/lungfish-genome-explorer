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

    /// The generated block that gives the model internal names, or nothing where a script has none (before Codex R3-4).
    private func internalNames(_ text: [String]) -> String {
        guard let from = text.firstIndex(where: { $0.hasPrefix("model_labels <- ") }),
              let to = text.firstIndex(where: { $0.hasPrefix("label <- function(") }) else { return "" }
        return text[from...to].joined(separator: "\n")
    }

    /// Two factors whose name and level run together into one column name: a at a0 and bc, ab at b0 and c, so ~ a + ab has two
    /// columns named abc. g1-g20 go up 1 with a at bc and down 1 with ab at c, and g21-g60 do not change.
    private let clashData = """
        set.seed(7)
        coldata <- data.frame(animal = factor(rep(paste0("m", 1:6), each = 2)), a = factor(rep(c("a0", "bc"), each = 6)), ab = factor(rep(c("b0", "c"), 6)), row.names = paste0("s", 1:12))
        mu <- 500 * 2^outer(rep(c(1, 0), c(20, 40)), (coldata$a == "bc") - (coldata$ab == "c"))
        counts <- matrix(as.integer(rnbinom(60 * 12, mu = mu, size = 50)), 60, 12, dimnames = list(paste0("g", 1:60), rownames(coldata)))
        host <- rep(TRUE, 60)
        model_terms <- c("a", "ab")
        random_terms <- "animal"
        padj_cutoff <- 0.05
        contrasts <- list(c("ab", "c", "b0"))
        """

    /// Codex R3-5: a samples.tsv column named F1_ fitted as a random term kept its name while condition took the alias F1_ too,
    /// so coldata[["F1_"]] gave condition. The generated block must give condition another alias and leave F1_ its own column.
    func testTheInternalNamesSkipAColumnTheModelKeepsUnderItsOwnName() throws {
        let renaming = internalNames(lines)
        let text = """
        coldata <- data.frame(condition = factor(rep(c("x", "y"), 6)), F1_ = factor(rep(paste0("m", 1:6), each = 2)), row.names = paste0("s", 1:12))
        model_terms <- "condition"
        random_terms <- "F1_"
        contrasts <- list(c("condition", "y", "x"))
        \(renaming)
        cat(sprintf("names %s\\n", paste(names(coldata), collapse = " ")))
        cat(sprintf("random %s\\n", identical(as.character(coldata[["F1_"]]), rep(paste0("m", 1:6), each = 2))))
        cat(sprintf("fixed %s\\n", identical(as.character(coldata[[model_terms]]), rep(c("x", "y"), 6))))
        cat(sprintf("label %s\\n", label(contrasts[[1]])))

        """
        let run = try runR(text, name: "aliases")
        print("R alias run:\n\(run.output)")
        XCTAssertEqual(run.status, 0, run.output)
        for line in ["random TRUE\n", "fixed TRUE\n", "label condition_y_x\n"] { XCTAssertTrue(run.output.contains(line), "\(line)\(run.output)") }
        XCTAssertFalse(run.output.contains("names F1_ F1_"), run.output)
    }

    /// Codex R3-5: an edited script with condition:a_b:c and condition:a:b_c would overwrite one table with the other. The generated
    /// read block must stop in words that name both contrasts, before it reads a table.
    func testTheReadBlockStopsOnTwoContrastsThatWriteTheSameFiles() throws {
        let text = """
        design_terms <- "condition"
        batch_column <- NULL
        contrasts <- list(c("condition", "a_b", "c"), c("condition", "a", "b_c"))
        \(RNASeqExportTemplates.readBlock)

        """
        let run = try runR(text, name: "same-files")
        print("R same-files run:\n\(run.output)")
        XCTAssertEqual(run.status, 1, run.output)
        XCTAssertTrue(run.output.contains("The contrasts condition:a_b:c and condition:a:b_c both write their results to files named condition_a_b_c, so one would overwrite the other."), run.output)
        // Codex R3-6: names that differ only in case are one file on a Mac disk.
        let cased = text.replacingOccurrences(of: #"list(c("condition", "a_b", "c"), c("condition", "a", "b_c"))"#,
                                              with: #"list(c("condition", "Treated", "control"), c("condition", "treated", "control"))"#)
        let caseRun = try runR(cased, name: "same-files-case")
        print("R same-files case run:\n\(caseRun.output)")
        XCTAssertEqual(caseRun.status, 1, caseRun.output)
        XCTAssertTrue(caseRun.output.contains("The contrasts condition:Treated:control and condition:treated:control both write their results to files named "
            + "condition_Treated_control and condition_treated_control, which a Mac disk takes for one name, so one would overwrite the other."), caseRun.output)
    }

    /// Codex R3-7, S1: the read block let R guess the type of counts.tsv's gene_id column, so with ids that all look numeric 007
    /// became 7 while genes.tsv kept 007, and the not-host gene 007 counted as host in the size factors and library sizes. The
    /// generated read block must keep 007 and leave it out of the host rows, with the counts still numbers.
    func testTheReadBlockKeepsGeneIdsThatLookNumericAsWritten() throws {
        let text = """
        writeLines(c("gene_id\\ts1\\ts2", "007\\t5\\t6", "010\\t7\\t8", "011\\t9\\t10"), "counts.tsv")
        writeLines(c("gene_id\\tnot_host", "007\\ttrue", "010\\tfalse", "011\\tfalse"), "genes.tsv")
        writeLines(c("sample_id\\tcondition", "s1\\tx", "s2\\ty"), "samples.tsv")
        design_terms <- "condition"
        batch_column <- NULL
        contrasts <- list(c("condition", "y", "x"))
        \(RNASeqExportTemplates.readBlock)
        cat(sprintf("rows %s\\n", paste(rownames(counts), collapse = " ")))
        cat(sprintf("not host %s\\n", paste(rownames(counts)[!host], collapse = " ")))
        cat(sprintf("counts numeric %s %d\\n", is.numeric(counts), sum(counts)))

        """
        let run = try runR(text, name: "gene-ids")
        print("R gene-ids run:\n\(run.output)")
        XCTAssertEqual(run.status, 0, run.output)
        for line in ["rows 007 010 011\n", "not host 007\n", "counts numeric TRUE 45\n"] { XCTAssertTrue(run.output.contains(line), "\(line)\(run.output)") }
    }

    /// Codex R3-6: the sva step took every column of samples.tsv named like ^SV[0-9]+$ into the model, so an unused column SV999
    /// entered the fit, and it wrote its own SV1 over a column of that name, here a design term. The generated sva lines must put
    /// only the columns they add into model_terms, under names no column of samples.tsv holds.
    func testSvaPutsOnlyTheColumnsItAddsIntoTheModel() throws {
        let from = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("norm <- cpm(") })
        let to = try XCTUnwrap(lines[from...].firstIndex { $0.hasPrefix("model_terms <- c(batch_column, ") })
        let section = lines[from...to].joined(separator: "\n")
        let helpers = try helper
        let text = """
        if (!requireNamespace("sva", quietly = TRUE) || !requireNamespace("edgeR", quietly = TRUE)) {
        cat("sva skipped\\n")
        quit(status = 0)
        }
        suppressPackageStartupMessages({ library(edgeR); library(sva) })
        \(helpers)
        set.seed(5)
        coldata <- data.frame(batch = factor(rep(c("b1", "b2", "b3"), each = 4)), a = factor(rep(c("x", "y"), 6)), SV1 = factor(rep(c("p", "p", "q", "q"), 3)), SV999 = rnorm(12))
        batch_column <- "batch"
        design_terms <- c("a", "SV1")
        n <- 500
        shift <- matrix(rnorm(n * 3), n, 3)[, as.integer(coldata$batch)] + outer(rnorm(n), rnorm(12))
        counts <- matrix(rnbinom(n * 12, mu = 200 * 2^(shift + outer(rep(c(1, 0), c(50, n - 50)), coldata$a == "y")), size = 20), n, 12)
        host <- rep(TRUE, n)
        original <- as.character(coldata$SV1)
        \(section)
        cat(sprintf("\\nn_sv %d\\n", n_sv))   # svaseq ends its iteration line with no newline
        cat(sprintf("terms %s\\n", paste(model_terms, collapse = " ")))
        cat(sprintf("design SV1 kept %s\\n", identical(as.character(coldata$SV1), original)))
        cat(sprintf("added %d\\n", length(setdiff(model_terms, c(batch_column, design_terms)))))

        """
        let run = try runR(text, name: "sv-columns")
        print("R sv-columns run:\n\(run.output)")
        if run.output.contains("sva skipped") {
            try ToolAvailability.skipOrFail("sva or edgeR is missing at \(rscript.path). Set LGE_RNASEQ_ENV to an environment with both.")
        }
        XCTAssertEqual(run.status, 0, run.output)
        XCTAssertFalse(run.output.contains("SV999"), run.output)
        XCTAssertTrue(run.output.contains("design SV1 kept TRUE\n"), run.output)
        let count = run.output.split(separator: "\n").first { $0.hasPrefix("n_sv ") }.map { String($0.dropFirst(5)) }
        XCTAssertTrue(run.output.contains("added \(count ?? "?")\n"), run.output)
        // Codex R3-7: the SV1 clash is only tested when sva adds at least one column, as the data here are made to give it.
        XCTAssertGreaterThanOrEqual(Int(count ?? "") ?? 0, 1, run.output)
    }

    /// Codex R3-4, S1 under the default coding: DESeq2 names its columns by paste0(factor, level), so with ~ a + ab it gave a's
    /// column as ab_c_vs_b0, +0.990 where the truth is -0.998. The generated lines from the internal names to results() must give
    /// ab's c over b0, -1 for g1-g20 against g41-g60.
    func testDESeq2TestsTheContrastsFactorWhenTwoColumnNamesClash() throws {
        let deseq2 = RNASeqExportTemplates.deseq2(RNASeqExportSettings(design: ["a", "ab"], contrasts: [.init(factor: "ab", numerator: "c", denominator: "b0")]))
            .split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        let from = try XCTUnwrap(deseq2.firstIndex { $0.hasPrefix("model_labels <- ") } ?? deseq2.firstIndex { $0.hasPrefix("dds <- ") })
        let to = try XCTUnwrap(deseq2.firstIndex { $0.hasPrefix("res <- ") })
        let section = deseq2[from...to].joined(separator: "\n")
        let helpers = try helper
        let text = """
        if (!requireNamespace("DESeq2", quietly = TRUE)) {
        cat("deseq2 skipped\\n")
        quit(status = 0)
        }
        suppressPackageStartupMessages(library(DESeq2))
        \(helpers)
        \(clashData)
        \(section)
        cat(sprintf("deseq2 %.3f\\n", mean(res$log2FoldChange[1:20]) - mean(res$log2FoldChange[41:60])))
        }

        """
        let run = try runR(text, name: "deseq2-clash")
        print("R DESeq2 clash run:\n\(run.output)")
        if run.output.contains("deseq2 skipped") {
            try ToolAvailability.skipOrFail("DESeq2 is missing at \(rscript.path). Set LGE_RNASEQ_ENV to an environment with it.")
        }
        XCTAssertEqual(run.status, 0, run.output)
        let value = run.output.split(separator: "\n").first { $0.hasPrefix("deseq2 ") }.flatMap { Double($0.split(separator: " ")[1]) }
        XCTAssertLessThan(value ?? 9, -0.5, run.output)
    }

    /// Codex R3-4: on the same clash dream stopped with "Contrast names must be unique", with and without a random animal. With
    /// the internal names the generated dream lines must run and give ab's c over b0, -1 for g1-g20 against g41-g60.
    func testDreamRunsAndTestsTheContrastsFactorWhenTwoColumnNamesClash() throws {
        let designLine = try XCTUnwrap(lines.first { $0.hasPrefix("design_formula <- ") })
        let dreamLine = try XCTUnwrap(lines.first { $0.hasPrefix("dream_formula <- ") })
        let from = try XCTUnwrap(lines.firstIndex(of: dreamLine)) + 1
        let to = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("report(data.frame(gene_id = rownames(td), td,") })
        let section = lines[from..<to].joined(separator: "\n")
        let (helpers, renaming) = (try helper, internalNames(lines))
        let text = """
        if (!requireNamespace("variancePartition", quietly = TRUE) || !requireNamespace("edgeR", quietly = TRUE)) {
        cat("dream skipped\\n")
        quit(status = 0)
        }
        suppressPackageStartupMessages({ library(edgeR); library(limma); library(variancePartition) })
        \(helpers)
        \(clashData)
        y <- DGEList(counts)
        keep <- rep(TRUE, nrow(counts))
        \(renaming)
        \(designLine)
        for (random_part in list(character(), paste0("(1|", random_terms, ")"))) {
        \(dreamLine)
        \(section)
        cat(sprintf("dream %d %s %.3f\\n", length(random_part), colnames(fit$coefficients)[coef], mean(td$logFC[1:20]) - mean(td$logFC[41:60])))
        }
        }

        """
        let run = try runR(text, name: "dream-clash")
        print("R dream clash run:\n\(run.output)")
        if run.output.contains("dream skipped") {
            try ToolAvailability.skipOrFail("variancePartition or edgeR is missing at \(rscript.path). Set LGE_RNASEQ_ENV to an environment with both.")
        }
        XCTAssertEqual(run.status, 0, run.output)
        let fits = run.output.split(separator: "\n").filter { $0.hasPrefix("dream ") }.map { $0.split(separator: " ") }
        XCTAssertEqual(fits.count, 2, run.output)
        for fit in fits where fit.count == 4 { XCTAssertLessThan(Double(fit[3]) ?? 9, -0.5, run.output) }
    }

    /// Codex R3-3: under contr.SAS, z is the reference, so DESeq2 fitted ay as y - z, named it a_y_vs_x from the first level, and
    /// results(contrast = c("a", "y", "x")) gave it with no error. The generated DESeq2 lines, from the dataset to results(), must
    /// give y over x, a log2 fold change of 1 for g1-g20 against g41-g60, and leave the session's setting as it was.
    func testUnderSASCodingDESeq2GivesTheRequestedDifference() throws {
        let deseq2 = RNASeqExportTemplates.deseq2(RNASeqExportSettings(design: ["a"], contrasts: [.init(factor: "a", numerator: "y", denominator: "x")]))
            .split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        let from = try XCTUnwrap(deseq2.firstIndex { $0.hasPrefix("dds <- ") })
        let to = try XCTUnwrap(deseq2.firstIndex { $0.hasPrefix("res <- ") })
        let section = deseq2[from...to].joined(separator: "\n")
        let helpers = try helper
        let text = """
        options(contrasts = c("contr.SAS", "contr.poly"))
        if (!requireNamespace("DESeq2", quietly = TRUE)) {
        cat("deseq2 skipped\\n")
        quit(status = 0)
        }
        suppressPackageStartupMessages(library(DESeq2))
        \(helpers)
        set.seed(3)
        coldata <- data.frame(a = factor(rep(c("x", "y", "z"), 4)), row.names = paste0("s", 1:12))
        mu <- 500 * 2^outer(rep(c(1, 0), c(20, 40)), c(x = 0, y = 1, z = 2)[as.character(coldata$a)])
        counts <- matrix(as.integer(rnbinom(60 * 12, mu = mu, size = 50)), 60, 12, dimnames = list(paste0("g", 1:60), rownames(coldata)))
        host <- rep(TRUE, 60)
        model_terms <- "a"
        padj_cutoff <- 0.05
        contrasts <- list(c("a", "y", "x"))
        \(section)
        cat(sprintf("deseq2 %.3f\\n", mean(res$log2FoldChange[1:20]) - mean(res$log2FoldChange[41:60])))
        }
        cat(sprintf("session %s\\n", getOption("contrasts")[1]))

        """
        let run = try runR(text, name: "sas")
        print("R SAS run:\n\(run.output)")
        if run.output.contains("deseq2 skipped") {
            try ToolAvailability.skipOrFail("DESeq2 is missing at \(rscript.path). Set LGE_RNASEQ_ENV to an environment with it.")
        }
        XCTAssertEqual(run.status, 0, run.output)
        XCTAssertTrue(run.output.contains("session contr.SAS\n"), run.output)
        let value = run.output.split(separator: "\n").first { $0.hasPrefix("deseq2 ") }.flatMap { Double($0.split(separator: " ")[1]) }
        XCTAssertGreaterThan(value ?? -9, 0.5, run.output)
    }

    /// Codex R3-3: a session contrast that gives a three-level batch one column took the ranks of sva's full and null models from
    /// 4 and 3 to 3 and 2, and num.sv found 1 surrogate variable where treatment coding finds 2. The generated sva lines of
    /// edger-limma-dream.R, run in the session and run under treatment coding, must give the same count and ranks.
    func testUnderAContrastThatGivesTheBatchOneColumnSvaKeepsItsRanksAndCount() throws {
        let from = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("norm <- cpm(") })
        let to = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("n_sv <- num.sv(") })
        let section = lines[from...to].joined(separator: "\n")
        let helpers = try helper
        let text = """
        contr.one <- function(n, contrasts = TRUE, sparse = FALSE) {
        levs <- if (is.numeric(n) && length(n) == 1L) as.character(seq_len(n)) else n
        matrix(seq_along(levs) - 1, ncol = 1, dimnames = list(levs, NULL))
        }
        if (!requireNamespace("sva", quietly = TRUE) || !requireNamespace("edgeR", quietly = TRUE)) {
        cat("sva skipped\\n")
        quit(status = 0)
        }
        suppressPackageStartupMessages({ library(edgeR); library(sva) })
        \(helpers)
        set.seed(5)
        coldata <- data.frame(batch = factor(rep(c("b1", "b2", "b3"), each = 4)), a = factor(rep(c("x", "y"), 6)))
        batch_column <- "batch"
        design_terms <- "a"
        n <- 500
        shift <- matrix(rnorm(n * 3), n, 3)[, as.integer(coldata$batch)] + outer(rnorm(n), rnorm(12))
        counts <- matrix(rnbinom(n * 12, mu = 200 * 2^(shift + outer(rep(c(1, 0), c(50, n - 50)), coldata$a == "y")), size = 20), n, 12)
        host <- rep(TRUE, n)
        run <- function() {
        \(section)
        c(n_sv, qr(mod)$rank, qr(mod0)$rank)
        }
        treatment <- with_treatment(run())
        options(contrasts = c("contr.one", "contr.poly"))
        session <- run()
        cat(sprintf("sva treatment %s, session %s: %s\\n", paste(treatment, collapse = " "), paste(session, collapse = " "), if (identical(treatment, session)) "same" else "differs"))

        """
        let run = try runR(text, name: "sva")
        print("R sva run:\n\(run.output)")
        if run.output.contains("sva skipped") {
            try ToolAvailability.skipOrFail("sva or edgeR is missing at \(rscript.path). Set LGE_RNASEQ_ENV to an environment with both.")
        }
        XCTAssertEqual(run.status, 0, run.output)
        XCTAssertTrue(run.output.contains(": same\n"), run.output)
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
