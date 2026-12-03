// ReadExtractionMovedCountedBundleWordsTests.swift - A bundle that is not on disk is named as reads of unknown kind
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane X3-8, row FLUIDIGM-MOVED-COUNTED-BUNDLE-WORDS (W4-8 review, backlog 2). A bundle that was moved or deleted after the
// run says nothing of its reads, yet the score-origin helper read it as measured. So the refusal of a mapping of two
// counted bundles, one of them moved, called the moved bundle's counted reads measured. The mix is still refused, since
// nothing shows what the missing reads were, and the words now say that their kind is unknown.

import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

final class ReadExtractionMovedCountedBundleWordsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "moved-counted-bundle")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// A mapping of two counted bundles, the second moved away after the run. Red when the words call it measured.
    func testTheRefusalOfAMappingWhoseCountedBundleMovedSaysTheirKindIsUnknown() throws {
        let counted = try ReadExtractionScoreKindFixtures.makeBundle(in: root, named: "counted", placeholders: true)
        let moved = try ReadExtractionScoreKindFixtures.makeBundle(in: root, named: "moved", placeholders: true)
        let bam = try ReadExtractionScoreKindFixtures.makeAlignment(
            in: root, named: "mapping", mapperRanOn: [counted, moved].map { $0.appendingPathComponent("reads.fastq") }
        )
        let elsewhere = root.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: moved, to: elsewhere.appendingPathComponent("moved.lungfishfastq"))

        let origins = ReadExtractionService.scoreOrigins(ofAlignment: bam)
        XCTAssertEqual(origins.counted, ["counted.lungfishfastq"], "the bundle on disk reads as counted")
        XCTAssertFalse(origins.measured.contains("moved.lungfishfastq"), "a bundle not on disk is not measured: \(origins.measured)")
        let refusal = try XCTUnwrap(ReadExtractionService.mixedScoreRefusal(ofAlignment: bam), "the mapping is still refused")
        let words = try XCTUnwrap(refusal.errorDescription)
        XCTAssertFalse(words.contains("measured reads from moved.lungfishfastq"), "the moved bundle is not called measured: \(words)")
        XCTAssertTrue(
            words.contains("with reads from moved.lungfishfastq, which Lungfish cannot find, so their kind is unknown."),
            "the words say the moved bundle's kind is unknown: \(words)"
        )
        XCTAssertTrue(
            words.hasSuffix(
                "Put moved.lungfishfastq back where it was when you mapped, then extract again, or map the counted reads in a run of their own and extract from that alignment."
            ),
            words
        )
    }

    /// The same for FASTQ sources: a source inside a bundle that was deleted, beside a counted bundle.
    func testTheRefusalOfSourcesWhoseBundleWasDeletedSaysTheirKindIsUnknown() throws {
        let counted = try ReadExtractionScoreKindFixtures.makeBundle(in: root, named: "counted", placeholders: true)
        let deleted = root.appendingPathComponent("deleted.lungfishfastq/reads.fastq")

        let origins = ReadExtractionService.scoreOrigins(
            of: [counted.appendingPathComponent("reads.fastq"), deleted], looseFilesAreMeasured: true
        )
        XCTAssertFalse(origins.measured.contains("deleted.lungfishfastq"), "a bundle not on disk is not measured: \(origins.measured)")
        let refusal = try XCTUnwrap(ReadExtractionService.mixedScoreRefusal(origins), "the sources are still refused")
        let words = try XCTUnwrap(refusal.errorDescription)
        XCTAssertTrue(words.hasPrefix("No read was extracted"), "\(words)")
        XCTAssertTrue(
            words.contains("with reads from deleted.lungfishfastq, which Lungfish cannot find, so their kind is unknown."),
            "the words say the deleted bundle's kind is unknown: \(words)"
        )
        XCTAssertTrue(
            words.hasSuffix("Put deleted.lungfishfastq back where it was, then extract again, or extract from the counted sources alone."),
            words
        )
    }

    /// Control: a measured bundle on disk is named measured in the words the refusal gave before.
    func testAMeasuredBundleOnDiskIsStillNamedMeasured() throws {
        let counted = try ReadExtractionScoreKindFixtures.makeBundle(in: root, named: "counted", placeholders: true)
        let measured = try ReadExtractionScoreKindFixtures.makeBundle(in: root, named: "measured", placeholders: false)
        let bam = try ReadExtractionScoreKindFixtures.makeAlignment(
            in: root, named: "mapping", mapperRanOn: [counted, measured].map { $0.appendingPathComponent("reads.fastq") }
        )

        let words = try XCTUnwrap(ReadExtractionService.mixedScoreRefusal(ofAlignment: bam)?.errorDescription)
        XCTAssertEqual(
            words,
            "No read of the alignment was extracted, because it mixes reads built from sequence counts in counted.lungfishfastq, "
                + "whose quality scores were written, not measured, with measured reads from measured.lungfishfastq. Extracted "
                + "reads of both kinds could not show which quality scores were measured, so Lungfish does not extract them "
                + "together. Map the counted reads and the measured reads in separate runs, then extract from each alignment."
        )
    }
}
