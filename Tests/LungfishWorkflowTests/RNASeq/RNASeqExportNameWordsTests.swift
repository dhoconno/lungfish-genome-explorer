// RNASeqExportNameWordsTests.swift - The words of the reserved and bad-name refusals say when the scripts stop (backlog-zero lane X5-5)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// RNASEQ-EXPORT-RESERVED-NAME-WORDS (`W3-4.md:160`). The refusals said that deseq2.R and edger-limma-dream.R would stop on a name R
// cannot read in a formula. Both scripts read a column name in a formula only in the batch step. With no batch step they fit
// under internal names (`RNASeqExportTemplates.internalBlock`), so neither stops. The default tests read the words. The
// Conformance class runs both generated scripts with the R of the RNA-seq environment (`LGE_RNASEQ_ENV`) and shows each claim.
// A missing tool is a skip, and a failure with LUNGFISH_REQUIRE_TOOLS=1.

import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

enum NameFixture {
    static let columns = ["sample_id", "if", "time point", "group", "batch"]
    /// Eight samples. Each of `if`, `time point`, `group` and the batch crosses the others, so only a name can refuse a design.
    static let rows: [[String]] = (0..<8).map { index in
        ["s\(index + 1)", index < 4 ? "n" : "y", index % 2 == 0 ? "t1" : "t2", index / 2 % 2 == 0 ? "g1" : "g2", index % 4 < 2 ? "b1" : "b2"]
    }
    static var table: RNASeqExportSampleTable { RNASeqExportSampleTable(columns: columns, rows: rows) }

    static func settings(design: String, levels: (String, String), step: RNASeqExportSettings.BatchCorrection, batch: String? = nil) -> RNASeqExportSettings {
        RNASeqExportSettings(
            design: [design], contrasts: [.init(factor: design, numerator: levels.0, denominator: levels.1)], batch: batch, batchCorrection: step)
    }
}

final class RNASeqExportNameWordsTests: XCTestCase {
    private func refusal(_ settings: RNASeqExportSettings) throws -> String {
        var message = ""
        XCTAssertThrowsError(try RNASeqExportDesignCheck.check(settings, samples: NameFixture.table)) { message = ($0 as? RNASeqExportRefusal)?.message ?? "\($0)" }
        return message
    }

    /// With no batch step the scripts never read the name in a formula, so the words must not say that they stop on it. They say
    /// why the name is still refused: a batch step set later would stop both.
    func testWithNoBatchStepTheWordsSayTheScriptsFitUnderInternalNamesAndABatchStepWouldStop() throws {
        for (name, levels) in [("if", ("y", "n")), ("time point", ("t2", "t1"))] {
            let message = try refusal(NameFixture.settings(design: name, levels: levels, step: .none))
            XCTAssertTrue(message.contains("The design column \(name) is not a name that R can use in a model formula"), message)
            XCTAssertTrue(message.contains("a batch step set later in deseq2.R or in edger-limma-dream.R would stop on it"), message)
            XCTAssertFalse(message.contains("internal names"), message)
            XCTAssertTrue(message.contains("batch step"), message)
            XCTAssertFalse(message.contains("so deseq2.R and edger-limma-dream.R would stop on it"), message)
            XCTAssertTrue(message.contains("--design"), message)
        }
    }

    /// With a batch step both scripts run the batch block on the raw names, so the words name that step in both of them, for a
    /// design column and for the batch column.
    func testWithABatchStepTheWordsNameTheBatchStepOfBothScripts() throws {
        let design = try refusal(NameFixture.settings(design: "time point", levels: ("t2", "t1"), step: .combatSeq, batch: "batch"))
        let batch = try refusal(NameFixture.settings(design: "group", levels: ("g2", "g1"), step: .sva, batch: "if"))
        XCTAssertTrue(design.contains("The design column time point is not a name that R can use in a model formula"), design)
        XCTAssertTrue(batch.contains("The batch column if is not a name that R can use in a model formula, because R keeps the word if for itself"), batch)
        for message in [design, batch] {
            XCTAssertTrue(message.contains("the batch step of deseq2.R and of edger-limma-dream.R would stop on it"), message)
            XCTAssertFalse(message.contains("set later"), message)
        }
        XCTAssertTrue(design.contains("--design"), design)
        XCTAssertTrue(batch.contains("--batch"), batch)
    }
}

