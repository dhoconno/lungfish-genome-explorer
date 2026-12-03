// FASTQReadPreviewBundleMarkTests.swift - The read table asks about counted reads with the bundle the cards ask with
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import AppKit
@testable import LungfishApp
@testable import LungfishIO
import LungfishTestSupport

/// Lane X10-8, FLUIDIGM-READTABLE-PREVIEW-URL. The cards ask `FASTQQualityScoreOrigin` with the bundle
/// (`FASTQStatisticsDisplayRules.statisticsToShow(_:of:in:)`), and the read table asked with the previewed file. A
/// preview outside the bundle's folders then showed Mean Q 40.0 beside cards that say "No quality scores".
@MainActor
final class FASTQReadPreviewBundleMarkTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "read-preview-bundle-mark")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    /// Reads in the form `CountedFASTQMaterializer` writes: the name `u%06d;size=N` and `I` on every base.
    private static let countedText = (1...3).map {
        "@u\(String(format: "%06d", $0));size=\(4 + $0)\nACGTACGTAC\n+\nIIIIIIIIII\n"
    }.joined()

    /// What a bundle made before the mark stored for those reads.
    private static let storedQ40 = FASTQDatasetStatistics(
        readCount: 3, baseCount: 30, meanReadLength: 10, minReadLength: 10, maxReadLength: 10,
        medianReadLength: 10, n50ReadLength: 10, meanQuality: 40, q20Percentage: 100, q30Percentage: 100,
        gcContent: 0.5, readLengthHistogram: [10: 3], qualityScoreHistogram: [40: 30], perPositionQuality: []
    )

    func testAPreviewOutsideTheBundleShowsNoMeanQBesideCardsThatSayNoQualityScores() async throws {
        let bundle = root.appendingPathComponent("LF2871.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try Self.countedText.write(to: bundle.appendingPathComponent("reads.fastq"), atomically: true, encoding: .utf8)
        let operation = FASTQDerivativeOperation(kind: .demultiplex)
        let manifest = FASTQDerivedBundleManifest(
            name: "LF2871", parentBundleRelativePath: ".", rootBundleRelativePath: ".",
            rootFASTQFilename: "reads.fastq", payload: .full(fastqFilename: "reads.fastq"),
            lineage: [operation], operation: operation, cachedStatistics: Self.storedQ40, pairingMode: nil,
            qualityScoresArePlaceholders: true
        )
        try FASTQBundle.saveDerivedManifest(manifest, in: bundle)
        let outside = root.appendingPathComponent("materialized", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let preview = outside.appendingPathComponent("preview.fastq")
        try Self.countedText.write(to: preview, atomically: true, encoding: .utf8)

        let cards = FASTQStatisticsDisplayRules.statisticsToShow(Self.storedQ40, of: manifest, in: bundle)
        XCTAssertEqual(FASTQStatisticsDisplayRules.meanQualityText(cards), "No quality scores", "the cards")

        let controller = FASTQDatasetViewController()
        _ = controller.view
        controller.configure(
            statistics: cards, records: [], fastqURL: preview, sourceURL: bundle, derivativeManifest: manifest
        )
        controller.loadReadPreview()
        let loaded = await waitUntil(budget: WaitBudget.standard) {
            controller.readPreviewLoaded || !controller.readPreviewPlaceholder.isHidden
        }
        XCTAssertTrue(loaded, "the read preview neither loaded nor failed")
        XCTAssertEqual(controller.readPreviewRecords.count, 3, "the previewed reads")
        for record in controller.readPreviewRecords {
            XCTAssertNil(
                record.meanQuality,
                "row \(record.index) shows Mean Q \(record.meanQuality ?? 0) beside cards that say No quality scores"
            )
            XCTAssertTrue(record.scoresArePlaceholders, "row \(record.index) says why its Mean Q is blank")
        }
    }

    /// Control: with no bundle named, the table asks with the previewed file, as before.
    func testAPreviewWithNoBundleNamedAsksWithThePreviewedFile() async throws {
        let loose = root.appendingPathComponent("loose.fastq")
        try Self.countedText.write(to: loose, atomically: true, encoding: .utf8)

        let controller = FASTQDatasetViewController()
        _ = controller.view
        controller.configure(statistics: Self.storedQ40, records: [], fastqURL: loose)
        controller.loadReadPreview()
        let loaded = await waitUntil(budget: WaitBudget.standard) {
            controller.readPreviewLoaded || !controller.readPreviewPlaceholder.isHidden
        }
        XCTAssertTrue(loaded, "the read preview neither loaded nor failed")
        XCTAssertEqual(controller.readPreviewRecords.first?.meanQuality ?? 0, 40, accuracy: 1e-9, "a file in no bundle")
    }
}
