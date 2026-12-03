// ProvenanceInspectorRepairedTaxTriageTests.swift - A TaxTriage result whose database a later build rebuilt drops two notes
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// AFFECTED-REPAIRED-RESULT-KEEPS-NOTICE (BIO-a). Opening a TaxTriage result in a project the app can edit builds its
// database again and counts it, but the result's record still names the build that ran the analysis, and the record is
// never rewritten. The Inspector's lookup reads the database's marks off the main actor: the `fitted_bam_samples` mark
// drops BUILDDB-BAM-FIT, a read-count mark drops TTREADS, and a database with neither keeps both. Each case drives
// `load(item:)` with a record and a database on disk.

import XCTest
import LungfishTestSupport
@testable import LungfishApp
@testable import LungfishIO
@testable import LungfishWorkflow

@MainActor
final class ProvenanceInspectorRepairedTaxTriageTests: XCTestCase {
    private let stable = "Lungfish 2026.10.29 (12045)"

    func testADatabaseWithTheFitAndReadCountMarksDropsTheBAMFitAndReadsRows() async throws {
        let folder = try makeTaxTriageResultFolder(record: stable, marks: [
            TaxTriageDatabase.fittedBAMSamplesMetadataKey: "[]",
            TaxTriageDatabase.readCountMetadataKey: TaxTriageDatabase.currentReadCount,
        ])
        // The result holds a saved BLAST search, so the BLAST badge rows stay with every other row (ruling X3-2-decide Q3).
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent(BlastVerificationArchive.directoryName), withIntermediateDirectories: true
        )
        let loaded = try await loadTaxTriageResult(folder)
        let expected = AffectedResults.rows(forAppVersion: stable, kind: .taxTriage).map(\.backlogID)
            .filter { !["BUILDDB-BAM-FIT", "TTREADS", "TT-STRAIN-GROUP"].contains($0) }
        XCTAssertEqual(loaded.posted, expected, "the marks show the rebuild fixed all three, and every other row stays")
        XCTAssertEqual(loaded.warnings, try affectedWords(expected), "the Warnings hold the rows the strip is told")
    }

    func testTheReadCountMarkOfAnyBuildSinceTTREADSDropsOnlyTTREADS() async throws {
        let folder = try makeTaxTriageResultFolder(record: stable, marks: [
            TaxTriageDatabase.readCountMetadataKey: "odr_reads_aligned",
        ])
        let posted = try await loadTaxTriageResult(folder).posted
        XCTAssertFalse(posted.contains("TTREADS"), "3.2 TTREADS wrote this mark when it counted")
        XCTAssertTrue(posted.contains("BUILDDB-BAM-FIT"), "a database with no fit mark can still hold another sample's BAM")
    }

    func testADatabaseWithNoMarkOrNoDatabaseKeepsBothRows() async throws {
        for marks in [[:], nil] as [[String: String]?] {
            let folder = try makeTaxTriageResultFolder(record: stable, marks: marks)
            let posted = try await loadTaxTriageResult(folder).posted
            XCTAssertTrue(posted.contains("BUILDDB-BAM-FIT"), "\(String(describing: marks))")
            XCTAssertTrue(posted.contains("TTREADS"), "the recount left no mark, so the row stays")
        }
    }

    func testADatabaseThatKeptSamplesItDidNotRecountKeepsBothRows() async throws {
        let folder = try makeTaxTriageResultFolder(record: stable, marks: [
            TaxTriageDatabase.fittedBAMSamplesMetadataKey: "[]",
            TaxTriageDatabase.readCountMetadataKey: TaxTriageDatabase.currentReadCount,
            "not_recounted_samples": "[\"S2\"]",
        ])
        let posted = try await loadTaxTriageResult(folder).posted
        XCTAssertTrue(posted.contains("BUILDDB-BAM-FIT"), "the rebuild kept S2's rows as the older database held them")
        XCTAssertTrue(posted.contains("TTREADS"), "the rebuild did not recount S2")
    }

    func testTheBAMFitRowSaysToExportItsTablesAgain() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "BUILDDB-BAM-FIT" })
        XCTAssertTrue(row.whatToDo.hasSuffix("--force, then export again any table made from it."), row.whatToDo)
    }
}

