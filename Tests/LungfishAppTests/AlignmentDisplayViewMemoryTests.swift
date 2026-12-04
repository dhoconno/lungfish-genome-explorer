// AlignmentDisplayViewMemoryTests.swift - The alignment keeps its display settings and scroll through a switch (VS-ALN-REST)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Each case opens the committed SARS-CoV-2 alignment in a real window that keeps its views in a store under the test's
// own folder, sets one setting the way a person does (the Inspector's pickers, the viewer's Variable Sites switch, a
// scroll of the canvas), switches to another item and back, and reads both the viewer and the Inspector's pickers. The
// Reset View case changes all six and reads the open's defaults back (VS S3).

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishKit
import LungfishTestSupport

@MainActor
final class AlignmentDisplayViewMemoryTests: XCTestCase {
    private var root: URL!
    private var project: URL!
    private var storeRoot: URL!
    private var hostDefaults: HostDefaultsRestorer?
    private let driver = AlignmentViewStateDriver()

    override func setUp() async throws {
        isolateAlignmentPaneDefaults()
        root = try TestTempDirectory.make(prefix: "AlignmentDisplayViewMemory")
        project = try SafetyNetFiles.makeDirectory(root.appendingPathComponent("Display.lungfish", isDirectory: true))
        storeRoot = root.appendingPathComponent("view-memory", isDirectory: true)
        hostDefaults = HostDefaultsRestorer(keysContaining: root.lastPathComponent)
    }

    override func tearDown() async throws {
        hostDefaults?.restore()
        hostDefaults = nil
        TestTempDirectory.cleanup(root)
    }

    // MARK: - One setting a case

