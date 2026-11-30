// AnnotationDrawerFootLineBoundsTests.swift - The words at the foot of the annotation drawer keep to their bounds
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W5-4. View > Make Drawer Shorter stopped nowhere, so a bundle with a missing annotation database
// showed only the top half of its foot line at the shortest drawer (DRAWER-SHORTEST-FOOTLINE-CUT, walk W17O attempt 2
// W2-b, build 14772). The foot line named every missing track with no cap (ANNOTATION-DRAWER-FOOT-NOTICE-UNBOUNDED).
// The no-index words were a plain text field that kept the height of its words at 520 pt in a narrower pane and cut
// their last line (NOTICE-LABEL-NARROW-CUT). The track line repeated the words of `LeftOutTrack`
// (DRAWER-SENTENCE-DUPLICATES-LINE-NOTIN). The tests read the frames after a layout pass and the words a person reads.

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishOperations
import LungfishTestSupport

@MainActor
final class AnnotationDrawerFootLineBoundsTests: XCTestCase {
    private static let drawerBudget = WaitBudget.standard.raised(to: .seconds(30))

    private var scratch: URL!

    override func setUp() async throws {
        try await super.setUp()
        scratch = try TestTempDirectory.make(prefix: "drawer-foot-line-bounds")
    }

    override func tearDown() async throws {
        if let scratch { TestTempDirectory.cleanup(scratch) }
        scratch = nil
        try await super.tearDown()
    }

    // MARK: - DRAWER-SHORTEST-FOOTLINE-CUT

    /// A reference bundle opens in the viewport, whose embedded viewer owns the drawer. View > Make Drawer Shorter,
    /// pressed until the drawer stops changing, leaves the foot line whole, clear of the table and of the handle, and
    /// the item reads off. At the base the drawer went down to its 8 pt handle with 4 pt of the foot line on it, and
    /// the item stayed on.
    func testMakeDrawerShorterStopsWhereTheFootLineShowsWholeAndThenReadsOff() throws {
        // One missing track keeps the foot line short. The viewport of a window controller is only 240 pt wide in a test, so
        // the words wrap at 220 pt, and the foot line of three missing tracks is 154 pt tall and wants a drawer taller
        // than the first step of the keys leaves.
        let bundle = try makeBundle(
            named: "Shortest Fixture", trackNames: ["Genes", "Repeat Regions"], openedCount: 1
        )
        let windowController = MainWindowController()
        _ = windowController.window
        let host = try XCTUnwrap(windowController.mainSplitViewController.viewerController)
        _ = host.view
        try host.displayReferenceBundleViewport(
            .directBundle(bundleURL: bundle, manifest: try BundleManifest.load(from: bundle))
        )
        host.view.layoutSubtreeIfNeeded()
        let viewport = try XCTUnwrap(host.referenceBundleViewportController, "the host installs the reference viewport")
        let embedded = viewport.testEmbeddedViewerController
        // A resize saves the drawer's height, so both viewers write to a suite of this test and not to the app's defaults.
        let defaults = makeTestDefaultsSuite(prefix: "AnnotationDrawerFootLineBoundsTests").defaults
        host.annotationDrawerDefaults = defaults
        embedded.annotationDrawerDefaults = defaults
        let drawer = try XCTUnwrap(embedded.annotationDrawerView, "the embedded viewer makes its drawer")
        let heightConstraint = try XCTUnwrap(embedded.annotationDrawerHeightConstraint, "the drawer has no height constraint")
        heightConstraint.constant = AnnotationDrawerSizing.defaultHeight
        embedded.view.layoutSubtreeIfNeeded()
        XCTAssertNotNil(Self.footLabel(of: drawer), "Precondition: the drawer shows a foot line.")

        let item = NSMenuItem(
            title: "Make Drawer Shorter", action: #selector(MainWindowController.makeDrawerShorter(_:)), keyEquivalent: ""
        )
        XCTAssertTrue(windowController.validateMenuItem(item), "Precondition: at the default height the item is on.")
        windowController.makeDrawerShorter(nil)
        XCTAssertEqual(
            heightConstraint.constant, AnnotationDrawerSizing.defaultHeight - DrawerDividerView.keyboardStep,
            "Precondition: one press makes the drawer one step shorter."
        )

        // More presses than the walk needed to reach the end (9 from the default).
        var heights: [CGFloat] = []
        for _ in 0..<12 {
            windowController.makeDrawerShorter(nil)
            heights.append(heightConstraint.constant)
        }
        embedded.view.layoutSubtreeIfNeeded()
        let label = try XCTUnwrap(Self.footLabel(of: drawer), "the drawer shows no foot line")
        let needed = Self.neededHeight(of: label)
        let reach = Self.reach(of: label, aboveTopOf: drawer)
        let table = drawer.scrollView.frame
        let overlap = min(label.frame.maxY, table.maxY) - max(label.frame.minY, table.minY)
        print("W5-4 shorter: heights after each press \(heights), label \(label.frame), its words need \(needed) pt, "
            + "table \(table), drawer \(drawer.frame), item enabled \(windowController.validateMenuItem(item))")

        XCTAssertGreaterThan(
            heights.last ?? 0, AnnotationDrawerSizing.dividerHeight,
            "the presses took the drawer down to its \(AnnotationDrawerSizing.dividerHeight) pt handle: \(heights)"
        )
        XCTAssertFalse(label.isHidden, "the foot line is hidden at the shortest height of View > Make Drawer Shorter")
        XCTAssertGreaterThanOrEqual(
            label.frame.height, needed - 1,
            "at the shortest height the foot line is \(label.frame.height) pt tall and its words need \(needed) pt, "
                + "so a person reads part of its first line: label \(label.frame), drawer \(drawer.frame)"
        )
        XCTAssertLessThanOrEqual(reach, 0.5, "the foot line reaches \(reach) pt above the top of the drawer")
        XCTAssertLessThanOrEqual(
            overlap, 0.5, "the foot line \(label.frame) and the table \(table) overlap by \(overlap) pt at the shortest height"
        )
        XCTAssertFalse(
            windowController.validateMenuItem(item),
            "View > Make Drawer Shorter reads on at the shortest height, where a press changes nothing"
        )
    }

