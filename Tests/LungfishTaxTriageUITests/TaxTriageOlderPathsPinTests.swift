// TaxTriageOlderPathsPinTests.swift - The strip loads on the only path a result opens by (TAXTRIAGE-OLD-PATHS-NO-STRIP)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero lane X7-7. The row says two older paths of the viewer read the control set and configure the grid
// without `loadContaminationRiskOrganisms`, so a result opened there would show no strip, and the review did not trace
// whether any route still opens a result with no database. None does. `configureFromDatabase` is the one entry, and the
// two older paths, `buildTableRows`'s control set and `applyCurrentSampleFilter`'s grid, read `metrics`, which nothing
// fills. This pin reads green at the base (PROBE: not reproduced). It turns red if a route ever fills `metrics` or opens a
// result outside batch group mode, and the strip would then need `loadContaminationRiskOrganisms` on those paths.

import AppKit
import XCTest
@testable import LungfishTaxTriageUI
@testable import LungfishIO
import LungfishKit
import LungfishWorkflow
import LungfishTestSupport

@MainActor
final class TaxTriageOlderPathsPinTests: XCTestCase {

    func testNoRouteOpensAResultWithoutItsDatabaseSoTheStripLoadsOnTheOnlyPath() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let vc = TaxTriageResultViewController()
        vc.layoutDefaults = TestDefaultsSuite(prefix: "TaxTriageOlderPathsPinTests").defaults
        _ = vc.view
        vc.configureFromDatabase(fixture.database, resultURL: fixture.root)

        XCTAssertTrue(vc.isBatchGroupMode, "the one entry opens in batch group mode, so the older single-result paths never run")
        XCTAssertTrue(vc.metrics.isEmpty, "nothing fills the metrics the older paths read")
        XCTAssertNotNil(vc.testControlsNotRecordedNoticeWords, "the strip carries its words once the database is read")
        let keys = Set([OrganismNameNormalizer.normalizedKey("Alpha virus")])
        XCTAssertTrue(
            waitUntilOnRunLoop(budget: .lookup) { vc.testBatchFlatTableView.contaminationRiskOrganismKeys == keys },
            "the control's organism was not flagged"
        )
    }

    // MARK: - Helpers

    private struct Fixture {
        let root: URL
        let database: TaxTriageDatabase

        /// Alpha virus in sample-1 and in the control NTC1, which the sidecar lists as the negative control. The
        /// database names sample-1 as not recounted, so the strip has words to show.
        init() throws {
            let fm = FileManager.default
            root = fm.temporaryDirectory
                .appendingPathComponent("TaxTriageOlderPathsPin-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            database = try TaxTriageDatabase.create(
                at: root.appendingPathComponent("taxtriage.sqlite"),
                rows: ["sample-1", "NTC1"].map(Self.row(sample:)),
                metadata: ["tool": "taxtriage", "not_recounted_samples": "[\"sample-1\"]"]
            )
            let listed = [("sample-1", false), ("NTC1", true)]
            let config = TaxTriageConfig(
                samples: listed.map {
                    TaxTriageSample(sampleId: $0.0, fastq1: root.appendingPathComponent("\($0.0).fastq.gz"), isNegativeControl: $0.1)
                },
                outputDirectory: root
            )
            try TaxTriageResult(config: config, runtime: 61, exitCode: 0, outputDirectory: root).save()
        }

        func cleanUp() {
            try? FileManager.default.removeItem(at: root)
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
}
