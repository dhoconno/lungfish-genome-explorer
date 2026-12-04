// ReadStyleSectionMeanDepthWordsTests.swift - The Inspector says why a one-sequence bundle shows no Mean Depth figure
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// DEPTH-ABSENT-NO-WORDS (S3). A CRAM, a moved or missing BAM and a samtools failure showed no row and no words, so
// "not measured" and "still measuring" looked alike. The row now reads "measuring" while the run goes and
// "not measured (<reason>)" after. A stand-in takes the place of samtools, so no tool is needed.

import Foundation
import os
import XCTest
@testable import LungfishApp
@testable import LungfishCore
@testable import LungfishIO

@MainActor
final class ReadStyleSectionMeanDepthWordsTests: XCTestCase {
    private var tempDir: URL!
    private var savedMeasure: (@Sendable (URL, String) async -> Double?)!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("read-style-depth-words-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        savedMeasure = ReadStyleSectionViewModel.meanDepthMeasure
    }

    override func tearDownWithError() throws {
        ReadStyleSectionViewModel.meanDepthMeasure = savedMeasure
        try? FileManager.default.removeItem(at: tempDir)
    }

    /// A one-sequence bundle whose alignment track names `alignments/<fileName>`, a stand-in file of a few bytes unless
    /// `writeFile` is false, with a metadata database of one sequence, `ref`.
    private func makeBundle(fileName: String, writeFile: Bool = true) throws -> ReferenceBundle {
        let bundleURL = tempDir.appendingPathComponent("Fixture.lungfishref", isDirectory: true)
        let alignments = bundleURL.appendingPathComponent("alignments", isDirectory: true)
        try FileManager.default.createDirectory(at: alignments, withIntermediateDirectories: true)
        if writeFile {
            try Data("BAM\u{1}".utf8).write(to: alignments.appendingPathComponent(fileName))
        }
        let database = try AlignmentMetadataDatabase.create(at: alignments.appendingPathComponent("fixture.stats.db"))
        database.addChromosomeStats(chromosome: "ref", length: 1_000, mapped: 10, unmapped: 0)
        let manifest = BundleManifest(
            name: "Fixture",
            identifier: "bundle.depth-words-fixture",
            source: SourceInfo(organism: "Test organism", assembly: "fixture", database: "Test"),
            alignments: [
                AlignmentTrackInfo(
                    id: "aln", name: "Fixture", sourcePath: "alignments/\(fileName)",
                    indexPath: "alignments/\(fileName).bai", metadataDBPath: "alignments/fixture.stats.db"
                ),
            ]
        )
        return ReferenceBundle(url: bundleURL, manifest: manifest)
    }

    func testMeanDepthSaysMeasuringWhileTheRunGoesAndTheFigureTakesTheRowAfter() async throws {
        let bundle = try makeBundle(fileName: "fixture.sorted.bam")
        let (gate, release) = AsyncStream<Void>.makeStream()
        ReadStyleSectionViewModel.meanDepthMeasure = { _, _ in
            for await _ in gate { break }
            return 10.0
        }

        let model = ReadStyleSectionViewModel()
        model.loadStatistics(from: bundle)
        XCTAssertEqual(model.meanDepthStatus, "measuring")
        XCTAssertNil(model.chromosomeStats.first?.estimatedCoverage, "no figure while the run goes")

        release.yield(())
        await model.meanDepthTask?.value
        XCTAssertNil(model.meanDepthStatus, "the figure takes the row")
        XCTAssertEqual(model.chromosomeStats.first?.estimatedCoverage, 10.0)
    }

    func testMeanDepthSaysNotMeasuredForACRAMAndStartsNoRun() async throws {
        let bundle = try makeBundle(fileName: "fixture.cram")
        let runs = OSAllocatedUnfairLock(initialState: 0)
        ReadStyleSectionViewModel.meanDepthMeasure = { _, _ in
            runs.withLock { $0 += 1 }
            return 10.0
        }

        let model = ReadStyleSectionViewModel()
        model.loadStatistics(from: bundle)
        await model.meanDepthTask?.value
        XCTAssertEqual(model.meanDepthStatus, "not measured (CRAM)")
        XCTAssertEqual(runs.withLock { $0 }, 0, "samtools coverage is not run on a CRAM")
    }

