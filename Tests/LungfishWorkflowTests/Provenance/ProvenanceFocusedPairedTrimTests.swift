// ProvenanceFocusedPairedTrimTests.swift - The sidecar of a paired trim's output, as `focusedOnOutput` writes it
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// FASTP-PAIRED-SIDECAR-SCRATCH-INPUTS (backlog-zero lane W3A-11). A paired `fastq trim` splits the bundle's reads into
// a `.fastp-pairs-<id>` folder, runs fastp there, re-interleaves fastp's outputs and gzips them into the output, then
// removes the folder. The run's record holds the three steps, and no step reads the bundle's file, because the split
// is not a step. `focusedOnOutput` keeps only the gzip step, so the output's sidecar names `interleaved.fastq`, which
// is gone, and not the fastp step. The record below has the shape `lungfish-cli fastq trim <bundle> -o out.fastq.gz`
// wrote on 2026-12-04. Following the gzip step back through the steps that wrote its inputs reaches fastp, whose inputs
// are split files that no step wrote, so `focusedOnOutput` alone cannot reach the bundle's file. The lane wrote
// MOVE TO DECIDE, and the expected failures below hold the fault until that decision lands.

import XCTest
@testable import LungfishWorkflow

final class ProvenanceFocusedPairedTrimTests: XCTestCase {
    private static let bundleReads = "/project/Imports/test.lungfishfastq/test.fastq.gz"
    private static let scratch = "/work/.fastp-pairs-46B12B7B"
    private static let output = file("/work/out.fastq.gz", "gz", role: .output)

    private static func file(_ path: String, _ digest: String, role: FileRole = .input) -> ProvenanceFileDescriptor {
        ProvenanceFileDescriptor(path: path, checksumSHA256: digest, fileSize: 1, role: role)
    }

    /// The run's record, with the steps of the paired runner (`FastpPairedRunner`) and the bundle's reads as its input.
    private static func pairedTrimRecord() -> ProvenanceEnvelope {
        let seeded = ["R1", "R2"].map { file("\(scratch)/in_seeded_\($0).fastq", "seeded\($0)") }
        let trimmed = ["R1", "R2"].map { file("\(scratch)/out_\($0).fastq", "out\($0)", role: .output) }
        let interleaved = file("\(scratch)/interleaved.fastq", "interleaved", role: .output)
        let steps = [
            ProvenanceStep(
                toolName: "fastp", toolVersion: "1.0.1",
                argv: ["fastp", "-i", seeded[0].path, "-I", seeded[1].path, "-o", trimmed[0].path, "-O", trimmed[1].path],
                inputs: seeded, outputs: trimmed, exitStatus: 0
            ),
            ProvenanceStep(
                toolName: "lungfish fastq trim interleave", toolVersion: "2026.11.24",
                argv: ["lungfish-cli", "fastq", "interleave", "--in1", trimmed[0].path, "--in2", trimmed[1].path, "-o", interleaved.path],
                inputs: trimmed.map { $0.withRole(.input) }, outputs: [interleaved], exitStatus: 0
            ),
            ProvenanceStep(
                toolName: "/usr/bin/gzip", toolVersion: "system", argv: ["/usr/bin/gzip", "-c", interleaved.path],
                inputs: [interleaved.withRole(.input)], outputs: [output], exitStatus: 0
            ),
        ]
        let reads = file(bundleReads, "bundle")
        return ProvenanceEnvelope(
            workflowName: "lungfish fastq trim", toolName: "lungfish-cli", toolVersion: "2026.11.24",
            argv: ["lungfish-cli", "fastq", "trim", "/project/Imports/test.lungfishfastq", "-o", output.path],
            files: [reads, output] + steps.flatMap { $0.inputs + $0.outputs },
            output: output, outputs: [output], steps: steps, exitStatus: 0
        )
    }

    /// Today's sidecar keeps only the gzip step and names the scratch file it read.
    func testTheSidecarOfAPairedTrimKeepsOnlyTheGzipStepToday() {
        let focused = Self.pairedTrimRecord().focusedOnOutput(Self.output)

        XCTAssertEqual(focused.steps.map(\.toolName), ["/usr/bin/gzip"])
        XCTAssertEqual(focused.files.filter { $0.role == .input }.map(\.path), ["\(Self.scratch)/interleaved.fastq"])
    }

    /// What the sidecar should hold: the fastp step, and the bundle's reads as the only input it names, with no file of
    /// the removed scratch folder.
    func testTheSidecarOfAPairedTrimNamesTheBundlesReadsAndTheFastpStep() {
        let focused = Self.pairedTrimRecord().focusedOnOutput(Self.output)

        XCTExpectFailure("FASTP-PAIRED-SIDECAR-SCRATCH-INPUTS: MOVE TO DECIDE (lane W3A-11)")
        XCTAssertTrue(focused.steps.contains { $0.toolName == "fastp" }, "\(focused.steps.map(\.toolName))")
        XCTAssertEqual(focused.files.filter { $0.role == .input }.map(\.path), [Self.bundleReads])
        XCTAssertFalse(
            focused.steps.flatMap(\.inputs).contains { $0.path.hasPrefix(Self.scratch) },
            "\(focused.steps.flatMap(\.inputs).map(\.path))"
        )
    }
}
