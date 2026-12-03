// RNASeqSingleCellReadFailureTests.swift - A page of cells that cannot be read says why (RNASEQ-SC-PAGE-READ-BLANK)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Once the result folder moves or its volume goes, a page of `cells.sqlite` no longer reads. The pages keep that error,
// and the view shows its words as the failure line, so the blank cells have words that say why.

import AppKit
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishRNASeqUI

final class RNASeqSingleCellReadFailureTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "rnaseq-single-cell-read-failure") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    func testARowReadAfterCloseKeepsTheReadsError() throws {
        let url = try RNASeqSingleCellFixtures.write(.starsolo, into: root).appendingPathComponent(RNASeqCellsDatabase.filename)
        let pages = try RNASeqSingleCellPages(cellsURL: url)
        XCTAssertNotNil(pages.row(0))
        XCTAssertNil(pages.lastReadError)
        pages.close()
        XCTAssertNil(pages.row(0), "a closed table reads nothing")
        let error = try XCTUnwrap(pages.lastReadError, "the read's error is dropped")
        XCTAssertEqual(error.localizedDescription, "The RNA-seq result's file cells.sqlite could not be read: it is closed")
    }

    @MainActor
    func testCellsOfAResultFolderThatMovedAfterItOpenedShowTheFailureLine() async throws {
        let url = try RNASeqSingleCellFixtures.write(.starsolo, into: root, notHost: .virus)
        let surface = RNASeqResultSurface()
        surface.present(RNASeqResultSurface.read(url), bundleURL: url)
        let view = try XCTUnwrap(surface.controller.singleCell, "a single-cell result hosts the single-cell view")
        await view.loading?.value
        let source = try XCTUnwrap(view.tableSource, view.failureWords ?? "no cells table")
        XCTAssertNil(view.failureWords)
        XCTAssertNil(RNASeqSingleCellFixtures.texts(in: view.view)["rnaseq-sc-failure"])

        try FileManager.default.moveItem(at: url, to: root.appendingPathComponent("moved.lungfishrnaseq", isDirectory: true))
        XCTAssertEqual(source.text(row: 0, column: "barcode"), "", "the moved folder's cells read blank")
        let words = try XCTUnwrap(view.failureWords, "no words say why the cells read blank")
        XCTAssertEqual(words, "The RNA-seq result's file cells.sqlite could not be read: it is missing or cannot be opened, as when the "
            + "result's folder moved. Move the result back, or open it again. " + RNASeqSingleCellWords.tryAgain)
        XCTAssertEqual(RNASeqSingleCellFixtures.texts(in: view.view)["rnaseq-sc-failure"], words, "the failure line shows the words")
        XCTAssertNotNil(view.summary, "the summary read before the move still shows")

        // A second blank cell adds no second line.
        _ = source.text(row: 1, column: "barcode")
        let lines = RNASeqSingleCellFixtures.allSubviews(of: view.view).filter { $0.accessibilityIdentifier() == "rnaseq-sc-failure" }
        XCTAssertEqual(lines.count, 1)
    }
}
