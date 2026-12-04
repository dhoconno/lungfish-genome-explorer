// FullLengthONTMHCProvenanceNameTests.swift - The pipeline reads its run record under the name the run writes it
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// TTL-ONT-PIPELINE-WRITE-NAME-UNPINNED. The run writes its record at `request.provenanceURL`, which is the result folder
// and `FullLengthONTMHCGenotypingRunRequest.provenanceFilename`, the name the Inspector and the record lookup read
// (GENOTYPE-IMPORT-HIDES-TTL-ROW). The pipeline's own later steps spell the name out at eight places. These tests write
// a record under the shared name and show two of those steps find it, so a rename on one side turns them red. D6: no
// MHC file changes here, and no result byte moves.

import Foundation
import XCTest
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow

final class FullLengthONTMHCProvenanceNameTests: XCTestCase {
    private var root: URL!
    private var staged: URL!
    private var finalFolder: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("mhc-provenance-name-\(UUID().uuidString)", isDirectory: true)
        staged = root.appendingPathComponent("staged", isDirectory: true)
        finalFolder = root.appendingPathComponent("final", isDirectory: true)
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: finalFolder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func writeRecord(in folder: URL) throws {
        let step = StepExecution(
            toolName: "fixture", toolVersion: "1", command: ["fixture"], inputs: [], outputs: [], exitCode: 0)
        let run = WorkflowRun(
            name: "Full-length MHC fixture", endTime: Date(), status: .completed, steps: [step], parameters: [:])
        try ProvenanceWriter().write(
            run.canonicalEnvelope(),
            toSidecar: folder.appendingPathComponent(FullLengthONTMHCGenotypingRunRequest.provenanceFilename))
    }

    /// The name the run writes, which a result made by an earlier build carries too.
    func testTheRunWritesItsRecordUnderTheOneSharedName() {
        XCTAssertEqual(
            FullLengthONTMHCGenotypingRunRequest.provenanceFilename, "full-length-ont-mhc-genotyping-provenance.json")
    }

    /// A failed run's record is read from the staged folder, else from the final folder of a new result.
    func testAFailedRunReadsTheRecordWrittenUnderTheSharedName() throws {
        let pipeline = FullLengthONTMHCGenotypingPipeline()
        try writeRecord(in: staged)
        XCTAssertNotNil(
            pipeline.loadPartialFailureEnvelope(stagedOutputURL: staged, finalOutputURL: finalFolder, finalExistedBeforeRun: true),
            "the staged record under \(FullLengthONTMHCGenotypingRunRequest.provenanceFilename)")

        try FileManager.default.removeItem(
            at: staged.appendingPathComponent(FullLengthONTMHCGenotypingRunRequest.provenanceFilename))
        try writeRecord(in: finalFolder)
        XCTAssertNotNil(
            pipeline.loadPartialFailureEnvelope(stagedOutputURL: staged, finalOutputURL: finalFolder, finalExistedBeforeRun: false),
            "the final record under \(FullLengthONTMHCGenotypingRunRequest.provenanceFilename)")
    }

    /// Publishing rewrites the staged folder's path to the final one inside the record written under the shared name.
    func testPublishingRewritesThePathsInTheRecordWrittenUnderTheSharedName() throws {
        let record = staged.appendingPathComponent(FullLengthONTMHCGenotypingRunRequest.provenanceFilename)
        let stagedCalls = staged.standardizedFileURL.appendingPathComponent("calls.csv").path
        try JSONSerialization.data(withJSONObject: ["output": stagedCalls]).write(to: record)

        try FullLengthONTMHCGenotypingPipeline().finalizeStagedBundleMetadata(stagedOutputURL: staged, finalOutputURL: finalFolder)

        let rewritten = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: record)) as? [String: String])
        XCTAssertEqual(rewritten["output"], finalFolder.standardizedFileURL.appendingPathComponent("calls.csv").path)
    }
}
