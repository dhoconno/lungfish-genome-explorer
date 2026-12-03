// RNASeqPlanSetsOffMainActorTests.swift - The plan sheet and the Quantify pane read the storage root off the main actor (lane X9-7, RNASEQ-PLAN-SHEET-MAIN-ACTOR-READS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Both models listed the sets under the storage root and read each set's manifest and index folder inside `refreshSets`, on the
// main actor, so on a slow external storage root the first paint of the sheet or the pane waited for the read. `refreshSets`
// now returns at once and the list fills when the read ends, which `RNASeqPlanReferenceSetTests` and
// `RNASeqReferenceCatalogModelTests` await before they read the list.

import XCTest
@testable import LungfishApp

@MainActor
final class RNASeqPlanSetsOffMainActorTests: XCTestCase {
    /// A storage root with the sets `ids`, each a folder the way `RNASeqQuantReferenceSets.choices` reads one.
    private func storageRoot(sets ids: [String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("plan-sets-main-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("rnaseq-reference-sets", isDirectory: true)
        for id in ids {
            try FileManager.default.createDirectory(
                at: folder.appendingPathComponent("\(id).lungfishrefset", isDirectory: true), withIntermediateDirectories: true)
        }
        return root
    }

    /// Two sets, so the list is not filled for a person by the rule that chooses the one set there is.
    private static let both = ["set-a", "set-b"]

    func testTheSheetReturnsFromRefreshBeforeTheStorageRootIsReadAndFillsTheListWhenDone() async throws {
        let model = RNASeqPlanSheetFixtures.bulkModel()
        model.refreshSets(storageRoot: try storageRoot(sets: Self.both))
        XCTAssertTrue(
            model.availableSets.isEmpty,
            "the call returned with \(model.availableSets.map(\.id)) read, so the main actor did the reading")
        try await waitUntilCondition { model.availableSets.map(\.id) == Self.both }
    }

    func testTheQuantifyPaneReturnsFromRefreshBeforeTheStorageRootIsReadAndFillsTheListWhenDone() async throws {
        let model = RNASeqQuantDialogModel()
        model.refreshSets(storageRoot: try storageRoot(sets: Self.both))
        XCTAssertTrue(
            model.availableSets.isEmpty,
            "the call returned with \(model.availableSets.map(\.id)) read, so the main actor did the reading")
        try await waitUntilCondition { model.availableSets.map(\.id) == Self.both }
    }
}
