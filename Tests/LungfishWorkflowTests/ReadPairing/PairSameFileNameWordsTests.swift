// PairSameFileNameWordsTests.swift - two files of one name in two folders are two files in the words of a refused pair
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row FASTQ-PAIR-SAME-FILE-NAME-WORDS (review W7-4-BIO). The words of a pair out of step by name took the form for one
// interleaved file, "cannot be split by position ... Run it as single reads", whenever the two file names matched,
// because the error held only last path components. R1 and R2 of one name in two folders (a/s.fastq and b/s.fastq) are
// two files, so their words say so and name each by its full path. The words of two files end with a step, whatever
// their names, and one interleaved file keeps its own words.

import XCTest
import LungfishCore
import LungfishPortable
import LungfishTestSupport
@testable import LungfishWorkflow

final class PairSameFileNameWordsTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "pair-same-file-name-words")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    private static let step = "Check that both files are the reads of one sample and one run, or import the pair again."

    /// `folder/name` holding one read for each of `names`.
    private func fastq(_ names: [String], in folder: String, _ name: String) throws -> URL {
        let directory = root.appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        try ReadSetFixtures.fastq(names).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// The words of the refusal `body` throws.
    private func refusal(_ body: () throws -> Void) throws -> String {
        do {
            try body()
        } catch let error as FASTQPairInterleaver.InterleaveError {
            return try XCTUnwrap(error.errorDescription)
        }
        XCTFail("the pair was not refused")
        return ""
    }

    /// The words of every route that reads two files and refuses a pair out of step by name.
    private func routes(_ r1: URL, _ r2: URL) throws -> [(label: String, words: String)] {
        let scratch = root.appendingPathComponent("order")
        let null = FileHandle.nullDevice
        return [
            ("seeded staging", try refusal {
                _ = try SeededPairOrder.write(.separate(r1: r1, r2: r2), r1: null, r2: null, scratch: scratch)
            }),
            ("the mate check", try refusal {
                _ = try FASTQPairInterleaver.verifyMates(r1: r1, r2: r2, launcher: ToolProcessChildLauncher())
            }),
            ("the recorded-pair join", try refusal {
                _ = try FASTQPairInterleaver.interleaveRecordedPair(r1: r1, r2: r2, to: null)
            }),
            ("the strict join", try refusal {
                _ = try FASTQPairInterleaver.interleave(r1: r1, r2: r2, to: null, requireMates: true)
            }),
        ]
    }

    // R1 and R2 hold the pairs p1 and then p2/q2, so record 2 is out of step. At the base every route read the one name
    // twice and gave the words of one file that cannot be split, with a step to run it as single reads.
    func testTwoFoldersAndOneFileNameAreTwoFilesInTheWords() throws {
        let r1 = try fastq(["p1/1", "p2/1"], in: "a", "s.fastq")
        let r2 = try fastq(["p1/2", "q2/2"], in: "b", "s.fastq")
        for route in try routes(r1, r2) {
            XCTAssertEqual(
                route.words,
                "Paired FASTQ mates are out of step at record 2: \(r1.path) has 'p2/1' but \(r2.path) has 'q2/2'. "
                    + "The two files do not list the same fragments in the same order, so nothing was written. \(Self.step)",
                route.label
            )
        }
    }

    // Two files of two names keep their names, as every pin of these words does, and gain the step.
    func testTwoFilesOfTwoNamesKeepTheirNamesAndEndWithTheStep() throws {
        let r1 = try fastq(["p1/1", "p2/1"], in: "reads", "s_R1.fastq")
        let r2 = try fastq(["p1/2", "q2/2"], in: "reads", "s_R2.fastq")
        for route in try routes(r1, r2) {
            XCTAssertEqual(
                route.words,
                "Paired FASTQ mates are out of step at record 2: s_R1.fastq has 'p2/1' but s_R2.fastq has 'q2/2'. "
                    + "The two files do not list the same fragments in the same order, so nothing was written. \(Self.step)",
                route.label
            )
        }
    }

    // One file whose neighbours are not mates is one file that cannot be split, and keeps the words that say so. Green
    // at the base too.
    func testOneInterleavedFileKeepsTheWordsOfOneFile() throws {
        let file = try fastq(["p1/1", "q1/2"], in: "one", "s.fastq")
        let words = try refusal {
            _ = try SeededPairOrder.write(
                .interleaved(file), r1: FileHandle.nullDevice, r2: FileHandle.nullDevice, scratch: root.appendingPathComponent("order")
            )
        }
        XCTAssertTrue(
            words.hasPrefix("s.fastq cannot be split by position at pair 1: 'p1/1' is followed by 'q1/2', which is not its mate."), words
        )
        XCTAssertTrue(words.contains("Run it as single reads"), words)
        XCTAssertFalse(words.contains(Self.step), "the step belongs to the words of two files")
    }
}
