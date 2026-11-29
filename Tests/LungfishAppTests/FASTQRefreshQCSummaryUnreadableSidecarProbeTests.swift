// FASTQRefreshQCSummaryUnreadableSidecarProbeTests.swift - PROBE-T row 1 (FASTQ-DRAWER-UNREADABLE-SIDECAR-LOOP)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishApp
import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow

/// The importer half of FASTQ-DRAWER-UNREADABLE-SIDECAR-LOOP (ruling UX-a item 2). Refresh QC Summary reads the
/// sidecar of a physical FASTQ bundle with `FASTQMetadataStore.load(for:)`, which returns nil on a decode error, and
/// writes `computedStatistics` into a fresh sidecar (`FASTQOperationOutputImporter.swift:1183-1185`). A sidecar that
/// holds the person's sample assignments and one field LGE cannot decode must survive the refresh, as the file or as
/// a set-aside copy beside it.
final class FASTQRefreshQCSummaryUnreadableSidecarProbeTests: XCTestCase {

    func testRefreshQCSummaryKeepsTheBytesOfASidecarItCannotRead() async throws {
        let tempDir = try FASTQOperationTestHelper.makeTempDir(prefix: "FASTQQCUnreadableSidecar")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let bundle = try FASTQOperationTestHelper.makeBundle(named: "pool", in: tempDir)
        try FASTQOperationTestHelper.writeSyntheticFASTQ(to: bundle.fastqURL, readCount: 4, readLength: 30)

        // A sidecar with two sample assignments, then one field of the wrong JSON type.
        var metadata = PersistedFASTQMetadata()
        metadata.demultiplexMetadata = FASTQDemultiplexMetadata(sampleAssignments: [
            FASTQSampleBarcodeAssignment(sampleID: "Patient-07", forwardBarcodeID: "BC01"),
            FASTQSampleBarcodeAssignment(sampleID: "Patient-08", forwardBarcodeID: "BC02"),
        ])
        try FASTQMetadataStore.write(metadata, for: bundle.fastqURL)
        let sidecarURL = FASTQMetadataStore.metadataURL(for: bundle.fastqURL)
        var json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: sidecarURL)) as? [String: Any]
        )
        json["sequencingPlatform"] = 7
        let unreadable = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
        try unreadable.write(to: sidecarURL, options: .atomic)
        XCTAssertThrowsError(try FASTQMetadataStore.loadIfPresent(for: bundle.fastqURL), "the setup is undecodable")
        XCTAssertNotNil(String(data: unreadable, encoding: .utf8)?.range(of: "Patient-07"))

        let reportURL = tempDir.appendingPathComponent("qc-summary.json")
        let report = ProbeQCSummaryReport(inputs: [
            .init(
                input: bundle.bundleURL.path,
                statistics: FASTQDatasetStatistics(
                    readCount: 4, baseCount: 120, meanReadLength: 30, minReadLength: 30, maxReadLength: 30,
                    medianReadLength: 30, n50ReadLength: 30, meanQuality: 40, q20Percentage: 100,
                    q30Percentage: 100, gcContent: 0.5, readLengthHistogram: [30: 4],
                    qualityScoreHistogram: [40: 120], perPositionQuality: []
                )
            ),
        ])
        try JSONEncoder().encode(report).write(to: reportURL, options: .atomic)
        try writeProbeQCSummaryProvenance(reportURL: reportURL, sourceURL: bundle.fastqURL)

        let importer = BundleFASTQOperationImporter(destinationDirectory: tempDir)
        let request = FASTQOperationLaunchRequest.refreshQCSummary(inputURLs: [bundle.bundleURL])
        _ = try await importer.importOutputs(
            at: [reportURL],
            forResolvedRequest: request,
            originalRequest: request,
            outputDirectory: tempDir
        )

        let names = try FileManager.default.contentsOfDirectory(atPath: bundle.bundleURL.path)
        let kept = names.contains { name in
            (try? Data(contentsOf: bundle.bundleURL.appendingPathComponent(name))) == unreadable
        }
        XCTAssertTrue(
            kept,
            "Refresh QC Summary replaced a sidecar it could not read, and the sample assignments are gone. Files: \(names.sorted())"
        )
        let setAside = names.filter { $0.hasPrefix("reads.fastq.lungfish-meta.json.unreadable-") }
        XCTAssertEqual(setAside.count, 1, "the sidecar is set aside beside itself, once. Files: \(names.sorted())")
        let fresh = try XCTUnwrap(FASTQMetadataStore.loadIfPresent(for: bundle.fastqURL), "a fresh sidecar is written")
        XCTAssertEqual(fresh.computedStatistics?.readCount, 4, "the refresh still stores its statistics")
    }
}

private struct ProbeQCSummaryReport: Codable {
    let inputs: [Entry]

    struct Entry: Codable {
        let input: String
        let statistics: FASTQDatasetStatistics
    }
}

private func writeProbeQCSummaryProvenance(reportURL: URL, sourceURL: URL) throws {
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
