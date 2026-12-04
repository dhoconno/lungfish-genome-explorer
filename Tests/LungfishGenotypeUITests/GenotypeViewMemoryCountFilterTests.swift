// GenotypeViewMemoryCountFilterTests.swift - A genotype result keeps its row-hiding count filters (VS-GENO-REST)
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

/// VS-GENO-REST, the count filters. Each filter that hides rows is set, the result is left and opened again, and it
/// holds. A filter comes back only on an equal data key (VS B6), one line in the viewport says so while a restored
/// filter is on, a person's change or Reset View ends the line, and Reset View returns each filter to the default the
/// Inspector's reset sets (`GenotypeResultDisplaySectionViewModel.resetCountFilters`). Each store lives in its own
/// test folder.
@MainActor
final class GenotypeViewMemoryCountFilterTests: GenotypeResultViewportTestCase {
    private struct Setting {
        let name: String
        let change: (inout GenotypeResultDisplayState) -> Void
        let value: (GenotypeResultDisplayState) -> String
    }

    /// The eleven filters `resetCountFilters()` returns, each set to a value that is not its default.
    private let settings: [Setting] = [
        Setting(name: "hideLowSupport", change: { $0.hideLowSupport = true }, value: { "\($0.hideLowSupport)" }),
        Setting(
            name: "minimumSupportPercent", change: { $0.minimumSupportPercent = 12.5 },
            value: { "\($0.minimumSupportPercent)" }),
        Setting(name: "minimumReads", change: { $0.minimumReads = 7 }, value: { "\($0.minimumReads)" }),
        Setting(
            name: "matrixMinimumReads", change: { $0.matrixMinimumReads = 9 }, value: { "\($0.matrixMinimumReads)" }),
        Setting(
            name: "matrixMinimumPercent", change: { $0.matrixMinimumPercent = 3.5 },
            value: { "\($0.matrixMinimumPercent)" }),
        Setting(
            name: "matrixMinimumPrevalencePercent", change: { $0.matrixMinimumPrevalencePercent = 40 },
            value: { "\($0.matrixMinimumPrevalencePercent)" }),
        Setting(
            name: "matrixRowFilterText", change: { $0.matrixRowFilterText = "locus" }, value: { $0.matrixRowFilterText }),
        Setting(
            name: "matrixSampleFilterText", change: { $0.matrixSampleFilterText = "AnimalA" },
            value: { $0.matrixSampleFilterText }),
        Setting(
            name: "diagnosticAllelesOnly", change: { $0.diagnosticAllelesOnly = true },
            value: { "\($0.diagnosticAllelesOnly)" }),
        Setting(
            name: "showsAncillaryLoci", change: { $0.showsAncillaryLoci = true }, value: { "\($0.showsAncillaryLoci)" }),
        Setting(
            name: "includedLoci", change: { $0.includedLoci = ["L1"] },
            value: { "\($0.includedLoci?.sorted() ?? [])" }),
    ]

    private var hidingWords: String {
        ViewMemoryFilterLineForm.hiddenWithoutCount(kind: "Genotype", noun: "rows").text
    }

    /// One test per setting in one loop: set it, leave, open again, and it holds.
    func testEachCountFilterComesBackOnTheSameData() async throws {
        for setting in settings {
            let fixture = try makeFixture()
            defer { cleanup(fixture) }
            let first = try await openRemembered(fixture)
            var state = first.testingDisplayState
            let atTheOpen = setting.value(state)
            setting.change(&state)
            first.applyDisplayState(state)
            let held = setting.value(first.testingDisplayState)
            guard held != atTheOpen else {
                XCTFail("\(setting.name) did not take in this fixture")
                continue
            }
            first.detachHostPresentationCallbacks()

            let reopened = try await openRemembered(fixture)

            XCTAssertEqual(setting.value(reopened.testingDisplayState), held, "\(setting.name) did not come back")
            reopened.detachHostPresentationCallbacks()
        }
    }

