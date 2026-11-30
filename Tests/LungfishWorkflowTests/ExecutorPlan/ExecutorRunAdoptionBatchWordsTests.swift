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

    /// The command the record names repeats each genome, so the recorded command reproduces the adopt (CLI equivalence).
    func testTheRecordedCommandRepeatsEachGenome() {
        XCTAssertEqual(
            ExecutorRunAdoption.countsCLIArguments(
                resultFolder: URL(fileURLWithPath: "/returned"), projectDirectory: URL(fileURLWithPath: "/project"), name: "hgmm",
                storageRoot: nil, eventsOn: false, genomes: ["hg19", "mm10"]),
            ["import", "rnaseq", "/returned", "--adopt", "--project", "/project", "--name", "hgmm", "--genome", "hg19", "--genome", "mm10"])
    }

    // MARK: - ADOPT-MIXED-STATE-WORDS-NO-ONE-TABLE
    //
    // The scoring and duplicates refusals are pinned in ExecutorRunAdoptionDefaultRouteTests and ExecutorRunAdoptionRNASeqTests.
    // `rnaseq export` joins no two routes and no two sets, so each refusal says that each batch exports by itself and names
    // the step that gives one table.

    private static let bulkPlanURL = ExecutorRunAdoptionRNASeqTests.pinnedPlan
    private static let soloPlanURL = RNASeqFixtures.root.appendingPathComponent("solo-plan/plan-tenx-3p-v3.json")

    /// A pinned plan named for `sample`. With `other`, the id of its reference set is replaced throughout the plan's text, so
    /// the plan stays whole and names a second set.
    private func plan(_ url: URL, sample: String, renamingSetTo other: String? = nil) throws -> ExecutionPlan {
        var text = try String(contentsOf: url, encoding: .utf8)
        if let other {
            let id = try XCTUnwrap(try ExecutionPlan.decode(Data(text.utf8)).pipeline?.referenceSet.id)
            text = text.replacingOccurrences(of: id, with: other)
        }
        var plan = try ExecutionPlan.decode(Data(text.utf8))
        plan.sampleValues?.sampleName = sample
        return plan
    }

    /// A batch folder of the two samples, each folder named for its plan's sample.
    private func batch(_ one: ExecutionPlan, _ two: ExecutionPlan, files: [String: Data]) throws -> URL {
        let batch = root.appendingPathComponent("batch", isDirectory: true)
        for plan in [one, two] {
            _ = try Fixture.make(root: batch, name: try XCTUnwrap(plan.sampleValues?.sampleName), plan: plan, contents: files)
        }
        return batch
    }

    private func refusal(_ folder: URL, line: UInt = #line) -> ExecutorAdoptRefusal? {
        do {
            _ = try prepare(folder)
            XCTFail("The adopt took the batch", line: line)
            return nil
        } catch {
            XCTAssertTrue(error is ExecutorAdoptRefusal, "\(error)", line: line)
            return error as? ExecutorAdoptRefusal
        }
    }

    /// Two salmon samples planned against two sets: the batches adopt apart, and one reference set gives one table.
    func testABatchOfTwoReferenceSetsIsRefusedInWordsThatNameTheStepThatGivesOneTable() async throws {
        let set = try await buildSet()
        let one = try plan(Self.bulkPlanURL, sample: "sample1")
        let two = try plan(Self.bulkPlanURL, sample: "sample2", renamingSetTo: "other-set")
        let setID = try XCTUnwrap(one.pipeline?.referenceSet.id)
        let refused = refusal(try batch(one, two, files: try ExecutorRunAdoptionRNASeqTests.returnedFiles(set)))
        XCTAssertEqual(refused?.field, "pipeline.referenceSet")
        XCTAssertEqual(
            refused?.cause,
            "The samples sample1 and sample2 name two reference sets, \(setID) and other-set. One result holds one set, "
                + "so adopt them as two batches, and each batch exports by itself. To get one table, plan the samples again "
                + "against one reference set.")
    }

    /// Two salmon samples whose plans differ in one setting of the route, here poly-G trimming: one route gives one table.
    func testABatchOfTwoRoutesIsRefusedInWordsThatNameTheStepThatGivesOneTable() async throws {
        let set = try await buildSet()
        let one = try plan(Self.bulkPlanURL, sample: "sample1")
        var two = try plan(Self.bulkPlanURL, sample: "sample2")
        let on = "Poly-G trimming: on (chosen), Trim Galore 2.3.0 --poly_g"
        let at = try XCTUnwrap(two.pipeline?.settings.firstIndex { $0.id == "trimming" })
        two.pipeline?.settings[at].value = on
        two.pipeline?.settings[at].source = .option
        two.pipeline?.route?.settings["trimming"] = on
        for index in two.steps.indices where two.steps[index].tool?.id == "trim_galore" {
            two.steps[index].arguments = two.steps[index].arguments.map { $0 == "--no_poly_g" ? "--poly_g" : $0 }
        }
        let refused = refusal(try batch(one, two, files: try ExecutorRunAdoptionRNASeqTests.returnedFiles(set)))
        XCTAssertEqual(refused?.field, "pipeline.route")
        XCTAssertEqual(
            refused?.cause,
            "The samples sample1 and sample2 were planned with two routes, which differ in trimming. One result holds one route, "
                + "so adopt them as two batches, and each batch exports by itself. To get one table, plan the samples again "
                + "with one route.")
    }

    /// The single-cell adopt's refusal of two sets says the same.
    func testASoloBatchOfTwoReferenceSetsIsRefusedInWordsThatNameTheStepThatGivesOneTable() async throws {
        _ = try await buildSet()
        let one = try plan(Self.soloPlanURL, sample: "S1")
        let two = try plan(Self.soloPlanURL, sample: "S2", renamingSetTo: "other-set")
        let setID = try XCTUnwrap(one.pipeline?.referenceSet.id)
        let refused = refusal(try batch(one, two, files: Solo.soloFiles()))
        XCTAssertEqual(refused?.field, "pipeline.referenceSet")
        XCTAssertEqual(
            refused?.cause,
            "The samples S1 and S2 name two reference sets, \(setID) and other-set. One result holds one set, "
                + "so adopt them as two batches, and each batch exports by itself. To get one table, plan the samples again "
                + "against one reference set.")
    }

    /// The single-cell adopt's refusal of two routes, here two cell filters, says the same.
    func testASoloBatchOfTwoRoutesIsRefusedInWordsThatNameTheStepThatGivesOneTable() async throws {
        _ = try await buildSet()
        let one = try plan(Self.soloPlanURL, sample: "S1")
        var two = try plan(Self.soloPlanURL, sample: "S2")
        let filter = "CellRanger2.2 3000 0.99 10"
        let at = try XCTUnwrap(two.pipeline?.settings.firstIndex { $0.id == "cellFilter" })
        two.pipeline?.settings[at].value = filter
        two.pipeline?.route?.settings["cellFilter"] = filter
        let refused = refusal(try batch(one, two, files: Solo.soloFiles()))
        XCTAssertEqual(refused?.field, "pipeline.route")
        XCTAssertEqual(
            refused?.cause,
            "The samples S1 and S2 were planned with two routes, which differ in cellFilter. One result holds one route, "
                + "so adopt them as two batches, and each batch exports by itself. To get one table, plan the samples again "
                + "with one route.")
    }
}
