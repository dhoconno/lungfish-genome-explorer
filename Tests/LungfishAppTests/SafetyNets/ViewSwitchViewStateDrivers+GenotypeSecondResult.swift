// ViewSwitchViewStateDrivers+GenotypeSecondResult.swift - A second genotype result opens with Reset View off after a
// first with a minimum set (GENOTYPE-RESET-VIEW-SECOND-RESULT-MINIMUM-UNTESTED)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// A genotype minimum is a filter the viewer does not keep, and a minimum alone turns View > Reset View on. If the
// Inspector's block carried the first result's minimum over to the next result, the next result's first visit would
// read on although nothing on it was changed. The second result is the same fixture built in another folder of the
// project, shown straight after the first, as a click on its sidebar row does.

import AppKit
import LungfishCore
import XCTest
@testable import LungfishApp
@testable import LungfishGenotypeUI
@testable import LungfishKit
import LungfishTestSupport

extension ViewSwitchViewStateTests {
    func testASecondGenotypeResultOpensWithResetViewOffAfterAFirstWithAMinimumSet() async throws {
        let driver = GenotypeViewStateDriver()
        let (first, _) = try await fixtures(for: driver)
        let kind = try ViewSwitchFixtures.kind(named: driver.kind)
        let second = try await ViewSwitchFixtures.build(
            kind, in: project.appendingPathComponent("second result", isDirectory: true))
        try driver.prepare(second)
        let secondURL = try XCTUnwrap(second.item.url).standardizedFileURL
        XCTAssertNotEqual(try XCTUnwrap(first.item.url).standardizedFileURL, secondURL, "two results")
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        harness.keepViews(in: loadedStore())
        try await show(first, in: harness, driver: driver)
        let inspector = harness.split.inspectorController!
        let block = inspector.viewModel.genotypeResultDisplaySectionViewModel
        block.setMinimumReads(7)
        XCTAssertTrue(inspector.openViewDiffersFromItsStart, "the first result's minimum enables the item")

        func showsTheSecond() -> Bool {
            guard let viewer = harness.split.viewerController.genotypeResultViewController,
                  let visit = viewer.viewMemory else { return false }
            return visit.bundleURL.standardizedFileURL == secondURL && viewer.viewMemoryIsSettled
        }
        harness.select(second.item)
        let shown = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) { showsTheSecond() }
        XCTAssertTrue(shown, "the second result shows")
        await driver.settle(in: harness)
        XCTAssertFalse(
            inspector.openViewDiffersFromItsStart,
            "a first visit of the second result shows its starting view, minimum \(block.displayState.minimumReads)")
    }
}
