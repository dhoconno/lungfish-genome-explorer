// FASTQGroupedRunMaterializedInputsTests.swift - A grouped run removes the inputs it materialized
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W3-6, row GROUPED-MATERIALIZED-INPUTS-LEFT. A run stages the inputs it has to materialize (a
// derived bundle, a bundle of several files) in `materialized-inputs-<UUID>` under its working folder. A Grouped Result
// run writes into its working folder, so the staging folder sat inside the result, and the cleanup keeps every folder
// under a path it was told to preserve. The grouped arm told it to preserve the working folder, so the staging folder
// stayed in the result, empty for a one-file bundle and full of the materialized copy for any other.
//
// This is the stand-in and needs no tool. The stand-ins here are shared with FASTQSameStemRunningLineTests.

import XCTest
@testable import LungfishApp
import LungfishCore
@testable import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

/// Stands in for the resolver of a derived or multi-file bundle. It writes the file such a bundle materializes into the
/// run's staging folder and hands the command that file in the bundle's place.
struct MaterializingInputResolver: FASTQOperationInputResolving {
    func resolve(
        request: FASTQOperationLaunchRequest,
        tempDirectory: URL
    ) async throws -> FASTQOperationLaunchRequest {
        var files: [URL] = []
        for index in request.inputURLs.indices {
            let file = tempDirectory.appendingPathComponent("materialized-\(index).fastq")
            try FASTQOperationTestHelper.writeSyntheticFASTQ(to: file, readCount: 2, readLength: 20)
            files.append(file)
        }
        return request.replacingInputURLs(with: files)
    }
}

/// Stands in for `lungfish-cli`. Each call records its invocation and runs `makeOutputs` in the plan's folder.
final class StandInCommandRunner: @unchecked Sendable, FASTQOperationCommandRunning {
    private(set) var invocations: [FASTQCLIInvocation] = []
    private let makeOutputs: @Sendable (FASTQCLIInvocation, URL) throws -> FASTQCLIExecutionResult

    init(makeOutputs: @escaping @Sendable (FASTQCLIInvocation, URL) throws -> FASTQCLIExecutionResult) {
        self.makeOutputs = makeOutputs
    }

    func run(
        invocation: FASTQCLIInvocation,
        outputDirectory: URL,
        progress: @escaping FASTQOperationProgressHandler
    ) async throws -> FASTQCLIExecutionResult {
        invocations.append(invocation)
        return try makeOutputs(invocation, outputDirectory)
    }
}

/// The record `lungfish-cli` writes beside an output. A grouped result refuses an output that has none.
func writeStandInRecord(to bundle: URL, input: URL, output: URL) throws {
    let startedAt = Date(timeIntervalSince1970: 1_800)
    let endedAt = Date(timeIntervalSince1970: 1_801.25)
    let command = ["seqkit", "seq", input.path, "-o", output.path]
    let inputDescriptor = try ProvenanceFileDescriptor.file(url: input, format: .fastq, role: .input)
    let outputDescriptor = try ProvenanceFileDescriptor.file(url: output, format: .fastq, role: .output)
    let envelope = try ProvenanceRunBuilder(
        workflowName: "lungfish fastq length-filter",
        workflowVersion: WorkflowRun.currentAppVersion,
        toolName: "seqkit",
        toolVersion: "2.9.0"
    )
    .argv(command)
    .options(explicit: [:], defaults: [:], resolved: [:])
    .input(input, format: .fastq, role: .input)
    .output(output, format: .fastq, role: .output)
    .step(
        ProvenanceStep(
            toolName: "seqkit",
            toolVersion: "2.9.0",
            argv: command,
            inputs: [inputDescriptor],
            outputs: [outputDescriptor],
            exitStatus: 0,
            wallTimeSeconds: 1.25,
            startedAt: startedAt,
            completedAt: endedAt
        )
    )
    .runtime(ProvenanceRuntimeIdentity.fixture())
    .complete(exitStatus: 0, startedAt: startedAt, endedAt: endedAt)
    try ProvenanceWriter(signingProvider: nil).write(envelope, to: bundle)
}

final class FASTQGroupedRunMaterializedInputsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "grouped-materialized-inputs")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    /// The command reads the materialized copy, the result keeps its outputs, and no staging folder is left in the
    /// result. Before the fix the result held `materialized-inputs-<UUID>` with the copy in it.
    func testAGroupedRunRemovesTheInputsItMaterialized() async throws {
        let runFolder = root.appendingPathComponent("grouped-output", isDirectory: true)
        try FileManager.default.createDirectory(at: runFolder, withIntermediateDirectories: true)
        let input = try FASTQOperationTestHelper.makeBundle(named: "input", in: root)
        try FASTQOperationTestHelper.writeSyntheticFASTQ(to: input.fastqURL, readCount: 2, readLength: 20)
        let request = FASTQOperationLaunchRequest.derivative(
            request: .lengthFilter(min: 100, max: 500),
            inputURLs: [input.bundleURL],
            outputMode: .groupedResult
        )
        let runner = StandInCommandRunner { invocation, outputDirectory in
            let materialized = try XCTUnwrap(
                invocation.arguments.first { $0.contains("/materialized-inputs-") },
                "the command is handed the materialized copy: \(invocation.arguments)"
            )
            let output = try FASTQOperationTestHelper.makeBundle(named: "filtered", in: outputDirectory)
            try FASTQOperationTestHelper.writeSyntheticFASTQ(to: output.fastqURL, readCount: 1, readLength: 20)
            try writeStandInRecord(
                to: output.bundleURL, input: URL(fileURLWithPath: materialized), output: output.fastqURL
            )
            return FASTQCLIExecutionResult(outputURLs: [output.bundleURL])
        }
        let service = FASTQOperationExecutionService(inputResolver: MaterializingInputResolver(), commandRunner: runner)

        let result = try await service.execute(request: request, workingDirectory: runFolder)

        XCTAssertEqual(runner.invocations.count, 1)
        let kept = try FileManager.default.contentsOfDirectory(atPath: runFolder.path)
        XCTAssertEqual(result.groupedContainerURL?.standardizedFileURL, runFolder.standardizedFileURL)
        XCTAssertTrue(kept.contains("filtered.\(FASTQBundle.directoryExtension)"), "the output stays: \(kept)")
        XCTAssertEqual(
            kept.filter { $0.hasPrefix("materialized-inputs-") }, [],
            "a grouped run leaves the inputs it materialized in its result: \(kept)"
        )
    }
}
