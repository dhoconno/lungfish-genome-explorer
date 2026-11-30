// FastqMergePassthroughRecordConformanceTests.swift - The record of a mixed merge names every file it joined
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X2-5, row MERGE-RECORD-PASSTHROUGH-MISSING. A file that mixes merged reads with pairs is split by
// name. The pairs go to bbmerge and the reads without a mate pass through unchanged, and the command joins the merged
// reads, the unmerged pairs and the pass-through reads into the output. The record's `cat` step named only the first
// two files, so its argv was not what ran. It now names all three.
//
// A real-tool suite. Its name keeps it out of the unit tier, and it skips when the managed bbmerge is missing, or
// fails under LUNGFISH_REQUIRE_TOOLS=1. The stand-in that needs no tool is `FastqMergeConcatenateStepStandInTests`.

import XCTest
import LungfishCore
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishWorkflow

final class FastqMergePassthroughRecordConformanceTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "merge-passthrough-record")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    private static var fixtureURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/merge-uncounted/fixture.fastq")
    }

    /// The fixture's five pairs followed by two merged reads that have no mate. The run keeps the two reads, and the
    /// record's `cat` line must list the file they travel in beside the merged and the unmerged files.
    func testTheConcatenateStepNamesTheThreeFilesAMixedMergeJoined() async throws {
        guard await NativeToolRunner.shared.isToolAvailable(.bbmerge) else {
            try ToolAvailability.skipOrFail("managed bbmerge.sh is not installed")
        }
        let reads = "GATTACAGATTACAGATTACAGATTACAGATTACAGATTA"
        let input = root.appendingPathComponent("mixed.fastq")
        let text = try String(contentsOf: Self.fixtureURL, encoding: .utf8)
            + "@m1\n\(reads)\n+\n\(String(repeating: "I", count: reads.count))\n"
            + "@m2\n\(reads)\n+\n\(String(repeating: "I", count: reads.count))\n"
        try text.write(to: input, atomically: true, encoding: .utf8)
        let outputDirectory = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let output = outputDirectory.appendingPathComponent("merged.fastq")

        try await FastqMergeSubcommand.parse([input.path, "--min-overlap", "12", "-o", output.path]).run()

        let written = try String(contentsOf: output, encoding: .utf8)
        XCTAssertTrue(written.contains("@m1\n") && written.contains("@m2\n"), "the pass-through reads are in the output")
        let envelope = try XCTUnwrap(ProvenanceEnvelopeReader.load(from: outputDirectory))
        let step = try XCTUnwrap(envelope.steps.first { $0.toolName == "lungfish fastq merge concatenate" })
        let shell = try XCTUnwrap(step.argv.last, "the step holds a shell line")
        let sources = (shell.components(separatedBy: " > ").first ?? shell).split(separator: " ").dropFirst()
        XCTAssertEqual(sources.count, 3, "the cat line lists the merged, unmerged and pass-through files: \(shell)")
    }
}

/// The stand-in of the suite above. It needs no tool. It hands the recorder the three files a mixed merge joins, the
/// way the command now does, and reads the step back.
final class FastqMergeConcatenateStepStandInTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "merge-concatenate-step")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    func testTheCatLineListsEveryFileItIsGiven() async throws {
        let input = root.appendingPathComponent("mixed.fastq")
        let merged = root.appendingPathComponent("merged.fastq")
        let unmerged = root.appendingPathComponent("unmerged.fastq")
        let passthrough = root.appendingPathComponent("input-unpaired.fastq")
        let output = root.appendingPathComponent("out.fastq")
        for url in [input, merged, unmerged, passthrough, output] {
            try "@r1\nACGT\n+\nIIII\n".write(to: url, atomically: true, encoding: .utf8)
        }
        let arguments = ["in=\(input.path)", "out=\(merged.path)", "outu=\(unmerged.path)", "minoverlap=12"]

        let envelope = try await recordFASTQMergeProvenance(
            cliArguments: ["merge", input.path, "--output", output.path],
            nativeArguments: arguments,
            bbmergeResult: NativeToolResult(exitCode: 0, stdout: "", stderr: "", arguments: ["/tools/bbmerge.sh"] + arguments),
            gzipResult: nil,
            inputURL: input,
            bbmergeOutputURLs: [merged, unmerged, passthrough],
            finalOutputURL: output,
            parameters: ["input": .file(input), "output": .file(output)],
            runClock: ProvenanceRunClock()
        )

        let step = try XCTUnwrap(envelope.steps.first { $0.toolName == "lungfish fastq merge concatenate" })
        let shell = try XCTUnwrap(step.argv.last)
        for url in [merged, unmerged, passthrough] {
            XCTAssertTrue(shell.contains(url.path), "the cat line names \(url.lastPathComponent): \(shell)")
        }
    }
}
