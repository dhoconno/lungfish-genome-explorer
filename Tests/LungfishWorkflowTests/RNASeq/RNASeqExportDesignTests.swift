// RNASeqExportDesignTests.swift - The design check before a batch step, and the cutoff the DESeq2 template holds (Phase 5.1 lane RS-HANDOFF)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// ADJ-BULK C7 N1 (`SCR/rulings/ADJ-BULK.md:104-107`) and C5 N1 (`:82-85`). A batch nested in or equal to a level of a design
// factor, or holding only whole levels of it so that `~ batch + design` loses full rank, refuses ComBat-seq and sva.

import XCTest
@testable import LungfishWorkflow

final class RNASeqExportDesignTests: XCTestCase {
    typealias Step = RNASeqExportSettings.BatchCorrection

    /// The contrast compares two levels of the last design term. `levels` names two the sheet holds, `D3` and `Dm8` for `c7` and
    /// `g1` and `g2` for `groups`, because the check now refuses a contrast level that the column does not hold.
    private func settings(
        _ step: Step, batch: String? = "batch", design: [String] = ["day"], levels: (String, String) = ("D3", "Dm8")
    ) -> RNASeqExportSettings {
        RNASeqExportSettings(
            design: design, contrasts: [.init(factor: design.last ?? "day", numerator: levels.0, denominator: levels.1)], batch: batch,
            batchCorrection: step)
    }

    /// Four animals on six days, as C7: batch B holds exactly days 3 and 10, which is eight samples.
    private var c7: RNASeqExportSampleTable {
        var rows: [[String]] = []
        for animal in 1...4 {
            for day in ["Dm8", "D1", "D3", "D5", "D7", "D10"] {
                rows.append(["a\(animal)-\(day)", "a\(animal)", day, ["D3", "D10"].contains(day) ? "B" : "A"])
            }
        }
        return RNASeqExportSampleTable(columns: ["sample_id", "animal", "day", "batch"], rows: rows)
    }

    private func groups(batches: [String]) -> RNASeqExportSampleTable {
        RNASeqExportSampleTable(columns: ["sample_id", "group", "batch"], rows: batches.enumerated().map { index, batch in
            ["S\(index + 1)", index < 6 ? "g1" : "g2", batch]
        })
    }

    func testAC7ShapedSheetRefusesCombatSeqAndSva() {
        for step in [Step.combatSeq, .sva] {
            XCTAssertThrowsError(try RNASeqExportDesignCheck.check(settings(step), samples: c7)) {
                let words = $0.localizedDescription
                for needle in ["batch", "day", "D3", "D10", step.rawValue, "full rank"] {
                    XCTAssertTrue(words.contains(needle), "\(needle) is missing from \(words)")
                }
            }
        }
    }

    func testABatchNestedInOneGroupRefusesCombatSeqAndSva() {
        let nested = groups(batches: ["X", "X", "X", "Y", "Y", "Y", "Y", "Y", "Y", "Y", "Y", "Y"])
        for step in [Step.combatSeq, .sva] {
            XCTAssertThrowsError(try RNASeqExportDesignCheck.check(settings(step, design: ["group"], levels: ("g1", "g2")), samples: nested)) {
                let words = $0.localizedDescription
                for needle in ["batch", "X", "group", "g1", step.rawValue] {
                    XCTAssertTrue(words.contains(needle), "\(needle) is missing from \(words)")
                }
                // X is 3 samples of g1 and Y is 3 of g1 and 6 of g2, so ~ batch + group has rank 3 of 3 (BIO SF3).
                XCTAssertFalse(words.contains("full rank"), words)
            }
        }
    }

    /// BIO SF3 in R: the template chooses its reason by the rank of the model, as the Swift check does.
    func testTheTemplateSaysFullRankOnlyWhenTheModelLosesIt() {
        for text in [RNASeqExportTemplates.deseq2(settings(.sva)), RNASeqExportTemplates.edgerLimmaDream(settings(.sva))] {
            XCTAssertTrue(text.contains("deficient <- qr(mm)$rank < ncol(mm)"), text)
            XCTAssertTrue(text.contains("a batch step would remove part of the difference you test"), text)
        }
    }

    func testABatchThatCrossesTheDesignLevelsPasses() throws {
        let crossing = groups(batches: ["X", "Y", "X", "Y", "X", "Y", "Y", "X", "Y", "X", "Y", "X"])
        for step in [Step.combatSeq, .sva] {
            XCTAssertNoThrow(try RNASeqExportDesignCheck.check(settings(step, design: ["group"], levels: ("g1", "g2")), samples: crossing))
        }
    }

    func testNoBatchStepNeedsNoCheck() throws {
        try RNASeqExportDesignCheck.check(settings(.none, batch: nil), samples: c7)
    }

    func testAMissingColumnAndAMissingBatchAreRefusedWithWhatToDo() {
        XCTAssertThrowsError(try RNASeqExportDesignCheck.check(settings(.combatSeq, design: ["treatment"]), samples: c7)) {
            XCTAssertTrue($0.localizedDescription.contains("treatment") && $0.localizedDescription.contains("sample_id, animal, day, batch"), $0.localizedDescription)
        }
        XCTAssertThrowsError(try RNASeqExportDesignCheck.check(settings(.sva, batch: nil), samples: c7)) {
            XCTAssertTrue($0.localizedDescription.contains("--batch"), $0.localizedDescription)
        }
    }

    func testTheTemplatesRepeatTheCheckBeforeTheBatchStep() throws {
        for text in [RNASeqExportTemplates.deseq2(settings(.combatSeq)), RNASeqExportTemplates.edgerLimmaDream(settings(.combatSeq))] {
            let check = try XCTUnwrap(text.range(of: "check_batch_design("), text)
            let step = try XCTUnwrap(text.range(of: "ComBat_seq("), text)
            XCTAssertLessThan(check.lowerBound, step.lowerBound)
        }
        // RNASEQ-EXPORT-BATCH-STEP-EDIT: an export made with none holds the batch block too, behind the batch_step guard.
        let none = RNASeqExportTemplates.deseq2(settings(.none, batch: nil))
        let guarded = try XCTUnwrap(none.range(of: "if (batch_step != \"none\") {"), none)
        let step = try XCTUnwrap(none.range(of: "ComBat_seq("), none)
        XCTAssertLessThan(guarded.lowerBound, step.lowerBound)
    }

    func testTheDeseq2TemplateHoldsTheCutoffAsAlphaForBothCutoffs() {
        for cutoff in [0.05, 0.1] {
            var chosen = settings(.none, batch: nil)
            chosen.padjCutoff = cutoff
            let text = RNASeqExportTemplates.deseq2(chosen)
            XCTAssertTrue(text.contains("padj_cutoff <- \(cutoff)"), text)
            XCTAssertTrue(text.contains("alpha = padj_cutoff"), text)
            if cutoff == 0.1 { XCTAssertFalse(text.contains("0.05"), "the default cutoff leaks into the template") }
        }
    }

    func testTheBarGatesTheMleFoldChangeAndAShrunkenValueOnlyComesBeside() {
        var chosen = settings(.none, batch: nil)
        XCTAssertTrue(RNASeqExportTemplates.deseq2(chosen).contains("lfc_bar <- NULL"))
        chosen.lfcBar = 1.4
        let text = RNASeqExportTemplates.deseq2(chosen)
        XCTAssertTrue(text.contains("lfc_bar <- 1.4"), text)
        XCTAssertTrue(text.contains("abs(table$log2FoldChange) >= lfc_bar"), text)
        XCTAssertTrue(text.contains("log2FoldChange_shrunk"), text)
        XCTAssertFalse(text.contains("abs(table$log2FoldChange_shrunk)"), "the shrunken value never gates")
    }

    /// RNASEQ-EXPORT-SHRINK-SILENT. A failed `lfcShrink` left an all-NA `log2FoldChange_shrunk` with no word, and the table did not
    /// say which type ran. Each contrast table now holds `shrink_type`, and a failed shrink prints a message that names the contrast,
    /// the type and R's own error, and the column then reads `failed`.
    func testEachTableNamesTheShrinkTypeAndAFailedShrinkSaysSoInWords() {
        let text = RNASeqExportTemplates.deseq2(settings(.none, batch: nil))
        XCTAssertTrue(text.contains("table$shrink_type <- if (failed) \"failed\" else shrink_type"), "the table holds a shrink_type column")
        XCTAssertTrue(text.contains("if (failed) message(sprintf(\"%s: lfcShrink with type %s failed (%s)"), "a failed shrink prints a message")
        XCTAssertTrue(text.contains("label(cn), shrink_type, conditionMessage(shrunk)"), "the message names the contrast, the type and R's error")
        XCTAssertFalse(text.contains("error = function(e) NULL"), "a failed shrink is no longer swallowed")
    }

