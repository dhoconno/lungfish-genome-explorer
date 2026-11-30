// DerivedFASTQStatisticsDisplayTests.swift - The viewer shows only statistics that were counted
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishApp
@testable import LungfishIO
import LungfishTestSupport

/// A derived bundle's manifest stores statistics that the FASTQ view, its charts and the Inspector show. Bundles
/// demultiplexed before Phase 3.0 lane DEMUX-STATS stored 0 for GC, mean Q, Q20 and Q30, and on the cutadapt route and
/// for unassigned reads 0 for median and N50 too, and those were shown as measured (walk WF-8b). The view now measures
/// the reads of such a bundle when it is shown, keeps the numbers in memory for the session because a view writes
/// nothing into the project, and words a record with reads and no scores as "No quality scores" (ONT-BIO Backlog 3).
final class DerivedFASTQStatisticsDisplayTests: XCTestCase {

    private static let scored = FASTQDatasetStatistics(
        readCount: 4, baseCount: 400,
        meanReadLength: 100, minReadLength: 88, maxReadLength: 118,
        medianReadLength: 98, n50ReadLength: 108,
        meanQuality: 18.4, q20Percentage: 60, q30Percentage: 40, gcContent: 0.51,
        readLengthHistogram: [88: 1, 98: 1, 108: 1, 118: 1], qualityScoreHistogram: [2: 80, 10: 80, 20: 80, 30: 80, 40: 80],
        perPositionQuality: []
    )

    func testCountedStatisticsAreShownAsStored() {
        XCTAssertEqual(FASTQStatisticsDisplayRules.storedStatisticsToShow(Self.scored), Self.scored)
        XCTAssertEqual(
            FASTQStatisticsDisplayRules.storedStatisticsToShow(.empty), .empty, "no reads, nothing to measure"
        )
        let fasta = FASTQDatasetStatistics.measuringFASTA(text: ">a\nACGTGGCC\n>b\nGGCATT\n")
        XCTAssertEqual(
            FASTQStatisticsDisplayRules.storedStatisticsToShow(fasta), fasta,
            "a FASTA record counts lengths and GC and has no scores to count"
        )
    }

    func testStatisticsAnOlderDemultiplexStoredAreMeasuredAgain() {
        XCTAssertNil(
            FASTQStatisticsDisplayRules.storedStatisticsToShow(.countsOnlyFixture(readCount: 4, baseCount: 400)),
            "counts with no longest read"
        )
        let exactRoute = FASTQDatasetStatistics(
            readCount: 4, baseCount: 412,
            meanReadLength: 103, minReadLength: 88, maxReadLength: 118,
            medianReadLength: 108, n50ReadLength: 108,
            meanQuality: 0, q20Percentage: 0, q30Percentage: 0, gcContent: 0,
            readLengthHistogram: [88: 1, 98: 1, 108: 1, 118: 1], qualityScoreHistogram: [:],
            perPositionQuality: []
        )
        XCTAssertNil(
            FASTQStatisticsDisplayRules.storedStatisticsToShow(exactRoute),
            "the exact routes stored GC 0 and no scores for reads that have both"
        )
        let seqkitRow = FASTQDatasetStatistics(
            readCount: 4, baseCount: 412,
            meanReadLength: 103, minReadLength: 88, maxReadLength: 118,
            medianReadLength: 0, n50ReadLength: 0,
            meanQuality: 0, q20Percentage: 0, q30Percentage: 0, gcContent: 0,
            readLengthHistogram: [:], qualityScoreHistogram: [:],
            perPositionQuality: []
        )
        XCTAssertNil(
            FASTQStatisticsDisplayRules.storedStatisticsToShow(seqkitRow),
            "the cutadapt route stored a seqkit row with no length histogram, median 0 and N50 0"
        )
    }

    // MARK: - A derived dataset that does not open