    /// VS B6: on other data the filters start at their defaults, and the line of word 2 says the filters were reset.
    func testCountFiltersStartAtTheirDefaultsOnOtherDataAndWordTwoSaysSo() async throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        let first = try await openRemembered(fixture)
        var state = first.testingDisplayState
        state.minimumReads = 7
        first.applyDisplayState(state)
        XCTAssertEqual(first.testingDisplayState.minimumReads, 7)
        first.detachHostPresentationCallbacks()
        try Data("sample,genotype\n".utf8).write(to: fixture.bundleURL.appendingPathComponent("rerun-calls.csv"))

        let reopened = try await openRemembered(fixture)

        XCTAssertEqual(reopened.testingDisplayState.minimumReads, 0, "a filter set on other data came back")
        XCTAssertEqual(resetLine(in: reopened), ViewMemoryWords.dataChanged(.filters))
        XCTAssertEqual(visibleFilterLines(in: reopened), [], "the filters did not come back, so no line says they did")
        reopened.detachHostPresentationCallbacks()
    }

    /// VS B6 and B5: a restored filter that hides rows shows one line in the viewport until a person changes it.
    func testARestoredCountFilterShowsOneLineUntilAPersonChangesIt() async throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        let first = try await openRemembered(fixture)
        var state = first.testingDisplayState
        state.minimumReads = 7
        first.applyDisplayState(state)
        XCTAssertEqual(first.testingDisplayState.minimumReads, 7)
        XCTAssertEqual(visibleFilterLines(in: first), [], "a filter the person set is not a restored one")
        first.detachHostPresentationCallbacks()

        let reopened = try await openRemembered(fixture)

        XCTAssertEqual(reopened.testingDisplayState.minimumReads, 7)
        XCTAssertEqual(visibleFilterLines(in: reopened), [hidingWords], "a restored filter hides rows with no sign")
        var changed = reopened.testingDisplayState
        changed.minimumReads = 8
        reopened.applyDisplayState(changed)
        XCTAssertEqual(visibleFilterLines(in: reopened), [], "a person's change ends the line")
        reopened.detachHostPresentationCallbacks()
    }

    /// A restored default shows no line, since nothing is hidden.
    func testNoLineShowsWhenEveryCountFilterIsAtItsDefault() async throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        let first = try await openRemembered(fixture)
        var state = first.testingDisplayState
        state.summaryViewMode = .matrix
        first.applyDisplayState(state)
        first.detachHostPresentationCallbacks()

        let reopened = try await openRemembered(fixture)

        XCTAssertEqual(reopened.testingDisplayState.summaryViewMode, .matrix)
        XCTAssertEqual(visibleFilterLines(in: reopened), [])
        reopened.detachHostPresentationCallbacks()
    }

    /// Reset View returns each filter to the default and ends the line, and the next open finds the defaults.
    func testResetViewReturnsEveryCountFilterToItsDefaultAndTheNextOpenFindsThem() async throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        let first = try await openRemembered(fixture)
        let defaults = settings.map { $0.value(first.testingDisplayState) }
        var state = first.testingDisplayState
        for setting in settings { setting.change(&state) }
        first.applyDisplayState(state)
        for (setting, atTheOpen) in zip(settings, defaults) {
            XCTAssertNotEqual(setting.value(first.testingDisplayState), atTheOpen, "\(setting.name) did not take")
        }

        first.resetViewMemory()

        for (setting, atTheOpen) in zip(settings, defaults) {
            XCTAssertEqual(
                setting.value(first.testingDisplayState), atTheOpen, "Reset View left \(setting.name) as it was set")
        }
        XCTAssertEqual(visibleFilterLines(in: first), [])
        first.detachHostPresentationCallbacks()

        let reopened = try await openRemembered(fixture)
        for (setting, atTheOpen) in zip(settings, defaults) {
            XCTAssertEqual(
                setting.value(reopened.testingDisplayState), atTheOpen, "\(setting.name) came back after Reset View")
        }
        reopened.detachHostPresentationCallbacks()
    }

    /// A record written before the count filters existed holds none of their keys, and it still decodes (schema 2).
    func testARecordWrittenBeforeTheCountFiltersExistedStillDecodes() throws {
        let kept = GenotypeViewMemory(summaryViewMode: GenotypeSummaryViewMode.matrix.rawValue, layout: GenotypeResultPanelLayout.listTop.rawValue)
        let data = try JSONEncoder().encode(kept)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["minimumReads", "matrixRowFilterText", "includedLoci", "hideLowSupport"] {
            XCTAssertNil(object[key], "the record of a view with no filters set holds no \(key) key")
        }

        let decoded = try JSONDecoder().decode(GenotypeViewMemory.self, from: data)

        XCTAssertEqual(decoded, kept)
        XCTAssertEqual(GenotypeViewMemory.schemaVersion, 2, "adding optional keys keeps the schema, so a record is not dropped")
    }

    // MARK: - Helpers

    /// Showing the ancillary loci hides nothing, so a restored switch alone shows no line.
    func testARestoredAncillaryLociSwitchAloneShowsNoLine() async throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        let first = try await openRemembered(fixture)
        var state = first.testingDisplayState
        state.showsAncillaryLoci = true
        first.applyDisplayState(state)
        first.detachHostPresentationCallbacks()

        let reopened = try await openRemembered(fixture)

        XCTAssertTrue(reopened.testingDisplayState.showsAncillaryLoci, "the switch did not come back")
        XCTAssertEqual(visibleFilterLines(in: reopened), [], "a line said rows are hidden while nothing is hidden")
        reopened.detachHostPresentationCallbacks()
    }

    /// Reset View on a reopened result ends the line of a restored filter, frees its room and returns the filter.
    func testResetViewEndsTheLineOfARestoredCountFilter() async throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        let first = try await openRemembered(fixture)
        var state = first.testingDisplayState
        state.minimumReads = 7
        first.applyDisplayState(state)
        first.detachHostPresentationCallbacks()

        let reopened = try await openRemembered(fixture)
        XCTAssertEqual(visibleFilterLines(in: reopened), [hidingWords], "the restored filter showed no line")

        reopened.resetViewMemory()

        XCTAssertEqual(reopened.testingDisplayState.minimumReads, 0, "Reset View left the restored filter on")
        XCTAssertEqual(visibleFilterLines(in: reopened), [], "Reset View left the line of a restored filter")
        XCTAssertEqual(reopened.view.additionalSafeAreaInsets.top, 0, "Reset View left the line's room at the top")
        reopened.detachHostPresentationCallbacks()
    }

    private func visibleFilterLines(in controller: GenotypeResultViewController) -> [String] {
        controller.view.subviews.compactMap { $0 as? ViewMemoryFilterLineView }.filter { !$0.isHidden }.map(\.displayedText)
    }

    private func resetLine(in controller: GenotypeResultViewController) -> String? {
        controller.view.subviews.compactMap { $0 as? ViewMemoryResetLineView }.first?.words
    }

    private struct Fixture {
        let root: URL
        let bundleURL: URL
        let result: ONTGenotypeResultBundleData
        let storeRoot: URL
        let store: ViewMemoryStore
    }

    private func makeFixture() throws -> Fixture {
        let root = try TestTempDirectory.make(prefix: "GenotypeCountFilters")
        let storeRoot = try TestTempDirectory.make(prefix: "GenotypeCountFilterStore")
        let bundleURL = root.appendingPathComponent("result.lungfishgenotype", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        try installCallOverrideManifest(in: bundleURL)
        let result = makeResult(
            bundleURL: bundleURL, samples: [], calls: [], haplotypeAnalysis: makeUsableHaplotypedMiSeqAnalysis())
        return Fixture(
            root: root, bundleURL: bundleURL, result: result, storeRoot: storeRoot,
            store: ViewMemoryStore(root: storeRoot.appendingPathComponent("view-memory", isDirectory: true)))
    }

    private func cleanup(_ fixture: Fixture) {
        TestTempDirectory.cleanup(fixture.root)
        TestTempDirectory.cleanup(fixture.storeRoot)
    }

    /// Opens the result as the route does, with the fixture's store, and waits for the open's restore.
    private func openRemembered(_ fixture: Fixture) async throws -> GenotypeResultViewController {
        let controller = makeMatrixAnnotationGuardedController()
        controller.viewMemoryStore = fixture.store
        _ = controller.view
        controller.configure(result: fixture.result)
        let settled = await waitUntil(budget: .standard) { controller.viewMemoryIsSettled }
        XCTAssertTrue(settled, "the open's restore did not run")
        return controller
    }
}
