// RNASeqPlanReferenceSetTests.swift - The bulk plan sheet picks its reference set from the sets under the storage root (lane W11-4, RNASEQ-PLAN-REFERENCE-SET-TEXT-FIELD)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The reference set was a text field, so a typo came back as the command's refusal. The bulk sheet now lists the sets that the
// Quantify dialog lists (`RNASeqQuantReferenceSets.choices`) and says what to do when there is none. The 10x sheet keeps the
// text field, since the index of its set sits in the Linux staging folder and not under this Mac's storage root.

import SwiftUI
import ViewInspector
import XCTest
@testable import LungfishApp

@MainActor
final class RNASeqPlanReferenceSetTests: XCTestCase {
    func testTheBulkSheetPicksTheSetFromAPopUpAndTheTenXSheetKeepsTheTextField() throws {
        let bulk = try RNASeqPlanSheet(model: RNASeqPlanSheetFixtures.bulkModel()).inspect()
        XCTAssertNoThrow(try bulk.find(ViewType.Picker.self, where: { try $0.accessibilityIdentifier() == "rnaseq-plan-set" }), "bulk: a pop-up")
        XCTAssertThrowsError(try bulk.find(ViewType.TextField.self, where: { try $0.accessibilityIdentifier() == "rnaseq-plan-set" }), "bulk: no text field")
        let tenX = try RNASeqPlanSheet(model: RNASeqPlanSheetFixtures.tenXModel()).inspect()
        XCTAssertNoThrow(try tenX.find(ViewType.TextField.self, where: { try $0.accessibilityIdentifier() == "rnaseq-plan-set" }), "10x: the text field")
        XCTAssertThrowsError(try tenX.find(ViewType.Picker.self, where: { try $0.accessibilityIdentifier() == "rnaseq-plan-set" }), "10x: no pop-up")
    }

    /// A storage root with the sets `ids`, each a folder the way `RNASeqQuantReferenceSets.choices` reads one.
    private func storageRoot(sets ids: [String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("plan-sets-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("rnaseq-reference-sets", isDirectory: true)
        for id in ids {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("\(id).lungfishrefset", isDirectory: true), withIntermediateDirectories: true)
        }
        return root
    }

    /// `refreshSets` reads off the main actor, so each case awaits the read it started (lane X9-7, RNASEQ-PLAN-SHEET-MAIN-ACTOR-READS).
    func testTheBulkModelListsTheSetsUnderTheStorageRootAndSaysWhatToDoWhenThereIsNone() async throws {
        let model = RNASeqPlanSheetFixtures.bulkModel()
        model.refreshSets(storageRoot: try storageRoot(sets: ["set-b", "set-a"]))
        await model.setsRead?.value
        XCTAssertEqual(model.availableSets.map(\.id), ["set-a", "set-b"])
        XCTAssertEqual(model.setID, "", "a set the root does not hold is not kept")
        XCTAssertEqual(model.missingChoice, "Choose a reference set.")
        XCTAssertEqual(model.referenceSetHelp, "A reference set under the storage root.")
        model.setID = "set-b"
        model.refreshSets(storageRoot: try storageRoot(sets: ["set-b", "set-a"]))
        await model.setsRead?.value
        XCTAssertEqual(model.setID, "set-b", "a set the root holds stays chosen")
        model.refreshSets(storageRoot: try storageRoot(sets: ["only-set"]))
        await model.setsRead?.value
        XCTAssertEqual(model.setID, "only-set", "the one set is chosen, as the Quantify dialog does")
        let none = RNASeqPlanSheetModel(kind: .bulk, appHasFiles: true)
        none.refreshSets(storageRoot: try storageRoot(sets: []))
        await none.setsRead?.value
        XCTAssertTrue(none.availableSets.isEmpty)
        XCTAssertEqual(none.referenceSetHelp, "Download a reference set in Plugin Manager to count these reads.")
        XCTAssertEqual(none.referenceSetHelp, RNASeqQuantDefaults.noSetMessage)
    }
}
