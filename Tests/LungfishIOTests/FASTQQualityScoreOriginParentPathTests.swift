// FASTQQualityScoreOriginParentPathTests.swift - A parent path that now names another bundle marks no measured child
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane X10-8, FLUIDIGM-PARENT-PATH-REUSE. The reader follows each manifest's parent path to an ancestor's mark
// (lane FLUIDIGM-CHILDREN F8). A path can come to name another bundle: a deleted parent replaced by a Fluidigm bundle
// of the same name, or an `@/` path that now resolves to one. A child whose own reads carry measured scores then read
// "No quality scores". The child's own reads decide, and the walk still marks a child whose reads hold the one
// written score.

import XCTest
@testable import LungfishIO

final class FASTQQualityScoreOriginParentPathTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("parent-path-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    /// Reads in the form `CountedFASTQMaterializer` writes: the name `u%06d;size=N` and `I` on every base.
    private static let countedText = (1...3).map {
        "@u\(String(format: "%06d", $0));size=\(4 + $0)\nACGTACGTAC\n+\nIIIIIIIIII\n"
    }.joined()

    /// Reads an instrument scored, with more than one score.
    private static let scoredText = (1...3).map {
        "@A00123:7:H5XYZDSXX:1:1101:\(1000 + $0):1000 1:N:0:ACGT\nACGTACGTAC\n+\nIIIIFFFF::\n"
    }.joined()

    /// The one written score on every base under names a later step changed.
    private static let renamedCountedText = (1...3).map { "@read\($0)\nACGTACGTAC\n+\nIIIIIIIIII\n" }.joined()

    /// Counted reads after Correct Sequencing Errors: tadpole `ecc=t` rewrites a corrected base's Q40 to Q32 (`A`)
    /// or Q28 (`=`) and keeps the counted names (bbmap 40.02 `Tadpole.java:2210-2222`).
    private static let correctedCountedText = (1...3).map {
        "@u\(String(format: "%06d", $0));size=\(4 + $0)\nACGTACGTAC\n+\nIIIIAIIII=\n"
    }.joined()

    /// A bundle named `name` whose manifest carries the mark, a Fluidigm demultiplex of counted reads.
    private func fluidigmBundle(named name: String) throws {
        let bundle = root.appendingPathComponent("\(name).lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try Self.countedText.write(to: bundle.appendingPathComponent("reads.fastq"), atomically: true, encoding: .utf8)
        let operation = FASTQDerivativeOperation(kind: .demultiplex)
        try FASTQBundle.saveDerivedManifest(
            FASTQDerivedBundleManifest(
                name: name, parentBundleRelativePath: ".", rootBundleRelativePath: ".",
                rootFASTQFilename: "reads.fastq", payload: .full(fastqFilename: "reads.fastq"),
                lineage: [operation], operation: operation, cachedStatistics: .empty, pairingMode: nil,
                provenance: SampleProvenance(libraryPrep: "Fluidigm Access Array"), qualityScoresArePlaceholders: true
            ),
            in: bundle
        )
    }

    /// A child with no mark, whose manifest names the sibling `parent` as parent and root, holding `text` as its reads.
    private func child(named name: String, parent: String, text: String) throws -> (bundle: URL, reads: URL) {
        let bundle = root.appendingPathComponent("\(name).lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let reads = bundle.appendingPathComponent("reads.fastq")
        try text.write(to: reads, atomically: true, encoding: .utf8)
        let operation = FASTQDerivativeOperation(kind: .subsampleCount, count: 2)
        try FASTQBundle.saveDerivedManifest(
            FASTQDerivedBundleManifest(
                name: name, parentBundleRelativePath: "../\(parent).lungfishfastq",
                rootBundleRelativePath: "../\(parent).lungfishfastq", rootFASTQFilename: "reads.fastq",
                payload: .full(fastqFilename: "reads.fastq"), lineage: [operation], operation: operation,
                cachedStatistics: .empty, pairingMode: nil
            ),
            in: bundle
        )
        return (bundle, reads)
    }

    func testAMeasuredChildOfAParentReplacedByAFluidigmBundleOfTheSameNameKeepsItsScores() throws {
        let parent = root.appendingPathComponent("P.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try Self.scoredText.write(to: parent.appendingPathComponent("reads.fastq"), atomically: true, encoding: .utf8)
        let measured = try child(named: "measured-child", parent: "P", text: Self.scoredText)
        XCTAssertFalse(
            FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: measured.bundle), "before the parent goes"
        )

        try FileManager.default.removeItem(at: parent)
        try fluidigmBundle(named: "P")

        XCTAssertFalse(
            FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: measured.bundle),
            "a measured child reads No quality scores through a parent path that now names a Fluidigm bundle"
        )
        XCTAssertFalse(
            FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: measured.reads), "the measured child's file"
        )
    }

    /// Controls: the walk still marks a child made before the mark whose own reads hold the one written score, under
    /// counted names or changed names, and a child whose own reads hold no record.
    func testAChildWhoseOwnReadsHoldOneWrittenScoreIsStillMarkedThroughItsParent() throws {
        try fluidigmBundle(named: "F")
        for (name, text) in [("counted", Self.countedText), ("renamed", Self.renamedCountedText), ("empty", "")] {
            let held = try child(named: "child-\(name)", parent: "F", text: text)
            XCTAssertTrue(FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: held.bundle), name)
            XCTAssertTrue(FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: held.reads), "\(name) file")
        }
    }

    /// An error-corrected child made before the mark existed keeps the counted names and holds more than one score.
    func testAnErrorCorrectedChildOfCountedReadsIsStillMarkedThroughItsParent() throws {
        try fluidigmBundle(named: "F")
        let corrected = try child(named: "child-corrected", parent: "F", text: Self.correctedCountedText)
        XCTAssertTrue(FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: corrected.bundle), "the bundle")
        XCTAssertTrue(FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: corrected.reads), "the file")
    }
}