    func testBothTemplatesTakeSizeFactorsFromHostRowsOnly() {
        let chosen = settings(.none, batch: nil)
        XCTAssertTrue(RNASeqExportTemplates.deseq2(chosen).contains("controlGenes = which(host)"))
        XCTAssertTrue(RNASeqExportTemplates.edgerLimmaDream(chosen).contains("counts[host, , drop = FALSE]"))
    }

    func testTheDreamPartStopsInWordsWhenVariancePartitionIsMissing() {
        let text = RNASeqExportTemplates.edgerLimmaDream(settings(.none, batch: nil))
        XCTAssertTrue(text.contains("requireNamespace(\"variancePartition\""), text)
        XCTAssertTrue(text.contains("variancePartition is not installed"), text)
    }

    /// In R, `paste0("(1|", character(0), ")")` is `"(1|)"`, so an empty `random_terms` made the formula `~ group + (1|)`, and the
    /// first GD run of C5 in `env-r-dream` stopped on it. The random part is built only when a column is named.
    func testTheDreamFormulaHasNoRandomTermWhenNoColumnIsNamed() {
        let text = RNASeqExportTemplates.edgerLimmaDream(settings(.none, batch: nil))
        XCTAssertTrue(text.contains("random_part <- if (length(random_terms) > 0)"), text)
        XCTAssertTrue(text.contains("c(unique(model_terms), random_part)"), text)
    }

    /// BIO B1. Each edgeR, limma voom and dream line counts the cutoff and the bar together, so it names both when a bar is set.
    func testTheEdgerLimmaDreamLinesNameTheBarWhenOneIsSet() {
        var chosen = settings(.none, batch: nil)
        chosen.lfcBar = 1.4
        let text = RNASeqExportTemplates.edgerLimmaDream(chosen)
        XCTAssertTrue(text.contains("paste0(\" and |log2 fold change| >= \", lfc_bar)"), text)
    }

    /// BIO SF1. When `num.sv` finds no surrogate variable, `svaseq(..., n.sv = 0)$sv` is the number 0 and the old loop stopped
    /// in R's words. The count has a seed, since "be" permutes, and the model then holds the batch and the design, in words.
    func testSvaWithNoSurrogateVariableKeepsTheAnalysisRunningInWords() {
        for text in [RNASeqExportTemplates.deseq2(settings(.sva)), RNASeqExportTemplates.edgerLimmaDream(settings(.sva))] {
            XCTAssertTrue(text.contains("n_sv <- num.sv(norm, mod, method = \"be\", seed = 1)"), text)
            XCTAssertTrue(text.contains("if (n_sv > 0) {"), text)
            XCTAssertTrue(text.contains("sva found no surrogate variables"), text)
        }
    }

    // MARK: RNASEQ-EXPORT-NAMES-IN-R and RNASEQ-EXPORT-BATCH-FACTOR-TIES (part 3)

    /// Six samples in two levels of each column named, so a design or a batch can name any of them.
    private func sheet(_ columns: [String]) -> RNASeqExportSampleTable {
        RNASeqExportSampleTable(
            columns: ["sample_id"] + columns, rows: (1...6).map { number in ["S\(number)"] + columns.map { _ in number <= 3 ? "x" : "y" } })
    }

    /// `as.formula("~ time point")` is an R parse error and `~ cell-type` reads as a subtraction, so the scripts stopped in R's words.
    func testADesignColumnThatIsNotAnRNameIsRefusedInWordsThatNameItAndSayToRenameIt() {
        for name in ["time point", "cell-type", "1st", ".2way", "_x", "if", "NA", "a/b", "a+b"] {
            XCTAssertThrowsError(try RNASeqExportDesignCheck.check(RNASeqExportSettings(design: [name]), samples: sheet([name])), name) {
                XCTAssertTrue($0 is RNASeqExportRefusal, "\(name): \($0)")
                let words = $0.localizedDescription
                for needle in ["The design column \(name) is not a name that R can use", "Rename the column in the sample sheet", "--design"] {
                    XCTAssertTrue(words.contains(needle), "\(needle) is missing from \(words)")
                }
            }
        }
    }

    func testADesignColumnRCanReadIsNotRefused() {
        for name in ["group", "time_point", "cell.type", ".x", "Day2", "températures"] {
            XCTAssertNoThrow(try RNASeqExportDesignCheck.check(RNASeqExportSettings(design: [name]), samples: sheet([name])), name)
        }
    }

    /// ComBat-seq once read the batch only as coldata[[batch_column]], so a name with a space ran in R. Since RNASEQ-S1 fix B the
    /// batch stays in the model after ComBat-seq too, and `~ run id + group` is an R parse error, so both steps refuse the name.
    func testABatchColumnThatIsNotAnRNameIsRefusedForCombatSeqAndSva() {
        // The batch crosses the groups, so only its name is wrong.
        let crossing = RNASeqExportSampleTable(
            columns: ["sample_id", "group", "run id"],
            rows: [["S1", "x", "p"], ["S2", "y", "p"], ["S3", "x", "q"], ["S4", "y", "q"], ["S5", "x", "p"], ["S6", "y", "q"]])
        for step in [Step.sva, .combatSeq] {
            let chosen = RNASeqExportSettings(
                design: ["group"], contrasts: [.init(factor: "group", numerator: "x", denominator: "y")], batch: "run id", batchCorrection: step)
            XCTAssertThrowsError(try RNASeqExportDesignCheck.check(chosen, samples: crossing)) {
                let words = $0.localizedDescription
                for needle in ["The batch column run id is not a name that R can use", "Rename the column in the sample sheet", "--batch"] {
                    XCTAssertTrue(words.contains(needle), "\(needle) is missing from \(words)")
                }
            }
        }
    }

    /// A contrast writes `deseq2-results/<factor>_<numerator>_<denominator>.tsv`, so a slash in a level names a folder that is not there.
    func testAContrastLevelWithASlashIsRefusedInWordsThatNameTheLevelAndTheColumn() {
        let slashed = RNASeqExportSampleTable(
            columns: ["sample_id", "group"], rows: (1...6).map { ["S\($0)", $0 <= 3 ? "TB/HIV" : "ctl"] })
        let chosen = RNASeqExportSettings(design: ["group"], contrasts: [.init(factor: "group", numerator: "TB/HIV", denominator: "ctl")])
        XCTAssertThrowsError(try RNASeqExportDesignCheck.check(chosen, samples: slashed)) {
            XCTAssertTrue($0 is RNASeqExportRefusal, "\($0)")
            let words = $0.localizedDescription
            for needle in ["group:TB/HIV:ctl", "the level TB/HIV of group", "cannot hold a slash", "Rename the level in the sample sheet"] {
                XCTAssertTrue(words.contains(needle), "\(needle) is missing from \(words)")
            }
        }
    }

    /// `--contrast tissue:a:b` with `--design group` wrote a folder whose scripts stopped in R.
    func testAContrastOnAColumnTheDesignDoesNotNameIsRefused() {
        let samples = RNASeqExportSampleTable(
            columns: ["sample_id", "group", "tissue"], rows: (1...6).map { ["S\($0)", $0 <= 3 ? "g1" : "g2", $0 % 2 == 0 ? "a" : "b"] })
        let rows: [(design: [String], held: String)] = [(["group"], "--design names group."), ([], "--design names no column.")]
        for (design, held) in rows {
            let chosen = RNASeqExportSettings(design: design, contrasts: [.init(factor: "tissue", numerator: "a", denominator: "b")])
            XCTAssertThrowsError(try RNASeqExportDesignCheck.check(chosen, samples: samples), "design \(design)") {
                XCTAssertTrue($0 is RNASeqExportRefusal, "\($0)")
                let words = $0.localizedDescription
                for needle in ["tissue:a:b", "the column tissue, which --design does not name", held, "Add --design tissue"] {
                    XCTAssertTrue(words.contains(needle), "\(needle) is missing from \(words)")
                }
            }
        }
    }

