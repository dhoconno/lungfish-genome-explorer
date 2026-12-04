// ExtractCommandNoSingleSpanTests.swift - extract sequence refuses a feature with no single span
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import XCTest
@testable import LungfishCLI
import LungfishCore
import LungfishIO

/// EXTRACT-NO-SPAN-REFUSAL on the CLI route. `--feature-name` with the parts `30-40,10-20` on a linear FASTA names a
/// plus-strand feature whose parts go back, so without `--concatenate-exons` it has no single span. The run exits 3
/// with the extractor's words and the option that fixes it, and writes nothing. The base build wrote the box 10..40.
final class ExtractCommandNoSingleSpanTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("extract-no-single-span-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testAFeatureWithNoSingleSpanExitsThreeWithTheWordsAndWritesNothing() async throws {
        let fasta = root.appendingPathComponent("input.fasta")
        let bases = "ACGGATCCTTAGCATGCAAGTCCGATTGCA" + "TTGACCTAGGTACCGAATTCGGCCATGGCA"
            + "GTCAAGCTTGCATGCCTGCAGGTCGACTCT" + "AGAGGATCCC"
        try FASTAWriter(url: fasta).write([try LungfishCore.Sequence(name: "chr1", alphabet: .dna, bases: bases)])
        let output = root.appendingPathComponent("Extractions/rps12.lungfishref", isDirectory: true)
        let capture = root.appendingPathComponent("capture", isDirectory: true)
        try FileManager.default.createDirectory(at: capture, withIntermediateDirectories: true)
        let before = listing().filter { !$0.hasPrefix("capture") }

        let command = try ExtractSequenceSubcommand.parse([
            fasta.path, "chr1:30-40,10-20", "--feature-name", "rps12", "-o", output.path, "--format", "json", "--quiet",
        ])
        var thrown: Error?
        let streams = try await StandardStreamCapture.capture(in: capture) {
            do { try await command.run() } catch { thrown = error }
        }

        XCTAssertEqual((thrown as? ExitCode)?.rawValue, 3, "a refusal exits 3: \(String(describing: thrown))")
        let last = String(decoding: streams.standardOutput, as: UTF8.self).split(separator: "\n").last.map(String.init) ?? ""
        let event = (try? JSONSerialization.jsonObject(with: Data(last.utf8))) as? [String: Any]
        XCTAssertEqual(event?["event"] as? String, "failed", last)
        XCTAssertEqual(
            event?["error"] as? String,
            "The feature rps12 has parts on both strands or out of order, so it has no single span. "
                + "Add --concatenate-exons to extract its parts.",
            last
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path), "nothing is published")
        XCTAssertEqual(listing().filter { !$0.hasPrefix("capture") }, before, "the run writes nothing")
    }

    /// EXTRACT-OUT-OF-ORDER-FLANKS-BOX on the CLI route. With --concatenate-exons and a 5' flank, the parts 30-40,10-20 go back along the plus strand, so the run exits 3 with the flank refusal's words and writes nothing.
    func testAFlankOnAFeatureWhosePartsGoBackExitsThreeWithTheWordsAndWritesNothing() async throws {
        let fasta = root.appendingPathComponent("input.fasta")
        let bases = "ACGGATCCTTAGCATGCAAGTCCGATTGCA" + "TTGACCTAGGTACCGAATTCGGCCATGGCA"
            + "GTCAAGCTTGCATGCCTGCAGGTCGACTCT" + "AGAGGATCCC"
        try FASTAWriter(url: fasta).write([try LungfishCore.Sequence(name: "chr1", alphabet: .dna, bases: bases)])
        let output = root.appendingPathComponent("Extractions/rps12.lungfishref", isDirectory: true)
        let capture = root.appendingPathComponent("capture", isDirectory: true)
        try FileManager.default.createDirectory(at: capture, withIntermediateDirectories: true)
        let before = listing().filter { !$0.hasPrefix("capture") }

        let command = try ExtractSequenceSubcommand.parse([
            fasta.path, "chr1:30-40,10-20", "--feature-name", "rps12", "--concatenate-exons", "--flank-5", "5",
            "-o", output.path, "--format", "json", "--quiet",
        ])
        var thrown: Error?
        let streams = try await StandardStreamCapture.capture(in: capture) {
            do { try await command.run() } catch { thrown = error }
        }

        XCTAssertEqual((thrown as? ExitCode)?.rawValue, 3, "a refusal exits 3: \(String(describing: thrown))")
        let last = String(decoding: streams.standardOutput, as: UTF8.self).split(separator: "\n").last.map(String.init) ?? ""
        let event = (try? JSONSerialization.jsonObject(with: Data(last.utf8))) as? [String: Any]
        XCTAssertEqual(event?["event"] as? String, "failed", last)
        XCTAssertEqual(
            event?["error"] as? String,
            "This feature's parts go back along its strand, so its flanks would not sit at its 5' and 3' ends. "
                + "Set both flanks to 0 to extract its parts, or extract each part with its own flanks.",
            last
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path), "nothing is published")
        XCTAssertEqual(listing().filter { !$0.hasPrefix("capture") }, before, "the run writes nothing")
    }

    /// Every file and folder under the test's root, by relative path.
    private func listing() -> [String] {
        (FileManager.default.enumerator(atPath: root.path)?.allObjects as? [String] ?? []).sorted()
    }
}
