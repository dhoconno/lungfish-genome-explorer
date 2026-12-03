// AnnotationDrawerLeftOutLabelTests.swift - The export's sentence about left-out tracks shows on the drawer and wraps
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X8-6, DRAWER-LEFTOUT-LABEL-HIDDEN-NO-WRAP. At the end of a table export the drawer wrote its sentence
// about the tracks left out into `queryProgressLabel`, a one-line label that is hidden unless a variant query runs, so the
// sentence of about 220 characters showed only in the Operations row. This probes it: the drawer stands 455 pt wide, the
// export ends with a track left out, and the test reads the label a person reads.

import AppKit
import XCTest
@testable import LungfishApp
import LungfishCore
import LungfishIO
@testable import LungfishKit
import LungfishOperations
import LungfishTestSupport

@MainActor
final class AnnotationDrawerLeftOutLabelTests: XCTestCase {
    private var scratch: URL!

    override func setUp() async throws {
        try await super.setUp()
        scratch = try TestTempDirectory.make(prefix: "drawer-left-out-label")
    }

    override func tearDown() async throws {
        if let scratch { TestTempDirectory.cleanup(scratch) }
        scratch = nil
        try await super.tearDown()
    }

    /// The export ends with the second track left out. The sentence is on the drawer's label, the label shows, wraps onto
    /// as many lines as the words need at the width it has, and stays inside the drawer.
    func testTheSentenceAboutALeftOutTrackShowsOnTheDrawerAndWraps() async throws {
        let bundle = try AnnotationDrawerBundleFixture.makeBundle(
            in: scratch, named: "Label", trackNames: ["Genes", "Repeat Regions"], openedCount: 1
        )
        let index = AnnotationSearchIndex()
        index.buildIndex(bundle: ReferenceBundle(url: bundle, manifest: try BundleManifest.load(from: bundle)), chromosomes: [])
        let drawer = AnnotationTableDrawerView(frame: NSRect(x: 0, y: 0, width: 455, height: 300))
        drawer.searchIndex = index
        let words = AnnotationDrawerExportHarness.words(
            leftOut: [AnnotationDatabase.LeftOutTrack(id: "track-1", name: "Repeat Regions")]
        )

        let (id, _) = try await AnnotationDrawerExportHarness.export(from: drawer, in: scratch)
        defer { OperationCenter.shared.clearItem(id: id) }
        let label = drawer.queryProgressLabel
        let written = await waitUntil(budget: AnnotationDrawerExportHarness.budget) { label.stringValue == words }
        XCTAssertTrue(written, "the drawer's label never held the sentence, found \(label.stringValue)")
        for _ in 0..<3 { drawer.layoutSubtreeIfNeeded() }
        let needed = label.cell.map {
            $0.cellSize(forBounds: NSRect(x: 0, y: 0, width: label.frame.width, height: CGFloat.greatestFiniteMagnitude)).height
                .rounded(.up)
        } ?? 0
        print("X8-6 label: hidden \(label.isHidden), frame \(label.frame), lines \(label.maximumNumberOfLines), "
            + "break \(label.lineBreakMode.rawValue), its words need \(needed) pt, sentence of \(words.count) characters")

        XCTAssertFalse(label.isHidden, "the sentence is in a hidden label, so a person reads it only in the Operations row")
        XCTAssertEqual(label.lineBreakMode, .byWordWrapping, "the label breaks its words at the end of a line")
        XCTAssertEqual(label.maximumNumberOfLines, 0, "the label holds as many lines as the words need")
        XCTAssertGreaterThan(label.frame.height, 40, "the sentence of \(words.count) characters wraps onto several lines in a 455 pt drawer")
        XCTAssertGreaterThanOrEqual(label.frame.height, needed - 1, "the label is as tall as its words need at its width")
        XCTAssertLessThanOrEqual(label.frame.width, 455 - 40 + 0.5, "the label stays 20 pt inside each side of the drawer")
        XCTAssertTrue(drawer.bounds.contains(label.frame), "the label \(label.frame) stays inside the drawer \(drawer.bounds)")

        // X8-6 review SF-1. The sentence covers the table's middle rows, so a click on it hides it, unless a variant query is
        // using the label, which keeps it.
        XCTAssertTrue(label.gestureRecognizers.contains { $0 is NSClickGestureRecognizer }, "the sentence has a click to hide it")
        drawer.isVariantQuerying = true
        drawer.dismissExportCompletionWords()
        XCTAssertFalse(label.isHidden, "a variant query that uses the label keeps it")
        drawer.isVariantQuerying = false
        drawer.dismissExportCompletionWords()
        XCTAssertTrue(label.isHidden, "a click hides the sentence")
    }
}