    // MARK: - ANNOTATION-DRAWER-FOOT-NOTICE-UNBOUNDED

    /// The end of the track line for a track whose database is missing, after the track's name.
    private static let trackLineEnd = ": its annotation database is missing or cannot be read, so its annotations are not in this table."

    /// The last line of the foot line when the databases are named in the manifest and could not be read.
    private static let remedy = "Reopen the bundle, and if this repeats, import those annotations again."

    /// One track opened and six did not. The foot line names the first three, counts the rest and ends with the
    /// remedy, so it stays as tall as a foot line for three tracks. At the base it had a line for each of the six.
    func testSixMissingTracksShowThreeTrackLinesAndTheCountOfTheRest() async throws {
        let names = ["Genes", "Repeat Regions", "Conserved Elements", "Assembly Gaps", "CpG Islands", "Enhancers", "Promoters"]
        let bundle = try makeBundle(named: "Six Missing Fixture", trackNames: names, openedCount: 1)
        let (viewer, drawer) = try await showDrawer(of: bundle)
        defer { viewer.clearBundleDisplay() }
        let label = try XCTUnwrap(Self.footLabel(of: drawer), "the drawer shows no foot line")
        XCTAssertEqual(
            label.stringValue.components(separatedBy: "\n"),
            names[1...3].map { $0 + Self.trackLineEnd } + ["And 3 more tracks are not in this table either.", Self.remedy],
            "the foot line for six missing tracks"
        )
    }

    /// One track more than the cap says "1 more track", in the singular.
    func testFourMissingTracksCountOneMoreTrack() async throws {
        let names = ["Genes", "Repeat Regions", "Conserved Elements", "Assembly Gaps", "CpG Islands"]
        let bundle = try makeBundle(named: "Four Missing Fixture", trackNames: names, openedCount: 1)
        let (viewer, drawer) = try await showDrawer(of: bundle)
        defer { viewer.clearBundleDisplay() }
        let label = try XCTUnwrap(Self.footLabel(of: drawer), "the drawer shows no foot line")
        XCTAssertEqual(
            label.stringValue.components(separatedBy: "\n"),
            names[1...3].map { $0 + Self.trackLineEnd } + ["And 1 more track is not in this table either.", Self.remedy],
            "the foot line for four missing tracks"
        )
    }

    /// A drawer with no table shows the no-index words with one line for each track under them, and the same cap.
    func testSixMissingTracksAndNoOpenDatabaseShowThreeTrackLinesUnderTheNoIndexWords() async throws {
        let names = ["Genes", "Repeat Regions", "Conserved Elements", "Assembly Gaps", "CpG Islands", "Enhancers"]
        let bundleName = "Six Lost Fixture"
        let bundle = try makeBundle(named: bundleName, trackNames: names, openedCount: 0)
        let (viewer, drawer) = try await showDrawer(of: bundle)
        defer { viewer.clearBundleDisplay() }
        let notice = try XCTUnwrap(
            drawer.subviews.first { $0.identifier == AnnotationDrawerIndexHandoff.noticeIdentifier } as? NSTextField,
            "the drawer shows no no-index words"
        )
        XCTAssertEqual(
            notice.stringValue.components(separatedBy: "\n"),
            [AnnotationDrawerIndexHandoff.noIndexWords(bundleName: bundleName)]
                + names[0...2].map { $0 + Self.trackLineEnd } + ["And 3 more tracks are not in this table either."],
            "the no-index words for six missing tracks"
        )
    }

