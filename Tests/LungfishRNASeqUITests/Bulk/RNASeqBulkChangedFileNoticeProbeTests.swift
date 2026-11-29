// RNASeqBulkChangedFileNoticeProbeTests.swift - PROBE-T row 4 (RNASEQ-BULK-CHANGED-FILE-NO-NOTICE)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// A result whose counts file changed after LGE wrote it fails the quality read's sha256 check, and the refusal shows on
// the Quality and Correlation tabs only. The count table the surface read keeps its numbers, pinned by
// `RNASeqBulkQualityTests.testAChangedFileShowsTheRefusalOfRNASeqQualityAndTheTableStillShows`. Ruling UX-a FIX row:
// the same words also show as one line over the count tables, and the tables stay. The first test is PROBE-T's, as it
// committed it. The other two are lane W7-6's: the line over every count tab, and no line over an unchanged result.

import AppKit
import LungfishIO
import XCTest
@testable import LungfishRNASeqUI
@testable import LungfishWorkflow

final class RNASeqBulkChangedFileNoticeProbeTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "rnaseq-bulk-notice-\(UUID().uuidString)", isDirectory: true
        )
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    @MainActor
    func testAChangedFileShowsTheRefusalOverTheCountTables() async throws {
        let url = try RNASeqBulkFixtures.writeNamed(into: root)
        guard case .loaded(let result) = RNASeqResultSurface.read(url) else { return XCTFail("the fixture did not load") }
        let counts = url.appendingPathComponent("counts/genes.counts.tsv")
        try (try String(contentsOf: counts, encoding: .utf8) + "\n").write(to: counts, atomically: true, encoding: .utf8)
        let controller = RNASeqBulkViewController(model: RNASeqBulkModel())
        controller.configure(result: result, bundleURL: url)
        _ = controller.view
        await controller.model.qualityRead()
        controller.reloadFromModel()
        let words = RNASeqQualityRefusal.checksumsDiffer(
            name: "named.lungfishrnaseq", files: ["counts/genes.counts.tsv"]
        ).localizedDescription
        XCTAssertEqual(controller.model.quality, .failed(words), "the check knows the file changed")
        XCTAssertEqual(controller.numberOfRows(in: controller.countTables[0]), 5, "the table still shows")
        let countTab = controller.tabView.tabViewItems[0].view ?? NSView()
        let texts = RNASeqBulkFixtures.allSubviews(of: countTab).compactMap { $0 as? NSTextField }.map(\.stringValue)
        XCTAssertTrue(
            texts.contains { $0.contains(words) },
            "the count tab shows the changed file's numbers with no word of the refusal: \(texts)"
        )
    }

    /// The words a person can read on a count tab, in the order the tab lays them out. A hidden line is no word.
    @MainActor
    private func shownWords(_ controller: RNASeqBulkViewController, tab: Int) -> [String] {
        RNASeqBulkFixtures.allSubviews(of: controller.tabView.tabViewItems[tab].view ?? NSView())
            .compactMap { $0 as? NSTextField }.filter { !$0.isHidden && !$0.stringValue.isEmpty }.map(\.stringValue)
    }

    /// W7-6. Each count tab of a changed result, the masked one too, opens with the refusal and then its own caption.
    @MainActor
    func testAChangedFileShowsTheRefusalOverEachCountTabAboveItsCaption() async throws {
        let url = try RNASeqBulkFixtures.writeNamed(into: root)
        guard case .loaded(let result) = RNASeqResultSurface.read(url) else { return XCTFail("the fixture did not load") }
        let counts = url.appendingPathComponent("counts/genes.counts.tsv")
        try (try String(contentsOf: counts, encoding: .utf8) + "\n").write(to: counts, atomically: true, encoding: .utf8)
        let controller = RNASeqBulkViewController(model: RNASeqBulkModel())
        controller.configure(result: result, bundleURL: url)
        _ = controller.view
        await controller.model.qualityRead()
        controller.reloadFromModel()
        let words = RNASeqQualityRefusal.checksumsDiffer(
            name: "named.lungfishrnaseq", files: ["counts/genes.counts.tsv"]
        ).localizedDescription
        XCTAssertEqual(controller.countTables.count, 2, "the fixture has a default table and a masked one")
        for tab in controller.countTables.indices {
            XCTAssertEqual(shownWords(controller, tab: tab), [words, controller.model.tables[tab].caption], "count tab \(tab)")
            XCTAssertEqual(controller.numberOfRows(in: controller.countTables[tab]), 5, "the table of count tab \(tab) stays")
        }
    }

    /// W7-6. The line shows only for a refusal. A result whose files are as LGE wrote them keeps the caption alone, before
    /// and after its quality numbers are read.
    @MainActor
    func testAnUnchangedResultShowsNoNoticeOverItsCountTables() async throws {
        let url = try RNASeqBulkFixtures.writeNamed(into: root)
        guard case .loaded(let result) = RNASeqResultSurface.read(url) else { return XCTFail("the fixture did not load") }
        let controller = RNASeqBulkViewController(model: RNASeqBulkModel())
        controller.configure(result: result, bundleURL: url)
        _ = controller.view
        for tab in controller.countTables.indices {
            XCTAssertEqual(shownWords(controller, tab: tab), [controller.model.tables[tab].caption], "while it reads, count tab \(tab)")
        }
        await controller.model.qualityRead()
        controller.reloadFromModel()
        guard case .loaded = controller.model.quality else { return XCTFail("the quality read did not load: \(controller.model.quality)") }
        for tab in controller.countTables.indices {
            XCTAssertEqual(shownWords(controller, tab: tab), [controller.model.tables[tab].caption], "after it read, count tab \(tab)")
        }
    }
}
