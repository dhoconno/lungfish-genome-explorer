// FastpTrimSidecarInputsTests.swift - the sidecar of a paired fastp trim names the person's input
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row FASTP-TRIM-RECORD-FACTS, second fault (backlog zero X3-4). A paired trim re-interleaves fastp's own outputs, so
// the steps that write the person's output read only scratch files of a `.fastp-pairs-<id>` folder that is gone by the
// time anyone reads the record. The sidecar keeps only the steps that write its output, so it dropped every input of
// the run and named `out_R1` and `out_R2` (or `interleaved.fastq`) and not the file the person gave. This runs the same
// call chain as `FastqTrimSubcommand.recordTrimProvenance` with a stand-in fastp.

import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishWorkflow

final class FastpTrimSidecarInputsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fastp-sidecar-inputs-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private static let copyingFastp: FastpPairedRunner.Executor = { _, arguments in
        func value(_ flag: String) -> String? {
            arguments.firstIndex(of: flag).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        }
        for (source, destination) in [(value("-i"), value("-o")), (value("-I"), value("-O"))] {
            guard let source, let destination else { continue }
            try? FileManager.default.removeItem(atPath: destination)
            try FileManager.default.copyItem(atPath: source, toPath: destination)
        }
        return NativeToolResult(exitCode: 0, stdout: "", stderr: "", arguments: ["fastp"] + arguments)
    }

    /// Runs the trim and records it as `fastq trim` does, then reads back the sidecar of the output.
    private func sidecar(of input: URL, output: URL) async throws -> ProvenanceEnvelope {
        let clock = ProvenanceRunClock()
        let outcome = try await FastpPairedRunner.run(
            inputURL: input, outputPath: output.path, plan: .interleaved(pairs: 6), options: ["-w", "1"],
            detectPairedAdapters: true, failureLabel: "fastp combined trim", stepNamePrefix: "lungfish fastq trim",
            execute: Self.copyingFastp
        )
        try await recordFASTQNativeToolProvenance(
            workflowName: "lungfish fastq trim",
            nativeTool: .fastp,
            cliArguments: ["trim", input.path, "--output", output.path],
            nativeArguments: outcome.nativeArguments,
            result: outcome.result,
            inputURLs: [input],
            outputURLs: [output],
            parameters: ["output": .file(output)],
            stepID: outcome.stepID,
            stepInputs: outcome.stepInputs,
            stepOutputs: outcome.stepOutputs,
            extraSteps: outcome.extraSteps,
            runClock: clock
        )
        return try XCTUnwrap(ProvenanceEnvelopeReader.load(fromSidecar: ProvenanceRecorder.fileSidecarURL(for: output)))
    }

    private func canonical(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    private func assertTheSidecarNamesThePersonsInput(forOutputNamed name: String) async throws {
        let input = root.appendingPathComponent("reads.fastq")
        try InterleavedFASTQFixture.write(pairCount: 6, naming: .casava, to: input)

        let output = root.appendingPathComponent(name)
        let envelope = try await sidecar(of: input, output: output)

        let inputs = envelope.files.filter { $0.role == .input }.map { canonical($0.path) }
        XCTAssertTrue(
            inputs.contains(canonical(input.path)),
            "the sidecar of \(name) names the person's input \(input.path), it names \(inputs)"
        )
        XCTAssertEqual(
            envelope.files.filter { $0.role == .output }.map { canonical($0.path) }, [canonical(output.path)],
            "the sidecar of \(name) names the person's output"
        )
    }

    /// One method for each output, so a red or green line names the output it is for (X3-4 review SF-3).
    func testThePairedTrimSidecarOfAPlainOutputNamesThePersonsInput() async throws {
        try await assertTheSidecarNamesThePersonsInput(forOutputNamed: "trimmed.fastq")
    }

    func testThePairedTrimSidecarOfAGzipOutputNamesThePersonsInput() async throws {
        try await assertTheSidecarNamesThePersonsInput(forOutputNamed: "trimmed.fastq.gz")
    }
}
