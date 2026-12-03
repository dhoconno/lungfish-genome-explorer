// ReadExtractionStagedCountedInputTests.swift - A staged mapper input with the written Q40 on every base is no measured input
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane X3-8, row FLUIDIGM-STAGED-COUNTED-NAMES-MEASURED (W4-8 fix round, backlog 1). The mapper can run on a file written for
// the run, outside every bundle, and the record's input files then name the bundle the reads came from. The helper listed
// such a file as measured unless its reads carried the `u000001;size=N` names. So a staged file of counted reads under
// other names was measured, a mapping of counted reads alone was refused, and the words called the staged file measured. A
// quality line of only `I` on each of the first 64 records is the written Q40 of reads built from counts. Such a file is
// therefore no measured input, and the counted bundle the record names decides.

import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

final class ReadExtractionStagedCountedInputTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "staged-counted-input")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// Red when the staged file is listed as measured and the mapping is refused as a mix.
    func testAMappingOfCountedReadsStagedUnderOtherNamesIsNotRefused() throws {
        let counted = try ReadExtractionScoreKindFixtures.makeBundle(in: root, named: "counted", placeholders: true)
        let staged = try ReadExtractionScoreKindFixtures.makeFile(
            in: root, at: "staged/materialized.fastq", records: "@r1\nACGTACGT\n+\nIIIIIIII\n@r2\nTTGGCCAA\n+\nIIIIIIII\n"
        )
        let bam = try ReadExtractionScoreKindFixtures.makeAlignment(
            in: root, named: "mapping", mapperRanOn: [staged], inputRecords: [counted]
        )

        let origins = ReadExtractionService.scoreOrigins(ofAlignment: bam)
        XCTAssertEqual(origins.counted, ["counted.lungfishfastq"], "the input record names the counted bundle")
        XCTAssertEqual(origins.measured, [], "the staged file of written scores is no measured input")
        XCTAssertNil(ReadExtractionService.mixedScoreRefusal(ofAlignment: bam), "a mapping of counted reads alone is not refused")
    }

    /// Control (W4-8 review B1): a file of measured scores the mapper ran on, beside the counted bundle, is still a measured
    /// input, and the mapping is refused with the file named.
    func testAPlainFileOfMeasuredScoresBesideTheCountedBundleIsStillRefused() throws {
        let counted = try ReadExtractionScoreKindFixtures.makeBundle(in: root, named: "counted", placeholders: true)
        let plain = try ReadExtractionScoreKindFixtures.makeFile(
            in: root, at: "plain.fastq", records: ReadExtractionScoreKindFixtures.measuredRecords
        )
        let bam = try ReadExtractionScoreKindFixtures.makeAlignment(
            in: root, named: "mapping", mapperRanOn: [counted.appendingPathComponent("reads.fastq"), plain]
        )

        let words = try XCTUnwrap(ReadExtractionService.mixedScoreRefusal(ofAlignment: bam)?.errorDescription, "the mix is refused")
        XCTAssertTrue(words.contains("measured reads from plain.fastq"), "the words name the measured file: \(words)")
    }

    /// A plain file whose first 64 reads all sit in a Q40 top bin, with a lower score after them, is still a measured input.
    func testAPlainFileOfTopBinScoresBesideTheCountedBundleIsStillRefused() throws {
        let counted = try ReadExtractionScoreKindFixtures.makeBundle(in: root, named: "counted", placeholders: true)
        let records = (1...64).map { "@r\($0)\nACGTACGT\n+\nIIIIIIII\n" }.joined() + "@r65\nACGTACGT\n+\n5555IIII\n"
        let plain = try ReadExtractionScoreKindFixtures.makeFile(in: root, at: "top-bin.fastq", records: records)
        let bam = try ReadExtractionScoreKindFixtures.makeAlignment(
            in: root, named: "mapping", mapperRanOn: [counted.appendingPathComponent("reads.fastq"), plain]
        )
        let words = try XCTUnwrap(ReadExtractionService.mixedScoreRefusal(ofAlignment: bam)?.errorDescription, "the mix is refused")
        XCTAssertTrue(words.contains("measured reads from top-bin.fastq"), words)
    }
}
