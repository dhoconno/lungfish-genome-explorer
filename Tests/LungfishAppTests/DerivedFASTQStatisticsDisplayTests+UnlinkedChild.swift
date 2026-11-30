// DerivedFASTQStatisticsDisplayTests+UnlinkedChild.swift - A derived child of unmarked counted reads opens with no quality scores
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishTestSupport
import XCTest
@testable import LungfishApp
@testable import LungfishIO

extension DerivedFASTQStatisticsDisplayTests {
    /// Lane W14-2, row FLUIDIGM-UNLINKED-NO-DERIVED-DASHBOARD-TEST. A derived child whose manifest holds no mark and whose
    /// parent chain is gone (Merge into New Bundle, an extraction, a move or a delete, routes c, d and e of
    /// FLUIDIGM-UNLINKED) is told by its own reads: the dashboard asks the reader with the child's bundle
    /// (`MainSplitViewController+DerivedFASTQStatistics.swift`, `statisticsToShow(_:of:in:)`). The child opens with Mean Q,
    /// Q20 and Q30 reading "No quality scores", whether its manifest stored the written Q40 as measured (what the routes
    /// stored before the reader asked) or counted nothing and the reads are measured on open. A child of measured reads
    /// keeps its figures. Red when the derived sink does not ask the reader: the card reads 40.0.
    @MainActor
    func testADerivedChildOfUnmarkedCountedReadsOpensWithNoQualityScores() async throws {
        isolateAlignmentPaneDefaults()
        let root = try TestTempDirectory.make(prefix: "unlinked-child-dashboard")
        let hostDefaults = HostDefaultsRestorer(keysContaining: root.lastPathComponent)
        defer {
            hostDefaults.restore()
            TestTempDirectory.cleanup(root)
        }

        /// A subsample child of a parent that is gone, with `statistics` stored, whose manifest holds no mark.
        func derivedChild(
            named name: String, statistics: FASTQDatasetStatistics, record: (Int) -> String
        ) throws -> URL {
            let bundle = root.appendingPathComponent("\(name).\(FASTQBundle.directoryExtension)", isDirectory: true)
            try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
            try (1...4).map(record).joined()
                .write(to: bundle.appendingPathComponent("reads.fastq"), atomically: true, encoding: .utf8)
            let operation = FASTQDerivativeOperation(kind: .subsampleCount, count: 4)
            let parent = "../gone.\(FASTQBundle.directoryExtension)"
            try FASTQBundle.saveDerivedManifest(
                FASTQDerivedBundleManifest(
                    name: name, parentBundleRelativePath: parent, rootBundleRelativePath: parent,
                    rootFASTQFilename: "reads.fastq", payload: .full(fastqFilename: "reads.fastq"),
                    lineage: [operation], operation: operation, cachedStatistics: statistics, pairingMode: .singleEnd,
                    qualityScoresArePlaceholders: nil
                ),
                in: bundle
            )
            return bundle
        }
        func shownStatistics(of bundle: URL) async throws -> FASTQDatasetStatistics {
            let harness = try ViewSwitchWindowHarness()
            defer { harness.close() }
            harness.split.loadFASTQDatasetInBackground(sourceURL: bundle)
            let shown = await waitUntil(budget: .lookup) {
                harness.split.inspectorController.viewModel.documentSectionViewModel.fastqStatistics != nil
            }
            XCTAssertTrue(shown, "the dashboard never showed numbers for \(bundle.lastPathComponent)")
            return try XCTUnwrap(harness.split.inspectorController.viewModel.documentSectionViewModel.fastqStatistics)
        }

        // What a route stored when it measured the written Q40: every base scored 40.
        let storedAsMeasured = FASTQDatasetStatistics(
            readCount: 4, baseCount: 40,
            meanReadLength: 10, minReadLength: 10, maxReadLength: 10,
            medianReadLength: 10, n50ReadLength: 10,
            meanQuality: 40, q20Percentage: 100, q30Percentage: 100, gcContent: 0.5,
            readLengthHistogram: [10: 4], qualityScoreHistogram: [40: 40],
            perPositionQuality: []
        )
        let countedRecord: (Int) -> String = { "@u\(String(format: "%06d", $0));size=\(9 - $0)\nACGTACGTAC\n+\nIIIIIIIIII\n" }
        let stored = try derivedChild(named: "child-stored", statistics: storedAsMeasured, record: countedRecord)
        let measuredOnOpen = try derivedChild(
            named: "child-counted-on-open", statistics: .countsOnlyFixture(readCount: 4, baseCount: 40), record: countedRecord
        )
        for (label, child) in [("stored as measured", stored), ("measured on open", measuredOnOpen)] {
            let statistics = try await shownStatistics(of: child)
            XCTAssertEqual(statistics.readCount, 4, "reads of the counted child, \(label)")
            XCTAssertEqual(
                FASTQStatisticsDisplayRules.meanQualityText(statistics), "No quality scores",
                "Mean Q of a derived child of unmarked counted reads, \(label)"
            )
            XCTAssertEqual(FASTQStatisticsDisplayRules.q20Text(statistics), "No quality scores", "Q20, \(label)")
            XCTAssertEqual(FASTQStatisticsDisplayRules.q30Text(statistics), "No quality scores", "Q30, \(label)")
            XCTAssertFalse(
                FASTQStatisticsDisplayRules.hasQualityReport(statistics), "a written Q40 draws no quality charts, \(label)"
            )
        }

        let measured = try derivedChild(
            named: "child-measured", statistics: .countsOnlyFixture(readCount: 4, baseCount: 40),
            record: { "@read\($0)\nACGTACGTAC\n+\n5555555555\n" }
        )
        let statistics = try await shownStatistics(of: measured)
        XCTAssertEqual(FASTQStatisticsDisplayRules.meanQualityText(statistics), "20.0", "Mean Q of a child of measured reads")
        XCTAssertEqual(FASTQStatisticsDisplayRules.q20Text(statistics), "100.0%", "Q20 of a child of measured reads")
        XCTAssertEqual(FASTQStatisticsDisplayRules.q30Text(statistics), "0.0%", "Q30 of a child of measured reads")
    }
}
