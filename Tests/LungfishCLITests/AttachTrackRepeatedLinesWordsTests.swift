// AttachTrackRepeatedLinesWordsTests.swift - the attach says how many repeated GFF3 lines it skipped
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
@testable import LungfishCLI
import LungfishCore
import LungfishIO
import LungfishTestSupport

/// GFF3-IMPORT-SKIPPED-LINES-UNSAID. The GFF3 import keeps one row for lines that repeat each other
/// (BIO-GFF3-IMPORT-DEDUP-17), and the attach said nothing of the lines it skipped
/// (`SequenceAnnotationEditSubcommands.swift:179`). The words the app's row shows now count them.
final class AttachTrackRepeatedLinesWordsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "attach-track-repeated-lines")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    func testOneRepeatedLineIsCountedInTheCompleteMessage() async throws {
        let lines = try await attach(
            "##gff-version 3\n" + Self.gene1 + Self.gene1 + "seq1\ttest\tgene\t6\t9\t.\t-\t.\tID=gene2;Name=gene2\n"
        )

        XCTAssertTrue(lines.contains { $0.contains("\"Imported 2 annotations, 1 repeated line skipped\"") }, "\(lines)")
    }

    func testAFileWithNoRepeatedLineSaysNothingOfThem() async throws {
        let lines = try await attach("##gff-version 3\n" + Self.gene1)

        XCTAssertTrue(lines.contains { $0.contains("\"Imported 1 annotations\"") }, "\(lines)")
        XCTAssertFalse(lines.contains { $0.contains("repeated line") }, "\(lines)")
    }

    // MARK: - Helpers

    private static let gene1 = "seq1\ttest\tgene\t1\t5\t.\t+\t.\tID=gene1;Name=gene1\n"

    /// The event lines of `sequence attach-track --format json`, the words the app's row reads.
    private func attach(_ gff3: String) async throws -> [String] {
        let bundle = try makeBundle()
        let gff = root.appendingPathComponent("genes.gff3")
        try gff3.write(to: gff, atomically: true, encoding: .utf8)
        var lines: [String] = []
        try await SequenceCommand.AttachTrack.parse([bundle.path, gff.path, "--format", "json"])
            .execute(emit: { lines.append($0) })
        return lines
    }

    private func makeBundle() throws -> URL {
        let bundle = root.appendingPathComponent("Reference.lungfishref", isDirectory: true)
        let genome = bundle.appendingPathComponent("genome", isDirectory: true)
        try FileManager.default.createDirectory(at: genome, withIntermediateDirectories: true)
        let sequence = "ACGTACGTAC"
        try ">seq1 record\n\(sequence)\n".write(
            to: genome.appendingPathComponent("sequence.fa"), atomically: true, encoding: .utf8
        )
        try "seq1\t10\t13\t10\t11\n".write(
            to: genome.appendingPathComponent("sequence.fa.fai"), atomically: true, encoding: .utf8
        )
        try BundleManifest(
            formatVersion: "1.0",
            name: "Reference",
            identifier: "org.lungfish.tests.repeated-lines",
            source: SourceInfo(organism: "Test organism", assembly: "test"),
            genome: GenomeInfo(
                path: "genome/sequence.fa",
                indexPath: "genome/sequence.fa.fai",
                totalLength: Int64(sequence.count),
                chromosomes: [ChromosomeInfo(name: "seq1", length: 10, offset: 13, lineBases: 10, lineWidth: 11)]
            )
        ).save(to: bundle)
        return bundle
    }
}
