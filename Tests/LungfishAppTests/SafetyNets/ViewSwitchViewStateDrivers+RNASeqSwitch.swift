// ViewSwitchViewStateDrivers+RNASeqSwitch.swift - Switching to an RNA-seq result leaves no document of the item before
// (RNASEQ-RESULT-SWITCH-LEAKS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The matrix declared three pairs of the RNA-seq result and of the cell map where the viewer still held the document of
// a FASTA file or a Quick Look file (NET-DOCUMENT-STAYS). The switch now clears it, so the viewer holds no document
// while a result shows, and the Quick Look after the result keeps its status words. This test follows that path
// without the matrix's 500 pairs.

import AppKit
import XCTest
@testable import LungfishApp
import LungfishTestSupport

extension ViewSwitchViewStateTests {
    func testSwitchingToTheRNASeqResultLeavesNoDocumentOfTheFASTAFile() async throws {
        let fasta = try await ViewSwitchFixtures.build(try ViewSwitchFixtures.kind(named: "FASTA document"), in: project)
        let result = try await ViewSwitchFixtures.build(try ViewSwitchFixtures.kind(named: "RNA-seq"), in: project)
        let preview = try await ViewSwitchFixtures.build(try ViewSwitchFixtures.kind(named: "Quick Look"), in: project)
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let viewer = harness.split.viewerController!

        harness.select(fasta.item)
        let held = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) { viewer.currentDocument != nil }
        XCTAssertTrue(held, "the FASTA file's document is held")

        let driver = RNASeqViewStateDriver()
        try await show(result, in: harness, driver: driver)
        XCTAssertNil(viewer.currentDocument?.url, "the RNA-seq result leaves no document of the FASTA file")

        harness.select(preview.item)
        let previewing = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) {
            viewer.testPreviewStatusText == "Previewing: main.nf"
        }
        XCTAssertTrue(previewing, "the Quick Look after the result says what it previews: \(viewer.testPreviewStatusText)")
        XCTAssertNil(viewer.currentDocument?.url, "the Quick Look after the result holds no document")
    }
}
