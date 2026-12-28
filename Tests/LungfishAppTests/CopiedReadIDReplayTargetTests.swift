// CopiedReadIDReplayTargetTests.swift - Inspect the rendered output operand without running the script
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import XCTest
@testable import LungfishApp
@testable import LungfishCLI
import LungfishCore
import LungfishTestSupport
import LungfishWorkflow

@MainActor
final class CopiedReadIDReplayTargetTests: XCTestCase {
    func testCopiedDerivedOutputReplaysOnlyIntoTheFreshFolder() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment[ProvenanceSigningConfiguration.signingKeyEnvironmentKey] == nil,
              environment[ProvenanceSigningConfiguration.signingKeyFileEnvironmentKey] == nil else {
            return XCTFail("Use a dedicated process with both signing overrides unset")
        }
        let root = try TestTempDirectory.make(prefix: "CopiedReadIDTarget")
        defer { TestTempDirectory.cleanup(root) }
        let project = root.appendingPathComponent("P.lungfish", isDirectory: true)
        let inputs = project.appendingPathComponent("Inputs", isDirectory: true)
        let old = project.appendingPathComponent("Old", isDirectory: true)
        let new = project.appendingPathComponent("New", isDirectory: true)
        for directory in [inputs, old, new] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let source = inputs.appendingPathComponent("source.fastq")
        let ids = inputs.appendingPathComponent("ids.txt")
        try Data("@probe-1\nNNNN\n+\n!!!!\n".utf8).write(to: source)
        try Data("probe-1\n".utf8).write(to: ids)
        let requested = old.appendingPathComponent("x.fastq")
        let original = old.appendingPathComponent("x.fastq.gz")
        let copied = new.appendingPathComponent(original.lastPathComponent)
        // The gzip representation of exactly the invented record above. No tool or replay is launched.
        let marker = try XCTUnwrap(Data(base64Encoded: "H4sIAAAAAAAC/3MoKMpPStU15PIDAi5tLkUg4AIAH/UhfBUAAAA="))
        try marker.write(to: original)
        let command = try ExtractReadsSubcommand.parse([
            "--by-id", "--source", source.path, "--ids", ids.path, "--output", requested.path,
        ])
        var parameters = command.strategyParameterValues(alignmentIndexURL: nil)
        parameters["output"] = .file(requested)
        parameters["readCount"] = .integer(1)
        let run = try await CLIProvenanceSupport.recordSingleStepRun(
            name: "lungfish extract reads", parameters: parameters, toolName: "lungfish extract reads",
            toolVersion: WorkflowRun.currentAppVersion, command: command.provenanceCommand(outputURL: requested),
            inputs: [source, ids].map { ProvenanceRecorder.fileRecord(url: $0, role: .input) },
            outputs: [ProvenanceRecorder.fileRecord(url: original, role: .output)],
            exitCode: 0, wallTime: 1, stderr: nil, status: .completed, outputDirectory: old,
            sharedOutputDirectory: true
        )
        let originalRecord = ProvenanceRecorder.fileSidecarURL(for: original)
        let originalRecordBytes = try Data(contentsOf: originalRecord)
        try checkRender(original, runID: run.id, into: root.appendingPathComponent("Control"))

        var batch = SidebarRecordedTransfers(.copy)
        XCTAssertTrue(try batch.enqueueIfRecorded(from: original, to: copied))
        let ready = try XCTUnwrap(batch.requests.first).prepare()
        defer { ready.discard() }
        try ready.publish()
        XCTAssertEqual(try Data(contentsOf: copied), marker)
        try checkRender(copied, runID: run.id, into: root.appendingPathComponent("Copied"))
        XCTAssertEqual(try Data(contentsOf: original), marker)
        XCTAssertEqual(try Data(contentsOf: originalRecord), originalRecordBytes)
    }

    private func checkRender(_ file: URL, runID: UUID, into output: URL) throws {
        let found = try XCTUnwrap(ProvenanceRecorder.findProvenanceReading(for: file))
        XCTAssertEqual(found.sidecarURL.path, ProvenanceRecorder.fileSidecarURL(for: file).path)
        let record = found.reading.envelope
        XCTAssertEqual(record.id, runID)
        XCTAssertEqual(record.output?.path, file.standardizedFileURL.path)
        XCTAssertEqual(record.output?.checksumSHA256, try ProvenanceFileHasher.sha256(of: file))
        let step = try XCTUnwrap(record.steps.first)
        let replay = ProvenanceReplayArguments(envelope: record, recordURL: found.sidecarURL)
        let words = replay.arguments(step.durableReplayArgv ?? step.argv)
        let argument = try value(after: "--output", in: words)
        XCTAssertEqual(argument, ProvenanceReplayArguments.freshFolder + "/x.fastq", output.lastPathComponent)

        // Exercise the real CLI export gate and renderer. Only read the resulting file as text.
        typealias Export = ProvenanceCommand.ExportSubcommand
        _ = try Export.exportReport(Export.ExportRequest(
            input: file.path, exportFormat: "shell", output: output.path,
            allowUnpinned: true, processArguments: []
        ))
        let text = try String(contentsOf: output.appendingPathComponent("run.sh"), encoding: .utf8)
        let commands = text.split(separator: "\n").filter {
            !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") && $0.contains("--by-id")
        }
        XCTAssertEqual(commands.count, 1)
        let line = try XCTUnwrap(commands.first)
        let tokens = line.split(whereSeparator: \.isWhitespace).map {
            String($0).trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
        }
        XCTAssertEqual(try value(after: "--output", in: tokens), "$OUTDIR/x.fastq", output.lastPathComponent)
    }

    private func value(after option: String, in words: [String]) throws -> String {
        let index = try XCTUnwrap(words.firstIndex(of: option))
        return try XCTUnwrap(words.dropFirst(index + 1).first)
    }
}
