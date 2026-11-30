// FASTQQualityScoreOriginEmptyQualityLineTests.swift - A record with no quality line is not a counted read
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W14-2 (backlog zero 2026-11-29), row FLUIDIGM-UNLINKED-EMPTY-QUALITY-LINE. The counted-read test asks that the
// quality line of each of the first 64 records holds only `I`. `allSatisfy` on no bytes is true, so a record with a
// counted name and an empty quality line passed the test and its reads were read as written, not measured. No writer
// makes such a record, so no result moved, but the reader said something that no read of the file showed.

import XCTest
import LungfishTestSupport
@testable import LungfishIO

final class FASTQQualityScoreOriginEmptyQualityLineTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "origin-empty-quality")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// One record named as counted reads are, a sequence, `+` and an empty quality line. Red at the base, where the empty
    /// line passes the only-`I` test and the reads read as counted reads.
    func testARecordWithACountedNameAndAnEmptyQualityLineIsNotCountedReads() throws {
        let bundle = try makeBundle(named: "empty-line", records: "@u000001;size=3\nACGTACGT\n+\n\n")

        XCTAssertFalse(
            FASTQQualityScoreOrigin.fileHoldsCountedReads(bundle.appendingPathComponent("reads.fastq")),
            "a record with no quality characters is not a counted read"
        )
        XCTAssertFalse(
            FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: bundle),
            "reads with no quality characters carry no placeholder score"
        )
    }

    /// An empty quality line after a record of counted reads ends the test at that record, as any other line that is not
    /// only `I` does. Red at the base for the same reason.
    func testAnEmptyQualityLineAfterCountedRecordsEndsTheCountedReads() throws {
        let bundle = try makeBundle(
            named: "empty-line-second",
            records: "@u000001;size=3\nACGTACGT\n+\nIIIIIIII\n@u000002;size=2\nTTTTAAAA\n+\n\n"
        )

        XCTAssertFalse(
            FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: bundle),
            "a second record with no quality characters ends the counted reads"
        )
    }

    /// Control, which passes at the base. The records `CountedFASTQMaterializer` writes are counted reads, and a record
    /// whose quality line holds a measured score is not.
    func testRecordsOfOnlyIAreStillCountedReadsAndAMeasuredScoreIsNot() throws {
        let counted = try makeBundle(
            named: "counted",
            records: "@u000001;size=3\nACGTACGT\n+\nIIIIIIII\n@u000002;size=2\nTTTTAAAA\n+\nIIIIIIII\n"
        )
        let measured = try makeBundle(named: "measured", records: "@u000001;size=3\nACGTACGT\n+\nIIII5III\n")

        XCTAssertTrue(FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: counted), "counted reads stay counted")
        XCTAssertFalse(FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: measured), "a measured score is not a placeholder")
    }

    /// A read of no bases has an empty sequence line and an empty quality line, which is well-formed FASTQ and counts. One such
    /// record among counted reads leaves them counted reads, so a child of them still shows no quality scores instead of a
    /// measured Q40 (W14-2 review SF1). Red at the lane head, where the empty quality line reads as a measured one.
    func testARecordOfNoBasesDoesNotUnmarkCountedReads() throws {
        let bundle = try makeBundle(
            named: "no-bases",
            records: "@u000001;size=3\nACGTACGT\n+\nIIIIIIII\n@u000002;size=2\n\n+\n\n@u000003;size=1\nTTTTAAAA\n+\nIIIIIIII\n"
        )

        XCTAssertTrue(
            FASTQQualityScoreOrigin.fileHoldsCountedReads(bundle.appendingPathComponent("reads.fastq")),
            "a read of no bases among counted reads leaves them counted reads"
        )
        XCTAssertTrue(
            FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: bundle),
            "a read of no bases among counted reads leaves the placeholder scores"
        )
    }

    /// `<name>.lungfishfastq/reads.fastq` holding `records`, with no manifest, as Merge into New Bundle leaves a bundle.
    private func makeBundle(named name: String, records: String) throws -> URL {
        let bundle = root.appendingPathComponent("\(name).\(FASTQBundle.directoryExtension)", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try records.write(to: bundle.appendingPathComponent("reads.fastq"), atomically: true, encoding: .utf8)
        return bundle
    }
}
