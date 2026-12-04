// MultiDocumentChildViewportTests.swift - A multi-selection shows its collection while a child viewer shows (lane W3D-14)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row MULTIDOC-GUARD-SKIPS-COLLECTION-SILENT. While a child viewer (here Kraken2) showed, a multi-selection of FASTA
// documents that needed loading passed every staleness check and then returned with no display and no words, so the
// sidebar named two documents over a viewer that showed neither. An already-loaded selection showed at once.

import AppKit
import LungfishCore
import LungfishKit
import LungfishTestSupport
import XCTest
@testable import LungfishApp

@MainActor
final class MultiDocumentChildViewportTests: XCTestCase {
    private var root: URL!
    private var hostDefaults: HostDefaultsRestorer!

    override func setUpWithError() throws {
        isolateAlignmentPaneDefaults()
    }

    override func setUp() async throws {
        try await super.setUp()
        OperationCenter.useTemporaryFailureReportsForTesting()
        root = try TestTempDirectory.make(prefix: "MultiDocumentChildViewport")
        hostDefaults = HostDefaultsRestorer(keysContaining: root.lastPathComponent)
    }

    override func tearDown() async throws {
        hostDefaults.restore()
        TestTempDirectory.cleanup(root)
        try await super.tearDown()
    }

    /// Two FASTA documents that need loading, and one that does not read, picked while the Kraken2 viewer shows.
    func testTwoFASTADocumentsThatNeedLoadingShowOverAChildViewerAndTheUnreadOneIsNamed() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let viewer = harness.split.viewerController!
        harness.select(try await buildRow(of: "Kraken2", under: root))
        let childShown = await waitUntil(budget: .lookup) { harness.split.hasActiveSidebarChildViewport }
        XCTAssertTrue(childShown, "the Kraken2 viewer never opened, so this test cannot read the guard")

        let first = try writeFASTA(named: "first.fasta", ">first_a\nACGTACGTAC\n>first_b\nGGCCGGCC\n")
        let second = try writeFASTA(named: "second.fasta", ">second_a\nTTAATTAA\n")
        let gone = root.appendingPathComponent("gone.fasta")
        harness.split.handleMultipleItemsSelected(
            [first, second, gone].map { SidebarItem(title: $0.lastPathComponent, type: .sequence, url: $0) }
        )

        let shown = await waitUntil(budget: .lookup) { viewer.fastaCollectionController != nil }
        XCTAssertTrue(shown, "the multi-selection was skipped while the Kraken2 viewer showed, so the viewer names neither document")
        let collection = try XCTUnwrap(viewer.fastaCollectionController)
        XCTAssertEqual(collection.testTableView.numberOfRows, 3, "the two documents that read are not all in the collection")
        XCTAssertFalse(harness.split.hasActiveSidebarChildViewport, "the Kraken2 viewer stays under the collection")

        let sheetShown = await waitUntil(budget: .lookup) { harness.window.attachedSheet != nil }
        XCTAssertTrue(sheetShown, "nothing told the person that gone.fasta did not read")
        if let sheet = harness.window.attachedSheet {
            let words = textFields(in: sheet.contentView).map(\.stringValue).joined(separator: " ")
            XCTAssertTrue(words.contains("gone.fasta"), "the sheet does not name the file that did not read: \(words)")
            harness.window.endSheet(sheet)
        }
    }

    // MARK: - Support

    private func writeFASTA(named name: String, _ records: String) throws -> URL {
        let folder = root.appendingPathComponent("\(UUID().uuidString).lungfish/Inputs", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try records.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func textFields(in view: NSView?) -> [NSTextField] {
        guard let view else { return [] }
        return ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap { textFields(in: $0) }
    }
}
