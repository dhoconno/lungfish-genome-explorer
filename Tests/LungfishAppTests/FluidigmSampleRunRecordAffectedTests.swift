// FluidigmSampleRunRecordAffectedTests.swift - A Fluidigm sample bundle shows its run's affected row
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane AFF4R, ruling AFF-FILEROUTES item 2. `lungfish fastq ont-fluidigm-samples` writes one record into the run's output
// folder and lists the folder, each sample bundle and each sample FASTQ among its outputs
// (`FastqONTFluidigmSamplesSubcommand.swift:112-121`). A sample bundle holds no record of its own, so FLUIDIGM-CHIMERA-INSERT
// shows on it only when the Inspector's lookup reads the run folder's record for it.

import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow
@testable import LungfishApp

@MainActor
final class FluidigmSampleRunRecordAffectedTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "aff4r-fluidigm-sample")
    }

    override func tearDown() async throws {
        if let root { TestTempDirectory.cleanup(root) }
        try await super.tearDown()
    }

    private func output(_ url: URL, _ format: FileFormat) -> ProvenanceFileDescriptor {
        ProvenanceFileDescriptor(path: url.path, checksumSHA256: String(repeating: "c", count: 64), fileSize: 16,
                                 format: format, role: .output)
    }

    func testASampleBundleOfARunAtBuild15288ShowsTheAffectedRow() async throws {
        let run = root.appendingPathComponent("fluidigm-run", isDirectory: true)
        let sample = run.appendingPathComponent("S1.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: sample, withIntermediateDirectories: true)
        let reads = sample.appendingPathComponent("S1.fastq")
        try "@r1\nACGT\n+\nIIII\n".write(to: reads, atomically: true, encoding: .utf8)
        // The run's one record in its output folder, at build 15288, listing the folder, the sample bundle and its FASTQ.
        var record = ProvenanceEnvelope.fixture(workflowName: AffectedResults.RecordName.ontFluidigmSamples)
        record.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.23 (15288)")
        record.outputs = [output(run, .unknown), output(sample, .unknown), output(reads, .fastq)]
        try ProvenanceWriter(signingProvider: nil).write(record, to: run)

        let model = ProvenanceInspectorViewModel()
        model.load(item: ProvenanceInspectableItem(url: sample, sidebarType: .fastqBundle, contentMode: .fastq,
                                                   displayName: "S1"))
        let finished = await waitUntil(budget: .lookup, pollInterval: .milliseconds(5)) { !model.isLoading }
        XCTAssertTrue(finished, "the lookup ends")

        XCTAssertEqual(model.resolvedSidecarURL?.standardizedFileURL,
                       run.appendingPathComponent(ProvenanceRecorder.provenanceFilename).standardizedFileURL,
                       "the sample reads its run folder's record")
        let words = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "FLUIDIGM-CHIMERA-INSERT" }).words
        let title = ProvenanceInspectorViewModel.affectedResultsWarningTitle
        XCTAssertTrue(model.warnings.contains { $0.title == title && $0.message == words },
                      "warnings: \(model.warnings.map { "\($0.title): \($0.message)" })")
    }
}
