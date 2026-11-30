// FastqMergeCountedPairsConformanceTests.swift - `fastq merge --count-duplicates` never breaks a pair or writes unmarked Q40
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X2-5, row MERGE-COUNTED-FLAG-PAIRS. With `--count-duplicates` the command collapsed every read
// bbmerge wrote, merged and unmerged alike, into one `u<number>;size=<reads>` record each with a quality line of
// only `I`. A pair that did not merge lost its mate pairing and its measured scores that way. The command now
// refuses when any pair did not merge, and a counted file of merged reads alone stays what a reimport marks as
// counted reads.
//
// A real-tool suite. Its name keeps it out of the unit tier, and it skips when the managed bbmerge is missing, or
// fails under LUNGFISH_REQUIRE_TOOLS=1. The fixture is `Tests/Fixtures/merge-uncounted`, five 40 bp pairs, where the
// first three pairs overlap and merge and the last two cannot. The stand-in that needs no tool is
// `FastqMergeCountedRefusalTests`.

import XCTest
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishIO
@testable import LungfishWorkflow

final class FastqMergeCountedPairsConformanceTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "merge-counted-pairs")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    private static var fixtureURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/merge-uncounted/fixture.fastq")
    }

    private func requireBBMerge() async throws {
        guard await NativeToolRunner.shared.isToolAvailable(.bbmerge) else {
            try ToolAvailability.skipOrFail("managed bbmerge.sh is not installed")
        }
    }

    /// The first `pairs` pairs of the fixture in a file of their own. A pair is two records of four lines.
    private func fixtureHead(pairs: Int) throws -> URL {
        let lines = try String(contentsOf: Self.fixtureURL, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: true)
        let url = root.appendingPathComponent("first-\(pairs)-pairs.fastq")
        try (lines.prefix(pairs * 8).joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func records(of url: URL) throws -> [(name: String, quality: String)] {
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: true)
        return stride(from: 0, to: lines.count - 3, by: 4).map { (String(lines[$0]), String(lines[$0 + 3])) }
    }

    /// The fixture's last two pairs cannot merge. A counted merge of it used to write six records, four of them the
    /// halves of those two pairs, each renamed and scored Q40, so no pair was left. It now stops and writes nothing.
    func testCountDuplicatesRefusesPairsThatDidNotMergeAndWritesNothing() async throws {
        try await requireBBMerge()
        let output = root.appendingPathComponent("counted.fastq")

        do {
            try await FastqMergeSubcommand.parse([
                Self.fixtureURL.path, "--min-overlap", "12", "--count-duplicates", "-o", output.path,
            ]).run()
            let written = (try? records(of: output).map(\.name)) ?? []
            XCTFail("--count-duplicates was not refused on pairs that did not merge, and it wrote \(written)")
        } catch {
            let words = String(describing: error)
            XCTAssertTrue(words.contains("2 pairs did not merge"), "the refusal names the count: \(words)")
            XCTAssertTrue(words.contains("--count-duplicates"), "the refusal names the flag: \(words)")
            XCTAssertTrue(words.contains("Nothing was written."), "the refusal says nothing was written: \(words)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path), "no counted file is left to be reimported")
    }

    /// With every pair merged there is no pair to break, so the flag still counts, and each record it writes is one
    /// the reimport marks as counted reads, a `u<number>;size=<reads>` name and a line of only `I`. The first two
    /// pairs share one 60 bp insert and the third has another, so the file holds two records standing for three reads.
    func testCountDuplicatesStillCountsWhenEveryPairMergesAndMarksEachRecord() async throws {
        try await requireBBMerge()
        let input = try fixtureHead(pairs: 3)
        let output = root.appendingPathComponent("counted.fastq")

        try await FastqMergeSubcommand.parse([input.path, "--min-overlap", "12", "--count-duplicates", "-o", output.path]).run()

        let written = try records(of: output)
        XCTAssertEqual(written.count, 2, "\(written)")
        var reads = 0
        for record in written {
            let parts = record.name.dropFirst().components(separatedBy: ";size=")
            XCTAssertTrue(record.name.hasPrefix("@u"), "a counted name: \(record.name)")
            XCTAssertEqual(parts.count, 2, "a size on the name: \(record.name)")
            reads += Int(parts.last ?? "") ?? 0
            XCTAssertTrue(record.quality.allSatisfy { $0 == "I" }, "the written score is the placeholder: \(record.quality)")
        }
        XCTAssertEqual(reads, 3, "the two records stand for the three merged reads")
        XCTAssertTrue(FASTQQualityScoreOrigin.fileHoldsCountedReads(output), "a reimport marks these scores as written, not measured")
    }
}

/// The stand-in of the suite above. It needs no tool, since it gives the refusal a file of the shape bbmerge writes for
/// the pairs it could not merge, one interleaved pair to a record pair.
final class FastqMergeCountedRefusalTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "merge-counted-refusal")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    private func unmergedFile(pairs: Int) throws -> URL {
        let url = root.appendingPathComponent("unmerged-\(pairs).fastq")
        var text = ""
        for index in 0..<pairs {
            text += "@p\(index) 1:N:0:1\nACGTACGTAC\n+\nIIIIIIIIII\n@p\(index) 2:N:0:1\nTTGGCCAATT\n+\nIIIIIIIIII\n"
        }
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func testNoPairLeftUnmergedIsNoRefusal() async throws {
        let missing = root.appendingPathComponent("absent.fastq")
        let missingWords = try await FastqMergeSubcommand.unmergedPairsRefusal(unmerged: missing)
        XCTAssertNil(missingWords, "bbmerge wrote no unmerged file")
        let emptyWords = try await FastqMergeSubcommand.unmergedPairsRefusal(unmerged: try unmergedFile(pairs: 0))
        XCTAssertNil(emptyWords, "bbmerge wrote an empty unmerged file")
    }

    func testTheRefusalNamesHowManyPairsDidNotMerge() async throws {
        let two = try await FastqMergeSubcommand.unmergedPairsRefusal(unmerged: try unmergedFile(pairs: 2))
        XCTAssertTrue(try XCTUnwrap(two).hasPrefix("2 pairs did not merge, and --count-duplicates would collapse"), "\(String(describing: two))")
        let one = try await FastqMergeSubcommand.unmergedPairsRefusal(unmerged: try unmergedFile(pairs: 1))
        XCTAssertTrue(try XCTUnwrap(one).hasPrefix("1 pair did not merge, and --count-duplicates"), "\(String(describing: one))")
        XCTAssertTrue(try XCTUnwrap(one).contains("Nothing was written."), "\(String(describing: one))")
    }

    /// The help is the one place that can warn before bbmerge has run: the refusal only comes after it, since only
    /// bbmerge says which pairs merge. It must say that the command stops, and no longer that unmerged reads are
    /// counted and lose their mate pairing (X2-5 review SF1).
    func testTheHelpSaysTheCommandStopsWhenAPairDoesNotMerge() {
        let help = FastqMergeSubcommand.helpMessage(columns: 400)
        XCTAssertTrue(
            help.contains("stops and writes nothing when any pair does not merge"),
            "the --count-duplicates help warns that the command stops: \(help)")
        XCTAssertFalse(
            help.contains("lose their mate pairing"),
            "the --count-duplicates help no longer says that reads that did not merge are counted: \(help)")
    }
}