    /// The route that shows stored statistics clears nothing first, so a refusal has to take the last numbers away.
    @MainActor
    func testADerivedDatasetThatDoesNotOpenLeavesNoNumbersInTheInspector() async throws {
        isolateAlignmentPaneDefaults()
        let root = try TestTempDirectory.make(prefix: "DerivedFASTQRefusal")
        let hostDefaults = HostDefaultsRestorer(keysContaining: root.lastPathComponent)
        defer {
            hostDefaults.restore()
            TestTempDirectory.cleanup(root)
        }
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let split = harness.split
        let viewer = split.viewerController!
        let row = try await buildRow(of: "FASTQ", under: root)
        harness.select(row)
        let shown = await waitUntil(budget: .lookup) {
            split.inspectorController.viewModel.documentSectionViewModel.fastqStatistics != nil
        }
        XCTAssertTrue(shown, "the first read set's numbers never reached the Inspector")
        let operation = FASTQDerivativeOperation(kind: .demultiplex, toolUsed: "exact-barcode-demux", toolVersion: nil)
        let manifest = FASTQDerivedBundleManifest(
            name: "BC02", parentBundleRelativePath: "../root.lungfishfastq",
            rootBundleRelativePath: "../root.lungfishfastq", rootFASTQFilename: "reads.fastq",
            lineage: [operation], operation: operation, cachedStatistics: Self.scored, pairingMode: nil
        )

        split.displayDerivedFASTQDataset(
            manifest,
            sourceURL: root.appendingPathComponent("BC02.\(FASTQBundle.directoryExtension)", isDirectory: true),
            fastqURL: root.appendingPathComponent("gone.fastq"),
            viewerController: viewer,
            isCurrentRequest: { true }
        )

        let words = viewer.statusBar.positionLabel.stringValue
        XCTAssertTrue(words.hasPrefix("Unable to open the FASTQ dataset. "), "the status line never said the dataset did not open: \(words)")
        XCTAssertNil(viewer.fastqDatasetController, "a derived dataset that did not open is on screen")
        XCTAssertNil(
            split.inspectorController.viewModel.documentSectionViewModel.fastqStatistics,
            "the Inspector still shows the last read set's numbers under a derived dataset that did not open"
        )
    }

    // MARK: - Measured once this session, and nothing written

    private actor CallCount {
        private(set) var value = 0
        func add() { value += 1 }
    }

    private func uncountedManifest(named name: String) -> FASTQDerivedBundleManifest {
        let operation = FASTQDerivativeOperation(kind: .demultiplex, toolUsed: "exact-barcode-demux", toolVersion: nil)
        return FASTQDerivedBundleManifest(
            name: name, parentBundleRelativePath: "../root.lungfishfastq",
            rootBundleRelativePath: "../root.lungfishfastq", rootFASTQFilename: "reads.fastq",
            lineage: [operation], operation: operation,
            cachedStatistics: .countsOnlyFixture(readCount: 4, baseCount: 400), pairingMode: nil
        )
    }

