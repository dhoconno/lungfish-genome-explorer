// ExecutorRunAdoptionBatchWordsTests.swift - The counts adopt's genomes of a two-genome single-cell reference and the words
// of a batch whose samples differ in state (Backlog zero lane W13-7)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import Foundation
import LungfishCore
import LungfishIO
import LungfishPortable
import LungfishTestSupport
@testable import LungfishWorkflow

final class ExecutorRunAdoptionBatchWordsTests: XCTestCase {
    private typealias Fixture = SchemaTwoReturnedFolder
    private typealias Solo = ExecutorRunAdoptionSoloTests
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "ExecutorRunAdoptionBatchWords") }
    override func tearDownWithError() throws { if let root { try? FileManager.default.removeItem(at: root) } }

    private var storageRoot: URL { root.appendingPathComponent("storage", isDirectory: true) }

    /// The refset-mito set of the LGE layout under the storage root, the set the pinned plans name.
    private func buildSet() async throws -> ReferenceSetOutcome {
        try await ReferenceSetMitoFixture.build(.lge, root: storageRoot, deriver: StandInTranscriptDeriver()).0
    }

    private func prepare(_ folder: URL, genomes: [String] = []) throws -> ExecutorCountsAdoption {
        try ExecutorRunAdoption.prepareCounts(folder, storageRoot: storageRoot, name: "adopted", genomes: genomes, policy: .release)
    }

    // MARK: - SOLO-ADOPT-HGMM-GENOMES-NOT-NAMED

    /// STARsolo's files of an hgmm return: the 13 genes of the mito set, the first 7 under the hg19 prefix and the rest
    /// under mm10's, as the 10x reference of two genomes names its genes.
    static func hgmmFiles() -> [String: Data] {
        var files = Solo.soloFiles()
        let features = Solo.genes.enumerated().map { "\($0.offset < 7 ? "hg19" : "mm10")_\($0.element)\t\($0.element)\tGene Expression\n" }
        files["solo/Solo.out/Gene/filtered/features.tsv"] = Data(features.joined().utf8)
        return files
    }

    /// The adopt of an hgmm return with `--genome hg19 --genome mm10` carries both genomes to the writer's request and
    /// states them in the counting step's lines. Naming hg19 alone is the reader's refusal of a feature of no named genome,
    /// and naming none states none.
    func testAnHgmmReturnAdoptedWithItsGenomesStatesThem() async throws {
        _ = try await buildSet()
        let returned = try Fixture.make(root: root, name: "S1", plan: try Solo.pinned("tenx-3p-v3"), contents: Self.hgmmFiles())
        let adoption = try prepare(returned.folder, genomes: ["hg19", "mm10"])
        XCTAssertEqual(adoption.request.genomes, ["hg19", "mm10"])
        let lines = try XCTUnwrap(adoption.samples.first?.soloSample?.lines)
        XCTAssertEqual(lines["genomes"], .string("hg19, mm10, named by the person by the prefix of each gene id"))
        XCTAssertThrowsError(try prepare(returned.folder, genomes: ["hg19"])) {
            let words = $0.localizedDescription
            XCTAssertTrue(words.contains("mm10_ND3") && words.contains("starts with none of the genomes named (hg19)"), words)
        }
        let unnamed = try prepare(returned.folder)
        XCTAssertEqual(unnamed.request.genomes, [])
        XCTAssertEqual(unnamed.samples.first?.soloSample?.lines["genomes"], .string("Not named"))
    }

    /// The genomes name a single-cell reference, so a plan that counts bulk reads is refused in words that say why, before
    /// any file exists and before the storage root is read for its set.
    func testAGenomeWithAPlanThatCountsBulkReadsIsRefusedInWordsThatSayWhy() throws {
        let returned = try Fixture.make(root: root)
        XCTAssertThrowsError(try prepare(returned.folder, genomes: ["hg19"])) {
            let refused = $0 as? ExecutorAdoptRefusal
            XCTAssertEqual(refused?.field, "pipeline.modality")
            XCTAssertEqual(refused?.cause, "--genome names the genomes of a single-cell reference, and this plan counts bulk reads.")
        }
    }
}
