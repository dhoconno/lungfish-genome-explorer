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

    /// The invocation of an annotations export of two rows to `genes.tsv` in `folder`.
    static func invocation(in folder: URL, tab: AnnotationTableExport.Tab = .annotations) -> ViewerExportInvocation {
        AnnotationTableExport.invocation(
            bundleURL: folder.appendingPathComponent("Reference.lungfishref", isDirectory: true),
            tab: tab,
            format: .tsv,
            selectionURL: folder.appendingPathComponent(".lungfish-export-inputs/one/selection.json"),
            outputURL: folder.appendingPathComponent("genes.tsv"),
            force: true
        )
    }

    /// Begins the annotations export of `drawer` for two rows, written to `genes.tsv` in `folder`, and returns the id and
    /// the detail of its Operations row once the row has completed. `openTracks` checks the tracks the index opened, and
    /// the row begins once that check, off the main actor, has ended (ANNOTATION-EXPORT-TRACK-READ-MAIN-ACTOR).
    static func export(
        from drawer: AnnotationTableDrawerView, in folder: URL, tab: AnnotationTableExport.Tab = .annotations,
        openTracks: @escaping AnnotationQueryContext.TrackOpener = AnnotationQueryContext.openTracksOfReader
    ) async throws -> (id: UUID, detail: String) {
        let output = folder.appendingPathComponent("genes.tsv")
        let before = Set(OperationCenter.shared.items.map(\.id))
        let runner = CLIViewerExportRunner(cliURLOverride: try standInLeaf(in: folder, writing: output))
        let check = drawer.startAnnotationTableExport(
            invocation: invocation(in: folder, tab: tab), rowCount: 2, runner: runner, openTracks: openTracks
        )
        await check?.value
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

/// A stand-in for the reader's opener. It records whether each call ran on the main thread, then opens the tracks with
/// the real reader, so the words still name a track whose file is gone.
final class RecordingTrackOpener: @unchecked Sendable {
    private let lock = NSLock()
    private var onMainThread: [Bool] = []

    /// For each call, in order, whether it ran on the main thread.
    var calls: [Bool] { lock.withLock { onMainThread } }

    func open(_ listed: [AnnotationDatabase.ListedTrack]) -> AnnotationDatabase.BundleTracks {
        let isMain = Thread.isMainThread
        lock.withLock { onMainThread.append(isMain) }
        return AnnotationDatabase.openTracks(listed)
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

    /// ANNOTATION-EXPORT-TRACK-READ-MAIN-ACTOR (SWIFT 2: no SQLite open on the main actor). The export's check of the
    /// tracks the index opened opens their databases off the main thread, and the row's words name what the check found.
    /// At the base the drawer ran `AnnotationDatabase.openTracks` on the main actor and took no stand-in opener.
    func testTheExportOpensTheTrackDatabasesOffTheMainThread() async throws {
        let index = try lostTrackIndex(named: "OffMain")
        let drawer = AnnotationTableDrawerView(frame: NSRect(x: 0, y: 0, width: 455, height: 300))
        drawer.searchIndex = index
        let opener = RecordingTrackOpener()

        let (id, detail) = try await AnnotationDrawerExportHarness.export(from: drawer, in: scratch, openTracks: opener.open)
        defer { OperationCenter.shared.clearItem(id: id) }

        XCTAssertEqual(opener.calls, [false], "the export opened the track databases once, off the main thread")
        let lost = AnnotationDatabase.LeftOutTrack(id: "track-1", name: "Repeat Regions")
        XCTAssertEqual(
            detail, AnnotationDrawerExportHarness.words(leftOut: [lost]), "the export's words name the track the check found lost"
        )
    }

    /// A second export while the check of the first runs is ignored: it begins no check and no row.
    func testASecondExportWhileTheCheckRunsIsIgnored() async throws {
        let index = try lostTrackIndex(named: "Twice")
        let drawer = AnnotationTableDrawerView(frame: NSRect(x: 0, y: 0, width: 455, height: 300))
        drawer.searchIndex = index
        let opener = RecordingTrackOpener()
        let leaf = try AnnotationDrawerExportHarness.standInLeaf(in: scratch, writing: scratch.appendingPathComponent("genes.tsv"))
        let runner = CLIViewerExportRunner(cliURLOverride: leaf)
        let invocation = AnnotationDrawerExportHarness.invocation(in: scratch)
        let before = Set(OperationCenter.shared.items.map(\.id))

        let first = drawer.startAnnotationTableExport(invocation: invocation, rowCount: 2, runner: runner, openTracks: opener.open)
        let second = drawer.startAnnotationTableExport(invocation: invocation, rowCount: 2, runner: runner, openTracks: opener.open)
        XCTAssertNotNil(first, "the first export begins its check")
        XCTAssertNil(second, "a second export while the check runs is ignored")
        await first?.value

        let begun = OperationCenter.shared.items.filter { !before.contains($0.id) }.map(\.id)
        defer { begun.forEach { OperationCenter.shared.clearItem(id: $0) } }
        XCTAssertEqual(begun.count, 1, "one export row began")
        XCTAssertEqual(opener.calls, [false], "one check ran, off the main thread")
        let settled = await waitUntil(budget: AnnotationDrawerExportHarness.budget) {
            begun.allSatisfy { id in OperationCenter.shared.items.first { $0.id == id }?.state == .completed }
        }
        XCTAssertTrue(settled, "the export's Operations row did not complete")
    }

    /// ANNOTATION-DB-LOST-AFTER-OPEN-UNNAMED. Go to Gene for a gene that is in no open track names the track whose database
    /// was lost after the index opened it, in the words a track the index left out gets, and the check runs off the main
    /// thread. At the base the Gene Not Found alert read only the index's list from open time, which names no track here.
    func testGoToGeneNamesTheTrackWhoseDatabaseWasLostAfterTheIndexOpened() async throws {
        let index = try lostTrackIndex(named: "GoToGene")
        let found = await index.searchOffMain(query: "noSuchGene", limit: 50)
        XCTAssertTrue(found.isEmpty, "Precondition: the gene is in no open track.")
        let opener = RecordingTrackOpener()

        let words = await AppDelegate.geneNotFoundMessage(query: "noSuchGene", searchIndex: index, openTracks: opener.open)

        let lost = AnnotationDatabase.LeftOutTrack(id: "track-1", name: "Repeat Regions")
        XCTAssertEqual(
            words, AppDelegate.geneNotFoundMessage(query: "noSuchGene", leftOut: [lost]),
            "the Gene Not Found words name the track whose database was lost after the index opened"
        )
        XCTAssertEqual(opener.calls, [false], "the check opened the track databases once, off the main thread")
    }

    /// Both databases open with the index, and the second goes after that.
    private func lostTrackIndex(named name: String) throws -> AnnotationSearchIndex {
        let bundle = try AnnotationDrawerBundleFixture.makeBundle(
            in: scratch, named: name, trackNames: ["Genes", "Repeat Regions"], openedCount: 2
        )
        let reference = ReferenceBundle(url: bundle, manifest: try BundleManifest.load(from: bundle))
        let index = AnnotationSearchIndex()
        index.buildIndex(bundle: reference, chromosomes: [])
        XCTAssertEqual(index.leftOutAnnotationTracks, [], "Precondition: both databases opened with the index.")
        try FileManager.default.removeItem(at: bundle.appendingPathComponent("annotations/track-1.db"))
        return index
    }
}
