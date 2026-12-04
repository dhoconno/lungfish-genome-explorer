// TaxonomyBatchTaxaCountTests.swift - The Kraken 2 strip and the table give one number of taxa for one batch
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
@testable import LungfishIO
@testable import LungfishTaxonomyUI

/// Backlog lane Q4 (sweep walk row W10).
///
/// The walk of 2026-11-28 opened the two-sample batch `kraken2-batch-2026-10-24T07-09-54`. The strip read `Taxa 423` and the
/// table read `424 taxa`. The database holds 423 rows (321 and 102, the root row of each sample among them). A pick of both
/// samples draws a merged tree whose root is a stand-in above the two sample rows. The table never draws that root and no
/// sample holds it, yet the label counted it. The fixture below has the same shape in small, two samples of four rows each.
@MainActor
final class TaxonomyBatchTaxaCountTests: XCTestCase {

    private static let first = "SRR12486983"
    private static let second = "SRR12486989"

    /// Kept alive for the test, since a view controller's window is only referenced weakly.
    private var host: NSWindow?

    private func row(
        _ sample: String, _ name: String, _ taxId: Int, _ rank: String, _ rankName: String,
        clade: Int, parent: Int?, depth: Int
    ) -> Kraken2ClassificationRow {
        Kraken2ClassificationRow(
            sample: sample, taxonName: name, taxId: taxId, rank: rank, rankDisplayName: rankName,
            readsDirect: clade, readsClade: clade, percentage: 10, parentTaxId: parent,
            depth: depth, fractionDirect: 0
        )
    }

