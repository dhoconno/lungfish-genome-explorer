// FlyeProfileSelectorMixTests.swift - A mix that holds an input with no quality scores picks what that input alone gets
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero wave 2, lane X10-5 (FLYE-PROFILE-NO-SCORES-IN-MIX). An input with no quality scores used to count as unmeasured
// in a mixed Flye run and set nothing, so no scores plus Q14 picked Nano HQ by the scored input alone. Nano Raw is the mode that
// input gets alone, and one Flye run holds every input, so the mix gets it too.

import XCTest
import LungfishIO
@testable import LungfishWorkflow

final class FlyeProfileSelectorMixTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("flye-mix-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    /// Q2 on every base is the placeholder of reads that carry no scores. `/` is Q14 and `#` is Q2 in Phred+33.
    func testAMixWithAnInputThatHasNoScoresPicksWhatThatInputAloneGets() async throws {
        let flat = try writeFASTQ(named: "flat_q2.fastq", qualityCharacter: "#")
        let q14 = try writeFASTQ(named: "good_q14.fastq", qualityCharacter: "/")

        let unscoredAlone = await FlyeProfileSelector.select(forInputURL: flat)
        XCTAssertEqual(unscoredAlone.profileID, "nano-raw")
        XCTAssertEqual(unscoredAlone.basis, .noQualityScores)
        let scoredAlone = await FlyeProfileSelector.select(forInputURL: q14)
        XCTAssertEqual(scoredAlone.profileID, "nano-hq", "the scored input alone is Nano HQ, so only the mix moves")

        for inputs in [[flat, q14], [q14, flat]] {
            let mixed = await FlyeProfileSelector.select(forInputURLs: inputs, readType: .ontReads)
            let order = inputs.map(\.lastPathComponent).joined(separator: ", ")
            XCTAssertEqual(mixed.profileID, unscoredAlone.profileID, "inputs \(order)")
            XCTAssertEqual(
                mixed.basis,
                "nano-raw preselected because the reads carry no quality scores in flat_q2.fastq",
                "inputs \(order)"
            )
        }
    }

    /// An input that cannot be read is still named and still sets nothing beside the input with no scores.
    func testAnUnreadableInputIsStillNamedBesideAnInputWithNoScores() async throws {
        let flat = try writeFASTQ(named: "flat_q2.fastq", qualityCharacter: "#")
        let q14 = try writeFASTQ(named: "good_q14.fastq", qualityCharacter: "/")
        let missing = tempDir.appendingPathComponent("missing.fastq")

        let mixed = await FlyeProfileSelector.select(forInputURLs: [missing, flat, q14], readType: .ontReads)

        XCTAssertEqual(mixed.profileID, "nano-raw")
        XCTAssertEqual(
            mixed.basis,
            "nano-raw preselected because the reads carry no quality scores in flat_q2.fastq, and missing.fastq could not be measured and set nothing"
        )
    }

    private func writeFASTQ(named name: String, qualityCharacter: Character, readCount: Int = 12) throws -> URL {
        let url = tempDir.appendingPathComponent(name)
        let quality = String(repeating: String(qualityCharacter), count: 12)
        var text = ""
        for index in 0..<readCount {
            text += "@read\(index)\nACGTACGTACGT\n+\n\(quality)\n"
        }
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
