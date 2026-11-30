// FastqMergeRecordNamesKeptFilesTests.swift - The record of a merge names the files the run kept
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W3-6, row MERGE-RECORD-TEMP-OUTPUTS. `fastq merge` runs bbmerge in a scratch folder, joins its two
// files there and removes the folder when it ends. The record named bbmerge's `merged.fastq` and `unmerged.fastq` as the
// bbmerge step's outputs and as the inputs of the step that joins them, and for a compressed run it named the joined
// file too, so the record held files that no longer exist. It now names the files that stay (the inputs and the
// published output). The command lines still spell the scratch paths, since they are what ran.
//
// This is the stand-in and needs no tool. It writes the record as the command does, removes the scratch folder as the
// command does, and reads the record back.

import XCTest
import LungfishCore
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishWorkflow

final class FastqMergeRecordNamesKeptFilesTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "merge-record-kept-files")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    private struct Run {
        let input: URL
        let scratch: URL
        let merged: URL
        let unmerged: URL
        let outputDirectory: URL
    }

    /// The folders of one merge, as the command has them while it records: the input and the output stay, the scratch
    /// folder holds what bbmerge wrote.
    private func makeRun(_ label: String) throws -> Run {
        let folder = root.appendingPathComponent(label, isDirectory: true)
        let run = Run(
            input: folder.appendingPathComponent("interleaved.fastq"),
            scratch: folder.appendingPathComponent("bbmerge-scratch", isDirectory: true),
            merged: folder.appendingPathComponent("bbmerge-scratch/merged.fastq"),
            unmerged: folder.appendingPathComponent("bbmerge-scratch/unmerged.fastq"),
            outputDirectory: folder.appendingPathComponent("out", isDirectory: true)
        )
        try FileManager.default.createDirectory(at: run.scratch, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: run.outputDirectory, withIntermediateDirectories: true)
        try "@r1\nACGT\n+\nIIII\n".write(to: run.input, atomically: true, encoding: .utf8)
        try "@r1\nACGT\n+\nIIII\n".write(to: run.merged, atomically: true, encoding: .utf8)
        try "@r2\nTTTT\n+\nIIII\n".write(to: run.unmerged, atomically: true, encoding: .utf8)
        return run
    }

    private func bbmergeResult(_ run: Run) -> (arguments: [String], result: NativeToolResult) {
        let arguments = ["in=\(run.input.path)", "out=\(run.merged.path)", "outu=\(run.unmerged.path)", "minoverlap=12"]
        return (arguments, NativeToolResult(
            exitCode: 0, stdout: "", stderr: "bbmerge summary", arguments: ["/tools/bbmerge.sh"] + arguments
        ))
    }

    /// Every file the record names, in the run's lists and in the lists of each step.
    private func namedPaths(_ envelope: ProvenanceEnvelope) -> [String] {
        var paths = envelope.files.map(\.path) + envelope.outputs.map(\.path) + (envelope.output.map { [$0.path] } ?? [])
        for step in envelope.steps {
            paths += step.inputs.map(\.path) + step.outputs.map(\.path)
        }
        return paths
    }

    /// The record the run left beside its output, and the record of the output's own sidecar, after the scratch folder
    /// is gone. Each file either names exists, and the published output is named.
    private func assertNamesOnlyKeptFiles(_ run: Run, output: URL, _ label: String) throws {
        try FileManager.default.removeItem(at: run.scratch)
        let folder = try XCTUnwrap(ProvenanceEnvelopeReader.load(from: run.outputDirectory), label)
        let sidecar = try XCTUnwrap(
            ProvenanceEnvelopeReader.load(fromSidecar: ProvenanceRecorder.fileSidecarURL(for: output)), label
        )
        for envelope in [folder, sidecar] {
            for path in namedPaths(envelope) {
                XCTAssertTrue(
                    FileManager.default.fileExists(atPath: path),
                    "\(label): the record names \(path), which the run deleted"
                )
            }
        }
        XCTAssertTrue(namedPaths(folder).contains(output.path), "\(label): the record names the published output")
        XCTAssertTrue(namedPaths(folder).contains(run.input.path), "\(label): the record names the input")
    }

    /// The merge the app runs, with and without `--compress`.
    func testTheRecordOfAMergeNamesOnlyFilesThatSurviveTheRun() async throws {
        for compress in [false, true] {
            let label = compress ? "merge, compressed" : "merge"
            let run = try makeRun(compress ? "merge-gz" : "merge-plain")
            let output = run.outputDirectory.appendingPathComponent(compress ? "merged.fastq.gz" : "merged.fastq")
            let concatenated = run.scratch.appendingPathComponent("merged-and-unmerged.fastq")
            var gzip: FASTQGzipProvenanceResult?
            if compress {
                try "@r1\nACGT\n+\nIIII\n@r2\nTTTT\n+\nIIII\n".write(to: concatenated, atomically: true, encoding: .utf8)
                try Data([0x1f, 0x8b, 0x08]).write(to: output)
                gzip = FASTQGzipProvenanceResult(
                    command: ["/usr/bin/gzip", "-c", concatenated.path], inputURL: concatenated, outputURL: output,
                    exitCode: 0, wallTime: 0.25, stderr: ""
                )
            } else {
                try "@r1\nACGT\n+\nIIII\n@r2\nTTTT\n+\nIIII\n".write(to: output, atomically: true, encoding: .utf8)
            }
            let tool = bbmergeResult(run)

            try await recordFASTQMergeProvenance(
                cliArguments: ["merge", run.input.path, "--output", output.path] + (compress ? ["--compress"] : []),
                nativeArguments: tool.arguments,
                bbmergeResult: tool.result,
                gzipResult: gzip,
                inputURL: run.input,
                bbmergeOutputURLs: [run.merged, run.unmerged],
                finalOutputURL: output,
                parameters: ["input": .file(run.input), "output": .file(output), "compress": .boolean(compress)],
                defaults: ["compress": .boolean(false)],
                runClock: ProvenanceRunClock()
            )

            try assertNamesOnlyKeptFiles(run, output: output, label)
        }
    }

    /// The merge a person asks for with `--count-duplicates`, with and without `--compress`.
    func testTheRecordOfACountedMergeNamesOnlyFilesThatSurviveTheRun() async throws {
        for compress in [false, true] {
            let label = compress ? "counted merge, compressed" : "counted merge"
            let run = try makeRun(compress ? "counted-gz" : "counted-plain")
            let output = run.outputDirectory.appendingPathComponent(compress ? "counted.fastq.gz" : "counted.fastq")
            // The counted file is the output itself, or for a compressed run a hidden file that is compressed and removed.
            let counted = compress ? run.scratch.appendingPathComponent(".counted.fastq") : output
            try "@u000001;size=2\nACGT\n+\nIIII\n".write(to: counted, atomically: true, encoding: .utf8)
            if compress {
                try Data([0x1f, 0x8b, 0x08]).write(to: output)
            }
            let countedRecord = ProvenanceRecorder.fileRecord(url: counted, format: .fastq, role: .output)
            let outputRecord = ProvenanceRecorder.fileRecord(url: output, format: .fastq, role: .output)
            let result = CountedFASTQMaterializationResult(
                outputURL: output, inputRecordCount: 2, totalReadCount: 2, uniqueSequenceCount: 2, uniqueBaseCount: 8,
                weightedBaseCount: 8,
                materializedOutput: countedRecord,
                compression: compress ? CountedFASTQCompressionProvenance(
                    command: ["/usr/bin/gzip", "-1", "-c", counted.path], input: countedRecord, output: outputRecord,
                    exitCode: 0, wallTime: 0.2, stderr: ""
                ) : nil
            )
            let tool = bbmergeResult(run)

            try await recordFASTQCountedMergeProvenance(
                cliArguments: ["merge", run.input.path, "--count-duplicates", "--output", output.path]
                    + (compress ? ["--compress"] : []),
                nativeArguments: tool.arguments,
                bbmergeResult: tool.result,
                inputURL: run.input,
                bbmergeOutputURLs: [run.merged, run.unmerged],
                countedResult: result,
                finalOutputURL: output,
                parameters: [
                    "input": .file(run.input), "output": .file(output),
                    "countDuplicatesAfterMerge": .boolean(true), "compress": .boolean(compress),
                ],
                defaults: ["countDuplicatesAfterMerge": .boolean(false), "compress": .boolean(false)],
                runClock: ProvenanceRunClock()
            )

            try assertNamesOnlyKeptFiles(run, output: output, label)
        }
    }
}
