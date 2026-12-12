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
        XCTAssertEqual(report.nextStep, "Copy its bases instead with Copy to Clipboard, or with Copy as FASTA under Action.")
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

    /// A minus feature with its parts 9..<20 and 29..<40 and the given location text, as the GenBank reader stores it.
    private func minus(_ location: String?) -> SequenceAnnotation {
        SequenceAnnotation(
            type: .gene, name: "nad1", chromosome: "chr1",
            intervals: [AnnotationInterval(start: 9, end: 20, strand: .reverse), AnnotationInterval(start: 29, end: 40, strand: .reverse)],
            strand: .reverse,
            qualifiers: location.map { [SequenceAnnotation.rawGenBankLocationQualifierKey: AnnotationQualifier($0)] } ?? [:]
        )
    }

    /// NEW-BUNDLE-MINUS-PARTS-GO-BACK-REORDERED (N3, reviews/EMS-N.md:57). `join(complement(10..20),complement(30..40))`
    /// reads RC(10..20) then RC(30..40), but the bundle's command rebuilds its parts with no location text, which reads
    /// a minus feature's ascending parts in reverse, RC(30..40) then RC(10..20). New Bundle refuses it with words.
    func testNewBundleOfAMinusFeatureWhosePartsGoBackIsRefused() throws {
        let feature = minus("join(complement(10..20),complement(30..40))")
        XCTAssertNotNil(ExtractionRefusalReports.newBundleRefusal(for: .annotation(feature)), "the parts would be reordered")
        let viewer = SequenceViewerView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        let window = NSWindow(contentRect: viewer.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = viewer
        let recorder = WordsRecorder()
        let started = ViewerRefusalSeam.$presenter.withValue(recorder) {
            viewer.createExtractionBundle(
                from: result(), request: ExtractionRequest(source: .annotation(feature), concatenateExons: true), bundleName: "nad1"
            )
        }
        XCTAssertFalse(started, "the refusal starts nothing")
        XCTAssertEqual(recorder.reports.count, 1, "one refusal with words: \(recorder.reports.map(\.whatHappened))")
        XCTAssertEqual(recorder.reports.first?.title, "Could not create the new bundle")
        XCTAssertEqual(
            recorder.reports.first?.whatHappened,
            "This feature's parts go back along its strand or cross the origin, and a new bundle cannot keep their order yet, so it would hold the wrong bases."
        )
        XCTAssertEqual(recorder.reports.first?.nextStep, "Copy its bases instead with Copy to Clipboard, or with Copy as FASTA under Action.")
        _ = window
    }

    /// N3 panel round (BIO, ARCH). `complement(join(30..40,10..20))` on a linear record and `complement(join(91..100,1..5))`
    /// across the origin of a circular 100-base record read their written parts in reverse, but the command keeps the
    /// stored order of parts that are not ascending. Both are refused with the same words.
    func testNewBundleOfAComplementedJoinWhosePartsGoBackOrCrossTheOriginIsRefused() throws {
        let linear = SequenceAnnotation(
            type: .gene, name: "nad5", chromosome: "chr1",
            intervals: [AnnotationInterval(start: 29, end: 40, strand: .reverse), AnnotationInterval(start: 9, end: 20, strand: .reverse)],
            strand: .reverse,
            qualifiers: [SequenceAnnotation.rawGenBankLocationQualifierKey: AnnotationQualifier("complement(join(30..40,10..20))")]
        )
        let crossing = SequenceAnnotation(
            type: .gene, name: "nad7", chromosome: "chr1",
            intervals: [AnnotationInterval(start: 90, end: 100, strand: .reverse), AnnotationInterval(start: 0, end: 5, strand: .reverse)],
            strand: .reverse,
            qualifiers: [SequenceAnnotation.rawGenBankLocationQualifierKey: AnnotationQualifier("complement(join(91..100,1..5))")]
        )
        for feature in [linear, crossing] {
            let report = try XCTUnwrap(ExtractionRefusalReports.newBundleRefusal(for: .annotation(feature)), feature.name)
            XCTAssertEqual(
                report.whatHappened,
                "This feature's parts go back along its strand or cross the origin, and a new bundle cannot keep their order yet, so it would hold the wrong bases.",
                feature.name
            )
        }
    }

    /// Features whose rebuilt parts read in the same order are not refused: `complement(join(10..20,30..40))`, the same
    /// parts with no location text, and the plus `join(30..40,10..20)`, whose stored order the command keeps.
    func testNewBundleOfAFeatureWhoseRebuiltPartsKeepTheirOrderIsNotRefused() {
        XCTAssertNil(ExtractionRefusalReports.newBundleRefusal(for: .annotation(minus("complement(join(10..20,30..40))"))))
        XCTAssertNil(ExtractionRefusalReports.newBundleRefusal(for: .annotation(minus(nil))))
        let plus = SequenceAnnotation(
            type: .gene, name: "nad2", chromosome: "chr1",
            intervals: [AnnotationInterval(start: 29, end: 40, strand: .forward), AnnotationInterval(start: 9, end: 20, strand: .forward)],
            strand: .forward,
            qualifiers: [SequenceAnnotation.rawGenBankLocationQualifierKey: AnnotationQualifier("join(30..40,10..20)")]
        )
        XCTAssertNil(ExtractionRefusalReports.newBundleRefusal(for: .annotation(plus)))
    }

    private func result() -> LungfishCore.ExtractionResult {
        LungfishCore.ExtractionResult(
            fastaHeader: "rps12", nucleotideSequence: "AAGGATCCGTGTCCGATTGCA", proteinSequence: nil, sourceName: "rps12",
            chromosome: "chr1", effectiveStart: 0, effectiveEnd: 30, isReverseComplement: false
        )
    }
}