    /// Opens a batch of two samples, each with a root, a domain and two species. Both samples hold Influenza A virus.
    /// `secondClassified` is how many of the second sample's 1000 reads Kraken 2 classified, 400 unless a test says so.
    private func openBatch(secondClassified: Int = 400) throws -> TaxonomyViewController {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("KrakenTaxaCount-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        var rows: [Kraken2ClassificationRow] = []
        var metadata: [String: String] = [:]
        let others = [
            (Self.first, "Severe acute respiratory syndrome coronavirus 2", 2697049),
            (Self.second, "Human betaherpesvirus 5", 10359),
        ]
        for (sample, otherName, otherTaxId) in others {
            let reads = sample == Self.second ? secondClassified : 400
            rows += [
                row(sample, "root", 1, "R", "Root", clade: reads, parent: nil, depth: 0),
                row(sample, "Viruses", 10239, "D", "Domain", clade: reads, parent: 1, depth: 1),
                row(sample, otherName, otherTaxId, "S", "Species", clade: reads / 2, parent: 10239, depth: 2),
                row(sample, "Influenza A virus", 11320, "S", "Species", clade: reads / 2, parent: 10239, depth: 2),
            ]
            metadata["total_reads_\(sample)"] = "1000"
            metadata["classified_reads_\(sample)"] = "\(reads)"
            metadata["unclassified_reads_\(sample)"] = "\(1000 - reads)"
        }
        let db = try Kraken2Database.create(at: dir.appendingPathComponent("kraken2.sqlite"), rows: rows, metadata: metadata)
        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.contentView = NSView(frame: window.frame)
        window.contentView?.addSubview(vc.view)
        host = window
        vc.batchURL = dir
        vc.configureFromDatabase(db)
        return vc
    }

    /// The strip's Taxa card holds the rows of the database, and the table's label holds the same number.
    func testTheTableCountsTheRowsTheStripCountsForTwoSamples() throws {
        let vc = try openBatch()

        let strip = vc.testSummaryBar.cards.first(where: { $0.label == "Taxon rows" })?.value

        XCTAssertEqual(strip, "8", "two samples of four rows each")
        XCTAssertEqual(
            vc.testTableView.testingCountLabelText, TaxonomyTableView.countLabelText(filtered: nil, total: 8),
            "the table counted a row that no sample holds"
        )
    }

    /// A filter counts its rows out of the same total, and the stand-in root is no row of its own.
    func testAFilterCountsOutOfTheSameTotal() throws {
        let vc = try openBatch()

        vc.testTableView.testingSetFilterText("Influenza")

        // The two matches, the two domain rows above them and the two sample rows.
        XCTAssertEqual(
            vc.testTableView.testingCountLabelText, TaxonomyTableView.countLabelText(filtered: 6, total: 8),
            "the filtered count and the total both counted a row that no sample holds"
        )
    }

    /// KRAKEN2-ONE-SAMPLE-TABLE-COUNTS-ROOT (S4). One sample picked is that sample's own tree. The table draws the root's
    /// children and not the root row, so the label counts the three rows it draws and not the four nodes of the tree.
    func testOneSampleCountsItsOwnRows() throws {
        let vc = try openBatch()

        vc.samplePickerState?.selectedSamples = [Self.first]
        vc.applyBatchSampleFilter()

        XCTAssertEqual(vc.testTableView.testingCountLabelText, "3 taxon rows", "the label counted the root row, which is not drawn")

        vc.testTableView.testingSetFilterText("Influenza")

        // The match and the domain row above it.
        XCTAssertEqual(vc.testTableView.testingCountLabelText, "2 of 3 taxon rows")
    }

    /// KRAKEN2-STRIP-TAXA-COUNTS-ROWS (S3). The strip's card said `Taxa`, and it counts a taxon once for each sample it
    /// appears in (423 rows for 338 tax ids on the walked batch). The card and the table's label both say `Taxon rows`.
    func testTheStripAndTheTableCallTheirCountTaxonRows() throws {
        let vc = try openBatch()

        let cards = vc.testSummaryBar.cards.map { "\($0.label) \($0.value)" }

        XCTAssertTrue(cards.contains("Taxon rows 8"), "the strip reads \(cards)")
        XCTAssertFalse(cards.contains { $0.hasPrefix("Taxa ") }, "the strip reads \(cards)")
        XCTAssertEqual(vc.testTableView.testingCountLabelText, "8 taxon rows")

        vc.testTableView.testingSetFilterText("Influenza")

        XCTAssertEqual(vc.testTableView.testingCountLabelText, "6 of 8 taxon rows")
    }

    /// KRAKEN2-FILTER-MATCHES-HIDDEN-ROOT (S3). The filter tested the root, which the table never draws, as a row. A pick
    /// of several samples puts a stand-in named `Root` there, so the query `root` matched it and listed every row of the
    /// pick, though no row the table draws matches. One sample's own root row is not drawn either.
    func testAQueryOnlyTheHiddenRootMatchesListsNoRow() throws {
        let vc = try openBatch()
        let table = vc.testTableView

        table.testingSetFilterText("root")

        let listed = table.sortedChildren(of: try XCTUnwrap(table.tree).root).map(\.name)
        XCTAssertEqual(listed, [], "two samples picked, and the table listed these for a query no drawn row matches")
        XCTAssertEqual(table.testingCountLabelText, "0 of 8 taxon rows")

        vc.samplePickerState?.selectedSamples = [Self.first]
        vc.applyBatchSampleFilter()

        let listedForOne = table.sortedChildren(of: try XCTUnwrap(table.tree).root).map(\.name)
        XCTAssertEqual(listedForOne, [], "one sample picked, and the table listed these for a query no drawn row matches")
    }

    /// TAXONOMY-FILTER-MATCHES-HIDDEN-ROOT (tsv:352). The stand-in root of a pick of several samples reads `100.0%`, and the
    /// table never draws it. No drawn row reads `100.0%` here, so a filter on it lists no row.
    func testAPercentOnlyTheHiddenRootHoldsListsNoRow() throws {
        let vc = try openBatch()
        let table = vc.testTableView

        table.testingSetFilterText("100.0%")

        let listed = table.sortedChildren(of: try XCTUnwrap(table.tree).root).map(\.name)
        XCTAssertEqual(listed, [], "no drawn row reads 100.0%, and the table listed these")
        XCTAssertEqual(table.testingCountLabelText, "0 of 8 taxon rows")
    }

    /// A sample whose reads all classified reads `100.0%`. The filter lists that sample's rows and none of the other sample's,
    /// which the hidden root, matching the same percent, used to bring in with its whole clade.
    func testAPercentOneSampleHoldsListsOnlyThatSample() throws {
        let vc = try openBatch(secondClassified: 1000)
        let table = vc.testTableView

        table.testingSetFilterText("100.0%")

        let listed = table.sortedChildren(of: try XCTUnwrap(table.tree).root).map(\.name)
        XCTAssertEqual(listed, [Self.second], "the table listed these for a percent only one sample holds")
        // The sample's row, the domain row, and its two species.
        XCTAssertEqual(table.testingCountLabelText, "4 of 8 taxon rows")
    }

    /// KRAKEN2-SUNBURST-DIM-AFTER-PICK-UNPINNED (S4, probe PR-7). A pick hands the table a new tree, which filters it again
    /// at once, so the chart dims by the new tree's matches. Both samples hold Influenza A virus under Viruses under root.
    func testTheChartDimsByTheNewPickWhenAFilterIsTyped() throws {
        let vc = try openBatch()
        vc.testTableView.testingSetFilterText("influenza")

        vc.samplePickerState?.selectedSamples = [Self.second]
        vc.applyBatchSampleFilter()

        XCTAssertEqual(vc.testSunburstView.filteredNodeIds, [1, 10239, 11320])
    }

    /// KRAKEN2-SUNBURST-DIMS-BY-TAXID-IN-MERGED-PICK (S4). Both samples hold Influenza A virus, and only the second reads
    /// 100.0%, so the filter lists its rows and none of the first sample's. The chart dims the first sample's wedge of the
    /// taxon, which the table does not list, and keeps the second sample's lit.
    func testTheChartDimsAWedgeByItsSampleAndTaxon() throws {
        let vc = try openBatch(secondClassified: 1000)
        vc.testTableView.testingSetFilterText("100.0%")

        func sample(of node: TaxonNode) -> String? {
            var up = node.parent
            while let parent = up, parent.taxId >= 0 { up = parent.parent }
            return up?.name
        }
        let influenza = try XCTUnwrap(vc.testTableView.tree).allNodes().filter { $0.taxId == 11320 }
        XCTAssertEqual(influenza.count, 2, "each sample holds its own copy of the taxon")
        let ofFirst = try XCTUnwrap(influenza.first { sample(of: $0) == Self.first })
        let ofSecond = try XCTUnwrap(influenza.first { sample(of: $0) == Self.second })

        XCTAssertFalse(vc.testSunburstView.isNodeDimmed(ofSecond), "the sample whose rows the filter lists stays lit")
        XCTAssertTrue(
            vc.testSunburstView.isNodeDimmed(ofFirst),
            "the other sample's wedge of the same taxon is not listed, so it dims")
    }
}
