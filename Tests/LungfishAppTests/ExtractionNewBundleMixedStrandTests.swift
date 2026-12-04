// ExtractionNewBundleMixedStrandTests.swift - New Bundle refuses a feature whose parts lie on both strands
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
@testable import LungfishApp
import LungfishCore
import LungfishIO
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

    /// The reference bundle's route (`cliArguments`) is refused the same way, before the write gate, argv or command.
    /// It is not run at the base, where it would start the command and an alert nobody answers.
    func testNewBundleFromAReferenceBundleOfAMixedStrandFeatureIsRefusedToo() throws {
        let viewer = SequenceViewerView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        let bundleURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("new-bundle-mixed-\(UUID().uuidString).lungfishref", isDirectory: true)
        let manifest = BundleManifest(
            formatVersion: "1.0", name: "Mixed", identifier: "org.lungfish.tests.new-bundle-mixed",
            source: SourceInfo(organism: "Test organism", assembly: "mixed"),
            genome: GenomeInfo(
                path: "genome/sequence.fa", indexPath: "genome/sequence.fa.fai", totalLength: 100,
                chromosomes: [ChromosomeInfo(name: "chr1", length: 100, offset: 6, lineBases: 100, lineWidth: 101)]
            )
        )
        viewer.setReferenceBundle(ReferenceBundle(url: bundleURL, manifest: manifest))
        let recorder = WordsRecorder()
        let started = ViewerRefusalSeam.$presenter.withValue(recorder) {
            viewer.createExtractionBundle(
                from: result(), request: ExtractionRequest(source: .annotation(mixed), concatenateExons: true), bundleName: "rps12"
            )
        }
        XCTAssertFalse(started, "the refusal starts nothing")
        XCTAssertEqual(recorder.reports.map(\.title), ["Could not create the new bundle"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: bundleURL.path), "nothing is written")
    }

    /// Only a feature on both strands is refused. A one-strand feature, one with no part strands and a region go on.
    func testOnlyAFeatureOnBothStrandsIsRefused() {
        XCTAssertNotNil(ExtractionRefusalReports.newBundleRefusal(for: .annotation(mixed)))
        let plus = SequenceAnnotation(
            type: .gene, name: "geneA", chromosome: "chr1",
            intervals: [AnnotationInterval(start: 0, end: 10), AnnotationInterval(start: 19, end: 30)], strand: .forward
        )
        let minus = SequenceAnnotation(
            type: .gene, name: "geneB", chromosome: "chr1",
            intervals: [AnnotationInterval(start: 0, end: 10, strand: .reverse), AnnotationInterval(start: 19, end: 30, strand: .reverse)],
            strand: .reverse
        )
        XCTAssertNil(ExtractionRefusalReports.newBundleRefusal(for: .annotation(plus)))
        XCTAssertNil(ExtractionRefusalReports.newBundleRefusal(for: .annotation(minus)))
        XCTAssertNil(ExtractionRefusalReports.newBundleRefusal(for: .region(chromosome: "chr1", start: 0, end: 30)))
    }

    private func result() -> LungfishCore.ExtractionResult {
        LungfishCore.ExtractionResult(
            fastaHeader: "rps12", nucleotideSequence: "AAGGATCCGTGTCCGATTGCA", proteinSequence: nil, sourceName: "rps12",
            chromosome: "chr1", effectiveStart: 0, effectiveEnd: 30, isReverseComplement: false
        )
    }
}
