// Kraken2InputFormatWordsTests.swift - The words of a Kraken2 input that has no one sequence format
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero lane W4-6, KRAKEN2-BZ2-PAIR-WORDS. A `.bz2` pair of reads gave "Could not detect format for file: <path>" and
// named no next step, though the fix is to write the reads as gzip or plain FASTQ. The words of `Kraken2InputFormatError.undetected`
// name the next step for a bzip2 path and stay the short words for any other path. The pin reads the error's own words, and
// the pair is planned through `Kraken2RunRequest.inferInputFormat(from:)`, the call that `classify` makes, so the words are the ones a
// person sees.

import Foundation
import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

final class Kraken2InputFormatWordsTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "kraken2-format-words")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    /// The defect. A bzip2 path gets the next step, in the words of the base error first.
    func testABzip2FileIsToldToBeWrittenAsGzipOrPlainReads() {
        XCTAssertEqual(
            Kraken2InputFormatError.undetected(path: "a_R1.fastq.bz2").errorDescription,
            "Could not detect format for file: a_R1.fastq.bz2. A bzip2 file is not read here, so write the reads as gzip, plain FASTQ or plain FASTA, then run again."
        )
        XCTAssertTrue(
            Kraken2InputFormatError.undetected(path: "A_R2.FQ.BZ2").errorDescription?.contains("gzip") == true,
            "the ending is read in either case"
        )
    }

    /// Guard. A path that is not bzip2 keeps the short words, which `classify` and the loose pair pins have always shown.
    func testAFileThatIsNotBzip2KeepsTheShortWords() {
        XCTAssertEqual(
            Kraken2InputFormatError.undetected(path: "reads.xyz").errorDescription,
            "Could not detect format for file: reads.xyz"
        )
    }

    /// The pair as the planner reads it. The first file of the pair is the one named, and the words carry its path.
    func testABzip2PairIsRefusedWithTheNextStepInTheWordsOfTheFirstFile() throws {
        let r1 = root.appendingPathComponent("a_R1.fastq.bz2")
        let r2 = root.appendingPathComponent("a_R2.fastq.bz2")
        for url in [r1, r2] { try Data("not read".utf8).write(to: url) }
        XCTAssertThrowsError(try Kraken2RunRequest.inferInputFormat(from: [r1, r2])) { error in
            XCTAssertEqual(error as? Kraken2InputFormatError, .undetected(path: r1.path))
            XCTAssertTrue(
                (error as? Kraken2InputFormatError)?.errorDescription?.contains("write the reads as gzip") == true,
                "\(error.localizedDescription)"
            )
        }
    }
}