    func testMeanDepthSaysNotMeasuredForAMissingBAM() async throws {
        let bundle = try makeBundle(fileName: "fixture.sorted.bam", writeFile: false)

        let model = ReadStyleSectionViewModel()
        model.loadStatistics(from: bundle)
        await model.meanDepthTask?.value
        XCTAssertEqual(model.meanDepthStatus, "not measured (alignment file not found)")
    }

    /// X8-1 review SF-1. A missing CRAM is not a BAM that was not found, so the words name the file, not its kind.
    func testMeanDepthSaysFileNotFoundForAMissingCRAM() async throws {
        let bundle = try makeBundle(fileName: "fixture.cram", writeFile: false)

        let model = ReadStyleSectionViewModel()
        model.loadStatistics(from: bundle)
        await model.meanDepthTask?.value
        XCTAssertEqual(model.meanDepthStatus, "not measured (alignment file not found)")
    }

    /// X8-1 review SF-1. At the base every file name went to samtools, so a BAM whose name does not end in `.bam` is still
    /// measured, and a failure reads "samtools failed", which is true, not "not a BAM", which is false for it.
    func testAFileNotNamedBAMIsStillMeasured() async throws {
        let bundle = try makeBundle(fileName: "fixture.alignments")
        ReadStyleSectionViewModel.meanDepthMeasure = { _, _ in 10.0 }

        let model = ReadStyleSectionViewModel()
        model.loadStatistics(from: bundle)
        await model.meanDepthTask?.value
        XCTAssertNil(model.meanDepthStatus)
        XCTAssertEqual(model.chromosomeStats.first?.estimatedCoverage, 10.0)
    }

    /// X8-1 review SF-2. Bundle A is measuring when bundle B, whose file is missing, loads. B's words are set, A finishes, and
    /// A's run must not set the status to nil over them, so the cancel of the earlier run comes before the early returns.
    func testAnEarlierRunCannotRewriteTheWordsOfALaterLoad() async throws {
        let bundle = try makeBundle(fileName: "fixture.sorted.bam")
        let (gate, release) = AsyncStream<Void>.makeStream()
        ReadStyleSectionViewModel.meanDepthMeasure = { _, _ in
            for await _ in gate { break }
            return 10.0
        }
        let model = ReadStyleSectionViewModel()
        model.loadStatistics(from: bundle)
        let earlier = model.meanDepthTask
        try FileManager.default.removeItem(
            at: tempDir.appendingPathComponent("Fixture.lungfishref/alignments/fixture.sorted.bam"))
        model.loadStatistics(from: bundle)
        XCTAssertEqual(model.meanDepthStatus, "not measured (alignment file not found)")
        release.yield(())
        await earlier?.value
        XCTAssertEqual(model.meanDepthStatus, "not measured (alignment file not found)",
                       "a run of the earlier load must not rewrite the words of the later one")
    }

    func testMeanDepthSaysNotMeasuredWhenSamtoolsFails() async throws {
        let bundle = try makeBundle(fileName: "fixture.sorted.bam")
        ReadStyleSectionViewModel.meanDepthMeasure = { _, _ in nil }

        let model = ReadStyleSectionViewModel()
        model.loadStatistics(from: bundle)
        await model.meanDepthTask?.value
        // MEAN-DEPTH-SAMTOOLS-FAILED-NO-STEP: a failed figure is not kept, so opening the bundle again measures again.
        XCTAssertEqual(model.meanDepthStatus, "not measured (samtools failed). Open the bundle again to measure again.")
        XCTAssertNil(model.chromosomeStats.first?.estimatedCoverage)
    }

    func testClearingTheModelForgetsTheStatus() async throws {
        let bundle = try makeBundle(fileName: "fixture.cram")
        let model = ReadStyleSectionViewModel()
        model.loadStatistics(from: bundle)
        XCTAssertNotNil(model.meanDepthStatus)
        model.clear()
        XCTAssertNil(model.meanDepthStatus)
    }
}
