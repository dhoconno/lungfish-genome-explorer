// FASTQReadPreviewNoScoresMeanQTests.swift - The read table shows no Mean Q for reads whose dataset holds no scores
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X7-4, row READ-TABLE-FASTA-MEANQ-RED. A bundle made from FASTA stores Q2 on every base, which stands for
// no score. The cards say "No quality scores" for it, but the read table showed each read's own Mean Q of 2.0 in red. The
// table asks the dataset's statistics as the cards do (`FASTQStatisticsDisplayRules.hasNoQualityScores`), and its blank cell
// says "No quality scores".

import XCTest
import AppKit
@testable import LungfishApp
@testable import LungfishIO
import LungfishTestSupport

@MainActor
final class FASTQReadPreviewNoScoresMeanQTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "read-preview-no-scores-meanq")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    func testTheMeanQCellOfReadsMadeFromFASTAIsBlankAndSaysNoQualityScores() async throws {
        // `#` is Q2, the score a FASTA bridge writes on every base.
        let controller = try await readPreview(
            reads: "@r1\nACGTACGT\n+\n########\n@r2\nTTGACCAA\n+\n########\n", statistics: Self.statistics(score: 2)
        )
        XCTAssertEqual(controller.readPreviewRecords.count, 2, "both reads are previewed")
        for row in 0..<2 {
            let cell = try XCTUnwrap(Self.meanQCell(of: controller, row: row), "the Mean Q cell of row \(row + 1)")
            XCTAssertEqual(cell.stringValue, "", "row \(row + 1) shows no number beside the card that says No quality scores")
            XCTAssertEqual(cell.toolTip, "No quality scores", "row \(row + 1) says why it is blank")
        }
    }

    func testTheMeanQCellOfReadsWhoseDatasetHoldsCalledScoresKeepsItsNumber() async throws {
        let controller = try await readPreview(
            reads: "@r1\nACGTACGT\n+\nIIIIIIII\n@r2\nTTGACCAA\n+\nIIIIIIII\n", statistics: Self.statistics(score: 40)
        )
        let cell = try XCTUnwrap(Self.meanQCell(of: controller, row: 0), "the Mean Q cell of row 1")
        XCTAssertEqual(cell.stringValue, "40.0", "a measured read keeps its Mean Q")
        XCTAssertNil(cell.toolTip)
    }

    /// Opens the dashboard on a bundle that holds `reads`, with `statistics` as the cards show them, and waits for the read table.
    private func readPreview(reads: String, statistics: FASTQDatasetStatistics) async throws -> FASTQDatasetViewController {
        let dataset = try FASTQDatasetPreviewFixture.makeDataset(in: root, fastq: reads)
        let controller = FASTQDatasetViewController()
        _ = controller.view
        controller.configure(statistics: statistics, records: [], fastqURL: dataset.plain)
        controller.loadReadPreview()
        await waitUntil(timeout: WaitBudget.lookup.duration) { controller.readPreviewLoaded }
        XCTAssertTrue(controller.readPreviewLoaded, "the read preview loaded")
        return controller
    }

    /// Two reads of 8 bases, every base scored `score`.
    private static func statistics(score: UInt8) -> FASTQDatasetStatistics {
        FASTQDatasetStatistics(
            readCount: 2, baseCount: 16,
            meanReadLength: 8, minReadLength: 8, maxReadLength: 8,
            medianReadLength: 8, n50ReadLength: 8,
            meanQuality: Double(score), q20Percentage: score >= 20 ? 100 : 0, q30Percentage: score >= 30 ? 100 : 0, gcContent: 0.5,
            readLengthHistogram: [8: 2], qualityScoreHistogram: [score: 16],
            perPositionQuality: []
        )
    }

    /// The cell the read table's delegate makes for the Mean Q column of `row`.
    private static func meanQCell(of controller: FASTQDatasetViewController, row: Int) -> NSTextField? {
        for table in tables(in: controller.view) {
            guard let column = table.tableColumns.first(where: { $0.identifier.rawValue == "rp_meanQ" }) else { continue }
            return controller.tableView(table, viewFor: column, row: row) as? NSTextField
        }
        return nil
    }

    private static func tables(in view: NSView) -> [NSTableView] {
        var found: [NSTableView] = []
        for subview in view.subviews {
            if let table = subview as? NSTableView { found.append(table) }
            found += tables(in: subview)
        }
        return found
    }
}
