// TaxonomyBlastRestoreOneFolderTests.swift - A saved BLAST search restores under its own sample's row in one project folder
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// KRAKEN2-RESTORE-TAXID-ONLY (lane W1-3). A project keeps every saved search in one `blast-verifications` folder. The
// restore matched the tax ID alone, so of two saved searches of one taxon, one per sample, both samples' rows showed the
// newer one, whoever it was about. The live search already matched the sample too.

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow
import LungfishKit
import LungfishTestSupport
@testable import LungfishTaxonomyUI

@MainActor
final class TaxonomyBlastRestoreOneFolderTests: XCTestCase {
    private var scratch: URL!
    private var host: NSWindow?

    override func setUpWithError() throws {
        scratch = try TestTempDirectory.make(prefix: "kraken2-restore-one-folder")
    }

    override func tearDownWithError() throws {
        host?.contentView = nil
        host = nil
        TestTempDirectory.cleanup(scratch)
    }

    /// Two saved searches of Viruses in one folder, S1's the newer. Restoring S2's row gives S2's search. At the base it gave
    /// S1's, the newest of the taxon.
    func testRestoringOneSamplesRowGivesThatSamplesSearchFromTheSharedFolder() throws {
        let display = try makeDisplay()
        try writeSubmitRecord(rid: "RID-S2", sample: "S2", savedAt: Self.earlier, folder: "Viruses-s2")
        try writeSubmitRecord(rid: "RID-S1", sample: "S1", savedAt: Self.later, folder: "Viruses-s1")

        let restored = display.controller.restoreSavedBlastVerification(for: display.virusesInS2)
        XCTAssertEqual(restored?.rid, "RID-S2", "sample S2's row shows S2's own search, not the newer search of S1")
        XCTAssertEqual(display.controller.lastBlastSampleId, "S2")
        XCTAssertEqual(display.controller.lastBlastRecordURL?.pathComponents.contains("Viruses-s2"), true)

        let other = try makeDisplay()
        XCTAssertEqual(other.controller.restoreSavedBlastVerification(for: other.virusesInS1)?.rid, "RID-S1")
    }

    /// The selection path reads the folder off the main actor and must pick by the sample too.
    func testSelectingOneSamplesRowGivesThatSamplesSearchFromTheSharedFolder() async throws {
        let display = try makeDisplay()
        let vc = display.controller
        try writeSubmitRecord(rid: "RID-S2", sample: "S2", savedAt: Self.earlier, folder: "Viruses-s2")
        try writeSubmitRecord(rid: "RID-S1", sample: "S1", savedAt: Self.later, folder: "Viruses-s1")

        vc.testSunburstView.onNodeSelected?(display.virusesInS2)
        await vc.scheduleSavedBlastVerificationRestore(for: display.virusesInS2, force: true)?.value
        XCTAssertEqual(vc.lastBlastResult?.rid, "RID-S2", "sample S2's row shows S2's own search")

        vc.testSunburstView.onNodeSelected?(display.virusesInS1)
        await vc.scheduleSavedBlastVerificationRestore(for: display.virusesInS1, force: true)?.value
        XCTAssertEqual(vc.lastBlastResult?.rid, "RID-S1")
    }

    /// A pin, green at the base. A record that names no sample, as one written before the field, still restores under any
    /// sample's row, as the live search reads it.
    func testARecordThatNamesNoSampleStillRestoresUnderEitherRow() throws {
        let display = try makeDisplay()
        try writeSubmitRecord(rid: "RID-NONE", sample: nil, savedAt: Self.earlier, folder: "Viruses-none")
        XCTAssertEqual(display.controller.restoreSavedBlastVerification(for: display.virusesInS2)?.rid, "RID-NONE")
        let other = try makeDisplay()
        XCTAssertEqual(other.controller.restoreSavedBlastVerification(for: other.virusesInS1)?.rid, "RID-NONE")
    }

    /// Both samples have the same taxon. Neither row needs to be visible to resolve its own search.
    func testHiddenSecondSampleRestoresItsOwnSearchFromTheSharedFolder() throws {
        let display = try makeDisplay()
        let vc = display.controller
        let table = vc.testTableView
        let s1 = display.virusesInS1
        let s2 = display.virusesInS2
        try writeSubmitRecord(rid: "RID-S2", sample: "S2", savedAt: Self.earlier, folder: "Viruses-s2")
        try writeSubmitRecord(rid: "RID-S1", sample: "S1", savedAt: Self.later, folder: "Viruses-s1")

        table.testingApplyColumnFilter(ColumnFilter(columnId: "reads", op: .lessOrEqual, value: "30"))
        XCTAssertEqual(vc.samplePickerState.selectedSamples, Set(["S1", "S2"]))
        XCTAssertEqual(vc.currentBatchSampleId, "S1")
        XCTAssertEqual(s1.taxId, s2.taxId)
        for node in [s1, s2] {
            XCTAssertEqual(table.filteredNodeIDs?.contains(ObjectIdentifier(node)), false)
            XCTAssertEqual(table.outlineView.row(forItem: node), -1)
        }
        XCTAssertEqual(vc.owningSampleId(for: s1), "S1")
        XCTAssertEqual(vc.owningSampleId(for: s2), "S2")
        XCTAssertEqual(vc.restoreSavedBlastVerification(for: s2)?.rid, "RID-S2")
        XCTAssertEqual(vc.lastBlastSampleId, "S2")
        XCTAssertTrue(vc.lastBlastNode === s2)
        XCTAssertEqual(vc.lastBlastRecordURL?.pathComponents.contains("Viruses-s2"), true)
        XCTAssertEqual(table.outlineView.row(forItem: s2), -1)
    }

