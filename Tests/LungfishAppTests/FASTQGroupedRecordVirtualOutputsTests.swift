// FASTQGroupedRecordVirtualOutputsTests.swift - Which record of a grouped result the dispatcher keeps
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X7-3, the manager's row DEMUX-GROUPED-FLOOR-TEST-GAPS (X7-2 review R3, option 1). The dispatcher keeps
// the record a command wrote into the run folder only when it names every output file. A virtual child holds no FASTQ for
// that record to name, so a demultiplex of one dataset into virtual children lost its `chanceFloor` block to the
// dispatcher's own record. Option 1 leaves the files of virtual children out of the comparison, and these cases hold
// its three conditions: only the comparison, only a child whose manifest says it is virtual, and only for one command.
// The stand-in that drives the whole service for the fix itself is in FASTQDemultiplexGroupedInputsTests.

import Foundation
import XCTest
@testable import LungfishApp
import LungfishCore
@testable import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class FASTQGroupedRecordVirtualOutputsTests: XCTestCase {
    private var root: URL!
    private var group: URL!
    private var reads: URL!
    private let appRecordTool = "Lungfish Grouped FASTQ Operation"

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "grouped-record-virtual")
        group = root.appendingPathComponent("group", isDirectory: true)
        try FileManager.default.createDirectory(at: group, withIntermediateDirectories: true)
        reads = root.appendingPathComponent("reads.fastq")
        try FASTQOperationTestHelper.writeSyntheticFASTQ(to: reads, readCount: 2, readLength: 20)
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    /// Conditions (a) and (b). One command, a plain child whose FASTQ the command's record does not name. The child has
    /// no manifest, so it is not virtual, its FASTQ stays in what the record must name, and the dispatcher's record is
    /// written. A child with no primary FASTQ is not taken for a virtual one.
    func testAPlainChildTheCommandsRecordDoesNotNameGetsTheDispatchersRecord() throws {
        let plain = try FASTQOperationTestHelper.makeBundle(named: "filtered-a", in: group)
        try FASTQOperationTestHelper.writeSyntheticFASTQ(to: plain.fastqURL, readCount: 1, readLength: 20)
        try writeStandInRecord(to: plain.bundleURL, input: reads, output: plain.fastqURL)
        try writeCommandsRecord(namingOnly: group.appendingPathComponent("demultiplex-manifest.json"))

        try ensureRecord(outputs: [plain.bundleURL], invocationCount: 1)

        XCTAssertEqual(try XCTUnwrap(ProvenanceRecorder.loadEnvelope(from: group)).toolName, appRecordTool)
    }

    /// Condition (c). Two commands, and every output a virtual child. With one command the same folder keeps its record,
    /// but a group of several commands must still get the dispatcher's record, as before.
    func testSeveralCommandsOfVirtualChildrenGetTheDispatchersRecord() throws {
        let children = [try makeVirtualChild(named: "S1"), try makeVirtualChild(named: "S2")]
        try writeCommandsRecord(namingOnly: group.appendingPathComponent("demultiplex-manifest.json"))

        try ensureRecord(outputs: children, invocationCount: 2)

        XCTAssertEqual(try XCTUnwrap(ProvenanceRecorder.loadEnvelope(from: group)).toolName, appRecordTool)
    }

    /// Condition (a). One command, a virtual child and no record in the folder. The dispatcher's record is written from
    /// the whole of the outputs, so it still names the files of the virtual child.
    func testOneCommandOfVirtualChildrenAndNoRecordGetsTheDispatchersRecordNamingTheirFiles() throws {
        let child = try makeVirtualChild(named: "S1")

        try ensureRecord(outputs: [child], invocationCount: 1)

        let envelope = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(from: group))
        XCTAssertEqual(envelope.toolName, appRecordTool)
        let recorded = Set(envelope.steps.flatMap { step in
            step.outputs.map { URL(fileURLWithPath: $0.path).standardizedFileURL.path }
        })
        for file in ["read-ids.txt", "preview.fastq"] {
            XCTAssertTrue(
                recorded.contains(child.appendingPathComponent(file).standardizedFileURL.path),
                "the dispatcher's record no longer names \(file) of the virtual child"
            )
        }
    }

    // MARK: - Fixtures

    private func ensureRecord(outputs: [URL], invocationCount: Int) throws {
        let request = FASTQOperationLaunchRequest.derivative(
            request: .lengthFilter(min: 100, max: 500), inputURLs: [reads], outputMode: .groupedResult
        )
        let invocations = (0..<invocationCount).map {
            FASTQCLIInvocation(subcommand: "fastq length-filter", arguments: [reads.path, "-o", "\($0)"])
        }
        try FASTQOperationPlanner().ensureGroupedResultProvenance(
            originalRequest: request,
            resolvedRequest: request,
            invocations: invocations,
            invocationOutputs: invocationCount == 1 ? [outputs] : outputs.map { [$0] },
            outputURLs: outputs,
            outputDirectory: group
        )
    }

    /// A virtual child as `fastq demultiplex` writes one, with a manifest, the read IDs, a preview and a record of its own.
    private func makeVirtualChild(named name: String) throws -> URL {
        let child = group.appendingPathComponent("\(name).\(FASTQBundle.directoryExtension)", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        try "r0\n".write(to: child.appendingPathComponent("read-ids.txt"), atomically: true, encoding: .utf8)
        let preview = child.appendingPathComponent("preview.fastq")
        try FASTQOperationTestHelper.writeSyntheticFASTQ(to: preview, readCount: 1, readLength: 20)
        let operation = FASTQDerivativeOperation(kind: .demultiplex, toolUsed: "cutadapt", toolVersion: nil)
        try FASTQBundle.saveDerivedManifest(
            FASTQDerivedBundleManifest(
                name: name, parentBundleRelativePath: "../reads.lungfishfastq",
                rootBundleRelativePath: "../reads.lungfishfastq", rootFASTQFilename: "reads.fastq",
                payload: .demuxedVirtual(
                    barcodeID: name, readIDListFilename: "read-ids.txt", previewFilename: "preview.fastq",
                    trimPositionsFilename: nil, orientMapFilename: nil
                ),
                lineage: [operation], operation: operation,
                cachedStatistics: .countsOnlyFixture(readCount: 1, baseCount: 20), pairingMode: nil
            ),
            in: child
        )
        try writeStandInRecord(to: child, input: reads, output: preview)
        return child
    }

    /// The record `fastq demultiplex` writes in the run folder, which names the run's manifest as its one output.
    private func writeCommandsRecord(namingOnly manifestURL: URL) throws {
        try "{}\n".write(to: manifestURL, atomically: true, encoding: .utf8)
        let startedAt = Date(timeIntervalSince1970: 1_800)
        let endedAt = Date(timeIntervalSince1970: 1_801.25)
        let argv = [CLICommandIdentity.executableName, "fastq", "demultiplex", reads.path]
        let envelope = try ProvenanceRunBuilder(
            workflowName: "lungfish fastq demultiplex", workflowVersion: WorkflowRun.currentAppVersion,
            toolName: "cutadapt", toolVersion: "1.0"
        )
        .argv(argv)
        .options(explicit: [:], defaults: [:], resolved: [:])
        .input(reads, format: .fastq, role: .input)
        .output(manifestURL, format: .json, role: .output)
        .step(
            ProvenanceStep(
                toolName: "cutadapt", toolVersion: "1.0", argv: argv,
                inputs: [try ProvenanceFileDescriptor.file(url: reads, format: .fastq, role: .input)],
                outputs: [try ProvenanceFileDescriptor.file(url: manifestURL, format: .json, role: .output)],
                exitStatus: 0, wallTimeSeconds: 1.25, startedAt: startedAt, completedAt: endedAt
            )
        )
        .runtime(ProvenanceRuntimeIdentity.fixture())
        .complete(exitStatus: 0, startedAt: startedAt, endedAt: endedAt)
        try ProvenanceWriter(signingProvider: nil).write(envelope, to: group)
    }
}
