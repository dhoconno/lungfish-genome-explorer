// RNASeqExportTemplateFitRowsTests.swift - The sva rows, the dream join and the DESeq2 count line of the export scripts (lane W3C-1)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W3C-1, ruled in SCR2/rulings/W2-X1-7-F1.md:83 and :98-109.
// - RNASEQ-EXPORT-DESEQ2-SVA-ALL-ROWS: deseq2.R finds surrogate variables on the host rows only, as edger-limma-dream.R does,
//   so not-host rows that follow infection cannot take up the tested factor.
// - RNASEQ-EXPORT-DREAM-NOTHOST-BY-POSITION: the dream table joins its not_host flag by gene id, so a gene that dream drops
//   cannot stop the table.
// - RNASEQ-EXPORT-DESEQ2-GENES-TESTED-WORDS: the DESeq2 count line says how many genes have an adjusted p-value and how many
//   more independent filtering left out, in place of "genes tested".
// The scripts are text, so each line is read from the folder an export writes.

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class RNASeqExportTemplateFitRowsTests: RNASeqExportTestCase {
    private let settings = RNASeqExportSettings(design: ["group"], contrasts: [.init(factor: "group", numerator: "TB", denominator: "HIV")])

    /// The trimmed lines of the named script in the folder of one export: six samples in two groups with two not-host rows.
    private func lines(of name: String) throws -> [String] {
        let out = root.appendingPathComponent("out", isDirectory: true)
        if !FileManager.default.fileExists(atPath: out.path) {
            let groups = ["S1": "TB", "S2": "TB", "S3": "TB", "S4": "HIV", "S5": "HIV", "S6": "HIV"]
            let result = try make(.init(name: "host", samples: ["S1", "S2", "S3", "S4", "S5", "S6"], genes: ["G1", "G2", "G3", "G4", "V1", "V2"],
                                        notHost: ["V1", "V2"], groups: groups))
            try RNASeqExport.run(results: [result], sheet: nil, settings: settings, output: out, argv: ["lungfish-cli", "rnaseq", "export"])
        }
        let text = try String(contentsOf: out.appendingPathComponent(name), encoding: .utf8)
        return text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    func testTheDESeq2SvaBranchTakesTheHostRowsBeforeItsRowMeanFilter() throws {
        let all = try lines(of: "deseq2.R")
        let branch = try XCTUnwrap(all.firstIndex(of: "# sva: surrogate variables with the design as the full model and the batch as the null model."))
        let filter = try XCTUnwrap(all[branch...].firstIndex(of: "norm <- norm[rowMeans(norm) > 1, , drop = FALSE]"), "the sva branch filters on the row mean")
        let host = all[branch..<filter].firstIndex { $0.hasPrefix("norm <- norm[host, , drop = FALSE]") }
        XCTAssertNotNil(host, "deseq2.R takes the host rows before the row-mean filter, as edger-limma-dream.R does: \(all[branch...filter])")
        XCTAssertTrue(all[filter...].contains { $0.hasPrefix("n_sv <- num.sv(norm, mod") }, "the surrogate variables come from the rows kept")
        let edger = try lines(of: "edger-limma-dream.R")
        XCTAssertTrue(edger.contains("norm <- cpm(counts[host, , drop = FALSE], log = FALSE)"), "edger-limma-dream.R keeps its host rows")
    }

    func testTheDreamTableJoinsItsNotHostFlagByGeneID() throws {
        let all = try lines(of: "edger-limma-dream.R")
        let dream = try XCTUnwrap(all.first { $0.hasPrefix("report(data.frame(gene_id = rownames(td), td,") }, "the dream table is written")
        XCTAssertTrue(dream.contains("not_host = rownames(td) %in% not_host,"), "dream joins not_host by gene id: \(dream)")
        XCTAssertFalse(dream.contains("!host[keep]"), "dream does not join not_host by position: \(dream)")
        for table in ["tt", "tv"] {
            let line = try XCTUnwrap(all.first { $0.hasPrefix("report(data.frame(gene_id = rownames(\(table)), \(table),") }, table)
            XCTAssertTrue(line.contains("not_host = !host[keep],"), "edgeR and limma keep sort.by none over the same rows: \(line)")
        }
    }

    func testTheDESeq2CountLineSaysHowManyGenesHaveAnAdjustedPValueAndHowManyMoreIndependentFilteringLeftOut() throws {
        let all = try lines(of: "deseq2.R")
        let start = try XCTUnwrap(all.firstIndex { $0.hasPrefix(#"cat(sprintf("%s: %d genes pass padj < %s%s, %d up and %d down, alpha %s, "#) })
        let call = all[start...(start + 2)].joined(separator: " ")
        XCTAssertTrue(call.contains(#"alpha %s, %d genes have an adjusted p-value and independent filtering left out %d more\n""#), call)
        XCTAssertTrue(call.hasSuffix("sum(!is.na(table$padj)), sum(!is.na(table$pvalue) & is.na(table$padj))))"), call)
        XCTAssertFalse(call.contains("genes tested"), call)
    }
}
