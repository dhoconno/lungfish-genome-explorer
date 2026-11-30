// ProvenanceInspectorGenotypeRealLookupTests.swift - The Inspector's lookup finds the record a genotyping run writes
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W6-4 (TTL-ONT-REAL-LOOKUP-UNPINNED). `ProvenanceInspectorAffectedTests` shows the checkpoint-reuse row
// for a record handed to the model, so the row's reach on a real result rests on the Inspector's lookup finding the file
// the genotyping run writes in its result folder. These tests put the record where the run's own request says it goes
// (`FullLengthONTMHCGenotypingRunRequest.provenanceURL`) and load the result bundle through `load(item:)`, the way the
// sidebar does, so a rename of that file to a name the lookup does not read ends the row and fails here.

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow
@testable import LungfishApp

@MainActor
final class ProvenanceInspectorGenotypeRealLookupTests: XCTestCase {
    /// A result folder of `CP2656` and the request of the run that wrote it.
    private func resultBundle() throws -> (bundle: URL, request: FullLengthONTMHCGenotypingRunRequest) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("genotype-real-lookup-\(UUID().uuidString)", isDirectory: true)
        let bundle = dir.appendingPathComponent("CP2656.lungfishgenotype", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let request = FullLengthONTMHCGenotypingRunRequest(
            inputFASTQURLs: [dir.appendingPathComponent("CP2656.fastq")],
            referenceSourceURL: dir.appendingPathComponent("reference.fasta"),
            outputDirectory: bundle
        )
        return (bundle, request)
    }

    /// The record of a run of Preview 2026.11.16, which the checkpoint-reuse row holds, with the steps `steps`.
    private func runRecord(steps: [ProvenanceStep]) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture(workflowName: AffectedResults.RecordName.fullLengthONTMHCGenotype)
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.16 (14223)")
        envelope.steps = steps
        return envelope
    }

    private func savont() -> ProvenanceStep {
        ProvenanceStep(toolName: "savont", toolVersion: "0.1.0", argv: ["savont", "asv"], exitStatus: 0)
    }

    private func reuse() -> ProvenanceStep {
        ProvenanceStep(
            toolName: AffectedResults.genotypeCheckpointReuseStep, toolVersion: "1.0",
            argv: ["lungfish-cli", "fastq", "full-length-ont-mhc-genotype", "reuse-sample-checkpoint", "CP2656"], exitStatus: 0
        )
    }

    /// Loads the bundle the way the sidebar does and returns the model once its lookup has finished.
    private func inspect(_ bundle: URL) async throws -> ProvenanceInspectorViewModel {
        let viewModel = ProvenanceInspectorViewModel()
        viewModel.load(
            item: ProvenanceInspectableItem(
                url: bundle, sidebarType: .genotypeResultBundle, contentMode: .genotype, displayName: "CP2656"
            )
        )
        let finished = await waitUntil(budget: .lookup, pollInterval: .milliseconds(5)) { !viewModel.isLoading }
        XCTAssertTrue(finished, "Timed out waiting for the provenance lookup to complete")
        return viewModel
    }

    private func affectedWords(_ viewModel: ProvenanceInspectorViewModel) -> [String] {
        viewModel.warnings.filter { $0.title == ProvenanceInspectorViewModel.affectedResultsWarningTitle }.map(\.message)
    }

    func testTheRecordOfARunThatReusedASampleShowsTheCheckpointRowThroughTheLookup() async throws {
        let result = try resultBundle()
        let recordURL = result.request.provenanceURL
        XCTAssertEqual(recordURL.deletingLastPathComponent().standardizedFileURL, result.bundle.standardizedFileURL)
        try ProvenanceJSON.encoder.encode(runRecord(steps: [savont(), reuse()])).write(to: recordURL, options: .atomic)
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "TTL-ONT-CHECKPOINT-REUSE" })

        let viewModel = try await inspect(result.bundle)

        XCTAssertEqual(viewModel.summary.workflowName, AffectedResults.RecordName.fullLengthONTMHCGenotype)
        XCTAssertTrue(
            viewModel.summary.sidecarPath?.hasSuffix(recordURL.lastPathComponent) == true,
            "the lookup found the file the run's request names, \(recordURL.lastPathComponent)"
        )
        XCTAssertEqual(affectedWords(viewModel), [row.words])
    }

    func testTheRecordOfARunThatReusedNoSampleShowsNoRowThroughTheLookup() async throws {
        let result = try resultBundle()
        try ProvenanceJSON.encoder.encode(runRecord(steps: [savont()])).write(to: result.request.provenanceURL, options: .atomic)

        let viewModel = try await inspect(result.bundle)

        XCTAssertEqual(viewModel.summary.workflowName, AffectedResults.RecordName.fullLengthONTMHCGenotype, "the record was found")
        XCTAssertEqual(affectedWords(viewModel), [])
    }
}
