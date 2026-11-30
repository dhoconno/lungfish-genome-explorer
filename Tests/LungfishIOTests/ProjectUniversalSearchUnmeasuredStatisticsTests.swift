// ProjectUniversalSearchUnmeasuredStatisticsTests.swift - Search leaves out statistics nobody measured
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishTestSupport
@testable import LungfishIO

/// Before Phase 3.0 an ONT import stored statistics that counted reads and gave every length and score 0, and some
/// bundles still carry them. The search index took a sidecar's statistics as they were, so a search on read count,
/// length or GC matched those false numbers (ONT-BIO Backlog 5, lane DEMUX-STATS). It indexes only statistics that
/// were measured.
final class ProjectUniversalSearchUnmeasuredStatisticsTests: XCTestCase {

    private var projectURL: URL!

    override func setUpWithError() throws {
        projectURL = try TestTempDirectory.make(prefix: "search-unmeasured-statistics")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(projectURL)
    }

    func testSearchIndexesMeasuredStatisticsAndLeavesOutStatisticsNobodyMeasured() throws {
        let measured = FASTQDatasetStatistics(
            readCount: 50, baseCount: 5_000,
            meanReadLength: 100, minReadLength: 90, maxReadLength: 110,
            medianReadLength: 100, n50ReadLength: 100,
            meanQuality: 31.5, q20Percentage: 97, q30Percentage: 88, gcContent: 0.45,
            readLengthHistogram: [90: 10, 100: 30, 110: 10], qualityScoreHistogram: [30: 2_500, 40: 2_500],
            perPositionQuality: []
        )
        try makeFASTQBundle(name: "Measured", statistics: measured)
        try makeFASTQBundle(
            name: "CountsOnly",
            statistics: .countsOnlyFixture(readCount: 383_349, baseCount: 575_023_500)
        )

        let index = try ProjectUniversalSearchIndex(projectURL: projectURL)
        try index.rebuild()

        let results = try index.search(rawQuery: "type:fastq_dataset read_count>=1", limit: 50)
        XCTAssertEqual(
            results.map { $0.url.deletingPathExtension().lastPathComponent }, ["Measured"],
            "a read count nobody measured is not indexed"
        )
    }

    /// A dataset made from FASTA holds no scores. Its statistics give mean quality, Q20 and Q30 as 0 beside an empty score
    /// histogram, and those 0s are not measurements, so a search on quality must not return it as a low-quality hit
    /// (SEARCH-INDEX-MEANQ-ZERO). Its counts and lengths are measured and stay indexed. Reads that are all Q5 hold a called
    /// score, so their low numbers are true and stay. All Q0 is a placeholder, as the next test pins.
    func testSearchOnQualityLeavesOutDatasetsThatHoldNoScores() throws {
        try makeFASTQBundle(name: "FromFASTA", statistics: .measuringFASTA(text: ">r1\nACGTACGT\n>r2\nACGTAC\n"))
        try makeFASTQBundle(name: "AllQ5", statistics: Self.oneScore(5))

        let index = try ProjectUniversalSearchIndex(projectURL: projectURL)
        try index.rebuild()
        func datasets(matching query: String) throws -> [String] {
            try index.search(rawQuery: "type:fastq_dataset \(query)", limit: 50)
                .map { $0.url.deletingPathExtension().lastPathComponent }
        }

        for query in ["mean_quality<20", "q20_percentage<50", "q30_percentage<50"] {
            XCTAssertEqual(try datasets(matching: query), ["AllQ5"], "\(query) finds the measured Q5 reads, not the FASTA")
        }
        XCTAssertEqual(try datasets(matching: "read_count>=1"), ["AllQ5", "FromFASTA"], "the FASTA counts are measured")
    }

    /// A sidecar made from `seqkit stats` holds mean Q, Q20 and Q30 and no score histogram. Those scores are real, so the
    /// index keeps them (DEMUX-STATS BIO review B1, `FASTQStatisticsDisplayRules.hasNoQualityScores`).
    func testSearchOnQualityKeepsADatasetWhoseStatisticsHoldScoresButNoHistogram() throws {
        try makeFASTQBundle(name: "FromFASTA", statistics: .measuringFASTA(text: ">r1\nACGTACGT\n>r2\nACGTAC\n"))
        let seqkitOnly = FASTQDatasetStatistics(
            readCount: 2, baseCount: 16,
            meanReadLength: 8, minReadLength: 8, maxReadLength: 8,
            medianReadLength: 8, n50ReadLength: 8,
            meanQuality: 35, q20Percentage: 98, q30Percentage: 91, gcContent: 0.5,
            readLengthHistogram: [8: 2], qualityScoreHistogram: [:],
            perPositionQuality: []
        )
        try makeFASTQBundle(name: "SeqkitOnly", statistics: seqkitOnly)

        let index = try ProjectUniversalSearchIndex(projectURL: projectURL)
        try index.rebuild()
        func datasets(matching query: String) throws -> [String] {
            try index.search(rawQuery: "type:fastq_dataset \(query)", limit: 50)
                .map { $0.url.deletingPathExtension().lastPathComponent }
        }

        XCTAssertEqual(try datasets(matching: "mean_quality>=30"), ["SeqkitOnly"], "real mean Q 35 is indexed")
        XCTAssertEqual(try datasets(matching: "q30_percentage>=90"), ["SeqkitOnly"], "real Q30 91 is indexed")
        XCTAssertEqual(try datasets(matching: "mean_quality<20"), [], "the FASTA holds no score and the other holds Q35")
    }

