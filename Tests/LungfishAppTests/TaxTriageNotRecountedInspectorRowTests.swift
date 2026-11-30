// TaxTriageNotRecountedInspectorRowTests.swift - The Inspector's Operation Details names the samples a rebuild did not recount
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Sweep lane W7-5 (TT-NOT-RECOUNTED-INSPECTOR). A rebuild that kept a sample's older rows names it in the database's
// `not_recounted_samples` key. The strip above the table and Copy Summary say so, and `displayBatchGroup` puts the same
// words in the Inspector's Operation Details as the `Counts` row. This runs that route on a result folder and reads the
// Summary's view model, as InspectorBatchDetailsStaleTests does for Kraken2. A database with no key adds no row, so an
// older record displays as it did.

import AppKit
import LungfishTestSupport
import XCTest
@testable import LungfishApp
@testable import LungfishIO
@testable import LungfishKit
@testable import LungfishWorkflow

@MainActor
final class TaxTriageNotRecountedInspectorRowTests: XCTestCase {
    private var root: URL!
    private var controller: MainSplitViewController!
    private var window: NSWindow!

    /// The result view saves its column layout to `UserDefaults.standard` under the result's path.
    private var hostDefaults: HostDefaultsRestorer?

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "taxtriage-not-recounted-inspector")
        hostDefaults = HostDefaultsRestorer(keysContaining: root.lastPathComponent)
        let split = MainSplitViewController()
        let host = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
            styleMask: [.titled, .resizable, .closable],
            backing: .buffered,
            defer: false
        )
        host.contentViewController = split
        host.layoutIfNeeded()
        split.view.layoutSubtreeIfNeeded()
        controller = split
        window = host
    }

    override func tearDown() async throws {
        window.contentViewController = nil
        window = nil
        controller = nil
        hostDefaults?.restore()
        TestTempDirectory.cleanup(root)
        try await super.tearDown()
    }

    /// A key that names S2 puts the strip's line for S2 in the Inspector's Operation Details as `Counts`.
    func testOperationDetailsNameTheSampleARebuildDidNotRecount() throws {
        let batch = try makeTaxTriageBatch(notRecounted: "[\"S2\"]")

        controller.displayBatchGroup(at: batch)

        XCTAssertNotNil(controller.viewerController.taxTriageViewController, "the TaxTriage result is shown")
        XCTAssertEqual(summary.batchOperationTool, "TaxTriage")
        let counts = try XCTUnwrap(summary.batchOperationParameters["Counts"], "Operation Details hold a Counts row")
        XCTAssertTrue(counts.hasPrefix("Lungfish could not recount S2 because its report is missing from this result."), counts)
        XCTAssertTrue(counts.hasSuffix("To recount it, import the original TaxTriage run folder again, if you still have it."), counts)
    }

    /// A database with no key adds no row, so an older record displays unchanged.
    func testOperationDetailsOfADatabaseThatNamesNoSampleHoldNoCountsRow() throws {
        let batch = try makeTaxTriageBatch(notRecounted: nil)

        controller.displayBatchGroup(at: batch)

        XCTAssertNotNil(controller.viewerController.taxTriageViewController, "the TaxTriage result is shown")
        XCTAssertEqual(summary.batchOperationTool, "TaxTriage")
        XCTAssertNil(summary.batchOperationParameters["Counts"], "no sample was kept without a recount")
    }

    // MARK: - Helpers

    private var summary: DocumentSectionViewModel {
        controller.inspectorController.viewModel.documentSectionViewModel
    }

    /// A TaxTriage result folder with a two-sample database and the analysis metadata, the shape of
    /// `RenamedClassifierBatchRoutingTests.testRenamedTaxTriageBatchStillRoutesToTaxTriage`. The folder holds no report
    /// file, so the database is not stale and `displayBatchGroup` shows it.
    private func makeTaxTriageBatch(notRecounted: String?) throws -> URL {
        let batch = root.appendingPathComponent("taxtriage-batch-2026-11-29T00-00-00", isDirectory: true)
        try FileManager.default.createDirectory(at: batch, withIntermediateDirectories: true)
        var metadata = ["tool": "taxtriage"]
        if let notRecounted { metadata["not_recounted_samples"] = notRecounted }
        _ = try TaxTriageDatabase.create(
            at: batch.appendingPathComponent("taxtriage.sqlite"),
            rows: ["S1", "S2"].map(Self.row(sample:)),
            metadata: metadata
        )
        try AnalysesFolder.writeAnalysisMetadata(
            AnalysesFolder.AnalysisMetadata(tool: "taxtriage", isBatch: true, created: Date()),
            to: batch
        )
        return batch
    }

    private static func row(sample: String) -> TaxTriageTaxonomyRow {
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
