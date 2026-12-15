// DerivedFASTQGzipSelectionMainThreadTests.swift - Selecting a derived FASTQ of gzip reads runs no tool on the main thread
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane L10, the crash of its XCUI proof (Lungfish-2026-12-14-213445.ips). Selecting a derived bundle asked whether its
// reads carry placeholder scores (`FASTQQualityScoreOrigin.readsCarryPlaceholderScores`) on the main actor, through
// `FASTQStatisticsDisplayRules.statisticsToShow(_:of:in:)` in `displayDerivedFASTQDataset`. A `.fastq.gz` payload starts
// a gzip child for that read, so the debug app trapped in ToolProcessMainThreadGuard and a packaged build waited on the
// child. The recorder stands in for the trap, since a test process is never armed.

import AppKit
import LungfishCore
import LungfishTestSupport
import os
import XCTest
@testable import LungfishApp
@testable import LungfishIO

@MainActor
final class DerivedFASTQGzipSelectionMainThreadTests: XCTestCase {
    private var root: URL!
    private var hostDefaults: HostDefaultsRestorer!

    override func setUpWithError() throws {
        isolateAlignmentPaneDefaults()
    }

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "derived-gzip-selection")
        hostDefaults = HostDefaultsRestorer(keysContaining: root.lastPathComponent)
    }

    override func tearDown() async throws {
        ToolProcessMainThreadGuard.record(into: nil)
        hostDefaults.restore()
        TestTempDirectory.cleanup(root)
        try await super.tearDown()
    }

    // MARK: - Fixtures

    /// Reads in the form `CountedFASTQMaterializer` writes: the name `u%06d;size=N` and `I` on every base.
    private static let countedRecord: (Int) -> String = {
        "@u\(String(format: "%06d", $0));size=\(9 - $0)\nACGTACGTAC\n+\nIIIIIIIIII\n"
    }

    /// Reads an instrument scored, Q20 on every base.
    private static let scoredRecord: (Int) -> String = { "@read\($0)\nACGTACGTAC\n+\n5555555555\n" }

    /// Stored figures that a view shows as they are (`FASTQStatisticsDisplayRules.storedStatisticsToShow`).
    private static func stored(meanQuality: Double, q20: Double, q30: Double, score: UInt8) -> FASTQDatasetStatistics {
        FASTQDatasetStatistics(
            readCount: 4, baseCount: 40,
            meanReadLength: 10, minReadLength: 10, maxReadLength: 10,
            medianReadLength: 10, n50ReadLength: 10,
            meanQuality: meanQuality, q20Percentage: q20, q30Percentage: q30, gcContent: 0.5,
            readLengthHistogram: [10: 4], qualityScoreHistogram: [score: 40],
            perPositionQuality: []
        )
    }

    /// A subsample child whose parent is gone and whose manifest holds no mark, with its four reads in `reads.fastq.gz`,
    /// the payload a subsample of gzip reads keeps. Only the reads themselves can say they were counted.
    private func derivedGzipChild(
        named name: String, statistics: FASTQDatasetStatistics, record: (Int) -> String
    ) throws -> URL {
        let bundle = root.appendingPathComponent("\(name).\(FASTQBundle.directoryExtension)", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let plain = root.appendingPathComponent("\(name)-reads.fastq")
        try (1...4).map(record).joined().write(to: plain, atomically: true, encoding: .utf8)
        // The test's own gzip runs before the recorder starts, so it records nothing.
        try DurableGzip.compress(source: plain, to: bundle.appendingPathComponent("reads.fastq.gz"))
        try FileManager.default.removeItem(at: plain)
        let operation = FASTQDerivativeOperation(kind: .subsampleCount, count: 4)
        let parent = "../gone.\(FASTQBundle.directoryExtension)"
        try FASTQBundle.saveDerivedManifest(
            FASTQDerivedBundleManifest(
                name: name, parentBundleRelativePath: parent, rootBundleRelativePath: parent,
                rootFASTQFilename: "reads.fastq.gz", payload: .full(fastqFilename: "reads.fastq.gz"),
                lineage: [operation], operation: operation, cachedStatistics: statistics, pairingMode: .singleEnd,
                qualityScoresArePlaceholders: nil
            ),
            in: bundle
        )
        return bundle.standardizedFileURL
    }

    /// Each blocking call the guard caught on the main thread, with the stack that made it.
    private final class Caught: Sendable {
        private let entries = OSAllocatedUnfairLock<[(name: String, stack: [String])]>(initialState: [])

        func append(_ name: String) {
            let stack = Thread.callStackSymbols
            entries.withLock { $0.append((name, stack)) }
        }

        var names: [String] { entries.withLock { $0.map(\.name) } }

        var report: String {
            entries.withLock { list in
                list.map { "\($0.name)\n" + $0.stack.prefix(40).joined(separator: "\n") }.joined(separator: "\n----\n")
            }
        }
    }

    /// The Inspector's Mean Q, Q20 and Q30 lines for `bundle` once its answer has arrived: the Inspector shows that
    /// bundle, with figures, and no line reads "Checking…".
    private func settledQualityLines(
        of bundle: URL, in harness: ViewSwitchWindowHarness, file: StaticString = #filePath, line: UInt = #line
    ) async -> [String] {
        let inspector = harness.split.inspectorController!
        let document = inspector.viewModel.documentSectionViewModel
        let lines = {
            [FASTQStatisticsDisplayRules.meanQualityText, FASTQStatisticsDisplayRules.q20Text,
             FASTQStatisticsDisplayRules.q30Text].map { document.fastqQualityLine($0) ?? "none" }
        }
        let settled = await waitUntil(budget: .lookup) {
            inspector.fastqMetadataSectionViewModel.bundleURL?.standardizedFileURL == bundle
                && document.fastqStatistics != nil
                && !lines().contains(FASTQDatasetViewController.qualityCheckWords)
        }
        XCTAssertTrue(settled, "\(bundle.lastPathComponent) never showed its settled figures: \(lines())", file: file, line: line)
        return lines()
    }

    // MARK: - The test

    /// Selecting a derived bundle of gzip reads asks about placeholder scores off the main thread, on the route that
    /// shows stored figures (the crash) and on the route that measures the reads, and shows the same figures as before:
    /// "No quality scores" for counted reads and the measured Mean Q, Q20 and Q30 for scored reads. Red at the base:
    /// the guard catches `read(upTo:)` of the gzip child on the main thread.
    func testSelectingADerivedBundleOfGzipReadsRunsNoToolOnTheMainThread() async throws {
        let none = Array(repeating: FASTQStatisticsDisplayRules.noQualityScores, count: 3)
        let scoredLines = ["20.0", "100.0%", "0.0%"]
        let cases: [(name: String, statistics: FASTQDatasetStatistics, record: (Int) -> String, expected: [String])] = [
            ("counted-stored", Self.stored(meanQuality: 40, q20: 100, q30: 100, score: 40), Self.countedRecord, none),
            ("scored-stored", Self.stored(meanQuality: 20, q20: 100, q30: 0, score: 20), Self.scoredRecord, scoredLines),
            ("counted-measured", .countsOnlyFixture(readCount: 4, baseCount: 40), Self.countedRecord, none),
            ("scored-measured", .countsOnlyFixture(readCount: 4, baseCount: 40), Self.scoredRecord, scoredLines),
        ]
        let children = try cases.map { try derivedGzipChild(named: $0.name, statistics: $0.statistics, record: $0.record) }

        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let caught = Caught()
        ToolProcessMainThreadGuard.record(into: { caught.append($0) })
        defer { ToolProcessMainThreadGuard.record(into: nil) }

        for (index, child) in children.enumerated() {
            harness.split.loadFASTQDatasetInBackground(sourceURL: child)
            let shown = await settledQualityLines(of: child, in: harness)
            XCTAssertEqual(shown, cases[index].expected, "Mean Q, Q20 and Q30 of \(cases[index].name)")
        }
        XCTAssertEqual(caught.names, [], "no blocking ToolProcess call ran on the main thread:\n\(caught.report)")
    }

    /// A late answer for a derived bundle that a newer selection overtook changes nothing. The scored child's ask is held
    /// until the counted child shows, and its late answer, which would put a Mean Q on screen, is dropped
    /// (`MainSplitViewController+DerivedFASTQStatistics.swift:53-57`).
    func testALateAnswerForADeselectedDerivedBundleChangesNothing() async throws {
        let none = Array(repeating: FASTQStatisticsDisplayRules.noQualityScores, count: 3)
        let scored = try derivedGzipChild(
            named: "late-scored", statistics: Self.stored(meanQuality: 20, q20: 100, q30: 0, score: 20), record: Self.scoredRecord
        )
        let counted = try derivedGzipChild(
            named: "late-counted", statistics: Self.stored(meanQuality: 40, q20: 100, q30: 100, score: 40), record: Self.countedRecord
        )
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let real = MainSplitViewController.fastqPlaceholderScoreCheck
        let gate = DispatchSemaphore(value: 0)
        let heldPath = scored.path
        let budgetSeconds = Double(WaitBudget.lookup.duration.components.seconds)
        MainSplitViewController.fastqPlaceholderScoreCheck = { url in
            if !Thread.isMainThread, url.standardizedFileURL.path == heldPath { _ = gate.wait(timeout: .now() + budgetSeconds) }
            return real(url)
        }
        defer {
            gate.signal()
            MainSplitViewController.fastqPlaceholderScoreCheck = real
        }

        let late = harness.split.loadFASTQDatasetInBackground(sourceURL: scored)
        XCTAssertNotNil(late, "the scored child started no quality check")
        harness.split.loadFASTQDatasetInBackground(sourceURL: counted)
        let before = await settledQualityLines(of: counted, in: harness)
        XCTAssertEqual(before, none, "Mean Q, Q20 and Q30 of the counted child before the late answer")
        gate.signal()
        await late?.value

        let after = await settledQualityLines(of: counted, in: harness)
        XCTAssertEqual(after, none, "the late answer for the scored child painted over the counted child")
    }
}