    /// A level typo in `--contrast` made a folder whose scripts stopped in R. The refusal names the level and lists the ones held.
    func testAContrastLevelTheColumnDoesNotHoldIsRefusedWithTheLevelsItHolds() {
        let nested = groups(batches: Array(repeating: "X", count: 12))
        for (numerator, denominator, missing) in [("g1", "g3", "g3"), ("G2", "g1", "G2")] {
            let chosen = settings(.none, batch: nil, design: ["group"], levels: (numerator, denominator))
            XCTAssertThrowsError(try RNASeqExportDesignCheck.check(chosen, samples: nested), "\(numerator):\(denominator)") {
                XCTAssertTrue($0 is RNASeqExportRefusal, "\($0)")
                let words = $0.localizedDescription
                for needle in ["group:\(numerator):\(denominator)", "the level \(missing) of group", "no sample holds that level",
                               "holds the levels g1 and g2", "Correct the level in --contrast"] {
                    XCTAssertTrue(words.contains(needle), "\(needle) is missing from \(words)")
                }
            }
        }
        XCTAssertNoThrow(try RNASeqExportDesignCheck.check(settings(.none, batch: nil, design: ["group"], levels: ("g2", "g1")), samples: nested))
    }

    /// A reserved word such as NA or TRUE already holds only letters, so its refusal says that R keeps the word and never
    /// tells the person to use only letters, numbers, dots and underscores. A batch column gets the same words.
    func testAReservedWordAsAColumnIsRefusedInWordsThatSayRKeepsIt() {
        for name in ["NA", "TRUE", "if", "Inf", "NA_real_"] {
            XCTAssertThrowsError(try RNASeqExportDesignCheck.check(RNASeqExportSettings(design: [name]), samples: sheet([name])), name) {
                let words = $0.localizedDescription
                XCTAssertTrue(words.contains("because R keeps the word \(name) for itself"), words)
                XCTAssertFalse(words.contains("only letters, numbers, dots and underscores"), words)
            }
        }
        let crossing = RNASeqExportSampleTable(
            columns: ["sample_id", "group", "NULL"], rows: [["S1", "x", "p"], ["S2", "y", "p"], ["S3", "x", "q"], ["S4", "y", "q"]])
        let chosen = RNASeqExportSettings(
            design: ["group"], contrasts: [.init(factor: "group", numerator: "x", denominator: "y")], batch: "NULL", batchCorrection: .sva)
        XCTAssertThrowsError(try RNASeqExportDesignCheck.check(chosen, samples: crossing)) {
            let words = $0.localizedDescription
            XCTAssertTrue(words.contains("The batch column NULL is not a name that R can use") && words.contains("R keeps the word NULL"), words)
            XCTAssertTrue(words.contains("--batch"), words)
        }
    }

    /// `group:TB:TB` compares a level with itself and passed both checks, so the folder was written and the scripts stopped
    /// in R. The check runs before the export writes anything (`RNASeqExport.run`).
    func testAContrastOfALevelWithItselfIsRefusedInWords() {
        let samples = RNASeqExportSampleTable(columns: ["sample_id", "group"], rows: (1...6).map { ["S\($0)", $0 <= 3 ? "TB" : "HIV"] })
        let chosen = RNASeqExportSettings(design: ["group"], contrasts: [.init(factor: "group", numerator: "TB", denominator: "TB")])
        XCTAssertThrowsError(try RNASeqExportDesignCheck.check(chosen, samples: samples)) {
            XCTAssertTrue($0 is RNASeqExportRefusal, "\($0)")
            let words = $0.localizedDescription
            for needle in ["The contrast group:TB:TB compares the level TB of group with itself", "Name two different levels of group in --contrast"] {
                XCTAssertTrue(words.contains(needle), "\(needle) is missing from \(words)")
            }
        }
    }

    /// A level spelled NA passed the check, and R reads NA in samples.tsv as a missing value, so DESeq2 refused the design and
    /// edgeR and limma stopped on a design of fewer rows than samples, after the folder was written. A batch NA is refused too.
    func testALevelSpelledNAIsRefusedInWordsSinceRReadsItAsMissing() {
        let samples = RNASeqExportSampleTable(columns: ["sample_id", "group"], rows: [["S1", "TB"], ["S2", "NA"], ["S3", "TB"], ["S4", "HIV"], ["S5", "HIV"]])
        let chosen = RNASeqExportSettings(design: ["group"], contrasts: [.init(factor: "group", numerator: "TB", denominator: "HIV")])
        XCTAssertThrowsError(try RNASeqExportDesignCheck.check(chosen, samples: samples)) {
            XCTAssertTrue($0 is RNASeqExportRefusal, "\($0)")
            XCTAssertTrue($0.localizedDescription.contains("The design column group holds NA for the sample S2"), $0.localizedDescription)
        }
        let batched = RNASeqExportSampleTable(
            columns: ["sample_id", "group", "run"], rows: [["S1", "TB", "p"], ["S2", "HIV", "p"], ["S3", "TB", "q"], ["S4", "HIV", "NA"]])
        let step = RNASeqExportSettings(
            design: ["group"], contrasts: [.init(factor: "group", numerator: "TB", denominator: "HIV")], batch: "run", batchCorrection: .sva)
        XCTAssertThrowsError(try RNASeqExportDesignCheck.check(step, samples: batched)) {
            XCTAssertTrue($0.localizedDescription.contains("The batch column run holds NA"), $0.localizedDescription)
        }
    }

    // MARK: COMBAT-SEQ-BATCH-CONTRAST-PASSES (SCR2/reviews/W3C-4.md B1)

    /// The samples alternate between the groups x and y, and each takes the batch given in turn from `batches` in the column run.
    private func alternating(_ batches: [String]) -> RNASeqExportSampleTable {
        RNASeqExportSampleTable(
            columns: ["sample_id", "group", "run"],
            rows: batches.enumerated().map { ["S\($0.offset + 1)", $0.offset % 2 == 0 ? "x" : "y", $0.element] })
    }

    /// A first contrast on the batch passed, and ComBat-seq's ComBat_seq then stopped inside R in its own words, since it takes
    /// the batch out of the counts before any contrast tests them (SCR2/reviews/W3C-4.md B1). sva keeps the batch in both of its models and runs.
    func testAFirstContrastOnTheBatchColumnIsRefusedForCombatSeq() {
        let samples = alternating(["p", "q", "q", "p", "p", "q"])
        let contrasts: [RNASeqExportSettings.Contrast] = [
            .init(factor: "run", numerator: "p", denominator: "q"), .init(factor: "group", numerator: "x", denominator: "y"),
        ]
        let combat = RNASeqExportSettings(design: ["run", "group"], contrasts: contrasts, batch: "run", batchCorrection: .combatSeq)
        XCTAssertThrowsError(try RNASeqExportDesignCheck.check(combat, samples: samples)) {
            XCTAssertTrue($0 is RNASeqExportRefusal, "\($0)")
            let words = $0.localizedDescription
            for needle in ["combat-seq cannot run with the contrast run:p:q", "the batch column run", "no batch difference left to test",
                           "Leave that contrast out", "leave out --batch and --batch-correction"] {
                XCTAssertTrue(words.contains(needle), "\(needle) is missing from \(words)")
            }
        }
        let sva = RNASeqExportSettings(design: ["run", "group"], contrasts: contrasts, batch: "run", batchCorrection: .sva)
        XCTAssertNoThrow(try RNASeqExportDesignCheck.check(sva, samples: samples))
    }

    /// A later contrast on the batch passed, and it tested counts that ComBat-seq had already taken the batch out of, so its table
    /// showed a batch effect near zero (SCR2/reviews/W3C-4.md B1). sva keeps the batch in both of its models and runs.
    func testALaterContrastOnTheBatchColumnIsRefusedForCombatSeq() {
        let samples = alternating(["p", "q", "q", "p", "p", "q"])
        let contrasts: [RNASeqExportSettings.Contrast] = [
            .init(factor: "group", numerator: "x", denominator: "y"), .init(factor: "run", numerator: "p", denominator: "q"),
        ]
        let combat = RNASeqExportSettings(design: ["run", "group"], contrasts: contrasts, batch: "run", batchCorrection: .combatSeq)
        XCTAssertThrowsError(try RNASeqExportDesignCheck.check(combat, samples: samples)) {
            XCTAssertTrue($0 is RNASeqExportRefusal, "\($0)")
            let words = $0.localizedDescription
            for needle in ["combat-seq cannot run with the contrast run:p:q", "the batch column run", "no batch difference left to test",
                           "Leave that contrast out", "leave out --batch and --batch-correction"] {
                XCTAssertTrue(words.contains(needle), "\(needle) is missing from \(words)")
            }
        }
        let sva = RNASeqExportSettings(design: ["run", "group"], contrasts: contrasts, batch: "run", batchCorrection: .sva)
        XCTAssertNoThrow(try RNASeqExportDesignCheck.check(sva, samples: samples))
    }

