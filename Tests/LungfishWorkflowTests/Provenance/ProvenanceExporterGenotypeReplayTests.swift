// ProvenanceExporterGenotypeReplayTests.swift - A genotyping run's script runs the run's command once
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// GENOTYPE-REPLAY-SCRIPT-REPEATS-RUN-COMMAND (backlog-zero lane W3A-11, review X2-6:123). A genotyping run that reuses
// a sample's saved results records one step per reused sample, and each of those steps keeps the argv of the whole
// run (`sampleCheckpointReuseStep`). The shell script of the run's record replays each step's argv
// (`ProvenanceExporter.replayArguments`), so the probe counts the lines that run
// `fastq full-length-ont-mhc-genotype` in the script of a run with no reused sample and of one with two.

import XCTest
@testable import LungfishWorkflow

final class ProvenanceExporterGenotypeReplayTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("provenance-exporter-genotype-replay-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// The record of a run over three samples, the first `reused` of them taken from their saved checkpoints, written
    /// the way the pipeline writes it: one savont step per fresh sample, one reuse step per reused sample, and the
    /// cohort alignment of every sample's clusters.
    private func runRecord(reused: Int) throws -> ProvenanceEnvelope {
        let samples = ["S1", "S2", "S3"]
        let inputs = try samples.map { try file("\($0).fastq", "@r1\nACGTACGT\n+\nIIIIIIII\n") }
        let reference = try file("reference.fasta", ">ref\nACGTACGTACGT\n")
        let request = FullLengthONTMHCGenotypingRunRequest(
            inputFASTQURLs: inputs,
            referenceSourceURL: reference,
            outputDirectory: root.appendingPathComponent("genotype.lungfishgenotype", isDirectory: true),
            outputName: "full-length",
            threads: 2,
            minimumLength: 4,
            maximumLength: 12,
            reuseCompatibleCheckpoints: reused > 0
        )
        let pipeline = FullLengthONTMHCGenotypingPipeline()
        let now = Date()
        var steps: [FullLengthONTMHCProvenanceStep] = []
        var clusters: [URL] = []
        for (index, sample) in samples.enumerated() {
            let clustersURL = try file("genotype.lungfishgenotype/samples/\(sample)/clusters.fasta", ">c1\nACGTACGT\n")
            clusters.append(clustersURL)
            let savont = FullLengthONTMHCProvenanceStep(
                toolName: "savont", toolVersion: "0.3.0",
                argv: ["savont", "--input", inputs[index].path, "--output", clustersURL.path],
                inputs: [inputs[index]], outputs: [clustersURL], exitStatus: 0, stderr: nil,
                startedAt: now, completedAt: now
            )
            guard index < reused else {
                steps.append(savont)
                continue
            }
            let checkpoint = pipeline.sampleCheckpointURL(for: sample, request: request)
            try FileManager.default.createDirectory(at: checkpoint.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "{}".write(to: checkpoint, atomically: true, encoding: .utf8)
            steps.append(pipeline.sampleCheckpointReuseStep(
                checkpointURL: checkpoint, request: request, result: sampleResult(sample, index: index, step: savont)
            ))
        }
        let bam = try file("genotype.lungfishgenotype/alignments/cohort.bam", "BAM")
        steps.append(FullLengthONTMHCProvenanceStep(
            toolName: "minimap2", toolVersion: "2.28",
            argv: ["minimap2", "-a", "-o", bam.path, reference.path] + clusters.map(\.path),
            inputs: [reference] + clusters, outputs: [bam], exitStatus: 0, stderr: nil,
            startedAt: now, completedAt: now
        ))

        var builder = try ProvenanceRunBuilder(
            workflowName: "lungfish fastq full-length-ont-mhc-genotype",
            workflowVersion: "2026.11.24",
            toolName: "lungfish-cli",
            toolVersion: "2026.11.24"
        )
        .argv(request.argv)
        .durableReplayArgv(request.argv)
        .runtime(ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.24"))
        .input(reference, format: .fasta, role: .reference)
        .output(bam, format: .bam, role: .output)
        for input in inputs {
            builder = try builder.input(input, format: .fastq, role: .input)
        }
        for step in steps {
            builder = builder.step(try step.provenanceStep())
        }
        return try builder.complete(exitStatus: 0, startedAt: now, endedAt: now)
    }

    private func sampleResult(_ sample: String, index: Int, step: FullLengthONTMHCProvenanceStep) -> FullLengthONTMHCSampleResult {
        FullLengthONTMHCSampleResult(
            originalIndex: index,
            processingRank: index,
            sample: sample,
            readCount: 1,
            clustersFASTAURL: step.outputs[0],
            clusterRecords: [],
            genotypeRows: [],
            sampleSummary: FullLengthONTMHCSampleSummary(
                sample: sample, totalInputReads: 1, clusterCount: 1, clusteredReads: 1, assignedReads: 0,
                unmatchedClusters: 0, cdnaClusters: 0, savontPreset: "test", savontStatus: .called,
                savontFallbackReason: nil
            ),
            unmatchedClusters: [],
            cdnaMatchedClusters: [],
            closestMatches: [],
            steps: [step]
        )
    }

    private func file(_ relative: String, _ contents: String) throws -> URL {
        let url = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// The shell script the export writes for `record`, by the route File > Export Provenance and
    /// `lungfish provenance export` take.
    private func shellScript(_ record: ProvenanceEnvelope) throws -> String {
        let folder = root.appendingPathComponent("export-\(UUID().uuidString)", isDirectory: true)
        let bundle = try ProvenanceExporter(signingProvider: nil).exportBundle(
            record, format: .shell, to: folder, sourceSidecarURL: nil, allowUnpinned: true
        )
        return try String(contentsOf: bundle.primaryArtifactURL, encoding: .utf8)
    }

    /// The script lines that run the genotyping command, leaving out comments.
    private func runCommandLines(_ script: String) -> [Substring] {
        script.split(separator: "\n").filter {
            !$0.hasPrefix("#") && $0.contains("fastq full-length-ont-mhc-genotype")
        }
    }

    func testTheScriptOfARunWithNoReusedSampleRunsTheGenotypingCommandAtMostOnce() throws {
        let script = try shellScript(try runRecord(reused: 0))

        XCTAssertLessThanOrEqual(runCommandLines(script).count, 1, script)
        XCTAssertTrue(script.contains("savont --input"), script)
    }

    /// The defect the probe looks for: one replay of the whole run for each reused sample.
    func testTheScriptOfARunWithTwoReusedSamplesRunsTheGenotypingCommandOnce() throws {
        let script = try shellScript(try runRecord(reused: 2))

        XCTAssertEqual(runCommandLines(script).count, 1, script)
    }
}
