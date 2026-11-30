// ReadStyleSectionMeanDepthKeptTests.swift - The Inspector measures a BAM's mean depth once while the file is unchanged
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// DEPTH-REMEASURE-EVERY-LOAD (S3, SWIFT ruling backlog-zero-2026-11-29). Each load of a one-sequence bundle ran
// `samtools coverage` over the whole BAM again, keeping nothing. The figure is now kept for the session, keyed by the
// file's path, the sequence, the file's size, modification date and inode, so a reselect shows it at once and a touched,
// replaced or moved file is measured again. A counting stand-in takes the place of samtools, so no tool is needed.

import Foundation
import os
import XCTest
@testable import LungfishApp
@testable import LungfishCore
@testable import LungfishIO
import LungfishWorkflow

@MainActor
final class ReadStyleSectionMeanDepthKeptTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("read-style-depth-kept-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    /// A one-sequence bundle whose alignment track names `alignments/fixture.sorted.bam`, a stand-in file of a few bytes,
    /// with a metadata database of one sequence, `ref`, so the Inspector asks for its mean depth.
    private func makeBundle() throws -> (bundle: ReferenceBundle, bam: URL) {
        let bundleURL = tempDir.appendingPathComponent("Fixture.lungfishref", isDirectory: true)
        let alignments = bundleURL.appendingPathComponent("alignments", isDirectory: true)
        try FileManager.default.createDirectory(at: alignments, withIntermediateDirectories: true)
        let bam = alignments.appendingPathComponent("fixture.sorted.bam")
        try Data("BAM\u{1}".utf8).write(to: bam)
        let database = try AlignmentMetadataDatabase.create(at: alignments.appendingPathComponent("fixture.stats.db"))
        database.addChromosomeStats(chromosome: "ref", length: 1_000, mapped: 10, unmapped: 0)
        let manifest = BundleManifest(
            name: "Fixture",
            identifier: "bundle.depth-kept-fixture",
            source: SourceInfo(organism: "Test organism", assembly: "fixture", database: "Test"),
            alignments: [
                AlignmentTrackInfo(
                    id: "aln", name: "Fixture", sourcePath: "alignments/fixture.sorted.bam",
                    indexPath: "alignments/fixture.sorted.bam.bai", metadataDBPath: "alignments/fixture.stats.db"
                ),
            ]
        )
        return (ReferenceBundle(url: bundleURL, manifest: manifest), bam)
    }

    func testAnUnchangedBAMIsMeasuredOnceAndATouchedOneAgain() async throws {
        let fixture = try makeBundle()
        let runs = OSAllocatedUnfairLock(initialState: 0)
        let saved = ReadStyleSectionViewModel.meanDepthMeasure
        defer { ReadStyleSectionViewModel.meanDepthMeasure = saved }
        ReadStyleSectionViewModel.meanDepthMeasure = { _, _ in
            runs.withLock { $0 += 1 }
            return 10
        }
        let viewModel = ReadStyleSectionViewModel()

        viewModel.loadStatistics(from: fixture.bundle)
        await viewModel.meanDepthTask?.value
        XCTAssertEqual(viewModel.chromosomeStats.first?.estimatedCoverage, 10, "the first load shows the measured figure")
        XCTAssertEqual(runs.withLock { $0 }, 1)

        viewModel.loadStatistics(from: fixture.bundle)
        XCTAssertEqual(viewModel.chromosomeStats.first?.estimatedCoverage, 10, "a reselect shows the kept figure at once")
        await viewModel.meanDepthTask?.value
        XCTAssertEqual(runs.withLock { $0 }, 1, "two loads of one unchanged BAM measure it once")

        // `touch`: a new modification date.
        let touched = Date(timeIntervalSinceNow: 120)
        try FileManager.default.setAttributes([.modificationDate: touched], ofItemAtPath: fixture.bam.path)
        viewModel.loadStatistics(from: fixture.bundle)
        await viewModel.meanDepthTask?.value
        XCTAssertEqual(runs.withLock { $0 }, 2, "a touched BAM is measured again")
        XCTAssertEqual(viewModel.chromosomeStats.first?.estimatedCoverage, 10)
    }

    /// A measurement that fails keeps nothing, so the next load tries again and no figure shows.
    func testAFailedMeasurementIsNotKept() async throws {
        let fixture = try makeBundle()
        let runs = OSAllocatedUnfairLock(initialState: 0)
        let saved = ReadStyleSectionViewModel.meanDepthMeasure
        defer { ReadStyleSectionViewModel.meanDepthMeasure = saved }
        ReadStyleSectionViewModel.meanDepthMeasure = { _, _ in
            runs.withLock { $0 += 1 }
            return nil
        }
        let viewModel = ReadStyleSectionViewModel()
        for _ in 1...2 {
            viewModel.loadStatistics(from: fixture.bundle)
            await viewModel.meanDepthTask?.value
            XCTAssertNil(viewModel.chromosomeStats.first?.estimatedCoverage)
        }
        XCTAssertEqual(runs.withLock { $0 }, 2)
    }
}
