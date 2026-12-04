// ExtractionNewBundleMixedStrandTests.swift - New Bundle refuses a feature whose parts lie on both strands
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
@testable import LungfishApp
import LungfishCore
import LungfishKit

/// NEW-BUNDLE-MIXED-STRAND-PARTS-ONE-STRAND (N1, panel decision N, fix (b)). New Bundle runs `lungfish-cli extract
/// sequence`, whose region word holds each part's start and end and whose one `--strand` is the feature's
/// (`SequenceExtractionPipeline.regionAndFeatureArguments`). So a feature whose parts lie on both strands came back with
/// every part on one strand: wrong bases with no words, while the clipboard got the right ones. New Bundle now refuses
/// it with words before any command is built or file staged, on both routes, the reference bundle's
/// (`cliArguments`) and the document's (`cliFASTAArguments`), since both start at `createExtractionBundle`.
@MainActor
final class ExtractionNewBundleMixedStrandTests: XCTestCase {
    /// Records the words a route shows, so no alert opens and the test reads them.
    @MainActor
    private final class WordsRecorder: ViewerRefusalPresenting {
        private(set) var reports: [FailureReport] = []

        func present(_ report: FailureReport, in window: NSWindow?) {
            reports.append(report)
        }
    }

    /// `join(complement(1..10),20..30)` as the GenBank reader stores it, the shape of a trans-spliced rps12.
    private let mixed = SequenceAnnotation(
        type: .gene, name: "rps12", chromosome: "chr1",
        intervals: [AnnotationInterval(start: 0, end: 10, strand: .reverse), AnnotationInterval(start: 19, end: 30, strand: .forward)],
        strand: .forward
    )

    /// The document route: a viewer with no reference bundle. Before the fix the route went on to its own refusal (no
    /// sequence open), and with a sequence it would have staged the FASTA and started the command.
    func testNewBundleOfAMixedStrandFeatureIsRefusedWithWordsBeforeAnythingStarts() throws {
        let viewer = SequenceViewerView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        let window = NSWindow(contentRect: viewer.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = viewer
        let request = ExtractionRequest(source: .annotation(mixed), concatenateExons: true)
        let recorder = WordsRecorder()
        let started = ViewerRefusalSeam.$presenter.withValue(recorder) {
            viewer.createExtractionBundle(from: result(), request: request, bundleName: "rps12")
        }
        XCTAssertFalse(started, "the refusal starts nothing")
        XCTAssertEqual(recorder.reports.count, 1, "one refusal with words: \(recorder.reports.map(\.whatHappened))")
        let report = try XCTUnwrap(recorder.reports.first)
        XCTAssertEqual(report.title, "Could not create the new bundle")
        XCTAssertEqual(
            report.whatHappened,
            "This feature's parts are on both strands, and a new bundle cannot keep each part's strand yet, so it would hold the wrong bases."
        )
        XCTAssertEqual(report.nextStep, "Choose Copy as FASTA under Action to copy its bases instead.")
        _ = window
    }

    private func result() -> LungfishCore.ExtractionResult {
        LungfishCore.ExtractionResult(
            fastaHeader: "rps12", nucleotideSequence: "AAGGATCCGTGTCCGATTGCA", proteinSequence: nil, sourceName: "rps12",
            chromosome: "chr1", effectiveStart: 0, effectiveEnd: 30, isReverseComplement: false
        )
    }
}
