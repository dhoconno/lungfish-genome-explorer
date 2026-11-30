// FullLengthONTMHCCheckpointReuseStepArgvTests.swift
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

/// CKPT-REUSE-STEP-NOT-A-COMMAND. A run that reuses a sample's saved results records a step for the reuse. The step named
/// `reuse-sample-checkpoint`, a subcommand the CLI does not have, so the command it recorded could not be run again. The step
/// now records the argv of the genotype command that ran, which the CLI's parser reads, and the saved checkpoint stays an
/// input of the step.
final class FullLengthONTMHCCheckpointReuseStepArgvTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("full-length-ont-mhc-reuse-step-argv-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private struct Run {
        let request: FullLengthONTMHCGenotypingRunRequest
        let checkpoint: URL
        let result: FullLengthONTMHCSampleResult
        let clusters: URL
    }

    /// One finished sample, S1, with its checkpoint, and the request of the run that reuses it.
    private func makeRun() throws -> Run {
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
        let clusters = sampleDirectory.appendingPathComponent("clusters.fasta")
        try ">cluster1\nACGTACGT\n".write(to: clusters, atomically: true, encoding: .utf8)

        let now = Date()
        let step = FullLengthONTMHCProvenanceStep(
            toolName: "savont", toolVersion: "test", argv: ["savont"], inputs: [], outputs: [clusters],
            exitStatus: 0, stderr: nil, startedAt: now, completedAt: now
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
        let checkpoint = FullLengthONTMHCGenotypingPipeline().sampleCheckpointURL(for: "S1", request: request)
        return Run(request: request, checkpoint: checkpoint, result: result, clusters: clusters)
    }

    /// The step the pipeline records when the run reuses the checkpoint.
    private func reuseStep(_ run: Run) -> FullLengthONTMHCProvenanceStep {
        FullLengthONTMHCGenotypingPipeline().sampleCheckpointReuseStep(
            checkpointURL: run.checkpoint, request: run.request, result: run.result
        )
    }

    /// The defect. The step recorded `lungfish-cli fastq full-length-ont-mhc-genotype reuse-sample-checkpoint S1
    /// --checkpoint <path>`, and now it records the argv of the run.
    func testTheReuseStepRecordsTheArgvOfTheRunNotACommandThatDoesNotExist() throws {
        let run = try makeRun()

        let step = reuseStep(run)

        XCTAssertEqual(step.argv, run.request.argv)
        XCTAssertFalse(step.argv.contains("reuse-sample-checkpoint"))
        XCTAssertFalse(step.argv.contains("--checkpoint"))
    }

    /// The recorded command is one the CLI's own parser reads, as the command of the run it came from.
    func testTheReuseStepArgvParsesWithTheCLIsParser() throws {
        let run = try makeRun()

        let step = reuseStep(run)

        let parsed = try LungfishCLI.parseAsRoot(Array(step.argv.dropFirst()))
        let command = try XCTUnwrap(parsed as? FastqFullLengthONTMHCGenotypingSubcommand)
        XCTAssertEqual(command.inputs, run.request.inputFASTQURLs.map(\.path))
        XCTAssertEqual(command.reference, run.request.referenceSourceURL.path)
        XCTAssertEqual(command.outputDir, run.request.outputDirectory.path)
        XCTAssertTrue(command.reuseCompatibleCheckpoints, "the run that reused the checkpoint asked to reuse")
    }

    /// The checkpoint stays an input of the step and the sample's files stay its outputs, with the name that marks the
    /// reuse for the affected-results row (`AffectedResults+S1Sweep`), which reads the tool name and never the argv.
    func testTheCheckpointStaysAnInputAndTheStepKeepsItsNameAndOutputs() throws {
        let run = try makeRun()

        let step = reuseStep(run)

        XCTAssertEqual(step.inputs, [run.checkpoint])
        XCTAssertEqual(step.outputs, [run.clusters])
        XCTAssertEqual(step.toolName, "lungfish full-length ONT MHC sample checkpoint reuse")
        XCTAssertEqual(step.exitStatus, 0)
    }
}
