// VariantAttachKeepsRootRecordTests.swift - A VCF attach leaves the record at the root of a reference bundle alone
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero lane X1-6, AFFECTED-ROW-LOST-WHEN-LATER-WRITER-REPLACES-RECORD (S3). The row says a variant attach to a
// bundle root replaces the extraction or import record. The attach writes its record beside the new track
// (`variants/<track>.lungfish-provenance.json`, `VCFBundleVariantImport.provenanceRelativePath`), so this pin holds that
// the root record keeps its bytes. It read green on unchanged code: the fault is not in the variant attach.

import Foundation
import XCTest
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow

extension UnsignedWriterFamiliesSigningTests {
    /// Pin. The extraction record at the bundle root has the same bytes after a VCF attach, and the attach's own record is
    /// the one beside its track.
    func testAVariantAttachLeavesTheRootRecordOfTheBundleAsItWas() throws {
        let bundleURL = try makeVariantBundle()
        let rootRecordURL = bundleURL.appendingPathComponent(ProvenanceWriter.provenanceFilename)
        let started = Date(timeIntervalSince1970: 1_800_000_000)
        let argv = ["lungfish-cli", "extract", "sequence", "--bundle", "Source.lungfishref", "--region", "chr1:1-1000"]
        let record = try ProvenanceRunBuilder(
            workflowName: "lungfish extract sequence",
            workflowVersion: "2026.11.16",
            toolName: "lungfish-cli",
            toolVersion: "2026.11.16"
        )
        .argv(argv)
        .options(explicit: ["region": .string("chr1:1-1000")], defaults: [:], resolved: [:])
        .runtime(ProvenanceRuntimeIdentity())
        .step(ProvenanceStep(
            toolName: "lungfish-cli",
            toolVersion: "2026.11.16",
            argv: argv,
            exitStatus: 0,
            wallTimeSeconds: 3,
            startedAt: started,
            completedAt: started.addingTimeInterval(3)
        ))
        .output(bundleURL.appendingPathComponent("manifest.json"), format: .json, role: .output)
        .complete(exitStatus: 0, startedAt: started, endedAt: started.addingTimeInterval(3))
        try ProvenanceWriter(signingProvider: nil).write(record, toSidecar: rootRecordURL)
        let rootBytes = try Data(contentsOf: rootRecordURL)

        let vcfURL = root.appendingPathComponent("calls.vcf")
        try Self.variantVCFText.write(to: vcfURL, atomically: true, encoding: .utf8)
        let result = try VCFBundleVariantImport.attachInProcess(
            VCFBundleVariantImport.Request(vcfURL: vcfURL, bundleURL: bundleURL)
        ) { _ in
            let step = StepExecution(
                toolName: "fixture", toolVersion: "1", command: ["fixture"], inputs: [], outputs: [], exitCode: 0
            )
            return WorkflowRun(
                name: "VCF attach fixture", endTime: Date(), status: .completed, steps: [step], parameters: [:]
            ).canonicalEnvelope()
        }

        XCTAssertNotEqual(result.provenanceURL.standardizedFileURL, rootRecordURL.standardizedFileURL)
        XCTAssertEqual(try Data(contentsOf: rootRecordURL), rootBytes, "the root record keeps its bytes")
        let after = try XCTUnwrap(ProvenanceEnvelopeReader.load(fromSidecar: rootRecordURL))
        XCTAssertEqual(after.workflowName, "lungfish extract sequence")
        XCTAssertEqual(after.steps.map(\.argv), [argv])
    }
}
