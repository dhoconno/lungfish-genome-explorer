// FastqDeinterleaveUnpairedNoteTests.swift - A deinterleave says which reads it left out of R1 and R2
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X2-5, row DEINTERLEAVE-UNPAIRED-LEFT-OUT-OF-COUNT. A file that mixes merged reads with pairs
// needs `--unpaired`, and once it is given the reads without a mate go to that file and not to R1 or R2. A person who
// then counts the two pair files, with salmon for one, leaves those reads out. The run printed a summary line, and
// it never said what the split means for such a count. It now adds a Note that names how many reads are left out of
// R1 and R2 and the file they went to.
//
// A mixed file splits by read name in Swift, so this suite needs no tool.

import XCTest
import LungfishTestSupport
@testable import LungfishCLI

final class FastqDeinterleaveUnpairedNoteTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "deinterleave-unpaired-note")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    /// What `command` writes to standard error while it runs. The command writes to descriptor 2 itself, so the
    /// descriptor goes to a file for the run and is put back after it.
    private func standardError(of command: FastqDeinterleaveSubcommand) async throws -> String {
        let errURL = root.appendingPathComponent("stderr-\(UUID().uuidString).txt")
        FileManager.default.createFile(atPath: errURL.path, contents: nil)
        let errFile = try FileHandle(forWritingTo: errURL)
        fflush(stderr)
        let saved = dup(STDERR_FILENO)
        dup2(errFile.fileDescriptor, STDERR_FILENO)
        var failure: Error?
        do {
            try await command.run()
        } catch {
            failure = error
        }
        fflush(stderr)
        dup2(saved, STDERR_FILENO)
        close(saved)
        try errFile.close()
        if let failure { throw failure }
        return try String(contentsOf: errURL, encoding: .utf8)
    }

    private func recordCount(_ url: URL) throws -> Int {
        try String(contentsOf: url, encoding: .utf8).split(separator: "\n").count / 4
    }

    /// Two pairs and three reads with no mate. The pairs go to R1 and R2, the three reads to `--unpaired`, and the
    /// run says on standard error that those three are in the third file and not in the pair files.
    func testTheNoteNamesTheReadsLeftOutOfR1AndR2AndWhereTheyWent() async throws {
        let input = root.appendingPathComponent("mixed.fastq")
        try FASTQLayoutRecordFixtures.write([.pairs(2), .singles(3)], to: input)
        let out1 = root.appendingPathComponent("r1.fastq")
        let out2 = root.appendingPathComponent("r2.fastq")
        let unpaired = root.appendingPathComponent("unpaired.fastq")

        let text = try await standardError(of: FastqDeinterleaveSubcommand.parse([
            input.path, "--out1", out1.path, "--out2", out2.path, "--unpaired", unpaired.path,
        ]))

        XCTAssertEqual(try recordCount(out1), 2, "the pairs reach R1")
        XCTAssertEqual(try recordCount(out2), 2, "the pairs reach R2")
        XCTAssertEqual(try recordCount(unpaired), 3, "the reads without a mate reach the third file")
        let note = text.split(separator: "\n").map(String.init).first { $0.hasPrefix("Note:") }
        let line = try XCTUnwrap(note, "no Note names the reads left out of R1 and R2. Standard error held: \(text)")
        XCTAssertTrue(line.contains("3 reads without a mate"), "the Note names the count: \(line)")
        XCTAssertTrue(line.contains(unpaired.path), "the Note names where they went: \(line)")
        XCTAssertTrue(line.contains("not in \(out1.path) or \(out2.path)"), "the Note says they are not in R1 or R2: \(line)")
        XCTAssertTrue(line.hasSuffix("so a count of the two pair files leaves them out."), line)
    }

    /// One read with no mate is named in the singular.
    func testTheNoteNamesASingleReadInTheSingular() async throws {
        let input = root.appendingPathComponent("one.fastq")
        try FASTQLayoutRecordFixtures.write([.pairs(2), .singles(1)], to: input)
        let out1 = root.appendingPathComponent("r1.fastq")
        let out2 = root.appendingPathComponent("r2.fastq")
        let unpaired = root.appendingPathComponent("unpaired.fastq")

        let text = try await standardError(of: FastqDeinterleaveSubcommand.parse([
            input.path, "--out1", out1.path, "--out2", out2.path, "--unpaired", unpaired.path,
        ]))

        let note = text.split(separator: "\n").map(String.init).first { $0.hasPrefix("Note:") }
        let line = try XCTUnwrap(note, "Standard error held: \(text)")
        XCTAssertTrue(line.hasPrefix("Note: 1 read without a mate went to \(unpaired.path) and is not in"), line)
        XCTAssertTrue(line.hasSuffix("leaves it out."), line)
    }
}