    func testResidueDisplayHoldsThroughASwitch() async throws {
        let visit = try await open()
        defer { visit.harness.close() }
        let viewer = try XCTUnwrap(driver.viewer(in: visit.harness))
        let letters = matrix(viewer)
        let block = block(visit.harness)
        block.msaResidueIdentityDisplayMode = .dotsToConsensus
        block.onSettingsChanged?()
        let dots = await settledMatrix(in: visit.harness, otherThan: letters)
        XCTAssertTrue(dots.joined().contains("."), "dots to consensus shows in the viewer: \(dots)")

        let back = try await switchAwayAndBack(visit)
        XCTAssertEqual(matrix(back), dots, "the viewer shows dots to consensus again")
        let held = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) {
            block.msaResidueIdentityDisplayMode == .dotsToConsensus
        }
        XCTAssertTrue(held, "the Display picker reads \(block.msaResidueIdentityDisplayMode), not Dots to Consensus")
    }

    func testReferenceRowHoldsThroughASwitch() async throws {
        let visit = try await open()
        defer { visit.harness.close() }
        let block = block(visit.harness)
        let second = try XCTUnwrap(block.msaReferenceRowOptions[safe: 1], "the alignment offers a second row")
        block.selectMSAComparisonTarget(rowID: second.id)
        let viewer = try XCTUnwrap(driver.viewer(in: visit.harness))
        let shown = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) {
            viewer.testingReferenceRowName == second.name
        }
        XCTAssertTrue(shown, "the viewer takes the second row as its reference")

        let back = try await switchAwayAndBack(visit)
        XCTAssertEqual(back.testingReferenceRowName, second.name, "the reference row comes back")
        XCTAssertEqual(back.testingReferenceGutterMarker, 1, "the gutter marks the second row, in dots to reference")
        let held = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) {
            block.selectedMSAReferenceRowID == second.id && block.msaResidueIdentityDisplayMode == .dotsToReference
        }
        XCTAssertTrue(held, "the pickers read \(block.selectedMSAReferenceRowID ?? "none") and "
            + "\(block.msaResidueIdentityDisplayMode), not the second row and Dots to Reference")
    }

    func testNumberingHoldsThroughASwitch() async throws {
        let visit = try await open()
        defer { visit.harness.close() }
        let block = block(visit.harness)
        block.msaNumberingMode = .sourceCoordinates
        block.onSettingsChanged?()
        let viewer = try XCTUnwrap(driver.viewer(in: visit.harness))
        let shown = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) {
            viewer.testingNumberingModeTitle == "Source Coordinates"
        }
        XCTAssertTrue(shown, "the viewer numbers by source coordinates")

        let back = try await switchAwayAndBack(visit)
        XCTAssertEqual(back.testingNumberingModeTitle, "Source Coordinates", "the numbering comes back")
        let held = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) {
            block.msaNumberingMode == .sourceCoordinates
        }
        XCTAssertTrue(held, "the Numbering picker reads \(block.msaNumberingMode), not Source Coordinates")
    }

    func testConsensusOptionsHoldThroughASwitch() async throws {
        let visit = try await open()
        defer { visit.harness.close() }
        let viewer = try XCTUnwrap(driver.viewer(in: visit.harness))
        let start = viewer.testingConsensusDisplayPreview
        let block = block(visit.harness)
        block.msaConsensusLowSupportThresholdPercent = 80
        block.msaConsensusHighGapThresholdPercent = 20
        block.msaConsensusMaskSymbolMode = .x
        block.onSettingsChanged?()
        let changed = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) {
            viewer.testingConsensusDisplayPreview != start
        }
        XCTAssertTrue(changed, "the options mask the columns with a fifth of their rows gapped")
        let masked = viewer.testingConsensusDisplayPreview
        XCTAssertTrue(masked.contains("X"), "the mask symbol is X")

        let back = try await switchAwayAndBack(visit)
        XCTAssertEqual(back.testingConsensusDisplayPreview, masked, "the consensus options come back")
        let held = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) {
            block.msaConsensusLowSupportThresholdPercent == 80 && block.msaConsensusHighGapThresholdPercent == 20
                && block.msaConsensusMaskSymbolMode == .x
        }
        XCTAssertTrue(held, "the consensus controls read \(block.msaConsensusLowSupportThresholdPercent), "
            + "\(block.msaConsensusHighGapThresholdPercent) and \(block.msaConsensusMaskSymbolMode), not 80, 20 and X")
    }

    func testVariableSitesHoldThroughASwitch() async throws {
        let visit = try await open()
        defer { visit.harness.close() }
        let viewer = try XCTUnwrap(driver.viewer(in: visit.harness))
        let all = viewer.testingDisplayedAlignmentColumnCount
        viewer.testingSetVariableSitesOnly(true)
        let variable = viewer.testingDisplayedAlignmentColumnCount
        XCTAssertLessThan(variable, all, "the switch hides the columns where every row agrees")

        let back = try await switchAwayAndBack(visit)
        XCTAssertEqual(back.testingDisplayedAlignmentColumnCount, variable, "only the variable sites show again")
    }

    func testScrollHoldsThroughASwitchAndTheLayout() async throws {
        let visit = try await open()
        defer { visit.harness.close() }
        let viewer = try XCTUnwrap(driver.viewer(in: visit.harness))
        viewer.testingPerformZoomIn()
        viewer.testingPerformZoomIn()
        visit.harness.window.layoutIfNeeded()
        let place = try scroll(viewer, toX: 600)
        visit.harness.window.layoutIfNeeded()
        XCTAssertEqual(try origin(of: viewer), place, "the window's layout keeps a place inside the scroll range")

        let back = try await switchAwayAndBack(visit)
        visit.harness.window.layoutIfNeeded()
        XCTAssertEqual(try origin(of: back), place, "the scroll comes back after the install's layout")
        XCTAssertNil(visit.harness.resetLineWords, "nothing was lost")
    }

    // MARK: - Reset View

    func testResetViewReturnsEachSettingToTheOpensDefault() async throws {
        let visit = try await open()
        defer { visit.harness.close() }
        let host = visit.harness.split.viewerController.surfaceHost
        let viewer = try XCTUnwrap(driver.viewer(in: visit.harness))
        let block = block(visit.harness)
        let first = try XCTUnwrap(block.msaReferenceRowOptions.first)
        let second = try XCTUnwrap(block.msaReferenceRowOptions[safe: 1])
        let start = reading(viewer)
        let startOrigin = try origin(of: viewer)

        block.msaNumberingMode = .hidden
        block.msaConsensusLowSupportThresholdPercent = 80
        block.msaConsensusHighGapThresholdPercent = 20
        block.msaConsensusMaskSymbolMode = .x
        block.onSettingsChanged?()
        block.selectMSAComparisonTarget(rowID: second.id)
        viewer.testingPerformZoomIn()
        visit.harness.window.layoutIfNeeded()
        _ = try scroll(viewer, toX: 300)
        viewer.testingSetVariableSitesOnly(true)
        let changed = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) {
            self.reading(viewer) != start && viewer.testingReferenceRowName == second.name
        }
        XCTAssertTrue(changed, "every change shows in the viewer")

        host.resetViewMemory()
        XCTAssertEqual(reading(viewer), start, "Reset View shows the open's settings")
        XCTAssertEqual(try origin(of: viewer), startOrigin, "Reset View shows the open's place")
        XCTAssertEqual(block.msaNumberingMode, .both)
        XCTAssertEqual(block.msaConsensusLowSupportThresholdPercent, 50)
        XCTAssertEqual(block.msaConsensusHighGapThresholdPercent, 50)
        XCTAssertEqual(block.msaConsensusMaskSymbolMode, .automatic)
        XCTAssertEqual(block.selectedMSAReferenceRowID, first.id, "the reference picker reads the first row again")
        XCTAssertEqual(block.msaResidueIdentityDisplayMode, .letters, "the Display picker reads Letters again")
        XCTAssertFalse(host.viewMemoryDiffersFromStart, "Reset View is off once the view is the open's")
    }

    // MARK: - Support

    private struct Visit {
        let harness: ViewSwitchWindowHarness
        let fixture: ViewSwitchFixture
        let other: ViewSwitchFixture
    }

    /// The alignment shown in a window that keeps its views, and an item to switch to.
    private func open() async throws -> Visit {
        let fixture = try await ViewSwitchFixtures.build(try ViewSwitchFixtures.kind(named: driver.kind), in: project)
        let other = try await ViewSwitchFixtures.build(try ViewSwitchFixtures.kind(named: "Status only"), in: project)
        let store = ViewMemoryStore(root: storeRoot)
        store.loadProject(at: project)
        store.loadLoose()
        let harness = try ViewSwitchWindowHarness()
        harness.keepViews(in: store)
        let visit = Visit(harness: harness, fixture: fixture, other: other)
        try await show(visit)
        visit.harness.window.layoutIfNeeded()
        return visit
    }

    /// Shows the alignment and waits for the route to fill the Inspector's block, which it does after the viewer shows,
    /// so a change made sooner would reach a block the route then clears.
    private func show(_ visit: Visit) async throws {
        visit.harness.select(visit.fixture.item)
        let block = block(visit.harness)
        let shown = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) {
            driver.isShown(in: visit.harness) && block.hasMultipleSequenceAlignmentBundle && block.onSettingsChanged != nil
        }
        XCTAssertTrue(shown, "the alignment and its Inspector block did not show")
    }

    /// Switches to the other item and back, and hands back the viewer that shows again.
    private func switchAwayAndBack(_ visit: Visit) async throws -> MultipleSequenceAlignmentViewController {
        visit.harness.select(visit.other.item)
        let left = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) { !driver.isShown(in: visit.harness) }
        XCTAssertTrue(left, "the alignment stayed after the switch")
        try await show(visit)
        return try XCTUnwrap(driver.viewer(in: visit.harness))
    }

    private func block(_ harness: ViewSwitchWindowHarness) -> ReadStyleSectionViewModel {
        harness.split.inspectorController.viewModel.readStyleSectionViewModel
    }

    /// The first rows and columns as the viewer draws them, a dot where a residue matches in a dots mode.
    private func matrix(_ viewer: MultipleSequenceAlignmentViewController) -> [String] {
        viewer.testingAlignmentMatrixPreview(rowCount: 5, columnCount: 120)
    }

    private func settledMatrix(in harness: ViewSwitchWindowHarness, otherThan old: [String]) async -> [String] {
        _ = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) {
            self.driver.viewer(in: harness).map { self.matrix($0) != old } ?? false
        }
        return driver.viewer(in: harness).map(matrix) ?? []
    }

    /// Each of the six settings as the viewer shows them, the scroll aside.
    private func reading(_ viewer: MultipleSequenceAlignmentViewController) -> [String] {
        [
            "matrix \(matrix(viewer).joined(separator: " | "))",
            "reference \(viewer.testingReferenceRowName ?? "none") marker \(viewer.testingReferenceGutterMarker ?? -1)",
            "numbering \(viewer.testingNumberingModeTitle)",
            "consensus \(viewer.testingConsensusDisplayPreview.hashValue)",
            "columns \(viewer.testingDisplayedAlignmentColumnCount)",
        ]
    }

    /// The canvas's scroll view, found by its accessibility identifier (`MultipleSequenceAlignmentAccessibilityID`, which
    /// is private to the viewer's file).
    private func scrollView(of viewer: MultipleSequenceAlignmentViewController) throws -> NSScrollView {
        func find(_ view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView,
               scroll.accessibilityIdentifier() == "multiple-sequence-alignment-text-view" {
                return scroll
            }
            return view.subviews.lazy.compactMap(find).first
        }
        return try XCTUnwrap(find(viewer.view), "the alignment's scroll view")
    }

    private func origin(of viewer: MultipleSequenceAlignmentViewController) throws -> NSPoint {
        try scrollView(of: viewer).contentView.bounds.origin
    }

    /// Scrolls the canvas as a person's scroll does, to a place inside its scroll range, and hands the place back.
    private func scroll(_ viewer: MultipleSequenceAlignmentViewController, toX wanted: CGFloat) throws -> NSPoint {
        let scrollView = try scrollView(of: viewer)
        let clip = scrollView.contentView
        let width = try XCTUnwrap(scrollView.documentView).bounds.width - clip.bounds.width
        XCTAssertGreaterThan(width, wanted, "the zoomed canvas is wider than the view")
        let place = NSPoint(x: wanted, y: clip.bounds.origin.y)
        clip.scroll(to: place)
        scrollView.reflectScrolledClipView(clip)
        XCTAssertEqual(clip.constrainBoundsRect(clip.bounds).origin, place, "the place lies inside the scroll range")
        return place
    }
}
