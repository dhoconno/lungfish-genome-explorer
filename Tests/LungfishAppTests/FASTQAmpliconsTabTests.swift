// FASTQAmpliconsTabTests.swift - The Amplicons tab of the FASTQ dataset dashboard and its place in the view memory
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import AppKit
@testable import LungfishApp
@testable import LungfishIO
import LungfishTestSupport

/// Plan GUI, Result: the Amplicons tab shows only when the bundle holds `amplicons.tsv`, reads it off the main actor,
/// shows the plan's columns with a caption that names the unit, copies as TSV, and joins the view memory, which holds
/// the middle tab.
@MainActor
final class FASTQAmpliconsTabTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "amplicons-tab")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    /// As `AmpliconChildWriter.writeAmpliconsTable` writes it for a paired child.
    private static let pairedText = """
        group\tunit\tname\tunits_in\tdropped_by_quality\tdropped_by_length\ttopped_up\tkept\tresult
        1\tpair\tSARS-CoV-2_1\t2500\t120\t0\t0\t1000\tCapped
        2\tpair\tSARS-CoV-2_2\t640\t0\t0\t0\t640\tAll kept
        unassigned\tpair\tunassigned\t15\t0\t0\t3\t15\tAll kept

        """

    private static let statistics = FASTQDatasetStatistics(
        readCount: 3, baseCount: 30, meanReadLength: 10, minReadLength: 10, maxReadLength: 10,
        medianReadLength: 10, n50ReadLength: 10, meanQuality: 30, q20Percentage: 100, q30Percentage: 100,
        gcContent: 0.5, readLengthHistogram: [10: 3], qualityScoreHistogram: [30: 30], perPositionQuality: []
    )

    private func bundle(named name: String, holdingTable: Bool) throws -> URL {
        let url = root.appendingPathComponent("\(name).lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        if holdingTable {
            try Data(Self.pairedText.utf8).write(to: url.appendingPathComponent(FASTQAmpliconsTable.filename))
        }
        return url
    }

    private func dashboard(showing bundle: URL) -> FASTQDatasetViewController {
        let controller = FASTQDatasetViewController()
        _ = controller.view
        controller.configure(statistics: Self.statistics, records: [], fastqURL: nil, sourceURL: bundle)
        return controller
    }

    func testABundleWithoutTheTableHasNoAmpliconsTabAndAKeptThirdTabIsIgnored() throws {
        let controller = dashboard(showing: try bundle(named: "plain", holdingTable: false))
        XCTAssertEqual(controller.middleTabControl.segmentCount, 2, "Operations and Reads only")
        XCTAssertNil(controller.ampliconsTabView)

        controller.showMiddleTab(FASTQAmpliconsTabView.segment)
        XCTAssertEqual(controller.middleTabControl.selectedSegment, 0, "a kept Amplicons tab does not apply here")
    }

    func testAChildWithTheTableShowsTheTabWithThePlansColumnsCaptionAndRows() async throws {
        let controller = dashboard(showing: try bundle(named: "amplicon-cap-n1000", holdingTable: true))
        XCTAssertEqual(controller.middleTabControl.segmentCount, 3)
        XCTAssertEqual(controller.middleTabControl.label(forSegment: FASTQAmpliconsTabView.segment), "Amplicons")
        let tab = try XCTUnwrap(controller.ampliconsTabView)
        XCTAssertTrue(tab.isHidden, "the Operations tab stays in front until the person picks Amplicons")

        controller.showMiddleTab(FASTQAmpliconsTabView.segment)
        XCTAssertFalse(tab.isHidden)
        let loaded = await waitUntil(budget: WaitBudget.standard) { tab.table != nil }
        XCTAssertTrue(loaded, "the table was read")
        XCTAssertEqual(tab.tableView.tableColumns.map(\.title), FASTQAmpliconsTable.columnTitles)
        XCTAssertEqual(tab.tableView.numberOfRows, 3)
        XCTAssertEqual(tab.captionLabel.stringValue, "Counts are read pairs.")
        XCTAssertEqual(tab.cellText(row: 0, column: 1), "2,500")
        XCTAssertEqual(tab.cellText(row: 2, column: 0), "Unassigned")
        XCTAssertEqual(tab.cellText(row: 1, column: 5), "All Kept")

        controller.showMiddleTab(0)
        XCTAssertTrue(tab.isHidden, "Operations hides the table again")
    }

    func testCopyAsTSVPutsTheTablesTSVOnThePasteboard() async throws {
        let controller = dashboard(showing: try bundle(named: "amplicon-cap-n1000", holdingTable: true))
        let tab = try XCTUnwrap(controller.ampliconsTabView)
        XCTAssertEqual(tab.copyButton.title, "Copy as TSV")
        XCTAssertFalse(tab.copyButton.isEnabled, "nothing to copy before the table is read")
        _ = await waitUntil(budget: WaitBudget.standard) { tab.table != nil }
        XCTAssertTrue(tab.copyButton.isEnabled)

        let pasteboard = NSPasteboard(name: NSPasteboard.Name("lungfish-amplicons-tab-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(tab.copyTSV(to: pasteboard))
        XCTAssertEqual(pasteboard.string(forType: .string), try FASTQAmpliconsTable.parse(Self.pairedText).tsv)
    }

    func testTheNextBundleWithoutTheTableTakesTheTabAwayAndShowsOperations() async throws {
        let controller = dashboard(showing: try bundle(named: "amplicon-cap-n1000", holdingTable: true))
        controller.showMiddleTab(FASTQAmpliconsTabView.segment)
        XCTAssertEqual(controller.middleTabControl.selectedSegment, FASTQAmpliconsTabView.segment)

        controller.configure(
            statistics: Self.statistics, records: [], fastqURL: nil,
            sourceURL: try bundle(named: "parent", holdingTable: false)
        )
        XCTAssertEqual(controller.middleTabControl.segmentCount, 2)
        XCTAssertEqual(controller.middleTabControl.selectedSegment, 0, "the Operations tab comes forward")
        XCTAssertNil(controller.ampliconsTabView)
    }

    func testAFileThatIsNotTheTableSaysSoInTheCaption() async throws {
        let child = try bundle(named: "amplicon-cap-n1000", holdingTable: false)
        try Data("group\tname\n1\tx\n".utf8).write(to: child.appendingPathComponent(FASTQAmpliconsTable.filename))
        let controller = dashboard(showing: child)
        let tab = try XCTUnwrap(controller.ampliconsTabView)
        let answered = await waitUntil(budget: WaitBudget.standard) { !tab.captionLabel.stringValue.isEmpty }
        XCTAssertTrue(answered)
        XCTAssertEqual(tab.captionLabel.stringValue, FASTQAmpliconsTabView.unreadableCaption)
        XCTAssertEqual(tab.tableView.numberOfRows, 0)
        XCTAssertFalse(tab.copyButton.isEnabled)
    }

    /// The view memory keeps the middle tab as a number (`FASTQDatasetViewState.middleTab`), so the Amplicons tab joins
    /// it with no new field, and a kept 2 applies through the path a click takes.
    func testTheKeptMiddleTabBringsTheAmpliconsTabBack() throws {
        XCTAssertEqual(FASTQDatasetViewState(middleTab: FASTQAmpliconsTabView.segment).middleTab, 2)
        let controller = dashboard(showing: try bundle(named: "amplicon-cap-n1000", holdingTable: true))
        controller.showMiddleTab(FASTQDatasetViewState(middleTab: 2).middleTab)
        XCTAssertEqual(controller.middleTabControl.selectedSegment, 2)
        XCTAssertEqual(controller.ampliconsTabView?.isHidden, false)
    }
}
