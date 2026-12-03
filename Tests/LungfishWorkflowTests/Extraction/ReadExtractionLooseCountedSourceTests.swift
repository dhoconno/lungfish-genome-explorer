// ReadExtractionLooseCountedSourceTests.swift - A file of counted reads in no bundle reads as counted
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane X3-8, row FLUIDIGM-LOOSE-COUNTED-REFUSED-AS-MIX (W4-8 review, backlog 3). A file of reads built from counts that
// sits in no bundle, beside a counted bundle, was read as measured. So a read-ID extraction from both
// (`ReadExtractionService.extractByReadIDs`) and the evidence route's `--source` list refused the pair as a mix and called
// the loose file measured. Its reads carry `u000001;size=N` names and a quality line of only `I`, the form only
// `CountedFASTQMaterializer` writes, so the file now reads as counted and the two run together.

import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

final class ReadExtractionLooseCountedSourceTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "loose-counted-source")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// Red when the loose file of counted reads is read as measured and the pair is refused.
    func testALooseFileOfCountedReadsBesideACountedBundleIsNotRefused() throws {
        let counted = try ReadExtractionScoreKindFixtures.makeBundle(in: root, named: "counted", placeholders: true)
        let loose = try ReadExtractionScoreKindFixtures.makeFile(
            in: root, at: "staged/counted-reads.fastq", records: ReadExtractionScoreKindFixtures.countedRecords
        )

        let origins = ReadExtractionService.scoreOrigins(
            of: [counted.appendingPathComponent("reads.fastq"), loose], looseFilesAreMeasured: true
        )
        XCTAssertEqual(origins.measured, [], "a loose file of counted reads is not measured")
        XCTAssertEqual(origins.counted, ["counted.lungfishfastq", "counted-reads.fastq"], "both read as counted")
        XCTAssertNil(ReadExtractionService.mixedScoreRefusal(origins), "counted reads alone are not refused")
    }

    /// The same loose file beside a bundle of measured scores is a mix: the child would be marked by its first 64 reads
    /// only. Red when the loose file reads as measured, since two measured inputs run with no refusal.
    func testALooseFileOfCountedReadsBesideAMeasuredBundleIsRefusedAsAMix() throws {
        let measured = try ReadExtractionScoreKindFixtures.makeBundle(in: root, named: "measured", placeholders: false)
        let loose = try ReadExtractionScoreKindFixtures.makeFile(
            in: root, at: "staged/counted-reads.fastq", records: ReadExtractionScoreKindFixtures.countedRecords
        )

        let origins = ReadExtractionService.scoreOrigins(
            of: [measured.appendingPathComponent("reads.fastq"), loose], looseFilesAreMeasured: true
        )
        let words = try XCTUnwrap(ReadExtractionService.mixedScoreRefusal(origins)?.errorDescription, "the mix is refused")
        XCTAssertTrue(words.contains("sequence counts in counted-reads.fastq"), "the words name the counted file: \(words)")
        XCTAssertTrue(words.contains("measured reads from measured.lungfishfastq"), "and the measured bundle: \(words)")
    }

    /// Control: a loose file of measured scores beside the counted bundle is still refused, and named measured.
    func testALooseFileOfMeasuredReadsBesideACountedBundleIsStillRefused() throws {
        let counted = try ReadExtractionScoreKindFixtures.makeBundle(in: root, named: "counted", placeholders: true)
        let plain = try ReadExtractionScoreKindFixtures.makeFile(
            in: root, at: "plain.fastq", records: ReadExtractionScoreKindFixtures.measuredRecords
        )

        let origins = ReadExtractionService.scoreOrigins(
            of: [counted.appendingPathComponent("reads.fastq"), plain], looseFilesAreMeasured: true
        )
        let words = try XCTUnwrap(ReadExtractionService.mixedScoreRefusal(origins)?.errorDescription, "the mix is refused")
        XCTAssertTrue(words.contains("measured reads from plain.fastq"), "the words name the measured file: \(words)")
    }
}
