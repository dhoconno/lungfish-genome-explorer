// UniversalProjectSearchOldIndexTests.swift - A rebuild clears the flat Q2 quality rows that an index built before lane W3-7 holds
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X7-4, row SEARCH-INDEX-OLD-MEANQ-ROWS. Before lane W3-7 the index stored the flat Q2 of a bundle made from
// FASTA as `mean_quality`, so a quality search listed the bundle as a low-quality hit. Lane W3-7 stopped writing those rows,
// and the row asked for a version stamp so that an index built earlier would rebuild. The app rebuilds the whole index each time
// it opens a project (`SidebarViewController.scheduleUniversalSearchRebuild(immediate: true)`), and a rebuild first deletes every
// row (`ProjectUniversalSearchIndex.rebuild()`), so no old row outlives the first open of a project in a build that holds W3-7.
// This pins that route. The row's red test reads green here, which is PROBE: not reproduced for the app.

import XCTest
import LungfishTestSupport
@testable import LungfishIO
@testable import LungfishOperations

final class UniversalProjectSearchOldIndexTests: XCTestCase {
    private var projectURL: URL!

    override func setUpWithError() throws {
        projectURL = try TestTempDirectory.make(prefix: "search-old-index")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(projectURL)
    }

    func testTheRebuildTheSidebarSchedulesAtProjectOpenClearsTheFlatQ2RowsAnOldIndexHolds() async throws {
        try makeFASTQBundle(name: "FromFASTA", score: 2)
        try makeFASTQBundle(name: "Measured", score: 10)
        let service = UniversalProjectSearchService()
        _ = try await service.rebuild(projectURL: projectURL)
        try writeTheRowAnOldBuildWrote(forBundleNamed: "FromFASTA")

        let query = "type:fastq_dataset mean_quality<20"
        let old = try await service.search(projectURL: projectURL, query: query, ensureIndexed: false)
        XCTAssertEqual(names(old), ["FromFASTA", "Measured"], "control: the old row lists the FASTA-made bundle")

        // What the scheduled rebuild runs when the project opens.
        _ = try await service.rebuild(projectURL: projectURL)

        let rebuilt = try await service.search(projectURL: projectURL, query: query, ensureIndexed: false)
        XCTAssertEqual(names(rebuilt), ["Measured"], "the rebuild leaves the FASTA-made bundle out of a quality search")
    }

    /// The `mean_quality` row a build before W3-7 stored for reads that carry Q2 on every base.
    private func writeTheRowAnOldBuildWrote(forBundleNamed name: String) throws {
        let index = try ProjectUniversalSearchIndex(projectURL: projectURL)
        let listed = try index.search(rawQuery: "type:fastq_dataset read_count>=1", limit: 10)
        let bundle = try XCTUnwrap(listed.first { $0.url.deletingPathExtension().lastPathComponent == name }, "the index lists \(name)")
        try index.insertAttribute(entityID: bundle.id, key: "mean_quality", value: 2.0)
    }

    private func names(_ results: [ProjectUniversalSearchResult]) -> [String] {
        results.map { $0.url.deletingPathExtension().lastPathComponent }.sorted()
    }

    /// A reads bundle whose sidecar statistics hold `score` on every base.
    private func makeFASTQBundle(name: String, score: UInt8) throws {
        let bundleURL = projectURL.appendingPathComponent("\(name).lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        let fastqURL = bundleURL.appendingPathComponent("reads.fastq")
        try "@read1\nACGTACGT\n+\nIIIIIIII\n".write(to: fastqURL, atomically: true, encoding: .utf8)
        var metadata = PersistedFASTQMetadata()
        metadata.computedStatistics = FASTQDatasetStatistics(
            readCount: 2, baseCount: 16,
            meanReadLength: 8, minReadLength: 8, maxReadLength: 8,
            medianReadLength: 8, n50ReadLength: 8,
            meanQuality: Double(score), q20Percentage: 0, q30Percentage: 0, gcContent: 0.5,
            readLengthHistogram: [8: 2], qualityScoreHistogram: [score: 16],
            perPositionQuality: []
        )
        FASTQMetadataStore.save(metadata, for: fastqURL)
    }
}
