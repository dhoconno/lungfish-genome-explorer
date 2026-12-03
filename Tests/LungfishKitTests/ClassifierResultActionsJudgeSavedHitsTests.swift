// ClassifierResultActionsJudgeSavedHitsTests.swift - A saved Not judged search comes back to its row judged
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// X10-7 row BLAST-JUDGE-SAVED-HITS. A search saved with no NCBI Taxonomy reads Not judged. When the dump is installed the
// pane judges it again from the hits the record kept, says so, and writes nothing to the record. The scan's task is
// awaited, so no test sleeps. The dump is a few rows in a temporary folder, and nothing is sent.

import AppKit
import LungfishCore
import LungfishKit
import LungfishTestSupport
import XCTest

@MainActor
final class ClassifierResultActionsJudgeSavedHitsTests: XCTestCase {
    private var saved: SavedBlastSearchProject!
    private var actions: ClassifierResultActions!
    private var row: BlastSavedSearchRow!
    private var recordURL: URL!
    private var dump: URL!

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        OperationCenter.useTemporaryFailureReportsForTesting()
        saved = try SavedBlastSearchProject()
        actions = ClassifierResultActions()
        row = BlastSavedSearchRow(sourceResultURL: try saved.result("result-J"), sample: "S1", taxId: 28875, contig: "NC_1")
        recordURL = try writeNotJudgedRecord()
        dump = try writeDump(listing: [28875, 10941, 77777])
    }

    override func tearDown() async throws {
        actions = nil
        saved?.remove()
        try await super.tearDown()
    }

    private func hit(_ organism: String, _ taxId: Int) -> BlastHitSummary {
        BlastHitSummary(
            rank: 1, accession: "ACC\(taxId)", organism: organism, taxId: taxId, percentIdentity: 99, queryCoverage: 100,
            eValue: 1e-50, bitScore: 200, alignmentLength: 150
        )
    }

    private func verifiedRead(_ id: String, _ top: BlastHitSummary) -> BlastReadResult {
        BlastReadResult(
            id: id, verdict: .verified, topHitOrganism: top.organism, topHitAccession: top.accession, percentIdentity: 99,
            queryCoverage: 100, eValue: 1e-50, alignmentLength: 150, bitScore: 200, topHits: [top], matchesQueriedTaxon: true,
            topHitRelation: .clade
        )
    }

    /// A record saved with the row's own tax ID and name, as a search with no NCBI Taxonomy writes it.
    private func writeNotJudgedRecord() throws -> URL {
        let done = Date(timeIntervalSince1970: 1_800_000_000)
        let reads = [
            verifiedRead("r1", hit("Human rotavirus A", 10941)),
            verifiedRead("r2", hit("Rotavirus A", 28875)),
            verifiedRead("r3", hit("Rotavirus A-like virus", 77777)),
        ]
        let result = BlastVerificationResult(
            taxonName: "Rotavirus A", taxId: 28875, readResults: reads, submittedAt: done.addingTimeInterval(-60),
            completedAt: done, rid: "RID-J", blastProgram: "blastn", database: "core_nt"
        ).judged(at: .rowTaxId)
        let request = BlastVerificationRequest(
            taxonName: "Rotavirus A", taxId: 28875, sequences: [(id: "r1", sequence: "ACGT")], database: "core_nt",
            acceptedTaxIds: [28875], acceptedTaxonNames: ["Rotavirus A"], judgedAt: .rowTaxId
        )
        let record = BlastSubmissionRecord(
            savedAt: done, query: .init(fileName: BlastSubmissionRecord.queryFileName, sha256: "0", sequenceCount: 1),
            lineage: .init(sourceResult: "@/Analyses/result-J", sample: "S1", taxId: 28875, contig: "NC_1"),
            search: .init(request), result: result
        )
        let folder = saved.project.appendingPathComponent("blast-verifications/search-RID-J", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(BlastSubmissionRecord.recordFileName)
        try BlastSubmissionRecord.encoder.encode(record).write(to: url)
        return url
    }

    /// A taxonomy dump that lists `listing`. 28875 is a species with the strain 10941, and 77777, a species of its own,
    /// holds the name "Rotavirus A-like virus", so the name "Rotavirus A" judges nothing.
    private func writeDump(listing: [Int]) throws -> URL {
        let all: [(id: Int, parent: Int, rank: String, name: String)] = [
            (1, 1, "no rank", "root"), (28875, 1, "species", "Rotavirus A"), (10941, 28875, "no rank", "Human rotavirus A"),
            (77777, 1, "species", "Rotavirus A-like virus"),
        ]
        let rows = all.filter { $0.id == 1 || listing.contains($0.id) }
        let directory = saved.root.appendingPathComponent("taxonomy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try rows.map { "\($0.id)\t|\t\($0.parent)\t|\t\($0.rank)\t|\t\t|\t9\t|\n" }.joined()
            .write(to: directory.appendingPathComponent("nodes.dmp"), atomically: true, encoding: .utf8)
        try rows.map { "\($0.id)\t|\t\($0.name)\t|\t\t|\tscientific name\t|\n" }.joined()
            .write(to: directory.appendingPathComponent("names.dmp"), atomically: true, encoding: .utf8)
        return directory
    }

    private func select() async {
        actions.showSelection(count: 1, blastRow: row)
        await actions.savedBlastRestoreTask?.value
    }

    func testASavedNotJudgedSearchComesBackJudgedWhenTaxonomyIsInstalled() async throws {
        let directory = try XCTUnwrap(dump)
        actions.installedTaxonomyDirectory = { directory }

        await select()

        let shown = try XCTUnwrap(actions.lastBlastResult)
        XCTAssertEqual(shown.judgedAt, .species)
        XCTAssertEqual(shown.supportingCount, 2)
        XCTAssertEqual(shown.contradictingCount, 1)
        XCTAssertEqual(shown.confidence, .mixed)
        let words = actions.blastDrawer.judgedAtLabel.stringValue
        XCTAssertFalse(actions.blastDrawer.judgedAtLabel.isHidden)
        XCTAssertTrue(words.contains("top 5 hits"), "the pane says only the top 5 hits of each read were kept: \(words)")
        XCTAssertEqual(try BlastSubmissionRecord.load(recordURL).result.judgedAt, .rowTaxId, "reading a record never writes it")
    }

    func testASavedNotJudgedSearchStaysNotJudgedWhenNoTaxonomyIsInstalled() async throws {
        actions.installedTaxonomyDirectory = { nil }

        await select()

        XCTAssertEqual(actions.lastBlastResult?.confidence, .notJudged)
        XCTAssertEqual(actions.lastBlastResult?.judgedAt, .rowTaxId)
        XCTAssertFalse(actions.blastDrawer.judgedAtLabel.stringValue.contains("top 5 hits"))
    }

    func testASavedNotJudgedSearchStaysNotJudgedWhenTheDumpDoesNotListItsTaxId() async throws {
        let without = try writeDump(listing: [77777])
        actions.installedTaxonomyDirectory = { without }

        await select()

        XCTAssertEqual(actions.lastBlastResult?.confidence, .notJudged, "the dump does not list tax ID 28875")
        XCTAssertEqual(actions.lastBlastResult?.judgedAt, .rowTaxId)
        XCTAssertFalse(actions.blastDrawer.judgedAtLabel.stringValue.contains("top 5 hits"))
    }
}