    private func uncountedBundle() throws -> (URL, FASTQDerivedBundleManifest) {
        let root = try TestTempDirectory.make(prefix: "derived-statistics-store")
        addTeardownBlock { TestTempDirectory.cleanup(root) }
        let bundle = root.appendingPathComponent("BC01.\(FASTQBundle.directoryExtension)", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let manifest = uncountedManifest(named: "BC01")
        try FASTQBundle.saveDerivedManifest(manifest, in: bundle)
        return (bundle, manifest)
    }

    /// A view writes nothing into the project (Phase 2.6 lane B3, UX 6), so the measured numbers live in memory.
    @MainActor
    func testUncountedStatisticsAreMeasuredOnceThisSessionAndTheManifestIsNotRewritten() async throws {
        let (bundle, manifest) = try uncountedBundle()
        let manifestURL = FASTQBundle.derivedManifestURL(in: bundle)
        let before = try Data(contentsOf: manifestURL)
        let measures = CallCount()
        let measure: @Sendable (URL) async throws -> FASTQDatasetStatistics = { _ in
            await measures.add()
            return Self.scored
        }

        let first = try await DerivedFASTQStatisticsStore.statistics(for: manifest, in: bundle, measure: measure)
        let second = try await DerivedFASTQStatisticsStore.statistics(for: manifest, in: bundle, measure: measure)

        XCTAssertEqual(first, Self.scored)
        XCTAssertEqual(second, Self.scored)
        let count = await measures.value
        XCTAssertEqual(count, 1, "the second display shows the numbers kept in memory")
        let after = try Data(contentsOf: manifestURL)
        XCTAssertEqual(after, before, "showing a bundle leaves its derived manifest as it was")
    }

    /// The kept numbers belong to one version of the manifest file. When another operation changes the file, the
    /// bundle is measured again.
    @MainActor
    func testAChangedManifestIsMeasuredAgain() async throws {
        let (bundle, manifest) = try uncountedBundle()
        let measures = CallCount()
        let measure: @Sendable (URL) async throws -> FASTQDatasetStatistics = { _ in
            await measures.add()
            return Self.scored
        }
        _ = try await DerivedFASTQStatisticsStore.statistics(for: manifest, in: bundle, measure: measure)

        // The real save is allowed in a test. A longer name makes the file a different size, so no sleep is needed.
        let changed = uncountedManifest(named: "BC01 changed by another operation")
        try FASTQBundle.saveDerivedManifest(changed, in: bundle)
        _ = try await DerivedFASTQStatisticsStore.statistics(for: changed, in: bundle, measure: measure)

        let count = await measures.value
        XCTAssertEqual(count, 2, "the manifest file changed, so the kept numbers no longer apply")
    }

    func testReadsWithNoScoresSayNoQualityScoresInPlaceOfMeanQQ20AndQ30() {
        let fasta = FASTQDatasetStatistics.measuringFASTA(text: ">a\nACGTGGCC\n>b\nGGCATT\n")
        XCTAssertEqual(FASTQStatisticsDisplayRules.meanQualityText(fasta), "No quality scores")
        XCTAssertEqual(FASTQStatisticsDisplayRules.q20Text(fasta), "No quality scores")
        XCTAssertEqual(FASTQStatisticsDisplayRules.q30Text(fasta), "No quality scores")

        XCTAssertEqual(FASTQStatisticsDisplayRules.meanQualityText(Self.scored), "18.4")
        XCTAssertEqual(FASTQStatisticsDisplayRules.q20Text(Self.scored), "60.0%")
        XCTAssertEqual(FASTQStatisticsDisplayRules.q30Text(Self.scored), "40.0%")
    }

    /// The record `seqkit stats -a -T` builds has mean Q, Q20 and Q30 of reads that carry scores and no score
    /// histogram. Those reads have scores, so the words must not hide the numbers (BIO review B1).
    func testARecordWithScoresAndNoHistogramShowsItsNumbers() {
        let scoresWithoutHistogram = FASTQDatasetStatistics(
            readCount: 4, baseCount: 400,
            meanReadLength: 100, minReadLength: 88, maxReadLength: 118,
            medianReadLength: 98, n50ReadLength: 108,
            meanQuality: 18.4, q20Percentage: 60, q30Percentage: 40, gcContent: 0.51,
            readLengthHistogram: [88: 1, 98: 1, 108: 1, 118: 1], qualityScoreHistogram: [:],
            perPositionQuality: []
        )

        XCTAssertFalse(FASTQStatisticsDisplayRules.hasNoQualityScores(scoresWithoutHistogram))
        XCTAssertEqual(FASTQStatisticsDisplayRules.meanQualityText(scoresWithoutHistogram), "18.4")
        XCTAssertEqual(FASTQStatisticsDisplayRules.q20Text(scoresWithoutHistogram), "60.0%")
        XCTAssertEqual(FASTQStatisticsDisplayRules.q30Text(scoresWithoutHistogram), "40.0%")
    }

    /// Reads counted from `histogram`, with every base under Q20 unless `q20` and `q30` say otherwise.
    private static func counted(
        _ histogram: [UInt8: Int],
        mean: Double,
        q20: Double = 0,
        q30: Double = 0,
        perPositionQuality: [PositionQualitySummary] = []
    ) -> FASTQDatasetStatistics {
        FASTQDatasetStatistics(
            readCount: 4, baseCount: 400,
            meanReadLength: 100, minReadLength: 88, maxReadLength: 118,
            medianReadLength: 98, n50ReadLength: 108,
            meanQuality: mean, q20Percentage: q20, q30Percentage: q30, gcContent: 0.51,
            readLengthHistogram: [88: 1, 98: 1, 108: 1, 118: 1], qualityScoreHistogram: histogram,
            perPositionQuality: perPositionQuality
        )
    }

    private static func flatSummary(_ score: Double) -> PositionQualitySummary {
        PositionQualitySummary(
            position: 0, mean: score, median: score, lowerQuartile: score, upperQuartile: score,
            percentile10: score, percentile90: score
        )
    }

    /// One score of Q2 or below on every base is a placeholder. The storage pass writes a called Q0 or Q1 as Q2
    /// (`BBToolsQualityArguments.keepEveryScore`), so reads with no scores read Q0 on the parent and Q2 on every
    /// bundle made from them (walk 2026.11.6 rows 7 and 9, WALK-BIO 2.4, QUALITY-BIO B1).
    func testPlaceholderScoresReadNoQualityScores() {
        for score: UInt8 in [0, 1, 2] {
            let statistics = Self.counted([score: 400], mean: Double(score))
            XCTAssertTrue(FASTQStatisticsDisplayRules.hasNoQualityScores(statistics), "Q\(score) on every base")
            XCTAssertEqual(FASTQStatisticsDisplayRules.meanQualityText(statistics), "No quality scores", "Q\(score) Mean Q")
            XCTAssertEqual(FASTQStatisticsDisplayRules.q20Text(statistics), "No quality scores", "Q\(score) Q20")
            XCTAssertEqual(FASTQStatisticsDisplayRules.q30Text(statistics), "No quality scores", "Q\(score) Q30")
        }
        let q3 = Self.counted([3: 400], mean: 3)
        XCTAssertFalse(FASTQStatisticsDisplayRules.hasNoQualityScores(q3), "Q3 is a called score")
        XCTAssertEqual(FASTQStatisticsDisplayRules.meanQualityText(q3), "3.0")
        let mixed = Self.counted([2: 200, 30: 200], mean: 5)
        XCTAssertFalse(FASTQStatisticsDisplayRules.hasNoQualityScores(mixed), "real scores beside Q2 keep their numbers")
        XCTAssertEqual(FASTQStatisticsDisplayRules.meanQualityText(mixed), "5.0")
    }

    /// Every base at Q2 or below is a placeholder whichever low score each base holds, so a merge of a Q0 parent and a
    /// Q2 child reads "No quality scores" as each of them does (PLACEHOLDER-RULE-MIXED-LOW-SCORES). One called score
    /// above Q2 keeps the numbers, and no histogram is no placeholder.
    func testMixedPlaceholderScoresReadNoQualityScores() {
        let merged = Self.counted([0: 50, 2: 50], mean: 1)
        XCTAssertTrue(FASTQStatisticsDisplayRules.holdsOnlyAPlaceholderScore(merged), "Q0 and Q2 are both placeholders")
        XCTAssertEqual(FASTQStatisticsDisplayRules.meanQualityText(merged), "No quality scores")
        let withACalledScore = Self.counted([0: 50, 2: 50, 3: 1], mean: 1)
        XCTAssertFalse(FASTQStatisticsDisplayRules.holdsOnlyAPlaceholderScore(withACalledScore), "Q3 is a called score")
        XCTAssertFalse(FASTQStatisticsDisplayRules.holdsOnlyAPlaceholderScore(Self.counted([:], mean: 0)), "no histogram")
    }

    /// The score histogram and the per-position boxplot of a flat Q2 describe no scores the reads carry, so the
    /// charts are not drawn for them (QUALITY-BIO SF1).
    func testPlaceholderScoresHaveNoQualityReport() {
        let placeholder = Self.counted([2: 400], mean: 2, perPositionQuality: [Self.flatSummary(2)])
        XCTAssertFalse(FASTQStatisticsDisplayRules.hasQualityReport(placeholder), "a flat Q2 is no quality report")

        let called = Self.counted([30: 400], mean: 30, q20: 100, q30: 100, perPositionQuality: [Self.flatSummary(30)])
        XCTAssertTrue(FASTQStatisticsDisplayRules.hasQualityReport(called), "called scores keep their charts")

        XCTAssertFalse(
            FASTQStatisticsDisplayRules.hasQualityReport(Self.counted([30: 400], mean: 30, q20: 100, q30: 100)),
            "no per-position summaries, no report"
        )
        XCTAssertFalse(
            FASTQStatisticsDisplayRules.hasQualityReport(Self.counted([:], mean: 0, perPositionQuality: [Self.flatSummary(30)])),
            "no score histogram, no report"
        )
    }

    /// The manifest a Fluidigm materializer wrote before the mark existed: a demultiplex of Mean Q 40, Q20 and Q30 of
    /// 100 percent and flat per-position summaries, with the library prep the legacy clause reads. `libraryPrep` nil
    /// gives the same record with no Fluidigm library prep.
    private func storedFluidigmManifest(libraryPrep: String?) -> FASTQDerivedBundleManifest {
        let operation = FASTQDerivativeOperation(kind: .demultiplex, toolUsed: "fluidigm-sample-materializer", toolVersion: nil)
        return FASTQDerivedBundleManifest(
            name: "LF2871", parentBundleRelativePath: ".", rootBundleRelativePath: ".",
            rootFASTQFilename: "LF2871.fastq.gz", payload: .full(fastqFilename: "LF2871.fastq.gz"),
            lineage: [operation], operation: operation,
            cachedStatistics: Self.counted([40: 400], mean: 40, q20: 100, q30: 100, perPositionQuality: [Self.flatSummary(40)]),
            pairingMode: .singleEnd,
            provenance: libraryPrep.map { SampleProvenance(libraryPrep: $0) }
        )
    }

    /// A Fluidigm bundle made before the mark existed holds the written Q40 in its manifest, and a view reads "No
    /// quality scores" for it with no rerun (QUALITY-2 BIO review B1, ruling BIO-QUALITY Q2). The control is the same
    /// record with no Fluidigm library prep, which a view still shows as stored.
    func testABundleStoredBeforeTheMarkReadsNoQualityScores() {
        let old = storedFluidigmManifest(libraryPrep: "Fluidigm Access Array")
        let shown = FASTQStatisticsDisplayRules.statisticsToShow(old.cachedStatistics, of: old)
        XCTAssertEqual(FASTQStatisticsDisplayRules.meanQualityText(shown), "No quality scores", "Mean Q of the stored Fluidigm bundle")
        XCTAssertEqual(FASTQStatisticsDisplayRules.q20Text(shown), "No quality scores", "Q20 of the stored Fluidigm bundle")
        XCTAssertEqual(FASTQStatisticsDisplayRules.q30Text(shown), "No quality scores", "Q30 of the stored Fluidigm bundle")
        XCTAssertFalse(FASTQStatisticsDisplayRules.hasQualityReport(shown), "a written Q40 draws no quality charts")
        XCTAssertEqual(shown.readCount, 4)
        XCTAssertEqual(shown.baseCount, 400)
        XCTAssertEqual(shown.gcContent, 0.51, accuracy: 1e-9)

        let measured = storedFluidigmManifest(libraryPrep: nil)
        let kept = FASTQStatisticsDisplayRules.statisticsToShow(measured.cachedStatistics, of: measured)
        XCTAssertEqual(FASTQStatisticsDisplayRules.meanQualityText(kept), "40.0", "reads with no Fluidigm library prep keep their numbers")
        XCTAssertEqual(FASTQStatisticsDisplayRules.q20Text(kept), "100.0%")
        XCTAssertTrue(FASTQStatisticsDisplayRules.hasQualityReport(kept), "measured reads keep their charts")
    }

    /// F8 (ruling BIO-FLUIDIGM-CHILDREN, FLUIDIGM-OLD-CHILDREN-UNMARKED). A dataset made from a Fluidigm bundle before
    /// the mark, here a subsample of it, holds no mark and no Fluidigm library prep of its own, and a view reads "No
    /// quality scores" for it because the reader follows the manifests' parents. The control is a subsample of reads
    /// that were measured.
    func testAnOldChildOfAFluidigmBundleReadsNoQualityScores() throws {
        let root = try TestTempDirectory.make(prefix: "old-fluidigm-child")
        addTeardownBlock { TestTempDirectory.cleanup(root) }

        func bundle(named name: String, holding manifest: FASTQDerivedBundleManifest) throws -> URL {
            let url = root.appendingPathComponent("\(name).\(FASTQBundle.directoryExtension)", isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try FASTQBundle.saveDerivedManifest(manifest, in: url)
            return url
        }
        func subsample(of parent: URL, named name: String) throws -> (bundle: URL, manifest: FASTQDerivedBundleManifest) {
            let operation = FASTQDerivativeOperation(kind: .subsampleCount, count: 2)
            let manifest = FASTQDerivedBundleManifest(
                name: name, parentBundleRelativePath: "../\(parent.lastPathComponent)",
                rootBundleRelativePath: "../\(parent.lastPathComponent)", rootFASTQFilename: "LF2871.fastq.gz",
                payload: .subset(readIDListFilename: "read-ids.txt"), lineage: [operation], operation: operation,
                cachedStatistics: Self.counted(
                    [40: 400], mean: 40, q20: 100, q30: 100, perPositionQuality: [Self.flatSummary(40)]
                ),
                pairingMode: .singleEnd
            )
            return (try bundle(named: name, holding: manifest), manifest)
        }

        let fluidigm = try bundle(named: "LF2871", holding: storedFluidigmManifest(libraryPrep: "Fluidigm Access Array"))
        let old = try subsample(of: fluidigm, named: "old-child")
        let shown = FASTQStatisticsDisplayRules.statisticsToShow(
            old.manifest.cachedStatistics, of: old.manifest, in: old.bundle
        )
        XCTAssertEqual(FASTQStatisticsDisplayRules.meanQualityText(shown), "No quality scores", "Mean Q of an old child")
        XCTAssertEqual(FASTQStatisticsDisplayRules.q20Text(shown), "No quality scores", "Q20 of an old child")
        XCTAssertEqual(FASTQStatisticsDisplayRules.q30Text(shown), "No quality scores", "Q30 of an old child")
        XCTAssertFalse(FASTQStatisticsDisplayRules.hasQualityReport(shown), "a written Q40 draws no quality charts")
        XCTAssertEqual(shown.readCount, 4)

        let measured = try bundle(named: "scored", holding: storedFluidigmManifest(libraryPrep: nil))
        let kept = try subsample(of: measured, named: "measured-child")
        let keptShown = FASTQStatisticsDisplayRules.statisticsToShow(
            kept.manifest.cachedStatistics, of: kept.manifest, in: kept.bundle
        )
        XCTAssertEqual(FASTQStatisticsDisplayRules.meanQualityText(keptShown), "40.0", "a child of measured reads keeps its numbers")
    }

    /// The overlay and the failure alert name the object ("the read statistics for NAME"), put the next step before the
    /// reason, and end on the reason, since a raw reason can be long (UX review S1, S2).
    func testTheMeasuringWordsGiveTheNextStepBeforeTheReason() throws {
        XCTAssertEqual(
            FASTQStatisticsDisplayRules.measuringWords(for: "BC01"), "Measuring the read statistics for BC01..."
        )
        XCTAssertEqual(
            FASTQStatisticsDisplayRules.measuringProgressWords(for: "BC01", readsCounted: 20_000),
            "Measuring the read statistics for BC01... 20000 reads counted"
        )
        let failure = FASTQStatisticsDisplayRules.measuringFailureWords(for: "BC01", reason: "disk full")
        XCTAssertEqual(failure.title, "Could Not Measure the Read Statistics for BC01")
        let nextStep = try XCTUnwrap(failure.detail.range(of: "try once more"))
        let reason = try XCTUnwrap(failure.detail.range(of: "Reason:"))
        XCTAssertLessThan(nextStep.lowerBound, reason.lowerBound, "the next step comes before the reason")
        XCTAssertTrue(failure.detail.hasSuffix("Reason: disk full"), "the reason comes last")
    }

    /// The display counts the reads of an older bundle with `DerivedFASTQStatisticsStore.measureReads`. No stub stands
    /// in for it here, so the record keeps the histogram a real count builds and the words show the real numbers
    /// (BIO review B1, part b).
    func testTheMeasureOfRealReadsKeepsTheirScoresAndTheWordsShowNumbers() async throws {
        let root = try TestTempDirectory.make(prefix: "derived-statistics-measure")
        addTeardownBlock { TestTempDirectory.cleanup(root) }
        let reads = root.appendingPathComponent("reads.fastq")
        // Four reads of 10, 12, 14 and 16 bases, ACGT repeated so half of the 52 bases are G or C, all scored Q40.
        let text = [("r1", "ACGTACGTAC"), ("r2", "ACGTACGTACGT"), ("r3", "ACGTACGTACGTAC"), ("r4", "ACGTACGTACGTACGT")]
            .map { "@\($0.0)\n\($0.1)\n+\n\(String(repeating: "I", count: $0.1.count))\n" }
            .joined()
        try text.write(to: reads, atomically: true, encoding: .utf8)

        let statistics = try await DerivedFASTQStatisticsStore.measureReads(at: reads)

        XCTAssertEqual(statistics.readCount, 4)
        XCTAssertEqual(statistics.baseCount, 52)
        XCTAssertEqual(statistics.gcContent, 0.5, accuracy: 1e-9)
        XCTAssertFalse(statistics.qualityScoreHistogram.isEmpty, "the count keeps the score histogram")
        XCTAssertFalse(FASTQStatisticsDisplayRules.hasNoQualityScores(statistics))
        XCTAssertEqual(FASTQStatisticsDisplayRules.meanQualityText(statistics), "40.0")
        XCTAssertEqual(FASTQStatisticsDisplayRules.q20Text(statistics), "100.0%")
        XCTAssertEqual(FASTQStatisticsDisplayRules.q30Text(statistics), "100.0%")
        XCTAssertEqual(
            FASTQStatisticsDisplayRules.storedStatisticsToShow(statistics), statistics,
            "a counted record is one the display shows as stored"
        )
    }
}
