// DemultiplexMatePassParseWordsTests.swift - The mate-placement pass says what to do when it cannot read cutadapt's outputs
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero wave 2 lane X5-1, row DEMUX-MATE-PASS-PARSE-WORDS. The pass that places both mates of a fragment threw its two
// parse failures with no next step, where the same two failures of the offset-shift pass end in one. Each now ends in one.

import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

final class DemultiplexMatePassParseWordsTests: XCTestCase {
    private let first = "@r1/1\nACGTACGT\n+\nIIIIIIII\n"
    private let second = "@r1/2\nTTTTCCCC\n+\nIIIIIIII\n"
    private let stray = "@r9/1\nGGGGAAAA\n+\nIIIIIIII\n"

    /// The words of the failure the pass throws for `input`, with `output` as the one cutadapt output `A.fastq`.
    private func failure(input: String, output: String) throws -> String {
        let root = try TestTempDirectory.make(prefix: "demux-mate-pass-words")
        defer { TestTempDirectory.cleanup(root) }
        let inputURL = root.appendingPathComponent("reads.fastq")
        try input.write(to: inputURL, atomically: true, encoding: .utf8)
        let outputs = root.appendingPathComponent("outputs", isDirectory: true)
        try FileManager.default.createDirectory(at: outputs, withIntermediateDirectories: true)
        try output.write(to: outputs.appendingPathComponent("A.fastq"), atomically: true, encoding: .utf8)
        do {
            _ = try DemultiplexMatePass(inputFASTQ: inputURL, outputDirectory: outputs, unassignedName: "unassigned").run()
        } catch let error as DemultiplexError {
            return error.localizedDescription
        }
        XCTFail("the pass placed mates that cutadapt's outputs do not hold")
        return ""
    }

    /// Input record 1 is in no output, so the pass cannot find its mate's place. Repeated names can cause it, and the step
    /// is to give each read its own name and run again.
    func testAnInputRecordThatNoOutputHoldsSaysWhatToDo() throws {
        let words = try failure(input: first + second, output: second)
        XCTAssertTrue(words.contains("do not hold input record 1 (r1/1)"), words)
        XCTAssertTrue(words.contains("so its mate could not be placed"), words)
        XCTAssertTrue(words.contains("unique name"), words)
        XCTAssertTrue(words.contains("run again"), words)
    }

    /// An output holds a record the input does not, so the pass stops after the last input record. The step is to run it
    /// again and, if it stops the same way, to check the input file.
    func testAnOutputRecordThatTheInputDoesNotHoldSaysWhatToDo() throws {
        let words = try failure(input: first + second, output: first + second + stray)
        XCTAssertTrue(words.contains("A output holds records that the input does not, after 2 input records"), words)
        XCTAssertTrue(words.contains("Run it again"), words)
        XCTAssertTrue(words.contains("input file is complete"), words)
    }
}
