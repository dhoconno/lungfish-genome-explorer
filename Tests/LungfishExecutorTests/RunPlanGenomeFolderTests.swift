// RunPlanGenomeFolderTests.swift - The genome folder of the STAR index step exists before STAR starts (backlog zero
// 2026-11-29, lane X6-2, STAR-273A-GENOME-FOLDER-NOT-MADE)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishPortable
import XCTest
@testable import LungfishExecutor

/// STAR 2.7.3a makes no genome folder and exits 109 when `--genomeDir` is missing, so `star-index/` must exist before the
/// step starts. The built executor makes the folder of every output a step declares before it starts the step
/// (`PlanRunner.runStep`), and the index step declares each file of the index and its log under `star-index/`. A stand-in
/// `STAR` that behaves as 2.7.3a does proves it through `run --plan`. The files are those of `STARIndexPlan.indexFiles`,
/// which `STARIndexPlanTests` pins for the plan itself.
final class RunPlanGenomeFolderTests: XCTestCase {
    private static let files = [
        "Genome", "SA", "SAindex", "chrLength.txt", "chrName.txt", "chrNameLength.txt", "chrStart.txt", "exonGeTrInfo.tab",
        "exonInfo.tab", "geneInfo.tab", "genomeParameters.txt", "sjdbInfo.txt", "sjdbList.fromGTF.out.tab", "sjdbList.out.tab",
        "transcriptInfo.tab",
    ]

    /// The work folder holds `star-index/` when the STAR step starts, so a STAR that makes no folder of its own runs.
    func testTheGenomeFolderExistsBeforeAStandInOfStar273aStarts() throws {
        var fixture = try RunPlanFixture()
        let star = try fixture.addTool("STAR", """
        if [ ! -d star-index ]; then
          echo "EXITING because of fatal ERROR: could not create output file star-index/Log.out" >&2
          exit 109
        fi
        for name in \(Self.files.joined(separator: " ")); do printf '%s' "$name" > "star-index/$name"; done
        printf 'Log.out' > star-index/Log.out
        """)
        let manifest = try fixture.writeManifest()
        let outputs = Self.files.map { "star-index/\($0)" } + ["star-index/Log.out"]
        var policy = Dictionary(uniqueKeysWithValues: outputs.dropLast().map { ($0, PlanOutputPolicy.staged) })
        policy["star-index/Log.out"] = .home
        // A schema 2 plan with no input pins at least one reference entry, as the index plan pins the genome and the GTF.
        let setID = "stand-in-set-0001"
        let genome = ">t1\nACGT\n"
        let genomePath = "references/\(setID)/genome/genome.fa"
        try FileManager.default.createDirectory(
            atPath: fixture.planFolder + "/references/\(setID)/genome", withIntermediateDirectories: true)
        try RunPlanFixture.write(genome, to: fixture.planFolder + "/" + genomePath)
        let reference = PlanEntry(
            role: .reference, relativePath: genomePath, sha256: PortableDigest.sha256Hex(of: Data(genome.utf8)),
            size: Int64(genome.utf8.count), reference: PlanReferenceIdentity(setID: setID, path: "genome/genome.fa"))
        let plan = ExecutionPlan(
            entries: [fixture.executorEntry, reference],
            executor: PlanExecutorBuild(
                lgeVersion: "test", lgeCommit: RunPlanFixture.zeros, targetTriple: "test", toolchainID: "test",
                toolchainSHA256: RunPlanFixture.zeros, staticLinuxSDKID: "test", staticLinuxSDKSHA256: RunPlanFixture.zeros
            ),
            imageManifest: manifest.pin, tools: [star], recipe: nil,
            pipeline: PlanPipeline(
                id: "star-index", version: 1, preset: PlanPipelinePreset(id: "star-index", name: "STAR index on Linux"),
                modality: nil, route: nil, referenceSet: PlanPipelineReferenceSet(id: setID, layout: .lge),
                settings: []
            ),
            sample: nil, storage: nil, clumping: nil, graceSeconds: 5,
            steps: [PlanStep(
                id: "star-index", title: "Build the STAR index", kind: .tool, tool: star,
                arguments: ["--runMode", "genomeGenerate", "--genomeDir", "star-index", "--outFileNamePrefix", "star-index/"],
                deadlineSeconds: ExecutionPlan.maximumDeadlineSeconds, inputs: [], outputs: outputs, outputPolicy: policy
            )]
        )
        let path = fixture.planFolder + "/plan.json"
        try plan.encoded().write(to: URL(fileURLWithPath: path))
        let run = try fixture.run(path, ["--image-manifest", manifest.path])
        let record = try XCTUnwrap(run.record, run.stderr)
        XCTAssertEqual(record.outcome, .succeeded, record.reason ?? run.stderr)
        let step = try XCTUnwrap(record.steps.first, record.reason ?? run.stderr)
        XCTAssertEqual(step.toolExitCode, 0, "STAR 2.7.3a exits 109 when star-index/ is missing. \(step.stderrTail)")
        XCTAssertEqual(step.outputs.map(\.path), outputs)
        XCTAssertTrue(fixture.exists("star-index"), "the work folder holds the genome folder")
    }
}
