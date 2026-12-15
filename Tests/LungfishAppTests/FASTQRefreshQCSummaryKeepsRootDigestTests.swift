// FASTQRefreshQCSummaryKeepsRootDigestTests.swift - Refresh QC Summary keeps a virtual barcode's root digest
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishApp
import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow

/// Review L8 SWIFT SF2 and BIO SF1. Refresh QC Summary rewrites a derived bundle's manifest field by field
/// (`FASTQOperationOutputImporter.applyQCSummaryReport`). It passed no `rootDigest`, so a QC summary of a virtual barcode
/// dropped the digest its demultiplexing recorded, and every later rebuild of the barcode went unchecked with no word.
final class FASTQRefreshQCSummaryKeepsRootDigestTests: XCTestCase {

    func testARefreshOfAVirtualBarcodeKeepsItsRootDigest() async throws {
        let tempDir = try FASTQOperationTestHelper.makeTempDir(prefix: "FASTQQCRootDigest")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let barcode = tempDir.appendingPathComponent("barcode01.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: barcode, withIntermediateDirectories: true)
        try "r1\n".write(to: barcode.appendingPathComponent("read-ids.txt"), atomically: true, encoding: .utf8)
        let preview = barcode.appendingPathComponent("preview.fastq")
        try "@r1\nACGTACGTAC\n+\nIIIIIIIIII\n".write(to: preview, atomically: true, encoding: .utf8)
        let digest = FASTQRootDigest(files: [
            .init(path: "reads.fastq", byteCount: 1_234, value: String(repeating: "ab", count: 32)),
        ])
        let operation = FASTQDerivativeOperation(kind: .demultiplex, toolUsed: "cutadapt")
        try FASTQBundle.saveDerivedManifest(FASTQDerivedBundleManifest(
            name: "barcode01",
            parentBundleRelativePath: "@/run.lungfishfastq",
            rootBundleRelativePath: "@/run.lungfishfastq",
            rootFASTQFilename: "reads.fastq",
            payload: .demuxedVirtual(
                barcodeID: "barcode01", readIDListFilename: "read-ids.txt", previewFilename: "preview.fastq",
                trimPositionsFilename: nil
            ),
            lineage: [operation],
            operation: operation,
            cachedStatistics: .empty,
            pairingMode: .singleEnd,
            rootDigest: digest
        ), in: barcode)
        XCTAssertEqual(FASTQBundle.loadDerivedManifest(in: barcode)?.rootDigest, digest, "the setup records the digest")

        let reportURL = tempDir.appendingPathComponent("qc-summary.json")
        let report = RootDigestQCSummaryReport(inputs: [
            .init(
                input: barcode.path,
                statistics: FASTQDatasetStatistics(
                    readCount: 1, baseCount: 10, meanReadLength: 10, minReadLength: 10, maxReadLength: 10,
                    medianReadLength: 10, n50ReadLength: 10, meanQuality: 40, q20Percentage: 100,
                    q30Percentage: 100, gcContent: 0.5, readLengthHistogram: [10: 1],
                    qualityScoreHistogram: [40: 10], perPositionQuality: []
                )
            ),
        ])
        try JSONEncoder().encode(report).write(to: reportURL, options: .atomic)
        try writeRootDigestQCSummaryProvenance(reportURL: reportURL, sourceURL: preview)

        let importer = BundleFASTQOperationImporter(destinationDirectory: tempDir)
        let request = FASTQOperationLaunchRequest.refreshQCSummary(inputURLs: [barcode])
        _ = try await importer.importOutputs(
            at: [reportURL],
            forResolvedRequest: request,
            originalRequest: request,
            outputDirectory: tempDir
        )

        let saved = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: barcode))
        XCTAssertEqual(saved.cachedStatistics.readCount, 1, "the refresh stores its statistics")
        XCTAssertEqual(saved.rootDigest, digest, "the refresh dropped the root digest, so later rebuilds go unchecked")
    }
}

private struct RootDigestQCSummaryReport: Codable {
    let inputs: [Entry]

    struct Entry: Codable {
        let input: String
        let statistics: FASTQDatasetStatistics
    }
}

private func writeRootDigestQCSummaryProvenance(reportURL: URL, sourceURL: URL) throws {
    let startedAt = Date()
    let completedAt = startedAt.addingTimeInterval(0.1)
    let argv = ["lungfish-cli", "fastq", "qc-summary", sourceURL.path, "--output", reportURL.path]
    let step = try ProvenanceStep(
        toolName: "lungfish fastq qc-summary",
        toolVersion: WorkflowRun.currentAppVersion,
        argv: argv,
        inputs: [ProvenanceFileDescriptor.file(url: sourceURL, format: .fastq, role: .input)],
        outputs: [ProvenanceFileDescriptor.file(url: reportURL, format: .json, role: .output)],
        exitStatus: 0,
        wallTimeSeconds: 0.1,
        startedAt: startedAt,
        completedAt: completedAt
    )
    let envelope = try ProvenanceRunBuilder(
        workflowName: "lungfish fastq qc-summary",
        workflowVersion: WorkflowRun.currentAppVersion,
        toolName: "lungfish fastq qc-summary",
        toolVersion: WorkflowRun.currentAppVersion
    )
    .argv(argv)
    .options(
        explicit: ["output": .string(reportURL.path)],
        defaults: [:],
        resolved: ["output": .string(reportURL.path)]
    )
    .runtime(ProvenanceRuntimeIdentity())
    .step(step)
    .complete(exitStatus: 0, startedAt: startedAt, endedAt: completedAt)

    try ProvenanceWriter(signingProvider: nil).write(
        envelope,
        toSidecar: ProvenanceRecorder.fileSidecarURL(for: reportURL)
    )
}
