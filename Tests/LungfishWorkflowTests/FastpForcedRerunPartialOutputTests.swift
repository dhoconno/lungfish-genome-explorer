// FastpForcedRerunPartialOutputTests.swift - a forced re-run that fails part-way leaves no partial file over the old one
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row FASTP-FORCED-RERUN-PARTIAL-OVER-OLD (backlog zero W3D-6, ruling W3-BIO-A.md:28). A single-read trim hands fastp
// the person's output path. When a file was already there (the CLI's --force), the runner removed nothing after a
// failure, so a fastp that began writing and then failed left its partial file at the path, where it looked like a
// result. `--force` already chose to replace the old file, so the runner now removes what fastp wrote when the file's
// size or date changed, says so, and leaves the old file alone when fastp failed before it wrote.

import XCTest
import LungfishIO
@testable import LungfishWorkflow

final class FastpForcedRerunPartialOutputTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fastp-forced-rerun-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private static let earlierResult = Data("@old\nACGTACGTACGTACGT\n+\nIIIIIIIIIIIIIIII\n".utf8)

    private static let words = "fastp stopped after it began writing over trimmed.fastq, so the earlier file there is "
        + "gone, and LGE removed the part fastp wrote. Run the trim again."

    private func run(_ input: URL, output: URL, execute: @escaping FastpPairedRunner.Executor) async throws {
        _ = try await FastpPairedRunner.run(
            inputURL: input, outputPath: output.path, plan: .singleEnd, options: ["-w", "1"], detectPairedAdapters: false,
            failureLabel: "fastp combined trim", stepNamePrefix: "lungfish fastq trim", execute: execute
        )
    }

    private func writeReads() throws -> URL {
        let url = root.appendingPathComponent("reads.fastq")
        try "@r1\nACGTACGTAC\n+\nIIIIIIIIII\n@r2\nTTGGCCAATT\n+\nIIIIIIIIII\n".write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// The case of the row: a stand-in fastp writes 10 bytes to `-o` over the earlier result, then exits 1.
    func testAForcedRerunThatFailsAfterFastpBeganWritingLeavesNoFileAndSaysSo() async throws {
        let input = try writeReads()
        let output = root.appendingPathComponent("trimmed.fastq")
        try Self.earlierResult.write(to: output)
        let failing: FastpPairedRunner.Executor = { _, arguments in
            if let flag = arguments.firstIndex(of: "-o"), flag + 1 < arguments.count {
                try Data("@partial\nA".utf8).write(to: URL(fileURLWithPath: arguments[flag + 1]))
            }
            return NativeToolResult(exitCode: 1, stdout: "", stderr: "fastp: no space left on device", arguments: ["fastp"])
        }

        do {
            try await run(input, output: output, execute: failing)
            XCTFail("a fastp that exits 1 must fail the trim")
        } catch let error as FastpPairedRunError {
            XCTAssertTrue(error.message.contains("no space left on device"), error.message)
            XCTAssertTrue(error.message.contains(Self.words), error.message)
        }
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: output.path),
            "a forced re-run that fails after fastp began writing leaves no partial file at the output path"
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: input.path), "the person's input stays")
    }

    /// A stand-in fastp that exits 1 before it writes leaves the earlier result byte-identical, with no words about it.
    func testAForcedRerunThatFailsBeforeFastpWritesKeepsTheOldFileByteIdentical() async throws {
        let input = try writeReads()
        let output = root.appendingPathComponent("trimmed.fastq")
        try Self.earlierResult.write(to: output)
        let failing: FastpPairedRunner.Executor = { _, _ in
            NativeToolResult(exitCode: 1, stdout: "", stderr: "fastp: invalid option", arguments: ["fastp"])
        }

        do {
            try await run(input, output: output, execute: failing)
            XCTFail("a fastp that exits 1 must fail the trim")
        } catch let error as FastpPairedRunError {
            XCTAssertFalse(error.message.contains("began writing over"), error.message)
        }
        XCTAssertEqual(try Data(contentsOf: output), Self.earlierResult, "the earlier result stays byte-identical")
    }
}
