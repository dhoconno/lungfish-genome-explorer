// AnnotationDrawerLostHandleExportTests.swift - A database lost after the drawer opened is named by the export's words
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X8-6, DRAWER-QUERIES-SKIP-LOST-HANDLE. The drawer's queries open each database by its file, and one
// that no longer opens is skipped with no words (`try? ... continue`). The annotations tab reads those queries, so a
// database lost after the drawer opened left its rows out of a table export, and the export's words named only the tracks
// the index had left out when it was built. The export begins through `startAnnotationTableExport`, on a stand-in leaf
// that writes the file and ends with the complete event, as the real leaf does.

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishCLI
import LungfishCore
import LungfishIO
@testable import LungfishKit
import LungfishOperations
import LungfishTestSupport
import LungfishWorkflow

/// The annotation export of a drawer, begun with no save panel on a stand-in leaf. The tests of lane X8-6 share it.
@MainActor
enum AnnotationDrawerExportHarness {
    static let budget = WaitBudget.standard.raised(to: .seconds(30))

    /// The words an export of `rowCount` rows to `fileName` ends on when `leftOut` tracks were left out of it.
    static func words(
        leftOut: [AnnotationDatabase.LeftOutTrack], rowCount: Int = 2, fileName: String = "genes.tsv"
    ) -> String {
        let rows = rowCount == 1 ? "1 row" : "\(rowCount) rows"
        return AnnotationDatabase.LeftOutWords.message("Exported \(rows) to \(fileName)", leftOut: leftOut, notIn: "table")
    }

    /// Begins the annotations export of `drawer` for two rows, written to `genes.tsv` in `folder`, and returns the id and
    /// the detail of its Operations row once the row has completed.
    static func export(
        from drawer: AnnotationTableDrawerView, in folder: URL, tab: AnnotationTableExport.Tab = .annotations
    ) async throws -> (id: UUID, detail: String) {
        let output = folder.appendingPathComponent("genes.tsv")
        let invocation = AnnotationTableExport.invocation(
            bundleURL: folder.appendingPathComponent("Reference.lungfishref", isDirectory: true),
            tab: tab,
            format: .tsv,
            selectionURL: folder.appendingPathComponent(".lungfish-export-inputs/one/selection.json"),
            outputURL: output,
            force: true
        )
        let before = Set(OperationCenter.shared.items.map(\.id))
        drawer.startAnnotationTableExport(
            invocation: invocation, rowCount: 2,
            runner: CLIViewerExportRunner(cliURLOverride: try standInLeaf(in: folder, writing: output))
        )
        let id = try XCTUnwrap(
            OperationCenter.shared.items.first { !before.contains($0.id) }?.id, "the export began no Operations row"
        )
        let settled = await waitUntil(budget: budget) {
            OperationCenter.shared.items.first { $0.id == id }?.state == .completed
        }
        XCTAssertTrue(settled, "the export's Operations row did not complete")
        return (id, OperationCenter.shared.items.first { $0.id == id }?.detail ?? "")
    }

    /// A stand-in leaf that writes `output` and ends with the complete event naming it.
    static func standInLeaf(in folder: URL, writing output: URL) throws -> URL {
        let script = folder.appendingPathComponent("stand-in-leaf.sh")
        try Data("""
        #!/bin/sh
        printf 'a\\tb\\n' > "\(output.path)"
        printf '%s\\n' '{"event":"complete","outputs":["\(output.path)"],"progress":1,"schemaVersion":2}'
        exit 0
        """.utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script
    }
}

@MainActor
final class AnnotationDrawerLostHandleExportTests: XCTestCase {
    private var scratch: URL!

    override func setUp() async throws {
        try await super.setUp()
        scratch = try TestTempDirectory.make(prefix: "drawer-lost-handle-export")
    }

    override func tearDown() async throws {
        if let scratch { TestTempDirectory.cleanup(scratch) }
        scratch = nil
        try await super.tearDown()
    }

    /// Both databases open with the index. The second goes after the drawer holds its index, so the index lists no
    /// left-out track and the drawer's queries skip the second. The export's words name it. At the base they were the
    /// bare "Exported 2 rows to genes.tsv" and the rows of the lost track were silently not in the file.
    func testAnExportNamesTheTrackWhoseDatabaseWasLostAfterTheDrawerOpened() async throws {
        let bundle = try AnnotationDrawerBundleFixture.makeBundle(
            in: scratch, named: "Lost", trackNames: ["Genes", "Repeat Regions"], openedCount: 2
        )
        let reference = ReferenceBundle(url: bundle, manifest: try BundleManifest.load(from: bundle))
        let index = AnnotationSearchIndex()
        index.buildIndex(bundle: reference, chromosomes: [])
        XCTAssertEqual(index.leftOutAnnotationTracks, [], "Precondition: both databases opened with the index.")
        try FileManager.default.removeItem(at: bundle.appendingPathComponent("annotations/track-1.db"))
        let drawer = AnnotationTableDrawerView(frame: NSRect(x: 0, y: 0, width: 455, height: 300))
        drawer.searchIndex = index

        let (id, detail) = try await AnnotationDrawerExportHarness.export(from: drawer, in: scratch)
        defer { OperationCenter.shared.clearItem(id: id) }

        let lost = AnnotationDatabase.LeftOutTrack(id: "track-1", name: "Repeat Regions")
        XCTAssertEqual(
            detail, AnnotationDrawerExportHarness.words(leftOut: [lost]),
            "the export's words name the track whose database was lost after the drawer opened"
        )
    }

    /// A track the index left out when it was built and a track lost since are each named once, the index's track first.
    func testATrackTheIndexLeftOutAndATrackLostSinceAreBothNamedOnce() async throws {
        let bundle = try AnnotationDrawerBundleFixture.makeBundle(
            in: scratch, named: "Both", trackNames: ["Genes", "Repeat Regions", "Enhancers"], openedCount: 2
        )
        // The third track lists a database that is not there, so the index leaves it out when it is built.
        let reference = ReferenceBundle(url: bundle, manifest: try BundleManifest.load(from: bundle))
        let index = AnnotationSearchIndex()
        index.buildIndex(bundle: reference, chromosomes: [])
        XCTAssertEqual(index.leftOutAnnotationTracks.map(\.id), ["track-2"], "Precondition: the third track is left out.")
        try FileManager.default.removeItem(at: bundle.appendingPathComponent("annotations/track-0.db"))
        let drawer = AnnotationTableDrawerView(frame: NSRect(x: 0, y: 0, width: 455, height: 300))
        drawer.searchIndex = index

        let (id, detail) = try await AnnotationDrawerExportHarness.export(from: drawer, in: scratch)
        defer { OperationCenter.shared.clearItem(id: id) }

        let named = [
            AnnotationDatabase.LeftOutTrack(id: "track-2", name: "Enhancers"),
            AnnotationDatabase.LeftOutTrack(id: "track-0", name: "Genes"),
        ]
        XCTAssertEqual(
            detail, AnnotationDrawerExportHarness.words(leftOut: named),
            "the track the index left out and the track lost since are each named, once"
        )
    }
}