// MARK: - A TaxTriage result folder on disk, loaded as the sidebar loads it

@MainActor
extension XCTestCase {
    /// A TaxTriage result folder whose root record is `workflow` of `record`, the app version at its root, with
    /// `taxtriage.sqlite` holding `marks`, or no database when `marks` is nil. The record is written as bytes, as the
    /// Inspector tests of a foreign record write it, so the writer stamps nothing.
    func makeTaxTriageResultFolder(
        record appVersion: String, marks: [String: String]?, workflow: String = "lungfish.taxtriage.run"
    ) throws -> URL {
        let folder = try TestTempDirectory.make(prefix: "affected-taxtriage-result")
        addTeardownBlock { TestTempDirectory.cleanup(folder) }
        var envelope = ProvenanceEnvelope.fixture(workflowName: workflow)
        envelope.workflowName = workflow
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: appVersion)
        try ProvenanceJSON.encoder.encode(envelope)
            .write(to: folder.appendingPathComponent(ProvenanceRecorder.provenanceFilename))
        if let marks {
            _ = try TaxTriageDatabase.create(
                at: folder.appendingPathComponent("taxtriage.sqlite"),
                rows: [Self.affectedTaxTriageRow(sample: "S1")],
                metadata: marks.merging(["tool": "taxtriage"]) { mark, _ in mark }
            )
        }
        return folder
    }

    /// Loads `folder` as the sidebar's TaxTriage result and returns the affected rows the lookup told the viewer's strip,
    /// by id, and the Warnings it shows under the title of an affected result.
    func loadTaxTriageResult(_ folder: URL) async throws -> (posted: [String], warnings: [String]) {
        let model = ProvenanceInspectorViewModel()
        var posted: [AffectedResultRow] = []
        let token = NotificationCenter.default.addObserver(
            forName: .affectedResultsDidChange, object: model, queue: nil
        ) { note in
            posted = note.userInfo?[ProvenanceInspectorViewModel.affectedResultsRowsKey] as? [AffectedResultRow] ?? []
        }
        defer { NotificationCenter.default.removeObserver(token) }
        model.load(item: ProvenanceInspectableItem(
            url: folder, sidebarType: .taxTriageResult, contentMode: .metagenomics, displayName: "TaxTriage"
        ))
        let finished = await waitUntil(budget: .lookup, pollInterval: .milliseconds(5)) { !model.isLoading }
        XCTAssertTrue(finished, "the lookup ends")
        XCTAssertNotNil(model.resolvedEnvelope, "the lookup found the record on disk")
        let warnings = model.warnings.filter { $0.title == ProvenanceInspectorViewModel.affectedResultsWarningTitle }
        return (posted.map(\.backlogID), warnings.map(\.message))
    }

    /// The words of the rows `ids`, in that order.
    func affectedWords(_ ids: [String]) throws -> [String] {
        try ids.map { id in try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == id }, id).words }
    }

    static func affectedTaxTriageRow(sample: String) -> TaxTriageTaxonomyRow {
        TaxTriageTaxonomyRow(
            sample: sample, organism: "Alpha virus", taxId: 1001, status: nil, tassScore: 0.9, readsAligned: 40,
            uniqueReads: 20, pctReads: nil, pctAlignedReads: nil, coverageBreadth: 50, meanCoverage: nil, meanDepth: nil,
            confidence: "High", k2Reads: nil, parentK2Reads: nil, giniCoefficient: nil, meanBaseQ: nil, meanMapQ: nil,
            mapqScore: nil, disparityScore: nil, minhashScore: nil, diamondIdentity: nil, k2DisparityScore: nil,
            siblingsScore: nil, breadthWeightScore: nil, hhsPercentile: nil, isAnnotated: nil, annClass: nil,
            microbialCategory: nil, highConsequence: nil, isSpecies: nil, pathogenicSubstrains: nil, sampleType: nil,
            bamPath: "\(sample)/minimap2/\(sample).bam", bamIndexPath: "\(sample)/minimap2/\(sample).bam.bai",
            primaryAccession: "NC_1001", accessionLength: 10_000
        )
    }
}
