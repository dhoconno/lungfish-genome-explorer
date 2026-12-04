// GenotypeViewMemorySplitAndSelectionTests.swift - A genotype result keeps its divider and its selected animal
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import Foundation
import XCTest
import LungfishCore
import LungfishIO
import LungfishKit
import LungfishTestSupport
import LungfishWorkflow
@testable import LungfishGenotypeUI

/// VS-GENO-REST, the split and the selection by animal id (review X11-2, rulings R7 and R8). The divider comes back
/// where the person left it, within 2 pt, and a kept divider of the other orientation shows the default. The selected
/// animal comes back by its id on any data key, a missing animal leaves nothing selected and never row 0 (VS B4), and
/// Reset View clears the selection and the outline's visible selection. Each store lives in its own test folder, and
/// the viewer runs without a window, so its first split position comes from its own layout pass.
@MainActor
final class GenotypeViewMemorySplitAndSelectionTests: GenotypeResultViewportTestCase {
    // MARK: - The divider (R7)

    /// Move the divider, leave, open again, and it holds within 2 pt.
    func testTheDividerComesBackWhereThePersonLeftIt() async throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        let first = try await openRemembered(fixture, animals: ["AnimalA", "AnimalB"])
        let split = try layOut(first)
        let extent = splitExtent(split)
        let placed = try leadingExtent(of: split)
        let target = placed > extent / 2 ? round(extent * 0.3) : round(extent * 0.7)
        split.setPosition(target, ofDividerAt: 0)
        first.view.layoutSubtreeIfNeeded()
        let moved = try leadingExtent(of: split)
        XCTAssertGreaterThan(abs(moved - placed), 2, "the divider did not move in this fixture")
        first.detachHostPresentationCallbacks()

        let reopened = try await openRemembered(fixture, animals: ["AnimalA", "AnimalB"])
        let splitAgain = try layOut(reopened)

