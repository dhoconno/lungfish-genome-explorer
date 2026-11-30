// FASTAExportFailureSheetTests.swift - A failed FASTA export shows its failure alone, with no words queued before it
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// FASTA-EXPORT-FAILURE-ALERT-QUEUES-BEHIND-WORDS (SCR2 rulings/UX-b.md:48). `exportFASTARecords` ran `afterChoice` as
// soon as the panel returned a file, before the export, so the words about the file attached first and a failed
// export's "FASTA Export Failed" sheet waited behind them. `afterChoice` now runs only once the export has written the
// file. The save panel is a stand-in, since a real `NSSavePanel` cannot run in the tier, and the export is the real
// one, given records with no FASTA header, which it refuses before it writes or starts anything.

import AppKit
import XCTest
import LungfishKit
import LungfishTestSupport
@testable import LungfishApp

@MainActor
final class FASTAExportFailureSheetTests: XCTestCase {
    @MainActor
    private final class SavePanelStandIn: SavePanelPresenting {
        let answer: URL
        var asked = 0
        init(answer: URL) { self.answer = answer }
        func present(suggestedName: String, on window: NSWindow) async -> URL? {
            asked += 1
            return answer
        }
    }

    private var scratch: URL!

    override func setUp() async throws {
        try await super.setUp()
        scratch = try TestTempDirectory.make(prefix: "fasta-export-failure-sheet")
    }

    override func tearDown() async throws {
        if let scratch { TestTempDirectory.cleanup(scratch) }
        scratch = nil
        try await super.tearDown()
    }

    /// The texts of every text field in `view`.
    private func texts(in view: NSView?) -> [String] {
        guard let view else { return [] }
        var found: [String] = []
        var pending: [NSView] = [view]
        while let next = pending.popLast() {
            if let field = next as? NSTextField { found.append(field.stringValue) }
            pending.append(contentsOf: next.subviews)
        }
        return found
    }

    func testAFailedExportShowsOneSheetTheFailureAndNoWords() async throws {
        _ = NSApplication.shared
        let controller = ViewerViewController()
        let window = NSWindow(contentViewController: controller)
        defer {
            while let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.contentViewController = nil
            window.orderOut(nil)
        }
        let panel = SavePanelStandIn(answer: scratch.appendingPathComponent("records.fa"))
        controller.fastaRecordsSavePanelPresenter = panel
        var wordsShown = 0
        controller.exportFASTARecords(["ACGT\n"], suggestedName: "records.fa") {
            wordsShown += 1
            FailurePresenter.present(
                FailureReport(failedStep: "Join the exons", whatHappened: "Words.", nextStep: "Next.", underlying: nil),
                in: window
            )
        }

        let sheetShown = await waitUntil(timeout: WaitBudget.standard.duration) { window.attachedSheet != nil }
        XCTAssertTrue(sheetShown, "the failed export shows a sheet")
        XCTAssertEqual(panel.asked, 1)
        XCTAssertEqual(wordsShown, 0, "the words about the file wait for the file, so a failed export shows none")
        XCTAssertTrue(
            texts(in: window.attachedSheet?.contentView).contains("FASTA Export Failed"),
            "the one sheet is the failure: \(texts(in: window.attachedSheet?.contentView))"
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: panel.answer.path), "nothing was written")
    }
}