    // MARK: - DRAWER-SENTENCE-DUPLICATES-LINE-NOTIN

    /// The drawer's line for a track whose database is missing says the words of `LeftOutTrack.line(notIn:)`, the
    /// words every route that leaves a track out says, and never a copy of them that can drift. This is a pin and
    /// passes at the base, since the copy is word for word the same.
    func testTheTrackLineOfAnUnreadableDatabaseIsTheSentenceOfLeftOutTrack() {
        let track = AnnotationTrackInfo(
            id: "genes", name: "Genes", path: "annotations/genes.bb", databasePath: "annotations/genes.db"
        )
        let shared = AnnotationDatabase.LeftOutTrack(id: "genes", name: "Genes").line(notIn: "table")
        XCTAssertEqual(AnnotationDrawerIndexHandoff.trackNotInTableLine(track), shared)
        XCTAssertEqual(
            shared, "Genes: its annotation database is missing or cannot be read, so its annotations are not in this table."
        )
    }

    // MARK: - NOTICE-LABEL-NARROW-CUT

    /// A bundle whose only annotation database is missing shows the no-index words and one line for the track. In a pane
    /// of 455 pt the words wrap at the width they have, and the label is as tall as its words need there, for bundle
    /// names of several lengths. At the base the label held the height of its words at 520 pt, and the last line was cut
    /// for most of the names (the probe PR-9 counted 63 of 81 name lengths at this width).
    func testTheNoIndexWordsShowTheirLastLineInANarrowPane() async throws {
        let stem = String(repeating: "Alpha beta gamma ", count: 8)
        for length in [4, 14, 27, 41, 58, 77, 96] {
            let bundleName = String(stem.prefix(length)).trimmingCharacters(in: .whitespaces)
            let bundle = try makeBundle(named: bundleName, trackNames: ["Genes"], openedCount: 0)
            let (viewer, drawer) = try await showDrawer(of: bundle, width: 455)
            let notice = try XCTUnwrap(
                drawer.subviews.first { $0.identifier == AnnotationDrawerIndexHandoff.noticeIdentifier } as? NSTextField,
                "the drawer shows no no-index words for a name of \(length) characters"
            )
            let needed = Self.neededHeight(of: notice)
            print("W5-4 narrow notice, name of \(length) characters: label \(notice.frame), its words need \(needed) pt")
            XCTAssertGreaterThanOrEqual(
                notice.frame.height, needed - 1,
                "name of \(length) characters, pane 455 pt wide: the no-index words are \(notice.frame.height) pt tall and "
                    + "need \(needed) pt at their width of \(notice.frame.width) pt, so the last line is cut"
            )
            viewer.clearBundleDisplay()
        }
    }

    // MARK: - DRAWER-MATCH-MISC-RNA-AGAINST-MISC-FEATURE

    /// The viewer types a stored `misc_RNA` row `.misc_feature` (`AnnotationDatabaseRecord.annotationType(forStoredType:)`),
    /// so a click on that feature must find its row in the drawer. At the base the drawer looked `misc_RNA` up in the
    /// list of types, found nothing and matched no row.
    func testAStoredMiscRNARowMatchesTheViewersMiscFeature() {
        XCTAssertTrue(
            AnnotationTableDrawerView.annotationTypeMatches(.misc_feature, "misc_RNA"),
            "a click on a misc_RNA feature, which the viewer types misc_feature, selects no row of the drawer"
        )
        XCTAssertTrue(AnnotationTableDrawerView.annotationTypeMatches(.misc_feature, "misc_feature"))
        XCTAssertTrue(AnnotationTableDrawerView.annotationTypeMatches(.gene, "gene"))
        XCTAssertFalse(
            AnnotationTableDrawerView.annotationTypeMatches(.gene, "misc_RNA"), "a gene feature matches a misc_RNA row"
        )
    }

    // MARK: - Reads

    private static func footLabel(of drawer: AnnotationTableDrawerView) -> NSTextField? {
        drawer.subviews.first { $0.identifier == AnnotationDrawerIndexHandoff.missingTracksIdentifier } as? NSTextField
    }

    /// The height the label's words need at the label's own frame width, rounded up, by the cell that sizes the label.
    private static func neededHeight(of label: NSTextField) -> CGFloat {
        guard let cell = label.cell else { return 0 }
        let room = NSRect(x: 0, y: 0, width: label.frame.width, height: CGFloat.greatestFiniteMagnitude)
        return cell.cellSize(forBounds: room).height.rounded(.up)
    }