        XCTAssertEqual(splitAgain.isVertical, split.isVertical, "the split turned the other way")
        XCTAssertEqual(try leadingExtent(of: splitAgain), moved, accuracy: 2, "the divider did not come back")
        reopened.detachHostPresentationCallbacks()
    }

    /// A kept side-by-side divider on a stacked split is not used, so the stacked default shows.
    func testAKeptDividerOfTheOtherOrientationShowsTheDefault() async throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        let first = try await openRemembered(fixture, animals: ["AnimalA", "AnimalB"])
        let session = try XCTUnwrap(first.viewMemory)
        let key = try XCTUnwrap(session.read?.key)
        let folder = session.read?.item?.folder
        let start = session.start
        first.detachHostPresentationCallbacks()
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(start)) as? [String: Any])
        object["layout"] = GenotypeResultPanelLayout.listTop.rawValue
        object["split"] = ["isVertical": true, "fractions": [0.3]]
        let record = try JSONDecoder().decode(
            GenotypeViewMemory.self, from: JSONSerialization.data(withJSONObject: object))
        fixture.store.keep(record, startingView: start, for: key, dataKey: nil, folder: folder)

        let reopened = try await openRemembered(fixture, animals: ["AnimalA", "AnimalB"])
        let split = try layOut(reopened)

        XCTAssertEqual(reopened.testingDisplayState.layout, .listTop, "the kept layout did not come back")
        XCTAssertFalse(split.isVertical, "the stacked layout shows a side-by-side split")
        let shown = try leadingExtent(of: split)
        XCTAssertGreaterThan(abs(shown - 0.3 * splitExtent(split)), 2, "a side-by-side divider moved a stacked split")
        reopened.detachHostPresentationCallbacks()
    }

    /// A side-by-side divider comes back too, where the viewer's default is a pane width and not a share.
    func testASideBySideDividerComesBack() async throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        let first = try await openRemembered(fixture, animals: ["AnimalA", "AnimalB"])
        var state = first.testingDisplayState
        state.layout = .listLeading
        first.applyDisplayState(state)
        XCTAssertEqual(first.testingDisplayState.layout, .listLeading, "the fixture refused the side-by-side layout")
        let split = try layOut(first)
        XCTAssertTrue(split.isVertical, "the side-by-side layout shows a stacked split")
        let placed = try leadingExtent(of: split)
        split.setPosition(round(splitExtent(split) * 0.3), ofDividerAt: 0)
        first.view.layoutSubtreeIfNeeded()
        let moved = try leadingExtent(of: split)
        XCTAssertGreaterThan(abs(moved - placed), 2, "the divider did not move in this fixture")
        first.detachHostPresentationCallbacks()

        let reopened = try await openRemembered(fixture, animals: ["AnimalA", "AnimalB"])
        let splitAgain = try layOut(reopened)

        XCTAssertEqual(reopened.testingDisplayState.layout, .listLeading, "the kept layout did not come back")
        XCTAssertEqual(try leadingExtent(of: splitAgain), moved, accuracy: 2, "the divider did not come back")
        reopened.detachHostPresentationCallbacks()
    }

    /// Reset View puts a restored divider back where the viewer puts it, and Reset View is then off.
    func testResetViewReturnsTheDividerToTheDefault() async throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        let first = try await openRemembered(fixture, animals: ["AnimalA", "AnimalB"])
        let split = try layOut(first)
        let placed = try leadingExtent(of: split)
        let extent = splitExtent(split)
        split.setPosition(placed > extent / 2 ? round(extent * 0.3) : round(extent * 0.7), ofDividerAt: 0)
        first.view.layoutSubtreeIfNeeded()
        first.detachHostPresentationCallbacks()

        let reopened = try await openRemembered(fixture, animals: ["AnimalA", "AnimalB"])
        let splitAgain = try layOut(reopened)
        let restored = try leadingExtent(of: splitAgain)
        XCTAssertGreaterThan(abs(restored - placed), 2, "the divider did not come back")
        XCTAssertTrue(reopened.viewMemoryDiffersFromStart, "a restored divider did not enable Reset View")

        reopened.resetViewMemory()
        reopened.view.layoutSubtreeIfNeeded()

        XCTAssertEqual(try leadingExtent(of: splitAgain), placed, accuracy: 2, "Reset View left the kept divider")
        XCTAssertFalse(reopened.viewMemoryDiffersFromStart, "Reset View left Reset View enabled")
        reopened.detachHostPresentationCallbacks()
    }

    // MARK: - The selection by animal id (R8)

    /// Select an animal, leave, open again, and the same animal is selected in the viewer and the outline.
    func testTheSelectedAnimalComesBack() async throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        let first = try await openRemembered(fixture, animals: ["AnimalA", "AnimalB"])
        try select("AnimalB", in: first)
        first.detachHostPresentationCallbacks()

        let reopened = try await openRemembered(fixture, animals: ["AnimalA", "AnimalB"])

        XCTAssertEqual(reopened.testingCurrentSelectedSample, "AnimalB", "the selected animal did not come back")
        XCTAssertEqual(reopened.testingOutlineSelectedSample, "AnimalB", "the outline did not show the selection")
        reopened.detachHostPresentationCallbacks()
    }

    /// The kept animal's row is gone, so nothing is selected, and no other row takes its place (VS B4).
    func testAMissingAnimalLeavesNothingSelected() async throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        let first = try await openRemembered(fixture, animals: ["AnimalA", "AnimalB"])
        try select("AnimalB", in: first)
        first.detachHostPresentationCallbacks()

        let reopened = try await openRemembered(fixture, animals: ["AnimalA", "AnimalC"])

        XCTAssertNil(reopened.testingCurrentSelectedSample, "a missing animal selected another row")
        XCTAssertNil(reopened.testingOutlineSelectedSample, "the outline selected a row for a missing animal")
        reopened.detachHostPresentationCallbacks()
    }

    /// Reset View clears a selection made in the visit and a restored one, in the viewer and in the outline.
    func testResetViewClearsTheSelection() async throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        let first = try await openRemembered(fixture, animals: ["AnimalA", "AnimalB"])
        try select("AnimalA", in: first)
        XCTAssertTrue(first.viewMemoryDiffersFromStart, "a selection did not enable Reset View")
        first.resetViewMemory()
        XCTAssertNil(first.testingCurrentSelectedSample, "Reset View left the selection of this visit")
        XCTAssertNil(first.testingOutlineSelectedSample, "Reset View left the outline's selection of this visit")
        try select("AnimalB", in: first)
        first.detachHostPresentationCallbacks()

        let reopened = try await openRemembered(fixture, animals: ["AnimalA", "AnimalB"])
        XCTAssertEqual(reopened.testingCurrentSelectedSample, "AnimalB", "the selected animal did not come back")

        reopened.resetViewMemory()

        XCTAssertNil(reopened.testingCurrentSelectedSample, "Reset View left the restored selection")
        XCTAssertNil(reopened.testingOutlineSelectedSample, "Reset View left the outline's restored selection")
        XCTAssertFalse(reopened.viewMemoryDiffersFromStart, "Reset View left Reset View enabled")
        reopened.detachHostPresentationCallbacks()
    }

    // MARK: - Helpers

    private struct Fixture {
        let root: URL
        let bundleURL: URL
        let storeRoot: URL
        let store: ViewMemoryStore
    }

    private func makeFixture() throws -> Fixture {
        let root = try TestTempDirectory.make(prefix: "GenotypeSplitSelection")
        let storeRoot = try TestTempDirectory.make(prefix: "GenotypeSplitSelectionStore")
        let bundleURL = root.appendingPathComponent("result.lungfishgenotype", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        try installCallOverrideManifest(in: bundleURL)
        return Fixture(
            root: root, bundleURL: bundleURL, storeRoot: storeRoot,
            store: ViewMemoryStore(root: storeRoot.appendingPathComponent("view-memory", isDirectory: true)))
    }

    private func cleanup(_ fixture: Fixture) {
        TestTempDirectory.cleanup(fixture.root)
        TestTempDirectory.cleanup(fixture.storeRoot)
    }

    /// A haplotyped result with one called row for each animal.
    private func makeResult(_ fixture: Fixture, animals: [String]) -> ONTGenotypeResultBundleData {
        let analysis = GenotypeHaplotypeAnalysis(
            assayID: "MHC-exon2-miSeq",
            definitionSetID: "test.haplotype-definitions",
            definitionSetName: "Test haplotype definitions",
            speciesName: "Test species",
            samples: animals.flatMap { makeUsableHaplotypedMiSeqAnalysis(sample: $0).samples })
        return makeResult(bundleURL: fixture.bundleURL, samples: [], calls: [], haplotypeAnalysis: analysis)
    }

    /// Opens the result as the route does, with the fixture's store, and waits for the open's restore.
    private func openRemembered(_ fixture: Fixture, animals: [String]) async throws -> GenotypeResultViewController {
        let controller = makeMatrixAnnotationGuardedController()
        controller.viewMemoryStore = fixture.store
        _ = controller.view
        controller.configure(result: makeResult(fixture, animals: animals))
        let settled = await waitUntil(budget: .standard) { controller.viewMemoryIsSettled }
        XCTAssertTrue(settled, "the open's restore did not run")
        return controller
    }

    /// Shows Haplotype Calls and clicks the animal's row, as a person does.
    private func select(_ animal: String, in controller: GenotypeResultViewController) throws {
        if controller.testingDisplayState.summaryViewMode != .outline {
            var state = controller.testingDisplayState
            state.summaryViewMode = .outline
            controller.applyDisplayState(state)
        }
        let outline = try XCTUnwrap(descendants(of: GenotypeOutlineView.self, in: controller.view).first)
        outline.testingSimulateRowClick(sample: animal)
        XCTAssertEqual(controller.testingCurrentSelectedSample, animal, "the click did not select \(animal)")
    }

    /// Gives the viewer a size and lays it out, which places the divider, and returns the viewer's own split.
    private func layOut(_ controller: GenotypeResultViewController) throws -> TrackedDividerSplitView {
        controller.view.frame = NSRect(x: 0, y: 0, width: 1400, height: 900)
        controller.view.layoutSubtreeIfNeeded()
        let split = try XCTUnwrap(
            descendants(of: TrackedDividerSplitView.self, in: controller.view).first { $0.arrangedSubviews.count == 2 },
            "the viewer shows no two-pane split")
        XCTAssertGreaterThan(splitExtent(split), 0, "the split has no size")
        return split
    }

    private func splitExtent(_ split: TrackedDividerSplitView) -> CGFloat {
        split.isVertical ? split.bounds.width : split.bounds.height
    }

    private func leadingExtent(of split: TrackedDividerSplitView) throws -> CGFloat {
        let fraction = try XCTUnwrap(split.captureViewMemory()?.fractions.first, "the split has no divider")
        return CGFloat(fraction) * splitExtent(split)
    }

    /// The views of a type under a view, nearest first.
    private func descendants<T: NSView>(of type: T.Type, in root: NSView) -> [T] {
        var found: [T] = []
        var queue = [root]
        while !queue.isEmpty {
            let next = queue.removeFirst()
            if let match = next as? T { found.append(match) }
            queue.append(contentsOf: next.subviews)
        }
        return found
    }
}
