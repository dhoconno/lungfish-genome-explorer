// RNASeqCellMapHandBackWordsTests.swift - What seurat.R and scanpy.py say when run with no analysis added (X9-6, CELLMAP-EXPORT-SCRIPT-NO-EMBEDDING)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Run as written, each script finds no reduction and writes no lge-cell-map.tsv. Its header and its message say to add the
// reduction at the line marked "Add your analysis here" and name it. No analysis is added to either script, so this class reads
// the text of the two templates and runs no R or Python (`RNASeqCellMapHandBackConformanceTests` runs both).

import XCTest
@testable import LungfishWorkflow

final class RNASeqCellMapHandBackWordsTests: XCTestCase {
    private struct Script {
        let name: String
        let text: String
        /// The first words of the message that prints when the object holds no reduction.
        let notice: String
        /// The object the script's last block is called on.
        let object: String
        /// The calls the header and the message name as the reduction to add.
        let reductions: [String]
    }

    private var scripts: [Script] {
        [Script(name: "seurat.R", text: RNASeqExportTemplates.seurat(), notice: "The object holds no reduction yet",
                object: "object", reductions: ["RunPCA", "RunUMAP"]),
         Script(name: "scanpy.py", text: RNASeqExportTemplates.scanpy(), notice: "The AnnData holds no reduction yet",
                object: "adata", reductions: ["sc.pp.pca", "sc.tl.umap"])]
    }

    /// The comment lines before the settings say that the script as written writes no table, where to add the reduction, and name it.
    func testTheHeaderSaysARunAsWrittenWritesNoTableAndWhereToAddTheReduction() throws {
        for script in scripts {
            let settings = try XCTUnwrap(script.text.range(of: "# ---- Settings written by the export"), script.name)
            let header = String(script.text[..<settings.lowerBound])
            XCTAssertTrue(header.contains("Run as written, it writes no lge-cell-map.tsv"), "\(script.name) header:\n\(header)")
            XCTAssertTrue(header.contains("the line marked \"Add your analysis here\""), "\(script.name) header:\n\(header)")
            XCTAssertTrue(header.contains("Add your analysis, ending in a reduction such as"), "\(script.name) header:\n\(header)")
            for reduction in script.reductions {
                XCTAssertTrue(header.contains(reduction), "\(script.name) header names \(reduction):\n\(header)")
            }
        }
    }

    /// The message of the no-reduction branch says the table is not written, to add the reduction at the marked line, and to run the script again.
    func testTheMessageSaysToAddTheReductionAtTheMarkedLineAndRunTheScriptAgain() throws {
        for script in scripts {
            let line = try XCTUnwrap(script.text.components(separatedBy: "\n").first { $0.contains(script.notice) }, script.name)
            XCTAssertTrue(line.contains("so lge-cell-map.tsv is not written."), line)
            XCTAssertTrue(line.contains("at the line marked 'Add your analysis here' in \(script.name)"), line)
            XCTAssertTrue(line.contains("then run \(script.name) again."), line)
            XCTAssertTrue(line.contains("Add your analysis, ending in a reduction such as"), line)
            XCTAssertTrue(line.contains("write_lge_cell_map(\(script.object))"), line)
            for reduction in script.reductions {
                XCTAssertTrue(line.contains(reduction), "\(script.name) message names \(reduction): \(line)")
            }
        }
    }

    /// The words are the whole change. Neither script calls a reduction, so the person's own analysis is still the only one.
    func testNoAnalysisIsAddedToEitherScript() {
        for script in scripts {
            for call in ["RunPCA(", "RunUMAP(", "RunTSNE(", "sc.pp.pca(", "sc.tl.umap(", "sc.tl.tsne("] {
                XCTAssertFalse(script.text.contains(call), "\(script.name) calls \(call)")
            }
            XCTAssertTrue(script.text.contains("# ---- Add your analysis here"), "\(script.name) keeps the marked line")
        }
    }
}
