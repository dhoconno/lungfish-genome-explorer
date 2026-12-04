// RNASeqBulkCopyTests.swift - Copy writes the selected rows of a bulk table (RNASEQ-BULK-TABLE-NO-COPY)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Edit > Copy on a count table or the quality table puts each selected row on the general pasteboard, one line a row
// and its cells joined by tabs, as the table shows them. A result that `rnaseq quality` refuses starts the text with the
// refusal that the count tables show. The test keeps the pasteboard's whole contents and puts them back when it ends.

import AppKit
import LungfishTestSupport
import LungfishWorkflow
import XCTest
@testable import LungfishRNASeqUI

final class RNASeqBulkCopyTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "rnaseq-bulk-copy") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    /// Every item of the general pasteboard, each type with its data.
    @MainActor
    private func savedPasteboard() -> [[NSPasteboard.PasteboardType: Data]] {
        (NSPasteboard.general.pasteboardItems ?? []).map { item in
            Dictionary(item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }, uniquingKeysWith: { first, _ in first })
        }
    }

    @MainActor
    private func restorePasteboard(_ saved: [[NSPasteboard.PasteboardType: Data]]) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let items = saved.map { types -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in types { item.setData(data, forType: type) }
            return item
        }
        if !items.isEmpty { pasteboard.writeObjects(items) }
    }

    @MainActor
    func testCopyPutsTheSelectedRowsOfTheCountTableOnThePasteboardTabSeparated() async throws {
        let saved = savedPasteboard()
        defer { restorePasteboard(saved) }
        let controller = try await RNASeqBulkFixtures.show(try RNASeqBulkFixtures.writeNamed(into: root))
        let table = controller.countTables[0]
        XCTAssertEqual(controller.tabView.indexOfTabViewItem(try XCTUnwrap(controller.tabView.selectedTabViewItem)), 0)
        func shown(_ row: Int) -> String {
            (0..<table.numberOfColumns).map { controller.shownText(tableTag: table.tag, column: $0, row: row) }.joined(separator: "\t")
        }
        XCTAssertEqual(controller.shownText(tableTag: table.tag, column: 0, row: 0), "ENSG00000141510")

        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        NSPasteboard.general.clearContents()
        XCTAssertTrue(controller.tryToPerform(#selector(NSText.copy(_:)), with: nil), "the bulk view has no copy action")
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), shown(0))
        XCTAssertEqual(NSPasteboard.general.string(forType: .string)?.components(separatedBy: "\t").first, "ENSG00000141510",
                       "the pasteboard holds the gene id")

        table.selectRowIndexes(IndexSet([0, 2]), byExtendingSelection: false)
        XCTAssertTrue(controller.tryToPerform(#selector(NSText.copy(_:)), with: nil))
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), shown(0) + "\n" + shown(2))
    }

    @MainActor
    func testCopyOnTheQualityTabPutsTheSelectedSampleOnThePasteboard() async throws {
        let saved = savedPasteboard()
        defer { restorePasteboard(saved) }
        let controller = try await RNASeqBulkFixtures.show(try RNASeqBulkFixtures.writeNamed(into: root))
        controller.tabView.selectTabViewItem(at: controller.countTables.count)
        let table = controller.qualityTable
        XCTAssertGreaterThan(table.numberOfColumns, 0)
        table.reloadData()
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        NSPasteboard.general.clearContents()
        XCTAssertTrue(controller.tryToPerform(#selector(NSText.copy(_:)), with: nil), "the bulk view has no copy action")
        let expected = (0..<table.numberOfColumns).map {
            controller.shownText(tableTag: RNASeqBulkViewController.qualityTag, column: $0, row: 1)
        }.joined(separator: "\t")
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), expected)
        XCTAssertEqual(expected.components(separatedBy: "\t").first, "S2")
    }

    /// RNASEQ-BULK-COPY-NO-REFUSAL-WORD. A result that `rnaseq quality` refuses shows the refusal over each count table, so the
    /// copy starts with that line and numbers pasted into a sheet keep the notice.
    @MainActor
    func testCopyFromARefusedResultStartsWithTheRefusalLine() async throws {
        let saved = savedPasteboard()
        defer { restorePasteboard(saved) }
        let url = try RNASeqBulkFixtures.writeNamed(into: root)
        guard case .loaded(let result) = RNASeqResultSurface.read(url) else { return XCTFail("the fixture did not load") }
        let counts = url.appendingPathComponent("counts/genes.counts.tsv")
        try (try String(contentsOf: counts, encoding: .utf8) + "\n").write(to: counts, atomically: true, encoding: .utf8)
        let controller = RNASeqBulkViewController(model: RNASeqBulkModel())
        controller.configure(result: result, bundleURL: url)
        controller.view.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
        await controller.model.qualityRead()
        controller.reloadFromModel()
        let words = RNASeqQualityRefusal.checksumsDiffer(name: "named.lungfishrnaseq", files: ["counts/genes.counts.tsv"]).localizedDescription
        XCTAssertEqual(controller.model.quality, .failed(words), "the changed file is refused")

        let table = controller.countTables[0]
        func shown(_ row: Int) -> String {
            (0..<table.numberOfColumns).map { controller.shownText(tableTag: table.tag, column: $0, row: row) }.joined(separator: "\t")
        }
        table.selectRowIndexes(IndexSet([0, 2]), byExtendingSelection: false)
        NSPasteboard.general.clearContents()
        XCTAssertTrue(controller.tryToPerform(#selector(NSText.copy(_:)), with: nil), "the bulk view has no copy action")
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), words + "\n" + shown(0) + "\n" + shown(2))
    }

    /// RNASEQ-BULK-COPY-WHILE-LOADING-NO-LINE. While the quality read still checks the files, the result may yet be refused,
    /// so a copy starts with the line that the quality tabs show while they read.
    @MainActor
    func testCopyWhileTheQualityReadRunsStartsWithTheReadingLine() async throws {
        let saved = savedPasteboard()
        defer { restorePasteboard(saved) }
        let url = try RNASeqBulkFixtures.writeNamed(into: root)
        guard case .loaded(let result) = RNASeqResultSurface.read(url) else { return XCTFail("the fixture did not load") }
        let model = RNASeqBulkModel()
        // A read that never ends, so the view stays in the state it shows while the files are checked.
        model.qualityReader = { _ in .loading }
        let controller = RNASeqBulkViewController(model: model)
        controller.configure(result: result, bundleURL: url)
        controller.view.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
        await controller.model.qualityRead()
        controller.reloadFromModel()
        XCTAssertEqual(controller.model.quality, .loading)

        let table = controller.countTables[0]
        func shown(_ row: Int) -> String {
            (0..<table.numberOfColumns).map { controller.shownText(tableTag: table.tag, column: $0, row: row) }.joined(separator: "\t")
        }
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        NSPasteboard.general.clearContents()
        XCTAssertTrue(controller.tryToPerform(#selector(NSText.copy(_:)), with: nil), "the bulk view has no copy action")
        let lines = NSPasteboard.general.string(forType: .string)?.components(separatedBy: "\n") ?? []
        XCTAssertEqual(lines.first, RNASeqBulkWords.reading, "the copy made during the quality read carries no line")
        XCTAssertEqual(lines, [RNASeqBulkWords.reading, shown(0)])
    }
}
