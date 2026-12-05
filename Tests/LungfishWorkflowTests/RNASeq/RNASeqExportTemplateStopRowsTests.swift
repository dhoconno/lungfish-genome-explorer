// RNASeqExportTemplateStopRowsTests.swift - Stops of the export scripts (backlog-zero lane W3A-8)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// - RNASEQ-EXPORT-BATCH-STEP-TYPO-RUNS-SVA: a script edited to a batch_step it does not know, such as "combat", ran sva and
//   said nothing, since the batch block reads any value but combat-seq as sva. Both scripts now stop on it first.
// The scripts are text, so each test reads the lines a template writes.

import XCTest
@testable import LungfishWorkflow

final class RNASeqExportTemplateStopRowsTests: XCTestCase {
    private typealias Step = RNASeqExportSettings.BatchCorrection

    private func settings(_ step: Step) -> RNASeqExportSettings {
        RNASeqExportSettings(design: ["batch", "group"], contrasts: [.init(factor: "group", numerator: "T", denominator: "B")],
                             batch: step == .none ? nil : "batch", batchCorrection: step)
    }

    private func lines(_ text: String) -> [String] {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Every script a bulk or pseudobulk export writes, by name, for each batch step.
    private func scripts() -> [(name: String, text: String)] {
        var all: [(name: String, text: String)] = []
        for step in [Step.none, .combatSeq, .sva] {
            for minimum in [nil, RNASeqExportDesignCheck.minimumAnimals] as [Int?] {
                let kind = minimum == nil ? "bulk" : "pseudobulk"
                all.append(("deseq2.R, \(kind), \(step.rawValue)", RNASeqExportTemplates.deseq2(settings(step), minimumAnimals: minimum)))
                all.append(("edger-limma-dream.R, \(kind), \(step.rawValue)",
                            RNASeqExportTemplates.edgerLimmaDream(settings(step), minimumAnimals: minimum)))
            }
        }
        return all
    }

    /// RNASEQ-EXPORT-BATCH-STEP-TYPO-RUNS-SVA: the stop names the value and the three the scripts know, and stands before the
    /// first line that reads batch_step, so no batch step runs on a value the export never writes.
    func testBothScriptsStopOnABatchStepTheyDoNotKnowBeforeTheyReadIt() throws {
        let stop = #"if (!batch_step %in% c("none", "combat-seq", "sva")) stop(sprintf("batch_step is \"%s\", which this script does not know. "#
            + #"Use \"none\", \"combat-seq\" or \"sva\".", batch_step), call. = FALSE)"#
        for (name, text) in scripts() {
            let all = lines(text)
            let read = try XCTUnwrap(all.firstIndex { $0.hasPrefix("if (batch_step") }, "\(name) reads batch_step")
            let stopped = try XCTUnwrap(all.firstIndex(of: stop), "\(name) stops on a batch_step it does not know: \(text)")
            XCTAssertLessThan(stopped, read, "\(name) stops before it reads batch_step")
        }
    }
}
