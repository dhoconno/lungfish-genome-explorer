// NvdRestoredHitClickTests.swift - A click on the restored hit shows its detail (sweep lane M3)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// NVD-RESTORED-HIT-CLICK. A restored NVD result selects its kept hit and shows the overview, whose words say
// "Select a contig in the outline to view alignments." The restore loads no detail until a click (`applyNvdViewMemory`).
// A click on the row that is already selected changes no selection, so `outlineViewSelectionDidChange` never ran and
// the overview stayed. The outline needs a click action that shows the detail of the one selected row.
//
// The test keeps the view of one viewer with its second hit selected, restores it into a second viewer, sends the
// outline's click action, and reads the words of the detail pane.

import XCTest
import AppKit
@testable import LungfishNvdUI
@testable import LungfishIO
@testable import LungfishWorkflow
@testable import LungfishCore
import LungfishKit
import LungfishTestSupport

@MainActor
final class NvdRestoredHitClickTests: XCTestCase {
    private static let overviewWords = "Select a contig in the outline to view alignments."

    /// The result views save their column layout under the result's path, so each test gives them a defaults suite.
    override func setUp() async throws {
        try await super.setUp()
        NvdResultViewController.testMetadataUserDefaultsOverride =
            makeTestDefaultsSuite(prefix: "NvdRestoredHitClickTests").defaults
        addTeardownBlock { NvdResultViewController.testMetadataUserDefaultsOverride = nil }
    }

    /// A click on the selected restored hit shows its detail and takes the overview words away.
    func testClickOnTheSelectedRestoredHitShowsItsDetail() throws {
        let rows = [
            Self.contigRow(sampleId: "sample-A", qseqid: "NODE_A"),
            Self.contigRow(sampleId: "sample-B", qseqid: "NODE_B"),
        ]
        let before = makeViewer(rows: rows)
        before.testSelectOutlineRow(1)
        let kept = before.captureNvdViewMemory()
        XCTAssertEqual(kept.selectedIdentities.count, 1, "the second hit is kept")

        let restored = makeViewer(rows: rows)
        _ = restored.applyNvdViewMemory(kept, dataChanged: false)
        XCTAssertEqual(restored.testOutlineSelectedRowIndexes(), IndexSet(integer: 1), "the restore selects the kept hit")
        XCTAssertTrue(
            Self.texts(in: restored.testDetailContentView).contains { $0.contains(Self.overviewWords) },
            "the restore shows the overview and loads no detail"
        )

        let outline = restored.testOutlineView
        _ = outline.sendAction(outline.action, to: outline.target)

        XCTAssertFalse(
            Self.texts(in: restored.testDetailContentView).contains { $0.contains(Self.overviewWords) },
            "a click on the restored hit must show its detail"
        )
        XCTAssertEqual(restored.testOutlineSelectedRowIndexes(), IndexSet(integer: 1), "the click keeps the selection")
    }

    // MARK: - Helpers

    private func makeViewer(rows: [NvdContigRow]) -> NvdResultViewController {
        let viewer = NvdResultViewController()
        _ = viewer.view
        viewer.configureWithCachedRows(
            rows,
            manifest: NvdManifest(
                experiment: "restored-click", sampleCount: 2, contigCount: 2, hitCount: 2,
                blastDbVersion: "db", snakemakeRunId: "run", sourceDirectoryPath: "/tmp",
                samples: [], cachedTopContigs: nil
            ),
            bundleURL: URL(fileURLWithPath: "/tmp/nvd-restored-click", isDirectory: true)
        )
        return viewer
    }

    /// Every text field below `view`, which is what the pane says.
    private static func texts(in view: NSView) -> [String] {
        let own = (view as? NSTextField).map { [$0.stringValue] } ?? []
        return own + view.subviews.flatMap { texts(in: $0) }
    }

    private static func contigRow(sampleId: String, qseqid: String) -> NvdContigRow {
        NvdContigRow(
            sampleId: sampleId,
            qseqid: qseqid,
            qlen: 100,
            adjustedTaxidName: "Example virus",
            adjustedTaxidRank: "species",
            sseqid: "NC_000001.1",
            stitle: "Reference title",
            pident: 99.5,
            evalue: 1e-20,
            bitscore: 120,
            mappedReads: 10,
            readsPerBillion: 10_000
        )
    }
}