    // MARK: - Fixtures

    private static let earlier = Date(timeIntervalSince1970: 1_790_000_000)
    private static let later = earlier.addingTimeInterval(60)

    private struct Display {
        let controller: TaxonomyViewController
        let virusesInS1: TaxonNode
        let virusesInS2: TaxonNode
    }

    /// The project folder every row's resolver gives, as a project keeps one `blast-verifications` folder.
    private var project: URL { scratch.appendingPathComponent("Project.lungfish", isDirectory: true) }

    /// A merged two-sample display with Viruses under both samples, whose resolver gives every row the one project folder.
    private func makeDisplay() throws -> Display {
        let database = try makeMultiSampleDatabase()
        let vc = TaxonomyViewController()
        isolateLayouts(vc)
        _ = vc.view
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: window.frame)
        window.contentView?.addSubview(vc.view)
        host = window
        vc.batchURL = scratch
        vc.configureFromDatabase(database)
        vc.testTableView.expandAll()
        vc.testTableView.outlineView.layoutSubtreeIfNeeded()
        let project = project
        vc.blastVerificationDirectoryResolver = { _ in project }

        let root = try XCTUnwrap(vc.testTableView.tree).root
        func viruses(in sample: String) throws -> TaxonNode {
            let sampleNode = try XCTUnwrap(root.children.first { $0.taxId < 0 && $0.name == sample }, "sample \(sample)")
            return try XCTUnwrap(Self.find(10239, in: sampleNode), "Viruses in \(sample)")
        }
        let s1 = try viruses(in: "S1")
        let s2 = try viruses(in: "S2")
        XCTAssertEqual(vc.owningSampleId(for: s1), "S1")
        XCTAssertEqual(vc.owningSampleId(for: s2), "S2")
        return Display(controller: vc, virusesInS1: s1, virusesInS2: s2)
    }

    private static func find(_ taxId: Int, in node: TaxonNode) -> TaxonNode? {
        if node.taxId == taxId { return node }
        for child in node.children {
            if let hit = find(taxId, in: child) { return hit }
        }
        return nil
    }

    /// The folder `blast submit` writes for a search of Viruses from `sample`, with only the record the restore reads.
    private func writeSubmitRecord(rid: String, sample: String?, savedAt: Date, folder: String) throws {
        let directory = BlastVerificationArchive.directoryURL(for: project).appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let request = BlastVerificationRequest(
            taxonName: "Viruses", taxId: 10239, sequences: [(id: "read_1", sequence: "ACGTACGTAC")],
            database: BlastDatabaseID.coreNT.rawValue
        )
        let record = BlastSubmissionRecord(
            savedAt: savedAt,
            query: .init(fileName: BlastSubmissionRecord.queryFileName, sha256: String(repeating: "0", count: 64), sequenceCount: 1),
            lineage: .init(sourceResult: "@/Analyses/kraken2-run", sample: sample, taxId: 10239, subsampleCount: 1, subsampleSeed: 0),
            search: .init(request),
            result: Self.verification(rid: rid, at: savedAt)
        )
        try BlastSubmissionRecord.encoder.encode(record)
            .write(to: directory.appendingPathComponent(BlastSubmissionRecord.recordFileName))
    }

    private static func verification(rid: String, at date: Date) -> BlastVerificationResult {
        BlastVerificationResult(
            taxonName: "Viruses",
            taxId: 10239,
            readResults: [
                BlastReadResult(
                    id: "read_1", verdict: .verified, topHitOrganism: "Viruses", topHitAccession: "NC_000001.1",
                    percentIdentity: 99.0, eValue: 0.0, matchesQueriedTaxon: true
                )
            ],
            submittedAt: date,
            completedAt: date,
            rid: rid,
            blastProgram: "megablast",
            database: "core_nt"
        )
    }

    /// S1 and S2 each hold Viruses.
    private func makeMultiSampleDatabase() throws -> Kraken2Database {
        let rows = [
            Kraken2ClassificationRow(sample: "S1", taxonName: "root", taxId: 1, rank: "R", rankDisplayName: "Root", readsDirect: 0, readsClade: 100, percentage: 100.0, parentTaxId: nil, depth: 0, fractionDirect: 0),
            Kraken2ClassificationRow(sample: "S1", taxonName: "Viruses", taxId: 10239, rank: "D", rankDisplayName: "Domain", readsDirect: 60, readsClade: 60, percentage: 60.0, parentTaxId: 1, depth: 1, fractionDirect: 0.6),
            Kraken2ClassificationRow(sample: "S2", taxonName: "root", taxId: 1, rank: "R", rankDisplayName: "Root", readsDirect: 0, readsClade: 90, percentage: 100.0, parentTaxId: nil, depth: 0, fractionDirect: 0),
            Kraken2ClassificationRow(sample: "S2", taxonName: "Viruses", taxId: 10239, rank: "D", rankDisplayName: "Domain", readsDirect: 40, readsClade: 40, percentage: 44.4, parentTaxId: 1, depth: 1, fractionDirect: 0.44),
        ]
        return try Kraken2Database.create(
            at: scratch.appendingPathComponent("kraken2-\(UUID().uuidString).sqlite"),
            rows: rows,
            metadata: [
                "total_reads_S1": "100", "classified_reads_S1": "100", "unclassified_reads_S1": "0",
                "total_reads_S2": "90", "classified_reads_S2": "90", "unclassified_reads_S2": "0",
            ]
        )
    }
}