    /// How far the label reaches above the drawer's top edge, in points. Zero or less when it stays inside.
    private static func reach(of label: NSView, aboveTopOf drawer: NSView) -> CGFloat {
        drawer.isFlipped ? drawer.bounds.minY - label.frame.minY : label.frame.maxY - drawer.bounds.maxY
    }

    // MARK: - Fixture

    /// Shows the bundle in a viewer `width` points wide, opens its drawer at the default height and hands it an index
    /// built the way the routes build one.
    private func showDrawer(
        of bundle: URL, width: CGFloat = 1_000
    ) async throws -> (ViewerViewController, AnnotationTableDrawerView) {
        let viewer = ViewerViewController()
        _ = viewer.view
        viewer.view.frame = NSRect(x: 0, y: 0, width: width, height: 700)
        try viewer.displayBundle(at: bundle, mode: .sequence(name: "chr1", restoreViewState: false))
        viewer.view.layoutSubtreeIfNeeded()
        viewer.openAnnotationDrawerIfBundleHasData()
        let drawer = try XCTUnwrap(viewer.annotationDrawerView, "the drawer did not open")
        let reference = try XCTUnwrap(viewer.viewerView.currentReferenceBundle)
        let index = AnnotationSearchIndex()
        index.buildIndex(bundle: reference, chromosomes: [])
        viewer.annotationSearchIndex = index
        let settled = await waitUntil(budget: Self.drawerBudget) { !index.isBuilding && !drawer.isLoading }
        XCTAssertTrue(settled, "the drawer stayed in its loading state")
        let heightConstraint = try XCTUnwrap(viewer.annotationDrawerHeightConstraint, "the drawer has no height constraint")
        heightConstraint.constant = AnnotationDrawerSizing.defaultHeight
        viewer.view.layoutSubtreeIfNeeded()
        return (viewer, drawer)
    }

    /// A one-chromosome bundle that lists one track for each name. The first `openedCount` tracks have an annotation
    /// database with two rows, and the rest name a database file that is not there.
    private func makeBundle(named name: String, trackNames: [String], openedCount: Int) throws -> URL {
        let fileManager = FileManager.default
        let bundle = scratch.appendingPathComponent("\(name).lungfishref", isDirectory: true)
        for member in ["genome", "annotations"] {
            try fileManager.createDirectory(at: bundle.appendingPathComponent(member, isDirectory: true), withIntermediateDirectories: true)
        }
        let bases = String(repeating: "ACGTTGCAAC", count: 300)
        let lines = stride(from: 0, to: bases.count, by: 60).map { start -> String in
            let from = bases.index(bases.startIndex, offsetBy: start)
            return String(bases[from..<bases.index(from, offsetBy: min(60, bases.count - start))])
        }
        try (">chr1\n" + lines.joined(separator: "\n") + "\n")
            .write(to: bundle.appendingPathComponent("genome/sequence.fa"), atomically: true, encoding: .utf8)
        try "chr1\t3000\t6\t60\t61\n"
            .write(to: bundle.appendingPathComponent("genome/sequence.fa.fai"), atomically: true, encoding: .utf8)
        for number in 0..<openedCount {
            let bed = scratch.appendingPathComponent("track-\(number)-\(UUID().uuidString).bed")
            let records = (0..<2).map { "chr1\t\(1_000 + $0 * 300)\t\(1_200 + $0 * 300)\tgene-\($0)\t0\t+\n" }
            try records.joined().write(to: bed, atomically: true, encoding: .utf8)
            _ = try AnnotationDatabase.createFromBED(
                bedURL: bed, outputURL: bundle.appendingPathComponent("annotations/track-\(number).db")
            )
            try fileManager.removeItem(at: bed)
        }
        let tracks = trackNames.enumerated().map { number, trackName in
            AnnotationTrackInfo(
                id: "track-\(number)", name: trackName,
                path: "annotations/track-\(number).bb", databasePath: "annotations/track-\(number).db"
            )
        }
        try BundleManifest(
            name: name,
            identifier: "org.lungfish.test.drawer-foot-line-bounds.\(UUID().uuidString)",
            source: SourceInfo(organism: "Test organism", assembly: "fixture"),
            genome: GenomeInfo(
                path: "genome/sequence.fa", indexPath: "genome/sequence.fa.fai", totalLength: 3000,
                chromosomes: [ChromosomeInfo(name: "chr1", length: 3000, offset: 6, lineBases: 60, lineWidth: 61)]
            ),
            annotations: tracks,
            variants: [],
            tracks: [],
            recordStore: nil
        ).save(to: bundle)
        return bundle
    }
}
