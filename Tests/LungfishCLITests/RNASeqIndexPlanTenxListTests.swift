// RNASeqIndexPlanTenxListTests.swift - The summary of `rnaseq index-plan --tenx-filter` names the total and the list of the
// genes the rule left out (backlog-zero lane X6-3, SOLO-TENX-FILTER-SUMMARY-NO-GENE-LIST)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishPortable
import LungfishTestSupport
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

final class RNASeqIndexPlanTenxListTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "rnaseq-index-plan-tenx-list").resolvingSymlinksInPath() }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    /// The small set with its `derived/genes.gtf` made of three genes, a protein-coding G1 and two tRNA genes that `mkgtf-3.0.0`
    /// leaves out, and the manifest's SHA-256 and size of that file made to match.
    private func setOfThreeGenes() async throws -> (storage: URL, set: URL) {
        let (storage, set) = try await RNASeqIndexPlanCommandTests.builtSet(in: root)
        func lines(_ gene: String, _ biotype: String, _ start: Int) -> String {
            "chr1\tt\tgene\t\(start)\t\(start + 9)\t.\t+\t.\tgene_id \"\(gene)\"; gene_biotype \"\(biotype)\";\n"
                + "chr1\tt\texon\t\(start)\t\(start + 9)\t.\t+\t.\tgene_id \"\(gene)\"; transcript_id \"\(gene):1\";\n"
        }
        let gtf = Data((lines("G1", "protein_coding", 1) + lines("G2", "tRNA", 21) + lines("G3", "tRNA", 41)).utf8)
        try gtf.write(to: set.appendingPathComponent("derived/genes.gtf"))
        let url = set.appendingPathComponent(ReferenceSetManifest.filename)
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var derived = try XCTUnwrap(manifest["derived"] as? [String: Any])
        var counting = try XCTUnwrap(derived["countingGTF"] as? [String: Any])
        counting["sha256"] = PortableDigest.sha256Hex(of: gtf)
        counting["size"] = gtf.count
        derived["countingGTF"] = counting
        manifest["derived"] = derived
        try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys]).write(to: url)
        return (storage, set)
    }

    /// Red first: the summary gives the genes left out out of the genes of `derived/genes.gtf`, and names the file of the plan folder
    /// that holds their ids, one a line, in the order of the GTF. The JSON facts carry the total and the file's path.
    func testTheSummaryNamesTheTotalAndTheListFileOfTheGenesTheRuleLeftOut() async throws {
        let (storage, set) = try await setOfThreeGenes()
        let files = try RNASeqIndexPlanCommandTests.writeImageFiles(in: root)
        let out = root.appendingPathComponent("tenx/idx")
        try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        let given = RNASeqIndexPlanCommandTests.planArguments(set: set, storage: storage, output: out, files: files)
        let summary = try RNASeqIndexPlanSubcommand.parse(given + ["--tenx-filter", "mkgtf-3.0.0"]).writePlan()
        let line = try XCTUnwrap(summary.lines.first { $0.hasPrefix("The 10x filter rule") }, summary.lines.joined(separator: "\n"))
        XCTAssertTrue(line.hasPrefix("The 10x filter rule mkgtf-3.0.0 left out 2 of 3 genes of derived/genes.gtf. "), line)
        XCTAssertTrue(line.contains("made/tenx1-mkgtf-3.0.0/genes-left-out.txt"), line)
        let list = out.appendingPathComponent("made/tenx1-mkgtf-3.0.0/genes-left-out.txt")
        XCTAssertEqual(try String(contentsOf: list, encoding: .utf8), "G2\nG3\n")
        let facts = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(summary.json.utf8)) as? [String: Any])
        XCTAssertEqual(facts["genesLeftOut"] as? Int, 2)
        XCTAssertEqual(facts["genesTotal"] as? Int, 3)
        XCTAssertEqual(facts["genesLeftOutList"] as? String, list.path)
    }

    /// README-SOURCE-BELOW-PLAN-FOLDER, red first: the list of staged files names each source by its full path. The made GTF's
    /// source in staging-files.json is a path inside the plan folder, so the line names it below the plan folder.
    func testEveryListedSourceIsAFullPathAndTheMadeGTFIsBelowThePlanFolder() async throws {
        let (storage, set) = try await setOfThreeGenes()
        let files = try RNASeqIndexPlanCommandTests.writeImageFiles(in: root)
        let out = root.appendingPathComponent("tenx/idx")
        try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        let given = RNASeqIndexPlanCommandTests.planArguments(set: set, storage: storage, output: out, files: files)
        let summary = try RNASeqIndexPlanSubcommand.parse(given + ["--tenx-filter", "mkgtf-3.0.0"]).writePlan()
        let printed = summary.lines.joined(separator: "\n")
        let sources = summary.lines.compactMap { line in line.range(of: "  from ").map { String(line[$0.upperBound...]) } }
        XCTAssertFalse(sources.isEmpty, printed)
        for source in sources { XCTAssertTrue(source.hasPrefix("/"), "\(source) is not a full path: \(printed)") }
        let facts = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(summary.json.utf8)) as? [String: Any])
        let made = try XCTUnwrap(facts["madeGTF"] as? String)
        XCTAssertTrue(made.hasPrefix(out.path + "/"), made)
        XCTAssertTrue(sources.contains(made), "the made GTF's line names \(made): \(printed)")
    }
}
