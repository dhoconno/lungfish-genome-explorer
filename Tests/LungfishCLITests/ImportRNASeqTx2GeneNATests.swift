// ImportRNASeqTx2GeneNATests.swift - `import rnaseq` refuses a tx2gene table that holds NA genes (backlog-zero lane X2-3, SALMON-TX2GENE-NA-GENE)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import XCTest
import LungfishTestSupport
@testable import LungfishCLI

/// SALMON-TX2GENE-NA-GENE through the command. The command runs in this process through `ImportStreamCapture`, so the exit
/// code it throws and the lines it prints can be read. The case needs no tool.
final class ImportRNASeqTx2GeneNATests: XCTestCase {
    /// A copy of the salmon run SRR896663 (`-l A`, detected `IU`) under `inputs/<path>`, detected as `detected` when given.
    static func salmonFolder(_ path: String, in scratch: ImportStreamCapture.Scratch, detected: String? = nil) throws -> URL {
        let copy = scratch.root.appendingPathComponent("inputs/\(path)", isDirectory: true)
        try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: RNASeqFixtures.salmonRun("SRR896663"), to: copy)
        if let detected {
            let meta = copy.appendingPathComponent("aux_info/meta_info.json")
            let text = try String(contentsOf: meta, encoding: .utf8)
            try text.replacingOccurrences(of: "\"IU\"", with: "\"\(detected)\"").write(to: meta, atomically: true, encoding: .utf8)
        }
        return copy
    }

    /// The RNA-seq results of `project`, by name.
    static func results(in project: URL) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: project.appendingPathComponent("Analyses").path)) ?? []
        return names.filter { $0.hasSuffix(".lungfishrnaseq") && !$0.hasPrefix(".") }
    }

    /// `import rnaseq A/quant B/quant --tx2gene t2g.tsv` with two NA genes is refused in words that name the file, the first
    /// line and the count, and writes no result. Before the fix the two transcripts became one gene named NA.
    func testAnImportWithATx2GeneThatHoldsNAGenesIsRefusedAndWritesNoResult() async throws {
        let scratch = try ImportStreamCapture.Scratch()
        defer { scratch.remove() }
        let first = try Self.salmonFolder("A/quant", in: scratch)
        let second = try Self.salmonFolder("B/quant", in: scratch)
        let quant = try String(contentsOf: first.appendingPathComponent("quant.sf"), encoding: .utf8)
        let ids = quant.split(separator: "\n").dropFirst().map { String($0.split(separator: "\t", omittingEmptySubsequences: false)[0]) }
        XCTAssertGreaterThan(ids.count, 4)
        let lines = ids.enumerated().map { "\($1)\t\([1, 3].contains($0) ? "NA" : "G\($0)")" }
        let table = try scratch.write("t2g.tsv", (["transcript_id\tgene_id"] + lines).joined(separator: "\n") + "\n")
        let command = try ImportCommand.RNASeqSubcommand.parse(
            [first.path, second.path, "--tx2gene", table.path, "--project", scratch.project.path, "--name", "genes"])

        let output = try await ImportStreamCapture.capture(in: scratch) { try await command.run() }

        XCTAssertEqual(output.thrown as? ExitCode, CLIExitCode.inputError.exitCode, "\(String(describing: output.thrown))")
        XCTAssertTrue(
            output.standardError.contains { $0.hasPrefix("Error: t2g.tsv could not be read, because 2 lines have NA or no gene_id, the first on line 3. ") },
            "\(output.standardError)")
        XCTAssertEqual(Self.results(in: scratch.project), [], "no result holds a gene named NA")
    }
}