    /// sva estimates its surrogate variables with the batch in both of its models, so a contrast on the batch keeps its real
    /// difference there, first or later, and the refusal is for ComBat-seq only (SCR2/reviews/W3C-4.md, ruling 4).
    func testAContrastOnTheBatchColumnPassesForSva() {
        let samples = alternating(["p", "q", "q", "p", "p", "q"])
        let onBatch = RNASeqExportSettings.Contrast(factor: "run", numerator: "p", denominator: "q")
        let onGroup = RNASeqExportSettings.Contrast(factor: "group", numerator: "x", denominator: "y")
        for contrasts in [[onBatch, onGroup], [onGroup, onBatch], [onBatch]] {
            let sva = RNASeqExportSettings(design: ["run", "group"], contrasts: contrasts, batch: "run", batchCorrection: .sva)
            XCTAssertNoThrow(try RNASeqExportDesignCheck.check(sva, samples: samples), "\(contrasts.map(\.factor))")
        }
    }

    /// The scripts say to edit their settings and run them again, so an edit could still put a contrast on the batch under
    /// combat-seq. Each script stops before ComBat_seq in the export's words, with the settings' names in place of the flags
    /// (SCR2/rulings/CBC-SEVERITY.md, item 3).
    func testBothTemplatesStopBeforeComBatSeqOnAContrastOnTheBatchColumn() {
        let chosen = RNASeqExportSettings(
            design: ["run", "group"], contrasts: [.init(factor: "group", numerator: "x", denominator: "y")], batch: "run", batchCorrection: .combatSeq)
        let stop = [
            #"on_batch <- which(vapply(contrasts, function(contrast) contrast[1], "") == batch_column)"#,
            #"if (length(on_batch) > 0) {"#,
            #"stop("combat-seq cannot run with the contrast ", paste(contrasts[[on_batch[1]]], collapse = ":"),"#,
            #"", which tests the batch column ", batch_column, ". ","#,
            #""ComBat-seq takes the batch's difference out of the counts before the contrasts test them, ","#,
            #""so a contrast on the batch column has no batch difference left to test. ","#,
            #""Leave that contrast out of contrasts, or set batch_column to NULL and batch_step to \"none\" to test ","#,
            #"batch_column, " with ", batch_column, " in design_terms.", call. = FALSE)"#,
            "}",
        ]
        for (name, text) in [("deseq2.R", RNASeqExportTemplates.deseq2(chosen)), ("edger-limma-dream.R", RNASeqExportTemplates.edgerLimmaDream(chosen))] {
            let all = lines(text)
            guard let branch = all.firstIndex(of: #"if (batch_step == "combat-seq") {"#), let at = all.firstIndex(of: stop[0]),
                  let call = all.firstIndex(where: { $0.contains("ComBat_seq(counts") }) else {
                XCTFail("\(name) holds no stop on a contrast on the batch column inside its combat-seq branch")
                continue
            }
            XCTAssertEqual(Array(all[at..<min(at + stop.count, all.count)]), stop, name)
            XCTAssertTrue(branch < at && at < call, "\(name): the stop sits inside the combat-seq branch, before ComBat_seq")
        }
    }

    // MARK: RNASEQ-EXPORT-LEVELS-MAKE-NAMES-CLASH (SCR2/rulings/W2-X1-7-F1.md:82,98)

    /// DESeq2 names the levels of a column by R's make.names, which reads CD4+ and CD4- both as CD4., and if as if., the name the
    /// level if. already has. Such a pair passed the export and deseq2.R stopped in DESeq2's words. The rule is R's own: a number or
    /// another sign in front gets an X, each sign R cannot read becomes a dot, and a reserved word gets a dot at its end.
    func testTwoLevelsThatRNamesAlikeAreRefusedInWordsThatNameTheColumnAndBothLevels() {
        for (first, second, name) in [("CD4+", "CD4-", "CD4."), ("if", "if.", "if."), ("1a", "X1a", "X1a"), ("+a", "X.a", "X.a"), (".2", "X.2", "X.2")] {
            let samples = RNASeqExportSampleTable(
                columns: ["sample_id", "celltype"], rows: (1...6).map { ["S\($0)", $0 <= 3 ? first : second] })
            let chosen = RNASeqExportSettings(design: ["celltype"], contrasts: [.init(factor: "celltype", numerator: first, denominator: second)])
            XCTAssertThrowsError(try RNASeqExportDesignCheck.check(chosen, samples: samples), "\(first) and \(second)") {
                XCTAssertTrue($0 is RNASeqExportRefusal, "\($0)")
                let words = $0.localizedDescription
                for needle in ["The design column celltype holds the levels \(first) and \(second)", "one name, \(name),",
                               "Rename one level in the sample sheet, then run the export again."] {
                    XCTAssertTrue(words.contains(needle), "\(needle) is missing from \(words)")
                }
            }
        }
        // R keeps these apart: case, an underscore against a dot, a dot in front that no number follows, and an underscore in front.
        for (first, second) in [("cd4", "CD4"), ("a_b", "a.b"), (".a", "a"), ("_a", "a"), ("in.", "in_")] {
            let samples = RNASeqExportSampleTable(
                columns: ["sample_id", "celltype"], rows: (1...6).map { ["S\($0)", $0 <= 3 ? first : second] })
            let chosen = RNASeqExportSettings(design: ["celltype"], contrasts: [.init(factor: "celltype", numerator: first, denominator: second)])
            XCTAssertNoThrow(try RNASeqExportDesignCheck.check(chosen, samples: samples), "\(first) and \(second)")
        }
    }

    // MARK: RNASEQ-EXPORT-COMBAT-SINGLETON-BATCH, the column named . (SCR2/rulings/W2-X1-7-F1.md:107)

    /// R reads a lone dot in a model formula as every other column of the sheet, so a batch column named . misled the batch check
    /// that both scripts run before they rename the columns. A design column named . would be read the same way in that check.
    func testAColumnNamedDotIsRefusedInWordsThatNameIt() {
        let samples = RNASeqExportSampleTable(
            columns: ["sample_id", "group", "."],
            rows: ["p", "q", "q", "p", "p", "q"].enumerated().map { ["S\($0.offset + 1)", $0.offset % 2 == 0 ? "x" : "y", $0.element] })
        for step in [Step.combatSeq, .sva] {
            let chosen = RNASeqExportSettings(
                design: ["group"], contrasts: [.init(factor: "group", numerator: "x", denominator: "y")], batch: ".", batchCorrection: step)
            XCTAssertThrowsError(try RNASeqExportDesignCheck.check(chosen, samples: samples), step.rawValue) {
                let words = $0.localizedDescription
                for needle in ["The batch column . is not a name that R can use", "R reads a lone dot there as every other column", "--batch"] {
                    XCTAssertTrue(words.contains(needle), "\(needle) is missing from \(words)")
                }
            }
        }
        XCTAssertThrowsError(try RNASeqExportDesignCheck.check(RNASeqExportSettings(design: ["."]), samples: sheet(["."]))) {
            XCTAssertTrue($0.localizedDescription.contains("The design column . is not a name that R can use"), $0.localizedDescription)
        }
    }

    // MARK: RNASEQ-EXPORT-BATCH-FACTOR-TIES, RNASEQ-EXPORT-FILTER-LAST-TERM and RNASEQ-EXPORT-BATCH-STEP-EDIT (SCR2/rulings/RNASEQ-S1.md)

    /// The contrast tests a, which is not the last design term, as in DATA-R's seed-7 export (`work/row1-trial/counts.tsv`,
    /// sha256 39f14b5a4e8e6475, with `sheet.tsv`, b24e3323d0075d09).
    private func testsTheFirstTerm(_ step: Step = .combatSeq) -> RNASeqExportSettings {
        RNASeqExportSettings(
            design: ["a", "b"], contrasts: [.init(factor: "a", numerator: "y", denominator: "x")], batch: step == .none ? nil : "batch",
            batchCorrection: step)
    }

    /// The lines of a script with the spaces at each end taken off, so a test asks for whole lines.
    private func lines(_ text: String) -> [String] {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// At a 5:1 batch, ComBat-seq with the last term b as group halved a's fold change (1.50 to 0.76) and 0 of 200 true genes
    /// passed. The tested factor goes in as group, the other terms as covar_mod, and the batch stays in the model (fix B), which
    /// took the observed FDR from 54.4% to 10.8% (RNASEQ-S1 Q2).
    func testCombatSeqProtectsTheTestedFactorAndEveryOtherTermAndKeepsTheBatchInTheModel() throws {
        let deseq2 = RNASeqExportTemplates.deseq2(testsTheFirstTerm())
        let edger = RNASeqExportTemplates.edgerLimmaDream(testsTheFirstTerm())
        let calls = [
            (deseq2, ["counts <- round(with_treatment(ComBat_seq(counts, batch = coldata[[batch_column]], group = coldata[[tested]],",
                      "covar_mod = if (length(others) > 0) coldata[, others, drop = FALSE] else NULL)))",
                      "storage.mode(counts) <- \"integer\""]),
            (edger, ["counts <- with_treatment(ComBat_seq(counts, batch = coldata[[batch_column]], group = coldata[[tested]],",
                     "covar_mod = if (length(others) > 0) coldata[, others, drop = FALSE] else NULL))"]),
        ]
        for (text, call) in calls {
            XCTAssertFalse(text.contains("group = coldata[[design_terms[length(design_terms)]]]"), text)
            let all = lines(text)
            let ruled = [
                "if (batch_step != \"none\") {",
                "check_batch_design(coldata, design_terms, batch_column, batch_step)",
                "check_batch_overlap(coldata, design_terms, batch_column, contrasts, batch_step)",
                "suppressPackageStartupMessages(library(sva))",
                "if (batch_step == \"combat-seq\") {",
                // The stop on a contrast on the batch comes first (COMBAT-SEQ-BATCH-CONTRAST-PASSES, CBC-SEVERITY item 3).
                "# ComBat-seq takes the batch out of the counts before any contrast tests them, so an edit that puts a contrast on the",
                "# batch stops here in the export's words (COMBAT-SEQ-BATCH-CONTRAST-PASSES, SCR2/rulings/CBC-SEVERITY.md item 3).",
                #"on_batch <- which(vapply(contrasts, function(contrast) contrast[1], "") == batch_column)"#,
                "if (length(on_batch) > 0) {",
                #"stop("combat-seq cannot run with the contrast ", paste(contrasts[[on_batch[1]]], collapse = ":"),"#,
                #"", which tests the batch column ", batch_column, ". ","#,
                #""ComBat-seq takes the batch's difference out of the counts before the contrasts test them, ","#,
                #""so a contrast on the batch column has no batch difference left to test. ","#,
                #""Leave that contrast out of contrasts, or set batch_column to NULL and batch_step to \"none\" to test ","#,
                #"batch_column, " with ", batch_column, " in design_terms.", call. = FALSE)"#,
                "}",
                "# ComBat-seq keeps every design term: the factor the first contrast tests as group, the other terms as covariates.",
                "tested <- contrasts[[1]][1]",
                "others <- setdiff(design_terms, c(tested, batch_column))",
            ] + call + [
                "# The adjusted counts keep no trace of the batch taken out, so the batch stays in the model and the p-values allow for it.",
                "# They can still run a little low. The batch in design_terms with batch_step \"none\" is the stricter fit.",
                "model_terms <- c(batch_column, design_terms)",
                "} else {",
                "# sva: surrogate variables with the design as the full model and the batch as the null model.",
            ]
            // The ruled lines stand one after another, in this order.
            let start = try XCTUnwrap(all.firstIndex(of: ruled[0]), text)
            XCTAssertEqual(Array(all[start..<min(all.count, start + ruled.count)]), ruled, text)
        }
    }

    /// The ruled check_batch_overlap (RNASEQ-S1 Q2) as the Codex review of R1 amended it, word for word. It stops when the batch
    /// and all design terms lose rank together, and prints a design note for each contrast the batch costs a third or more of its
    /// inverse-variance precision (a cost of 1.5). The variance comes from a QR of scaled columns, not solve(crossprod(X)), which
    /// a covariate in large units made singular. The column comes from its term and level, not paste0(factor, level), since a at
    /// the level bc and ab at the level c both name abc. A failure of the check prints a note and the fit goes on. R3: the column
    /// comes from contrast_column, which the fits share, and the contrast's levels are set inside the tryCatch (Codex R1-3rd).
    func testBothTemplatesWriteTheRuledOverlapCheckBeforeTheyCallIt() throws {
        let overlap = #"""
        # Treatment coding for one call whatever the R session sets, so each factor's columns are its levels against the reference and
        # the model holds the columns the export means. dream drops the coding set on a factor, so its calls run through it too.
        with_treatment <- function(expr) { old <- options(contrasts = c("contr.treatment", "contr.poly")); on.exit(options(old)); expr }
        # The column of the model matrix x of the terms model that the contrast cn tests, taken by its term and level and not by its
        # name, since names can collide: a at the level bc and ab at the level c both make abc. cd holds cn's factor with cn[3] as
        # its reference level. The check below and every fit take the column from here. NA when x has no such column.
        contrast_column <- function(x, model, cn, cd) which(attr(x, "assign") == match(cn[1], model))[match(cn[2], levels(cd[[cn[1]]])[-1])]
        # How much the batch in the model costs each contrast: the variance of its estimate with the batch over that without.
        check_batch_overlap <- function(coldata, design_terms, batch_column, contrasts, step) {
          terms <- unique(c(batch_column, design_terms))
          others <- setdiff(design_terms, batch_column)
          if (length(others) == 0) return(invisible(NULL))   # no design term but the batch, so there is nothing to compare
          matrix_of <- function(model, data) with_treatment(model.matrix(as.formula(paste("~", paste(model, collapse = " + "))), data))
          # A QR of the model matrix with each column scaled to length 1, so the rank and the variance hold in any units.
          scaled_qr <- function(x) {
            norms <- sqrt(colSums(x^2))
            norms[norms == 0] <- 1
            list(qr = qr(sweep(x, 2, norms, "/")), norms = norms)
          }
          alone <- matrix_of(others, coldata)
          if (scaled_qr(alone)$qr$rank < ncol(alone)) return(invisible(NULL))   # the design alone has no fit, and DESeq2 and edgeR say so
          joint <- matrix_of(terms, coldata)
          if (scaled_qr(joint)$qr$rank < ncol(joint)) {
            if (step == "none") return(invisible(NULL))   # the batch is a design term here, so this is the design that has no fit
            stop(step, " cannot run on the batch column ", batch_column, " with the design ~ ", paste(terms, collapse = " + "), ". ",
                 "Together the design terms take up a difference between the batches, so the contrasts cannot be separated from the batch. ",
                 "Use a batch that crosses the levels of the design.", call. = FALSE)
          }
          # c' (X'X)^-1 c, the variance of a contrast's estimate over the residual variance. The contrast vector c picks the
          # contrast's column.
          variance <- function(model, cn, cd) {
            x <- matrix_of(model, cd)
            column <- contrast_column(x, model, cn, cd)
            s <- scaled_qr(x)
            if (is.na(column) || s$qr$rank < ncol(x)) stop("the model has no full-rank column for the level ", cn[2], call. = FALSE)
            contrast <- numeric(ncol(x))
            contrast[column] <- 1 / s$norms[column]
            sum(backsolve(qr.R(s$qr), contrast[s$qr$pivot], transpose = TRUE)^2)
          }
          for (cn in contrasts) {
            # A check of the design only, so a failure here, in setting the contrast's levels too, prints a note and the fit goes on.
            tryCatch({
              cd <- coldata
              cd[[cn[1]]] <- relevel(factor(cd[[cn[1]]]), ref = cn[3])
              contrasts(cd[[cn[1]]]) <- contr.treatment(levels(cd[[cn[1]]]))   # whatever the R session sets, a column is its level against the reference
              cost <- variance(terms, cn, cd) / variance(others, cn, cd)
              if (cost >= 1.5 - 1e-9) {   # the batch takes a third or more of the precision, with room for rounding at the bar
                held <- table(cd[[batch_column]], cd[[cn[1]]])[, c(cn[2], cn[3]), drop = FALSE]
                parts <- sprintf("the batch %s holds %d %s and %d %s", rownames(held), held[, 1], cn[2], held[, 2], cn[3])
                where <- if (length(parts) > 1) paste0(paste(parts[-length(parts)], collapse = ", "), ", and ", parts[length(parts)]) else parts
                message(sprintf("%s: the batch column %s overlaps %s, since %s. As a check of the design alone, with the batch in the model this comparison keeps %.0f%% of the inverse-variance precision it has without the batch, under a linear model with one residual variance.",
                                paste(cn, collapse = "_"), batch_column, cn[1], where, 100 / cost))
              }
            }, error = function(e) message(sprintf("%s: the precision check of the design could not run (%s), so the fit goes on without it.",
                                                   paste(cn, collapse = "_"), conditionMessage(e))))
          }
        }
        """#
        let needsBatch = #"if (is.null(batch_column)) stop(step, " needs batch_column, the column of samples.tsv that names each sample's batch. Set it in the settings above.", call. = FALSE)"#
        for step in [Step.none, .combatSeq, .sva] {
            for text in [RNASeqExportTemplates.deseq2(testsTheFirstTerm(step)), RNASeqExportTemplates.edgerLimmaDream(testsTheFirstTerm(step))] {
                let defined = try XCTUnwrap(text.range(of: overlap), "\(step): \(text)")
                let called = try XCTUnwrap(text.range(of: "  check_batch_overlap(coldata, design_terms, batch_column, contrasts, batch_step)"), text)
                XCTAssertLessThan(defined.lowerBound, called.lowerBound)
                XCTAssertFalse(text.contains("solve(crossprod("), text)
                XCTAssertFalse(overlap.contains("set batch_step to"), "on full confounding no setting separates the contrast from the batch")
                // An export made with none and edited to a batch step stops in LGE's words when batch_column is still NULL.
                let all = lines(text)
                let check = try XCTUnwrap(all.firstIndex(of: "check_batch_design <- function(coldata, design_terms, batch_column, step) {"), text)
                XCTAssertEqual(all[check + 1], needsBatch, text)
            }
        }
    }

    /// RNASEQ-EXPORT-FILTER-LAST-TERM: with a at 3 y and 9 x and b at 6 and 6, filterByExpr on b kept 0 of 50 genes expressed
    /// only in the 3 y samples, and on the contrasted factors it kept 50 of 50 (RNASEQ-S1 Q5). It holds with any batch step.
    /// RNASEQ-EXPORT-FILTER-INTERACTION-SMALL-CELL (lane X1-8): each contrasted factor is the group in turn, not their interaction,
    /// whose smallest cell can be one sample. With one contrasted factor the filter is the ruled one.
    func testEdgersGeneFilterTakesTheContrastedFactorsAsGroup() throws {
        let ruled = #"keep <- Reduce("|", lapply(unique(vapply(contrasts, function(cn) cn[1], "")), function(f) filterByExpr(y, group = coldata[[f]]))) | !host"#
        for step in [Step.none, .combatSeq, .sva] {
            let text = RNASeqExportTemplates.edgerLimmaDream(testsTheFirstTerm(step))
            XCTAssertTrue(lines(text).contains(ruled), "\(step): \(text)")
            XCTAssertFalse(text.contains("filterByExpr(y, group = coldata[[design_terms[length(design_terms)]]])"), text)
            // Codex review of R1: the script says how many genes the filter removed.
            let all = lines(text)
            let filter = try XCTUnwrap(all.firstIndex(of: ruled), text)
            XCTAssertEqual(all[filter + 1], #"cat(sprintf("filterByExpr removed %d of %d genes, so %d are tested\n", sum(!keep), length(keep), sum(keep)))"#, text)
        }
    }

    /// Codex review of R1. With no batch step, a batch that design_terms names is part of the raw-count fit. One batch is a
    /// constant and leaves the formula, and two or more get the same precision check of the design as a batch step.
    func testARawCountFitWithTheBatchAsADesignTermGetsTheCheckAndDropsAConstantBatch() throws {
        let ruled = [
            "} else if (!is.null(batch_column) && batch_column %in% design_terms) {",
            "# No batch step, and the batch is a design term of the raw-count fit: one batch is a constant and leaves the model, and",
            "# two or more get the same check of the design as a batch step.",
            "if (length(unique(as.character(coldata[[batch_column]]))) < 2) {",
            "model_terms <- setdiff(model_terms, batch_column)",
            "} else {",
            "check_batch_overlap(coldata, design_terms, batch_column, contrasts, batch_step)",
            "}",
            // RNASEQ-EXPORT-BATCH-STEP-NONE-SILENT (lane X1-8): a batch_column that no step and no design term uses stops next.
            "} else if (!is.null(batch_column)) {",
        ]
        for step in [Step.none, .combatSeq, .sva] {
            for text in [RNASeqExportTemplates.deseq2(testsTheFirstTerm(step)), RNASeqExportTemplates.edgerLimmaDream(testsTheFirstTerm(step))] {
                let all = lines(text)
                let start = try XCTUnwrap(all.firstIndex(of: ruled[0]), "\(step): \(text)")
                XCTAssertEqual(Array(all[start..<min(all.count, start + ruled.count)]), ruled, text)
                // The branch follows the sva branch of the batch step, so it runs only when batch_step is none.
                let sva = try XCTUnwrap(all.firstIndex(of: "# sva: surrogate variables with the design as the full model and the batch as the null model."), text)
                XCTAssertLessThan(sva, start)
            }
        }
    }

    /// RNASEQ-EXPORT-BATCH-STEP-EDIT: batch_step <- "none" in a combat-seq export still ran sva with 2 surrogate variables, and an
    /// export made with none wrote no batch block, so batch_step <- "combat-seq" there did nothing (RNASEQ-S1 Q5).
    func testEveryExportWritesTheBatchBlockAndRunsItOnlyWhenBatchStepIsNotNone() throws {
        for step in [Step.none, .combatSeq, .sva] {
            for text in [RNASeqExportTemplates.deseq2(testsTheFirstTerm(step)), RNASeqExportTemplates.edgerLimmaDream(testsTheFirstTerm(step))] {
                let all = lines(text)
                XCTAssertTrue(all.contains("batch_step <- \"\(step.rawValue)\"   # none, combat-seq or sva"), text)
                let guarded = try XCTUnwrap(all.firstIndex(of: "if (batch_step != \"none\") {"), "\(step): \(text)")
                XCTAssertEqual(all[guarded + 1], "check_batch_design(coldata, design_terms, batch_column, batch_step)", text)
                // sva is loaded and run only inside the guard, so no line before it calls a batch step.
                for word in ["library(sva)", "ComBat_seq(", "num.sv(", "svaseq("] {
                    let first = try XCTUnwrap(all.firstIndex { $0.contains(word) }, word)
                    XCTAssertGreaterThan(first, guarded, "\(step): \(word)")
                }
            }
        }
    }

    /// A contrast may test any design column, so the settings no longer say that the last one is the tested factor.
    func testTheSettingsSayEachContrastNamesTheFactorItTests() {
        for text in [RNASeqExportTemplates.deseq2(testsTheFirstTerm()), RNASeqExportTemplates.edgerLimmaDream(testsTheFirstTerm())] {
            XCTAssertTrue(lines(text).contains(#"design_terms <- c("a", "b")   # columns of samples.tsv in the model. Each contrast below names the factor it tests"#), text)
            XCTAssertFalse(text.contains("the last one is the tested factor"), text)
        }
    }

    // MARK: R3, the fits pick their coefficient as the design check does (R1 findings, SCR2/lanes/R1/R1.md:198-199)

    /// edgeR, limma voom and dream asked for the coefficient paste0(factor, level). With a at the level bc and ab at the level c,
    /// ~ ab + a has two columns named abc, and the first, ab's, was tested and written as a_bc_x. Each fit now takes the column
    /// from contrast_column, the one the design check uses, by its term and level. DESeq2 names its contrast by factor and levels.
    func testEveryFitTestsTheColumnTheDesignCheckPicksByTermAndLevel() throws {
        let helper = #"contrast_column <- function(x, model, cn, cd) which(attr(x, "assign") == match(cn[1], model))[match(cn[2], levels(cd[[cn[1]]])[-1])]"#
        // Codex R3 item 1: treatment coding of the tested factor after each relevel, since the column is a level against the reference
        // only then. The real-R run of these lines under sum coding is RNASeqExportCodingConformanceTests.
        let coding = "contrasts(cd[[cn[1]]]) <- contr.treatment(levels(cd[[cn[1]]]))   # whatever the R session sets, a column is its level against the reference"
        let edger = [
            "cd[[cn[1]]] <- relevel(factor(cd[[cn[1]]]), ref = cn[3])",
            coding,
            "design <- with_treatment(model.matrix(design_formula, cd))",
            "# The tested column by its term and level, as the design check takes it, so a name two columns share cannot pick the wrong one.",
            "coef <- contrast_column(design, unique(model_terms), cn, cd)",
            "name <- label(cn)",
            #"if (is.na(coef)) stop(name, ": the model has no column for the level ", cn[2], " of ", names(internal)[match(cn[1], internal)], ". Each contrast names a column of design_terms and two levels it holds.", call. = FALSE)"#,
            "yk <- y[keep, , keep.lib.sizes = TRUE]",
            "yk <- estimateDisp(yk, design)",
            "qlf <- glmQLFTest(glmQLFit(yk, design), coef = coef)",
        ]
        let limma = #"tv <- topTable(eBayes(lmFit(v, design)), coef = coef, number = Inf, sort.by = "none")"#
        let dream = [
            "fit <- eBayes(with_treatment(dream(vobj, dream_formula, cd)))",
            "# dream's fixed effects are the columns of design_formula, so it tests the column that edgeR and limma tested.",
            "coef <- contrast_column(with_treatment(model.matrix(design_formula, cd)), unique(model_terms), cn, cd)",
            #"td <- topTable(fit, coef = coef, number = Inf, sort.by = "none")"#,
        ]
        for step in [Step.none, .combatSeq, .sva] {
            let text = RNASeqExportTemplates.edgerLimmaDream(testsTheFirstTerm(step))
            let all = lines(text)
            XCTAssertFalse(text.contains("paste0(cn[1], cn[2])"), "\(step): \(text)")
            // One construction, written once, before the check and the fits that use it.
            XCTAssertEqual(all.filter { $0 == helper }.count, 1, text)
            let defined = try XCTUnwrap(all.firstIndex(of: helper), text)
            XCTAssertTrue(all.contains("column <- contrast_column(x, model, cn, cd)"), text)
            for block in [edger, dream] {
                // The block's lines stand one after another, in this order.
                let start = try XCTUnwrap(all.indices.first { Array(all[$0..<min(all.count, $0 + block.count)]) == block }, "\(step): \(block[2])")
                XCTAssertGreaterThan(start, defined)
            }
            XCTAssertTrue(all.contains(limma), text)
            // The check, the edgeR and limma loop and the dream loop each set the coding right after their relevel.
            let relevels = all.indices.filter { all[$0] == "cd[[cn[1]]] <- relevel(factor(cd[[cn[1]]]), ref = cn[3])" }
            XCTAssertEqual(relevels.count, 3, text)
            for at in relevels { XCTAssertEqual(all[at + 1], coding, "\(step): line \(at)") }
            // dream builds its own model and drops the coding of the factor, so its two calls run with treatment coding set for each
            // call alone (RNASeqExportCodingConformanceTests runs the real dream under sum coding).
            let scoped = #"with_treatment <- function(expr) { old <- options(contrasts = c("contr.treatment", "contr.poly")); on.exit(options(old)); expr }"#
            let wrapper = try XCTUnwrap(all.firstIndex(of: scoped), "\(step): \(text)")
            let voom = try XCTUnwrap(all.firstIndex(of: "vobj <- with_treatment(voomWithDreamWeights(yk, dream_formula, cd))"), text)
            XCTAssertLessThan(wrapper, voom)
        }
        // DESeq2 holds the shared check, so it holds the helper once too.
        let deseq2 = lines(RNASeqExportTemplates.deseq2(testsTheFirstTerm()))
        XCTAssertEqual(deseq2.filter { $0 == helper }.count, 1)
        XCTAssertTrue(deseq2.contains("res <- with_treatment(results(dds, contrast = cn, alpha = padj_cutoff))"))
    }

    /// Codex R3-4, S1 under the default coding: DESeq2 and dream go by column names, and a at bc and ab at c both name abc. Both
    /// scripts give the model's columns internal names F1_, F2_ and so on after the batch block and before any fit, and every
    /// result file and line keeps the names of samples.tsv through label(). RNASeqExportCodingConformanceTests runs the clash.
    func testBothScriptsFitUnderInternalNamesAndReportUnderTheSheetsNames() throws {
        let block = [
            "model_labels <- unique(model_terms)",
            #"coldata <- coldata[, unique(c(model_labels, if (exists("random_terms")) random_terms)), drop = FALSE]"#,
            "kept_names <- setdiff(names(coldata), model_labels)   # a kept column the block does not rename, such as a random term, keeps its name",
            #"internal <- setNames(setdiff(paste0("F", seq_len(length(model_labels) + length(kept_names)), "_"), kept_names)[seq_along(model_labels)], model_labels)"#,
            "names(coldata)[match(model_labels, names(coldata))] <- internal",
            "model_terms <- unname(internal[model_terms])",
            "contrasts <- lapply(contrasts, function(cn) c(internal[[cn[1]]], cn[2], cn[3]))",
            #"label <- function(cn) paste(c(names(internal)[match(cn[1], internal)], cn[2], cn[3]), collapse = "_")"#,
        ]
        for step in [Step.none, .combatSeq, .sva] {
            for (text, first) in [(RNASeqExportTemplates.deseq2(testsTheFirstTerm(step)), "dds <- "), (RNASeqExportTemplates.edgerLimmaDream(testsTheFirstTerm(step)), "y <- DGEList(counts)")] {
                let all = lines(text)
                let start = try XCTUnwrap(all.indices.first { Array(all[$0..<min(all.count, $0 + block.count)]) == block }, "\(step): \(text)")
                let batchStep = try XCTUnwrap(all.lastIndex { $0.hasPrefix("check_batch_overlap(") }, text)
                let fit = try XCTUnwrap(all.firstIndex { $0.hasPrefix(first) }, text)
                XCTAssertLessThan(batchStep, start, "\(step)")
                XCTAssertLessThan(start, fit, "\(step)")
                XCTAssertFalse(text.contains(#"paste(cn, collapse = "_")"#) && all[start...].contains { $0.contains(#"paste(cn, collapse = "_")"#) }, "\(step): a name after the block")
            }
        }
        XCTAssertTrue(lines(RNASeqExportTemplates.deseq2(testsTheFirstTerm())).contains("name <- label(cn)"))
        XCTAssertTrue(lines(RNASeqExportTemplates.edgerLimmaDream(testsTheFirstTerm())).contains { $0.contains(#"paste0("dream_", label(cn))"#) })
    }

    /// Codex R3-5: a contrast writes its tables to files named factor_numerator_denominator, so condition:a_b:c and condition:a:b_c
    /// both wrote condition_a_b_c and the second table overwrote the first. The export refuses the pair in words that name both
    /// contrasts, and both scripts stop on it before they read a table, for a script edited after the export. The names stay.
    func testTwoContrastsThatWriteTheSameFilesAreRefusedInSwiftAndInR() throws {
        let sheet = RNASeqExportSampleTable(columns: ["sample_id", "condition"], rows: ["a_b", "c", "a", "b_c"].enumerated().flatMap { index, level in
            [["S\(index)x", level], ["S\(index)y", level]]
        })
        let pair = RNASeqExportSettings(design: ["condition"], contrasts: [
            .init(factor: "condition", numerator: "a_b", denominator: "c"), .init(factor: "condition", numerator: "a", denominator: "b_c"),
        ])
        XCTAssertThrowsError(try RNASeqExportDesignCheck.check(pair, samples: sheet)) {
            XCTAssertEqual($0.localizedDescription, "The contrasts condition:a_b:c and condition:a:b_c both write their results to files named condition_a_b_c, "
                + "so one would overwrite the other. Rename one of the levels in the sample sheet, then use the new name in --contrast.")
        }
        // The same contrast twice writes the same table twice, and two names that differ are not refused.
        let distinct = RNASeqExportSettings(design: ["condition"], contrasts: [
            .init(factor: "condition", numerator: "a_b", denominator: "c"), .init(factor: "condition", numerator: "a_b", denominator: "c"),
            .init(factor: "condition", numerator: "a", denominator: "c"),
        ])
        XCTAssertNoThrow(try RNASeqExportDesignCheck.check(distinct, samples: sheet))
        let guardLines = [
            "# Each contrast writes its tables to files named factor_numerator_denominator, so two contrasts must not share a name. A Mac disk",
            "# takes names that differ only in case for one name, so the names are compared in lower case, as the export does.",
            #"contrast_spelled <- vapply(contrasts, paste, "", collapse = ":")"#,
            #"contrast_files <- vapply(contrasts, paste, "", collapse = "_")"#,
            "contrast_same <- which(duplicated(tolower(contrast_files)) & !duplicated(contrast_spelled))",
            "if (length(contrast_same) > 0) {",
            "contrast_first <- match(tolower(contrast_files[contrast_same[1]]), tolower(contrast_files))",
            #"contrast_named <- if (contrast_files[contrast_first] == contrast_files[contrast_same[1]]) contrast_files[contrast_first] else paste0(contrast_files[contrast_first], " and ", contrast_files[contrast_same[1]], ", which a Mac disk takes for one name")"#,
            #"stop("The contrasts ", contrast_spelled[contrast_first], " and ", contrast_spelled[contrast_same[1]], " both write their results to files named ", contrast_named,"#,
            #"", so one would overwrite the other. Rename one of the levels in samples.tsv and in the contrasts above.", call. = FALSE)"#,
            "}",
        ]
        for text in [RNASeqExportTemplates.deseq2(pair), RNASeqExportTemplates.edgerLimmaDream(pair)] {
            let all = lines(text)
            let start = try XCTUnwrap(all.firstIndex(of: guardLines[0]), text)
            XCTAssertEqual(Array(all[start..<min(all.count, start + guardLines.count)]), guardLines, text)
            let read = try XCTUnwrap(all.firstIndex { $0.hasPrefix("counts  <- as.matrix(read.delim(") }, text)
            XCTAssertLessThan(start, read)
        }
    }

    /// Codex R3-6: a Mac disk takes condition_Treated_control and condition_treated_control for one file, so the second table
    /// overwrote the first. The export compares the names in lower case, as the scripts do, and names both files.
    func testTwoContrastsWhoseFilesDifferOnlyInCaseAreRefused() {
        let sheet = RNASeqExportSampleTable(columns: ["sample_id", "condition"], rows: ["Treated", "treated", "control"].enumerated().flatMap { index, level in
            [["S\(index)x", level], ["S\(index)y", level]]
        })
        let pair = RNASeqExportSettings(design: ["condition"], contrasts: [
            .init(factor: "condition", numerator: "Treated", denominator: "control"), .init(factor: "condition", numerator: "treated", denominator: "control"),
        ])
        XCTAssertThrowsError(try RNASeqExportDesignCheck.check(pair, samples: sheet)) {
            XCTAssertEqual($0.localizedDescription, "The contrasts condition:Treated:control and condition:treated:control both write their results to files named "
                + "condition_Treated_control and condition_treated_control, which a Mac disk takes for one name, so one would overwrite the other. "
                + "Rename one of the levels in the sample sheet, then use the new name in --contrast.")
        }
    }

    /// Codex R3-4: each batch and factor model can keep full rank while the fallback ~ batch + a + b does not. The batch X holds
    /// (a, b) = (0, 0) and the batch Y holds (1, 0) and (0, 1), so ~ batch + a + b has rank 3 of 4. The refusal then says to leave
    /// the batch or one design term out, not to add the batch to the model.
    func testTheFallbackIsOfferedOnlyWhenTheJointModelKeepsFullRank() throws {
        let rows = [("S1", "0", "0", "X"), ("S2", "0", "0", "X"), ("S3", "1", "0", "Y"), ("S4", "1", "0", "Y"), ("S5", "0", "1", "Y"), ("S6", "0", "1", "Y")]
        let sheet = RNASeqExportSampleTable(columns: ["sample_id", "a", "b", "batch"], rows: rows.map { [$0.0, $0.1, $0.2, $0.3] })
        let joint = RNASeqExportSettings(design: ["a", "b"], contrasts: [.init(factor: "a", numerator: "1", denominator: "0")], batch: "batch", batchCorrection: .combatSeq)
        XCTAssertThrowsError(try RNASeqExportDesignCheck.check(joint, samples: sheet)) {
            let words = $0.localizedDescription
            XCTAssertTrue(words.contains("The batch X holds only samples of the level 0 of a. So the batch and a overlap in part."), words)
            XCTAssertTrue(words.hasSuffix("Use a batch that crosses the levels of a. The model ~ batch + a + b loses full rank, so leave the batch or one design term out of it."), words)
            XCTAssertFalse(words.contains("--design batch"), words)
        }
    }

    /// Codex R3-3: every model the scripts build runs under treatment coding, whatever contrast the R session sets. contr.SAS made
    /// DESeq2 report y - z as y over x, and a one-column batch contrast moved sva's ranks and count. ComBat-seq builds its group and
    /// covariate model too. RNASeqExportCodingConformanceTests runs DESeq2, sva and dream under such contrasts with the real R.
    func testEveryModelTheScriptsBuildRunsUnderTreatmentCoding() {
        let calls = ["model.matrix(", "DESeqDataSetFromMatrix(", "DESeq(dds", "results(dds", "lfcShrink(", "ComBat_seq(", "voomWithDreamWeights(", "dream(vobj"]
        for step in [Step.none, .combatSeq, .sva] {
            for text in [RNASeqExportTemplates.deseq2(testsTheFirstTerm(step)), RNASeqExportTemplates.edgerLimmaDream(testsTheFirstTerm(step))] {
                for line in lines(text) where !line.hasPrefix("#") {
                    for call in calls {
                        guard let at = line.range(of: call) else { continue }
                        let wrapped = line.range(of: "with_treatment(").map { $0.lowerBound < at.lowerBound } ?? false
                        XCTAssertTrue(wrapped, "\(step): \(call) outside with_treatment in \(line)")
                    }
                }
            }
        }
    }

    /// Codex R1-2nd point 3, which R1 applied to the joint stop: with the batch out of the model a comparison holds the batch's
    /// difference too, so no refusal of a batch step says to turn the step off and leave it at that. When the model loses rank
    /// nothing separates the batch from the factor, and the words say only to use a batch that crosses its levels. When the model
    /// keeps full rank, a batch nested in one level, they say to fit the batch in the model with no step.
    func testABatchStepRefusalNeverSaysToTurnTheStepOffWithTheBatchLeftOut() throws {
        let nested = groups(batches: ["X", "X", "X", "Y", "Y", "Y", "Y", "Y", "Y", "Y", "Y", "Y"])
        for step in [Step.combatSeq, .sva] {
            XCTAssertThrowsError(try RNASeqExportDesignCheck.check(settings(step), samples: c7)) {
                let words = $0.localizedDescription
                XCTAssertTrue(words.hasSuffix("loses full rank, and the batch cannot be told apart from those levels of day. Use a batch that crosses the levels of day."), words)
            }
            XCTAssertThrowsError(try RNASeqExportDesignCheck.check(settings(step, design: ["group"], levels: ("g1", "g2")), samples: nested)) {
                let words = $0.localizedDescription
                XCTAssertTrue(words.hasSuffix("Use a batch that crosses the levels of group, or leave out --batch and --batch-correction and add --design batch, so the model holds the batch."), words)
                // Codex R3 item 4: a full-rank model still tells the two apart, so the words speak of a partial overlap.
                XCTAssertTrue(words.contains("The batch X holds only samples of the level g1 of group. So the batch and group overlap in part. A model that holds both still tells their effects apart, with less precision, but a batch step would remove part of the difference you test. "), words)
                XCTAssertFalse(words.contains("cannot be told apart"), words)
            }
        }
        let ruled = [
            "reason <- if (deficient) {",
            #"paste0("So the model loses full rank, and the batch cannot be told apart from those levels of ", term, ". Use a batch that crosses the levels of ", term, ".")"#,
            "} else {",
            #"joint <- with_treatment(model.matrix(as.formula(paste("~", paste(c(batch_column, design_terms), collapse = " + "))), coldata))"#,
            #"paste0("So the batch and ", term, " overlap in part. A model that holds both still tells their effects apart, with less precision, but a batch step would remove part of the difference you test. ","#,
            #"if (qr(joint)$rank < ncol(joint)) paste0("Use a batch that crosses the levels of ", term, ". The model ~ ", batch_column, " + ", paste(design_terms, collapse = " + "), " loses full rank, so leave the batch or one design term out of it.")"#,
            #"else paste0("Use a batch that crosses the levels of ", term, ", or set batch_step to \"none\" and add ", batch_column, " to design_terms, so the model holds the batch."))"#,
            "}",
            #"stop(step, " cannot run on the batch column ", batch_column, " with the design ~ ", batch_column, " + ", paste(design_terms, collapse = " + "), ". ","#,
            #"paste(found, collapse = ". "), ". ", reason, call. = FALSE)"#,
        ]
        for text in [RNASeqExportTemplates.deseq2(settings(.sva)), RNASeqExportTemplates.edgerLimmaDream(settings(.combatSeq))] {
            let all = lines(text)
            let start = try XCTUnwrap(all.firstIndex(of: ruled[0]), text)
            XCTAssertEqual(Array(all[start..<min(all.count, start + ruled.count)]), ruled, text)
            XCTAssertFalse(text.contains(#", or set batch_step to \"none\".""#), text)
        }
    }
}
