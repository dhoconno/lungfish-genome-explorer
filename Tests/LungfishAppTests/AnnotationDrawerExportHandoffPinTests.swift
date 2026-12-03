// AnnotationDrawerExportHandoffPinTests.swift - The drawer hands the index's left-out tracks to the export's two sets of words
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X8-6, DRAWER-EXPORT-ROW-CALLSITE-UNPINNED. `startAnnotationTableExport` reads the tracks the index left
// out, hands them to the Operations row (`leftOutTracks:`) and puts the same words on the drawer's label. Lane W14-4 pinned
// the row's words and the lifted rule. Nothing pinned the hand-off itself, so a dropped hand-off exported with no left-out
// words and no test went red. These cases start the export through the call site, on a stand-in leaf. They pass at the
// base, and each goes red when the hand-off is dropped (the report names the scratch run).

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishCLI
import LungfishCore
import LungfishIO
@testable import LungfishKit
import LungfishOperations
import LungfishTestSupport

@MainActor
final class AnnotationDrawerExportHandoffPinTests: XCTestCase {
    private var scratch: URL!

    override func setUp() async throws {
        try await super.setUp()
        scratch = try TestTempDirectory.make(prefix: "drawer-export-handoff")
    }

    override func tearDown() async throws {
        if let scratch { TestTempDirectory.cleanup(scratch) }
        scratch = nil
        try await super.tearDown()
    }

    /// The annotations tab names the track the index left out, in the Operations row and on the drawer's label.
    func testTheAnnotationsExportHandsTheLeftOutTrackToTheRowAndTheLabel() async throws {
        let drawer = try drawerWhoseIndexLeftOutTheSecondTrack()
        let words = AnnotationDrawerExportHarness.words(
            leftOut: [AnnotationDatabase.LeftOutTrack(id: "track-1", name: "Repeat Regions")]
        )
        let bare = AnnotationDrawerExportHarness.words(leftOut: [])

        let (id, detail) = try await AnnotationDrawerExportHarness.export(from: drawer, in: scratch)
        defer { OperationCenter.shared.clearItem(id: id) }

        XCTAssertNotEqual(detail, bare, "the Operations row names the track the index left out")
        XCTAssertEqual(detail, words, "the Operations row ends on the drawer's words for the left-out track")
        let label = drawer.queryProgressLabel
        let written = await waitUntil(budget: AnnotationDrawerExportHarness.budget) { label.stringValue == words }
        XCTAssertTrue(written, "the drawer's label holds the same words as the row, found \(label.stringValue)")
    }

    /// The variants tab does not read the index, so its export names no track, in the row and on the label.
    func testAnotherTabsExportNamesNoTrack() async throws {
        let drawer = try drawerWhoseIndexLeftOutTheSecondTrack()
        let bare = AnnotationDrawerExportHarness.words(leftOut: [])

        let (id, detail) = try await AnnotationDrawerExportHarness.export(from: drawer, in: scratch, tab: .variants)
        defer { OperationCenter.shared.clearItem(id: id) }

        XCTAssertEqual(detail, bare, "a variants export names no annotation track")
        let label = drawer.queryProgressLabel
        let written = await waitUntil(budget: AnnotationDrawerExportHarness.budget) { label.stringValue == bare }
        XCTAssertTrue(written, "the drawer's label holds the bare words, found \(label.stringValue)")
    }

    // MARK: - Fixture

    /// A drawer whose index was built from a bundle that lists two tracks and has the database of the first only.
    private func drawerWhoseIndexLeftOutTheSecondTrack() throws -> AnnotationTableDrawerView {
        let bundle = try AnnotationDrawerBundleFixture.makeBundle(
            in: scratch, named: "Handoff", trackNames: ["Genes", "Repeat Regions"], openedCount: 1
        )
        let index = AnnotationSearchIndex()
        index.buildIndex(bundle: ReferenceBundle(url: bundle, manifest: try BundleManifest.load(from: bundle)), chromosomes: [])
        XCTAssertEqual(index.leftOutAnnotationTracks.map(\.name), ["Repeat Regions"], "Precondition: the second track is left out.")
        let drawer = AnnotationTableDrawerView(frame: NSRect(x: 0, y: 0, width: 455, height: 300))
        drawer.searchIndex = index
        return drawer
    }
}
