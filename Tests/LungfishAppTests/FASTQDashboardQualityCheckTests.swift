// FASTQDashboardQualityCheckTests.swift - The dashboard asks whether reads carry placeholder scores off the main actor
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane X10-8R, FLUIDIGM-UNLINKED-MULTIFILE-PRIMARY. The counted-read test reads the first records of every file of a
// plain bundle, and each `.fastq.gz` file starts its own gzip child. The dashboard asked it on the main actor at every
// selection, and 300 one-record gzip chunks took 6.33 s (review X10-8 SF1). The dashboard asks it in the background:
// figures kept for the session show at once with no quality figure, and the answer is applied on the main actor when
// it arrives, unless another dataset was selected first.

import AppKit
import os
import XCTest
import LungfishTestSupport
@testable import LungfishApp
@testable import LungfishIO

@MainActor
final class FASTQDashboardQualityCheckTests: XCTestCase {
    private var root: URL!
    private var hostDefaults: HostDefaultsRestorer!
    private var realCheck: (@Sendable (URL) -> Bool)!

    override func setUpWithError() throws {
        isolateAlignmentPaneDefaults()
    }

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "x10-8r-quality-check")
        hostDefaults = HostDefaultsRestorer(keysContaining: root.lastPathComponent)
        realCheck = MainSplitViewController.fastqPlaceholderScoreCheck
    }

    override func tearDown() async throws {
        MainSplitViewController.fastqPlaceholderScoreCheck = realCheck
        hostDefaults.restore()
        TestTempDirectory.cleanup(root)
        try await super.tearDown()
    }

    // MARK: - Fixtures

    /// Reads in the form `CountedFASTQMaterializer` writes: the name `u%06d;size=N` and `I` on every base.
    private static let countedText = (1...3).map {
        "@u\(String(format: "%06d", $0));size=\(4 + $0)\nACGTACGTAC\n+\nIIIIIIIIII\n"
    }.joined()

    /// Reads an instrument scored.
    private static let scoredText = (1...3).map {
        "@A00123:7:H5XYZDSXX:1:1101:\(1000 + $0):1000 1:N:0:ACGT\nACGTACGTAC\n+\nIIIIFFFF::\n"
    }.joined()

    private static let noQualityScores = FASTQStatisticsDisplayRules.noQualityScores

    /// The words on the Mean Q, Q20 and Q30 cards while the reads are asked, as a person reads them.
    private static let checking = "Checking\u{2026}"

    /// A plain bundle (no derived manifest) with scored reads in `a.fastq` and `second` in `b.fastq`.
    private func plainBundle(named name: String, second: String) throws -> URL {
        let bundle = root.appendingPathComponent("\(name).\(FASTQBundle.directoryExtension)", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try Self.scoredText.write(to: bundle.appendingPathComponent("a.fastq"), atomically: true, encoding: .utf8)
        try second.write(to: bundle.appendingPathComponent("b.fastq"), atomically: true, encoding: .utf8)
        return bundle.standardizedFileURL
    }

    /// One ask of the check: the folder asked, and whether it ran on the main thread.
    private struct Ask: Sendable {
        let path: String
        let onMainThread: Bool
    }

    /// Puts the real check behind a recorder. An ask about `held` made off the main thread waits for `gate` before it
    /// answers. An ask on the main thread never waits, so a dashboard that asks there cannot hang the test.
    private func recordAsks(holding held: URL? = nil, gate: DispatchSemaphore? = nil) -> OSAllocatedUnfairLock<[Ask]> {
        let asks = OSAllocatedUnfairLock<[Ask]>(initialState: [])
        let real: @Sendable (URL) -> Bool = realCheck
        let heldPath = held?.standardizedFileURL.path
        let budgetSeconds = Double(WaitBudget.lookup.duration.components.seconds)
        MainSplitViewController.fastqPlaceholderScoreCheck = { url in
            let onMainThread = Thread.isMainThread
            let path = url.standardizedFileURL.path
            asks.withLock { $0.append(Ask(path: path, onMainThread: onMainThread)) }
            if let gate, !onMainThread, path == heldPath {
                _ = gate.wait(timeout: .now() + budgetSeconds)
            }
            return real(url)
        }
        return asks
    }

    /// The Mean Q the cards show, read from the Inspector, which takes the dashboard's figures.
    private func shownMeanQ(_ harness: ViewSwitchWindowHarness) -> String? {
        harness.split.inspectorController.viewModel.documentSectionViewModel.fastqStatistics
            .map(FASTQStatisticsDisplayRules.meanQualityText)
    }

    /// The bundle whose figures the Inspector shows.
    private func shownBundle(_ harness: ViewSwitchWindowHarness) -> URL? {
        harness.split.inspectorController.fastqMetadataSectionViewModel.bundleURL?.standardizedFileURL
    }

    /// The Mean Q card of the dashboard itself, as a person reads it.
    private func meanQCard(_ dashboard: FASTQDatasetViewController) -> String? {
        dashboard.testingSummaryAccessibilityChildren
            .first { $0.accessibilityLabel() == FASTQStatisticsDisplayRules.meanQualityLabel }
            .flatMap { $0.accessibilityValue() as? String }
    }

    /// The Mean Q, Q20 and Q30 cards of the dashboard, in that order.
    private func qualityCards(_ dashboard: FASTQDatasetViewController) -> [String] {
        let children = dashboard.testingSummaryAccessibilityChildren
        return [FASTQStatisticsDisplayRules.meanQualityLabel, "Q20", "Q30"].map { label in
            children.first { $0.accessibilityLabel() == label }.flatMap { $0.accessibilityValue() as? String } ?? "none"
        }
    }

    /// Waits for the background work a selection started, then for what that work sent to the main queue.
    private func waitForTheAnswer(_ task: Task<Void, Never>?) async {
        await task?.value
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { done.resume() }
        }
    }

    // MARK: - The tests

    /// (a) A selection never asks on the main actor, whether it measures the reads (the first open) or shows the
    /// figures kept for the session (the next). Red when the dashboard asks on the main actor.
    func testTheDashboardAsksAboutPlaceholderScoresOffTheMainActor() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let asks = recordAsks()
        let mixed = try plainBundle(named: "mixed", second: Self.countedText)

        for pass in ["measured", "kept for the session"] {
            await waitForTheAnswer(harness.split.loadFASTQDatasetInBackground(sourceURL: mixed))
            XCTAssertEqual(shownMeanQ(harness), Self.noQualityScores, "Mean Q of the mixed bundle, \(pass)")
        }
        let recorded = asks.withLock { $0 }
        XCTAssertEqual(recorded.count, 2, "one ask for each selection")
        XCTAssertEqual(
            recorded.filter(\.onMainThread).count, 0,
            "asks made on the main actor, in order: \(recorded.map(\.onMainThread))"
        )
    }

    /// (b) Figures kept for the session show at once with no quality figure, and the answer sets them when it
    /// arrives: a bundle with counted reads in its second file keeps "No quality scores", and a bundle of scored reads
    /// shows its Mean Q. Red when the cards show a figure before the reads were asked.
    func testTheCardsShowNoQualityFigureUntilTheAnswerArrives() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let mixed = try plainBundle(named: "mixed", second: Self.countedText)
        let scored = try plainBundle(named: "scored", second: Self.scoredText)

        // The first open measures each bundle and keeps its figures for the session.
        await waitForTheAnswer(harness.split.loadFASTQDatasetInBackground(sourceURL: mixed))
        XCTAssertEqual(shownMeanQ(harness), Self.noQualityScores, "the first open of the mixed bundle")
        await waitForTheAnswer(harness.split.loadFASTQDatasetInBackground(sourceURL: scored))
        let measuredMeanQ = try XCTUnwrap(shownMeanQ(harness), "the scored bundle never showed its figures")
        XCTAssertNotEqual(measuredMeanQ, Self.noQualityScores, "the first open of the scored bundle")

        for (name, bundle, answer) in [("mixed", mixed, Self.noQualityScores), ("scored", scored, measuredMeanQ)] {
            let task = harness.split.loadFASTQDatasetInBackground(sourceURL: bundle)
            XCTAssertEqual(shownBundle(harness), bundle, "\(name): the cards show at once")
            XCTAssertEqual(
                harness.split.inspectorController.viewModel.documentSectionViewModel
                    .fastqQualityLine(FASTQStatisticsDisplayRules.meanQualityText),
                Self.checking, "\(name): the Inspector's Mean Q while the reads are asked"
            )
            await waitForTheAnswer(task)
            XCTAssertEqual(shownBundle(harness), bundle, "\(name): the cards after the answer")
            XCTAssertEqual(shownMeanQ(harness), answer, "\(name): Mean Q once the answer arrives")
        }
    }

    /// (c) An answer that arrives after another dataset was selected changes nothing. The scored bundle's ask is held
    /// until the mixed bundle shows, and its late answer, which would show a Mean Q, is dropped.
    func testALateAnswerForADeselectedDatasetChangesNothing() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let mixed = try plainBundle(named: "mixed", second: Self.countedText)
        let scored = try plainBundle(named: "scored", second: Self.scoredText)
        for bundle in [scored, mixed] {
            await waitForTheAnswer(harness.split.loadFASTQDatasetInBackground(sourceURL: bundle))
        }

        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let asks = recordAsks(holding: scored, gate: gate)
        let late = harness.split.loadFASTQDatasetInBackground(sourceURL: scored)
        await waitForTheAnswer(harness.split.loadFASTQDatasetInBackground(sourceURL: mixed))
        XCTAssertEqual(shownBundle(harness), mixed, "the mixed bundle shows before the late answer")
        gate.signal()
        await waitForTheAnswer(late)

        XCTAssertEqual(shownBundle(harness), mixed, "the late answer for the scored bundle brought it back")
        XCTAssertEqual(shownMeanQ(harness), Self.noQualityScores, "the late answer set the mixed bundle's Mean Q")
        XCTAssertEqual(
            Set(asks.withLock { $0.map(\.path) }), [scored.path, mixed.path], "each selection asked about its bundle"
        )
    }

    /// (d) A "measured" answer updates the open dashboard in place. A drawer opened while the reads are asked is still
    /// open after the answer, and the dashboard's own cards show the measured Mean Q. Red when the answer builds a
    /// second dashboard, which closes the drawer.
    func testTheAnswerUpdatesTheOpenDashboardAndLeavesItsDrawerOpen() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let viewer = try XCTUnwrap(harness.split.viewerController)
        let scored = try plainBundle(named: "scored", second: Self.scoredText)
        await waitForTheAnswer(harness.split.loadFASTQDatasetInBackground(sourceURL: scored))
        let measuredMeanQ = try XCTUnwrap(shownMeanQ(harness), "the scored bundle never showed its figures")
        XCTAssertNotEqual(measuredMeanQ, Self.noQualityScores, "the first open of the scored bundle")

        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        _ = recordAsks(holding: scored, gate: gate)
        let task = harness.split.loadFASTQDatasetInBackground(sourceURL: scored)
        let dashboard = try XCTUnwrap(viewer.fastqDatasetController, "the cards did not show at once")
        XCTAssertEqual(meanQCard(dashboard), Self.checking, "the dashboard's Mean Q while the reads are asked")
        viewer.openDemuxSetupDrawer()
        XCTAssertTrue(viewer.isActiveDrawerOpen, "the drawer did not open while the reads are asked")
        gate.signal()
        await waitForTheAnswer(task)

        XCTAssertTrue(viewer.fastqDatasetController === dashboard, "the answer replaced the open dashboard")
        XCTAssertTrue(viewer.isActiveDrawerOpen, "the answer closed the drawer")
        XCTAssertEqual(meanQCard(dashboard), measuredMeanQ, "the dashboard's Mean Q once the answer arrives")
        XCTAssertEqual(shownMeanQ(harness), measuredMeanQ, "the Inspector's Mean Q once the answer arrives")
        XCTAssertEqual(shownBundle(harness), scored, "the Inspector's bundle once the answer arrives")
    }

    /// (e) While the reads are asked, the Mean Q, Q20 and Q30 cards read "Checking…", since "No quality scores" is false
    /// for scored reads. The answer then sets them on the same dashboard: the measured figures for scored reads, and
    /// "No quality scores" for a bundle with counted reads. Red when the cards say "No quality scores" before the answer.
    func testTheQualityCardsReadCheckingUntilTheAnswerArrives() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let viewer = try XCTUnwrap(harness.split.viewerController)
        let mixed = try plainBundle(named: "mixed", second: Self.countedText)
        let scored = try plainBundle(named: "scored", second: Self.scoredText)
        await waitForTheAnswer(harness.split.loadFASTQDatasetInBackground(sourceURL: mixed))
        await waitForTheAnswer(harness.split.loadFASTQDatasetInBackground(sourceURL: scored))
        let measured = try qualityCards(XCTUnwrap(viewer.fastqDatasetController, "the scored bundle never showed"))
        XCTAssertFalse(measured.contains(Self.noQualityScores), "the first open of the scored bundle: \(measured)")
        let none = Array(repeating: Self.noQualityScores, count: 3)

        for (name, bundle, answer) in [("scored", scored, measured), ("mixed", mixed, none)] {
            let gate = DispatchSemaphore(value: 0)
            defer { gate.signal() }
            _ = recordAsks(holding: bundle, gate: gate)
            let task = harness.split.loadFASTQDatasetInBackground(sourceURL: bundle)
            let dashboard = try XCTUnwrap(viewer.fastqDatasetController, "\(name): the cards did not show at once")
            XCTAssertEqual(
                qualityCards(dashboard), Array(repeating: Self.checking, count: 3), "\(name): while the reads are asked"
            )
            gate.signal()
            await waitForTheAnswer(task)
            XCTAssertTrue(viewer.fastqDatasetController === dashboard, "\(name): the answer replaced the dashboard")
            XCTAssertEqual(qualityCards(dashboard), answer, "\(name): once the answer arrives")
        }
    }

    /// (f) The Inspector's Mean Q, Q20 and Q30 lines read "Checking…" while the reads are asked, as the cards do, and
    /// the answer sets them: the measured figures, or "No quality scores" for a bundle with counted reads. Red when the
    /// Inspector says "No quality scores" before the answer (finding 5).
    func testTheInspectorsQualityLinesReadCheckingUntilTheAnswerArrives() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let document = harness.split.inspectorController.viewModel.documentSectionViewModel
        let lines = {
            [FASTQStatisticsDisplayRules.meanQualityText, FASTQStatisticsDisplayRules.q20Text,
             FASTQStatisticsDisplayRules.q30Text].map { document.fastqQualityLine($0) ?? "none" }
        }
        let mixed = try plainBundle(named: "mixed", second: Self.countedText)
        let scored = try plainBundle(named: "scored", second: Self.scoredText)
        await waitForTheAnswer(harness.split.loadFASTQDatasetInBackground(sourceURL: mixed))
        await waitForTheAnswer(harness.split.loadFASTQDatasetInBackground(sourceURL: scored))
        let measured = lines()
        XCTAssertFalse(measured.contains(Self.noQualityScores), "the first open of the scored bundle: \(measured)")
        let none = Array(repeating: Self.noQualityScores, count: 3)

        for (name, bundle, answer) in [("scored", scored, measured), ("mixed", mixed, none)] {
            let gate = DispatchSemaphore(value: 0)
            defer { gate.signal() }
            _ = recordAsks(holding: bundle, gate: gate)
            let task = harness.split.loadFASTQDatasetInBackground(sourceURL: bundle)
            XCTAssertEqual(lines(), Array(repeating: Self.checking, count: 3), "\(name): while the reads are asked")
            gate.signal()
            await waitForTheAnswer(task)
            XCTAssertEqual(shownBundle(harness), bundle, "\(name): the Inspector's bundle once the answer arrives")
            XCTAssertEqual(lines(), answer, "\(name): once the answer arrives")
        }
    }
}
