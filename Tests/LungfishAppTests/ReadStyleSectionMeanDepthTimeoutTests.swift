// ReadStyleSectionMeanDepthTimeoutTests.swift - A hung samtools does not leave the Mean Depth row at "measuring"
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// SAMTOOLS-COVERAGE-NO-TIMEOUT (S3). The Inspector ran `samtools coverage` with no time limit, so a samtools that hung,
// as on a stalled volume, left the row at "measuring" until the next load. The section now passes a timeout of 5 minutes
// and says so when the time runs out. A stand-in samtools that sleeps takes the place of the tool, and the test sets the
// timeout to 1 s, so no tool is needed and the test ends in a few seconds.

import Foundation
import XCTest
import LungfishTestSupport
import LungfishWorkflow
@testable import LungfishApp
@testable import LungfishCore
@testable import LungfishIO

@MainActor
final class ReadStyleSectionMeanDepthTimeoutTests: XCTestCase {
    private var tempDir: URL!
    private var savedTimeout: TimeInterval!
    private var savedMeasure: (@Sendable (URL, String) async -> Double?)!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("read-style-depth-timeout-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        savedTimeout = ReadStyleSectionViewModel.meanDepthTimeout
        savedMeasure = ReadStyleSectionViewModel.meanDepthMeasure
    }

    override func tearDownWithError() throws {
        ReadStyleSectionViewModel.meanDepthTimeout = savedTimeout
        ReadStyleSectionViewModel.meanDepthMeasure = savedMeasure
        try? FileManager.default.removeItem(at: tempDir)
    }

    /// A one-sequence bundle whose alignment track names `alignments/fixture.sorted.bam`, a stand-in file of a few bytes,
    /// with a metadata database of one sequence, `ref`.
    private func makeBundle() throws -> ReferenceBundle {
        let bundleURL = tempDir.appendingPathComponent("Fixture.lungfishref", isDirectory: true)
        let alignments = bundleURL.appendingPathComponent("alignments", isDirectory: true)
        try FileManager.default.createDirectory(at: alignments, withIntermediateDirectories: true)
        try Data("BAM\u{1}".utf8).write(to: alignments.appendingPathComponent("fixture.sorted.bam"))
        let database = try AlignmentMetadataDatabase.create(at: alignments.appendingPathComponent("fixture.stats.db"))
        database.addChromosomeStats(chromosome: "ref", length: 1_000, mapped: 10, unmapped: 0)
        let manifest = BundleManifest(
            name: "Fixture",
            identifier: "bundle.depth-timeout-fixture",
            source: SourceInfo(organism: "Test organism", assembly: "fixture", database: "Test"),
            alignments: [
                AlignmentTrackInfo(
                    id: "aln", name: "Fixture", sourcePath: "alignments/fixture.sorted.bam",
                    indexPath: "alignments/fixture.sorted.bam.bai", metadataDBPath: "alignments/fixture.stats.db"
                ),
            ]
        )
        return ReferenceBundle(url: bundleURL, manifest: manifest)
    }

    /// The Inspector's measurement runs a stand-in samtools from a home of its own, with the section's timeout set to
    /// `timeout`, 1 s unless the test names another.
    /// The stand-in is the section's own measurement, `AlignmentMeanDepth.measure` within `meanDepthTimeout`, with a
    /// runner that finds the stand-in, since an App file may not name the runner (native-tool-runner-in-app ratchet).
    private func useStandInSamtools(script: String, timeout: TimeInterval = 1) throws {
        let home = try ManagedSamtoolsHome.makeStub(rootURL: tempDir, namePrefix: "home", script: script)
        let runner = NativeToolRunner(toolsDirectory: nil, homeDirectory: home.homeURL)
        ReadStyleSectionViewModel.meanDepthTimeout = timeout
        ReadStyleSectionViewModel.meanDepthMeasure = { url, chromosome in
            let timeout = await MainActor.run { ReadStyleSectionViewModel.meanDepthTimeout }
            return await AlignmentMeanDepth.measure(alignmentURL: url, chromosome: chromosome, runner: runner, timeout: timeout)
        }
    }

    func testTheInspectorWaitsFiveMinutesForSamtools() {
        XCTAssertEqual(savedTimeout, 300)
        XCTAssertEqual(
            ReadStyleSectionViewModel.meanDepthTimedOutWords(after: 300),
            "not measured (samtools took longer than 5 minutes)"
        )
    }

    func testAHungSamtoolsEndsInTheTimeoutWords() async throws {
        try useStandInSamtools(script: "#!/bin/sh\nexec /bin/sleep 20\n")
        let model = ReadStyleSectionViewModel()
        model.loadStatistics(from: try makeBundle())
        XCTAssertEqual(model.meanDepthStatus, "measuring")

        await waitUntil(budget: WaitBudget.standard.raised(to: .seconds(8))) { model.meanDepthStatus != "measuring" }
        XCTAssertEqual(model.meanDepthStatus, "not measured (samtools took longer than 1 second)")
        XCTAssertNil(model.chromosomeStats.first?.estimatedCoverage)
    }

    /// A samtools that fails before the time is up still reads as a failure, not as a timeout.
    func testASamtoolsThatFailsAtOnceStillSaysFailed() async throws {
        try useStandInSamtools(script: "#!/bin/sh\nexit 1\n", timeout: 60)
        let model = ReadStyleSectionViewModel()
        model.loadStatistics(from: try makeBundle())

        await waitUntil(budget: WaitBudget.standard.raised(to: .seconds(8))) { model.meanDepthStatus != "measuring" }
        XCTAssertEqual(model.meanDepthStatus, "not measured (samtools failed). Open the bundle again to measure again.")
    }
}
