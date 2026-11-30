// ImportRNASeqVersionFreeTests.swift - the gene-sum line states version-free tx2gene matches (backlog-zero lane W9-2)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishWorkflow

/// RNASEQ-TX2GENE-UNVERSIONED-ORDER: a transcript of quant.sf whose version the table does not list takes the gene of its
/// other versions. The sums are right, and the record's gene-sum line now says how many transcripts matched that way and
/// names up to five.
final class ImportRNASeqVersionFreeTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "import-rnaseq-version-free") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    /// Imports one salmon folder whose quant.sf lists `quantIDs` with a tx2gene table of `table`, and returns the gene-sum
    /// line of the result's route.
    private func importedGeneSums(quantIDs: [String], table: [(String, String)]) async throws -> String? {
        let project = root.appendingPathComponent("p.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let folder = root.appendingPathComponent("S1", isDirectory: true)
        try FileManager.default.copyItem(at: RNASeqFixtures.salmonRun("SRR896663"), to: folder)
        let quant = ["Name\tLength\tEffectiveLength\tTPM\tNumReads"] + quantIDs.map { "\($0)\t1000\t800.0\t10.0\t5.0" }
        try (quant.joined(separator: "\n") + "\n").write(to: folder.appendingPathComponent("quant.sf"), atomically: true, encoding: .utf8)
        let tx2gene = root.appendingPathComponent("tx2gene.tsv")
        let rows = ["transcript_id\tgene_id"] + table.map { "\($0.0)\t\($0.1)" }
        try (rows.joined(separator: "\n") + "\n").write(to: tx2gene, atomically: true, encoding: .utf8)

        let command = try ImportCommand.RNASeqSubcommand.parse(
            [folder.path, "--project", project.path, "--name", "vf", "--tx2gene", tx2gene.path, "--quiet"])
        try await command.run()
        let analyses = project.appendingPathComponent("Analyses", isDirectory: true)
        let names = try FileManager.default.contentsOfDirectory(atPath: analyses.path)
            .filter { $0.hasSuffix(".lungfishrnaseq") && !$0.hasPrefix(".") }
        XCTAssertEqual(names.count, 1, "\(names)")
        let result = analyses.appendingPathComponent(try XCTUnwrap(names.first), isDirectory: true)
        let manifest = try JSONDecoder().decode(
            RNASeqResultManifest.self, from: Data(contentsOf: result.appendingPathComponent(RNASeqResultManifest.filename)))
        return manifest.route.settings["geneSums"]
    }

    func testOneTranscriptMatchedWithoutItsVersionIsStatedInTheGeneSumLine() async throws {
        let line = try await importedGeneSums(quantIDs: ["ENST1.2", "ENST2.1"], table: [("ENST1.1", "G1"), ("ENST2.1", "G2")])
        XCTAssertEqual(line, "NumReads summed by gene through tx2gene.tsv; 1 transcript matched without its version: ENST1.2")
    }

    func testSixTranscriptsMatchedWithoutTheirVersionsNameFive() async throws {
        let line = try await importedGeneSums(
            quantIDs: (1...6).map { "T\($0).2" } + ["T7.1"], table: (1...7).map { ("T\($0).1", "G\($0)") })
        XCTAssertEqual(
            line,
            "NumReads summed by gene through tx2gene.tsv; 6 transcripts matched without their versions, such as T1.2, T2.2, T3.2, T4.2, T5.2")
    }

    /// A guard: a table that lists every version leaves the line as it was.
    func testExactMatchesLeaveTheGeneSumLineAsItWas() async throws {
        let line = try await importedGeneSums(quantIDs: ["ENST1.1", "ENST2.1"], table: [("ENST1.1", "G1"), ("ENST2.1", "G2")])
        XCTAssertEqual(line, "NumReads summed by gene through tx2gene.tsv")
    }
}
