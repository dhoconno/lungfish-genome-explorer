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
        XCTAssertFalse(RNASeqExportTemplates.deseq2(settings(.none, batch: nil)).contains("ComBat_seq("))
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

    func testASvaBatchColumnThatIsNotAnRNameIsRefusedButACombatSeqOneIsNot() {
        // The batch crosses the groups, so only its name is wrong.
        let crossing = RNASeqExportSampleTable(
            columns: ["sample_id", "group", "run id"],
            rows: [["S1", "x", "p"], ["S2", "y", "p"], ["S3", "x", "q"], ["S4", "y", "q"], ["S5", "x", "p"], ["S6", "y", "q"]])
        for step in [Step.sva] {
            let chosen = RNASeqExportSettings(
                design: ["group"], contrasts: [.init(factor: "group", numerator: "x", denominator: "y")], batch: "run id", batchCorrection: step)
            XCTAssertThrowsError(try RNASeqExportDesignCheck.check(chosen, samples: crossing)) {
                let words = $0.localizedDescription
                for needle in ["The batch column run id is not a name that R can use", "Rename the column in the sample sheet", "--batch"] {
                    XCTAssertTrue(words.contains(needle), "\(needle) is missing from \(words)")
                }
            }
        }
        // ComBat-seq reads the batch as coldata[[batch_column]] and never puts it in a formula
        // (RNASeqExportTemplates.swift:139, RNASeqExportTemplates+EdgeR.swift:18), so a name with a space runs in R.
        let combat = RNASeqExportSettings(
            design: ["group"], contrasts: [.init(factor: "group", numerator: "x", denominator: "y")], batch: "run id", batchCorrection: .combatSeq)
        XCTAssertNoThrow(try RNASeqExportDesignCheck.check(combat, samples: crossing))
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
}