    /// Reads that never had scores carry one placeholder score on every base: Q0 on the parent, and Q2 on every bundle
    /// made from it, since the storage pass writes a called Q0 or Q1 as Q2. The app shows "No quality scores" for them
    /// (`FASTQStatisticsDisplayRules.holdsOnlyAPlaceholderScore`), so a search on quality leaves them out as it leaves
    /// out a FASTA, and their measured counts stay indexed (SEARCH-INDEX-FLAT-Q2-AS-REAL). Q3 is a called score.
    func testSearchOnQualityLeavesOutDatasetsThatHoldOnePlaceholderScore() throws {
        try makeFASTQBundle(name: "FlatQ0", statistics: Self.oneScore(0))
        try makeFASTQBundle(name: "FlatQ2", statistics: Self.oneScore(2))
        try makeFASTQBundle(name: "FlatQ3", statistics: Self.oneScore(3))

        let index = try ProjectUniversalSearchIndex(projectURL: projectURL)
        try index.rebuild()
        func datasets(matching query: String) throws -> [String] {
            try index.search(rawQuery: "type:fastq_dataset \(query)", limit: 50)
                .map { $0.url.deletingPathExtension().lastPathComponent }
        }

        for query in ["mean_quality<20", "q20_percentage<50", "q30_percentage<50"] {
            XCTAssertEqual(try datasets(matching: query), ["FlatQ3"], "\(query) leaves out the placeholder scores")
        }
        XCTAssertEqual(try datasets(matching: "read_count>=1"), ["FlatQ0", "FlatQ2", "FlatQ3"], "the counts are measured")
    }

    /// A Fluidigm bundle made before the mark existed (2026-11-23) stores the written Mean Q 40, Q20 100% and Q30 100% of
    /// reads built from sequence counts, which no instrument measured. Its reads carry the counted-read names and an
    /// all-`I` quality line, the app shows "No quality scores" for it (`FASTQQualityScoreOrigin`), so a search on quality
    /// leaves it out too, and its counts stay indexed (NEW-19, review W3-7 finding 1). Measured Q40 reads stay.
    func testSearchOnQualityLeavesOutReadsBuiltFromSequenceCounts() throws {
        let written = FASTQDatasetStatistics(
            readCount: 2, baseCount: 8,
            meanReadLength: 4, minReadLength: 4, maxReadLength: 4,
            medianReadLength: 4, n50ReadLength: 4,
            meanQuality: 40, q20Percentage: 100, q30Percentage: 100, gcContent: 0.5,
            readLengthHistogram: [4: 2], qualityScoreHistogram: [40: 8],
            perPositionQuality: []
        )
        try makeFASTQBundle(
            name: "Counted", statistics: written,
            reads: "@u000001;size=3\nACGT\n+\nIIII\n@u000002;size=2\nACGA\n+\nIIII\n"
        )
        try makeFASTQBundle(name: "Measured", statistics: Self.oneScore(40))

        let index = try ProjectUniversalSearchIndex(projectURL: projectURL)
        try index.rebuild()
        func datasets(matching query: String) throws -> [String] {
            try index.search(rawQuery: "type:fastq_dataset \(query)", limit: 50)
                .map { $0.url.deletingPathExtension().lastPathComponent }
        }

        XCTAssertEqual(try datasets(matching: "mean_quality>=30"), ["Measured"], "the written Q40 is left out")
        XCTAssertEqual(try datasets(matching: "q20_percentage>=90"), [], "the written Q20 100% is left out")
        XCTAssertEqual(try datasets(matching: "q30_percentage>=90"), [], "the written Q30 100% is left out")
        XCTAssertEqual(try datasets(matching: "read_count>=1"), ["Counted", "Measured"], "the counts are measured")
    }

    /// Two reads of 8 bases, every base scored `score`.
    private static func oneScore(_ score: UInt8) -> FASTQDatasetStatistics {
        FASTQDatasetStatistics(
            readCount: 2, baseCount: 16,
            meanReadLength: 8, minReadLength: 8, maxReadLength: 8,
            medianReadLength: 8, n50ReadLength: 8,
            meanQuality: Double(score), q20Percentage: 0, q30Percentage: 0, gcContent: 0.5,
            readLengthHistogram: [8: 2], qualityScoreHistogram: [score: 16],
            perPositionQuality: []
        )
    }

    private func makeFASTQBundle(
        name: String, statistics: FASTQDatasetStatistics, reads: String = "@read1\nACGTACGT\n+\nIIIIIIII\n"
    ) throws {
        let bundleURL = projectURL.appendingPathComponent("\(name).lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        let fastqURL = bundleURL.appendingPathComponent("reads.fastq")
        try reads.write(to: fastqURL, atomically: true, encoding: .utf8)
        var metadata = PersistedFASTQMetadata()
        metadata.computedStatistics = statistics
        FASTQMetadataStore.save(metadata, for: fastqURL)
    }
}
