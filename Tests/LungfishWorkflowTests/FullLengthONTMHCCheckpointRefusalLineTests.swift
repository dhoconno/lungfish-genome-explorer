// FullLengthONTMHCCheckpointRefusalLineTests.swift
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
@testable import LungfishWorkflow

/// CKPT-REJECT-SILENT: a resumed run that does not reuse a sample's saved checkpoint says so and says why. A reuse
/// writes "Reused compatible full-length ONT MHC checkpoint", and a refusal used to write nothing, so after an upgrade
/// a resumed run recomputed every sample unannounced.
final class FullLengthONTMHCCheckpointRefusalLineTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("full-length-ont-mhc-checkpoint-refusal-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private struct Fixture {
        let pipeline = FullLengthONTMHCGenotypingPipeline()
        let request: FullLengthONTMHCGenotypingRunRequest
        let scheduled: FullLengthONTMHCScheduledSample
        let preparedFASTQ: URL
        let referenceFASTA: URL
        let result: FullLengthONTMHCSampleResult
        let alignment: URL

        func saveCheckpoint() throws {
            _ = try pipeline.saveSampleCheckpoint(
                result: result, scheduled: scheduled, preparedFASTQ: preparedFASTQ, request: request,
                referenceFASTAURL: referenceFASTA,
                execution: FullLengthONTMHCSampleExecutionConfiguration(workerThreads: 1, savontThreads: 1)
            )
        }

        /// Loads the checkpoint and returns it with the progress lines the load wrote.
        func load(
            workerThreads: Int = 1
        ) throws -> (checkpoint: (url: URL, result: FullLengthONTMHCSampleResult)?, lines: [String]) {
            var lines: [String] = []
            let checkpoint = try pipeline.loadCompatibleSampleCheckpoint(
                scheduled: scheduled, preparedFASTQ: preparedFASTQ, request: request,
                referenceFASTAURL: referenceFASTA,
                execution: FullLengthONTMHCSampleExecutionConfiguration(
                    workerThreads: workerThreads, savontThreads: 1
                ),
                refusalHandler: { lines.append($0) }
            )
            return (checkpoint, lines)
        }
    }

    /// One finished sample, S1, with two outputs under `samples/S1/`.
    private func makeFixture() throws -> Fixture {
        let input = root.appendingPathComponent("S1.fastq")
        let reference = root.appendingPathComponent("reference.fasta")
        let request = FullLengthONTMHCGenotypingRunRequest(
            inputFASTQURLs: [input],
            referenceSourceURL: reference,
            outputDirectory: root.appendingPathComponent("genotype.lungfishgenotype", isDirectory: true),
            outputName: "full-length",
            threads: 2,
            minimumLength: 4,
            maximumLength: 12,
            reuseCompatibleCheckpoints: true
        )
        let sampleDirectory = request.outputDirectory.appendingPathComponent("samples/S1", isDirectory: true)
        try FileManager.default.createDirectory(at: sampleDirectory, withIntermediateDirectories: true)
        try "@r1\nACGTACGT\n+\nIIIIIIII\n".write(to: input, atomically: true, encoding: .utf8)
        try ">allele1\nACGTACGT\n".write(to: reference, atomically: true, encoding: .utf8)
        let prepared = sampleDirectory.appendingPathComponent("S1.prepared.fastq")
        let clusters = sampleDirectory.appendingPathComponent("clusters.fasta")
        let alignment = sampleDirectory.appendingPathComponent("clusters.sorted.bam")
        try "@r1\nACGTACGT\n+\nIIIIIIII\n".write(to: prepared, atomically: true, encoding: .utf8)
        try ">cluster1\nACGTACGT\n".write(to: clusters, atomically: true, encoding: .utf8)
        try Data(repeating: 0x41, count: 4_096).write(to: alignment)

        let now = Date()
        let step = FullLengthONTMHCProvenanceStep(
            toolName: "savont", toolVersion: "test", argv: ["savont"], inputs: [prepared],
            outputs: [clusters, alignment], exitStatus: 0, stderr: nil, startedAt: now, completedAt: now
        )
        let result = FullLengthONTMHCSampleResult(
            originalIndex: 0,
            processingRank: 0,
            sample: "S1",
            readCount: 1,
            clustersFASTAURL: clusters,
            clusterRecords: [],
            genotypeRows: [],
            sampleSummary: FullLengthONTMHCSampleSummary(
                sample: "S1", totalInputReads: 1, clusterCount: 0, clusteredReads: 0, assignedReads: 0,
                unmatchedClusters: 0, cdnaClusters: 0, savontPreset: "test", savontStatus: .called,
                savontFallbackReason: nil
            ),
            unmatchedClusters: [],
            cdnaMatchedClusters: [],
            closestMatches: [],
            steps: [step]
        )
        let scheduled = FullLengthONTMHCScheduledSample(
            originalIndex: 0, inputURL: input, sample: "S1", sampleDirectory: sampleDirectory,
            materializedFASTQURL: prepared, readCount: 1
        )
        return Fixture(
            request: request, scheduled: scheduled, preparedFASTQ: prepared, referenceFASTA: reference,
            result: result, alignment: alignment
        )
    }

    /// The test the row names: an output a stopped run overwrote refuses the checkpoint, and the run says why.
    func testAChangedOutputSaysItsFilesChanged() throws {
        let fixture = try makeFixture()
        try fixture.saveCheckpoint()
        try Data(repeating: 0x42, count: 4_096).write(to: fixture.alignment)

        let loaded = try fixture.load()

        XCTAssertNil(loaded.checkpoint)
        XCTAssertEqual(loaded.lines, ["Not reusing saved results for S1: its files changed since they were saved."])
    }

    /// A removed output is a changed file too.
    func testARemovedOutputSaysItsFilesChanged() throws {
        let fixture = try makeFixture()
        try fixture.saveCheckpoint()
        try FileManager.default.removeItem(at: fixture.alignment)

        let loaded = try fixture.load()

        XCTAssertNil(loaded.checkpoint)
        XCTAssertEqual(loaded.lines, ["Not reusing saved results for S1: its files changed since they were saved."])
    }

    /// The upgrade case: a checkpoint of the earlier schema is not reused, and the words do not say files changed.
    func testACheckpointOfTheEarlierSchemaSaysItIsFromAnEarlierVersion() throws {
        let fixture = try makeFixture()
        try fixture.saveCheckpoint()
        let checkpointURL = fixture.pipeline.sampleCheckpointURL(for: "S1", request: fixture.request)
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: checkpointURL)) as? [String: Any]
        )
        object["schemaVersion"] = "full-length-ont-mhc-sample-checkpoint/3"
        object.removeValue(forKey: "outputs")
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]).write(to: checkpointURL)

        let loaded = try fixture.load()

        XCTAssertNil(loaded.checkpoint)
        XCTAssertEqual(loaded.lines, [
            "Not reusing saved results for S1: they were saved by an earlier version of Lungfish, "
                + "or their record cannot be read.",
        ])
    }

    /// Other settings than the save's refuse the checkpoint, and the run names that cause.
    func testOtherSettingsSayTheInputsOrSettingsChanged() throws {
        let fixture = try makeFixture()
        try fixture.saveCheckpoint()

        let loaded = try fixture.load(workerThreads: 2)

        XCTAssertNil(loaded.checkpoint)
        XCTAssertEqual(loaded.lines, [
            "Not reusing saved results for S1: its inputs or settings changed since they were saved.",
        ])
    }

    /// The controls: a reused checkpoint and a sample with no checkpoint write no refusal line.
    func testAReuseAndAFirstRunWriteNoRefusalLine() throws {
        let fixture = try makeFixture()

        let firstRun = try fixture.load()
        XCTAssertNil(firstRun.checkpoint)
        XCTAssertEqual(firstRun.lines, [], "no checkpoint was saved, so nothing was refused")

        try fixture.saveCheckpoint()
        let reuse = try fixture.load()
        XCTAssertEqual(reuse.checkpoint?.result.sample, "S1")
        XCTAssertEqual(reuse.lines, [])
    }
}
