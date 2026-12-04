// ProvenanceStepStorageRecipeStepsTests.swift - What the Provenance tab says of a fused recipe step's parts
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishApp
import LungfishWorkflow

/// RECIPE-COMPONENTS-NOT-IN-INSPECTOR (backlog zero W3D-6, ruling W3-UX-B.md:18). A recipe that fuses its dedup and
/// trim into one fastp step keeps each part's name in `resolvedOptions["recipeLogicalComponents"]`, and the dedup's
/// name carries the copy fastp keeps (`FastpDedupStep.keeperWords`). No Inspector line read that key, so the words were
/// in the record and nowhere on screen. The step's disclosure now has a Recipe steps line.
final class ProvenanceStepStorageRecipeStepsTests: XCTestCase {
    private static let dedupName = "Remove duplicate reads (\(FastpDedupStep.keeperWords))"

    /// The saved shape of `FASTQBatchImporter.recipeResolvedOptions(for:)`, as in
    /// `Tests/Fixtures/provenance-adopted-run/Imports/SRR24403534.lungfishfastq/.lungfish-provenance.json`.
    private static func components(_ names: [(typeID: String, displayName: String)]) -> [String: ParameterValue] {
        ["recipeLogicalComponents": .array(names.map {
            .dictionary(["typeID": .string($0.typeID), "displayName": .string($0.displayName)])
        })]
    }

    private static func display(_ options: [String: ParameterValue]) -> ProvenanceStepStorageDisplay? {
        ProvenanceStepStorageDisplay(toolName: "fastp", toolVersion: "1.3.6", options: options, argv: [], chosenLevel: nil)
    }

    /// The line, found by its label so that a build without it fails here and not at compile time.
    private func recipeStepsLine() throws -> ProvenanceStepStorageDisplay.Line {
        try XCTUnwrap(
            ProvenanceStepStorageDisplay.Line.allCases.first { $0.label == "Recipe steps" },
            "the step disclosure has a Recipe steps line"
        )
    }

    /// The case of the row. A fused dedup and trim step names both parts, in the record's order, and the dedup's part
    /// says which copy fastp keeps. Today the init returns nil, since the record holds no storage field.
    func testFusedDedupAndTrimStepShowsItsRecipeStepsWithTheKeeperWords() throws {
        let line = try recipeStepsLine()
        XCTAssertEqual(line.identifier, "provenance-step-recipe-steps")
        let options = Self.components([("fastp-dedup", Self.dedupName), ("fastp-trim", "Adapter + quality trim")])

        let text = try XCTUnwrap(Self.display(options)?.text(of: line), "a fused step's disclosure shows its parts")

        XCTAssertTrue(text.contains("keeps the first copy"), text)
        XCTAssertEqual(text, Self.dedupName + "; Adapter + quality trim")
    }

    /// An older record, written before the dedup's name carried the keeper words, shows the names alone.
    func testOlderRecordWithoutKeeperWordsShowsTheNamesAlone() throws {
        let line = try recipeStepsLine()
        let options = Self.components([("fastp-dedup", "Remove duplicate reads"), ("fastp-trim", "Adapter + quality trim")])

        XCTAssertEqual(Self.display(options)?.text(of: line), "Remove duplicate reads; Adapter + quality trim")
    }

    /// A step with one part is not fused, so its own name says it all and no line shows.
    func testStepWithOnePartAddsNoLine() throws {
        _ = try recipeStepsLine()
        XCTAssertNil(Self.display(Self.components([("fastp-trim", "Adapter + quality trim")])))
        XCTAssertNil(Self.display([:]))
    }
}
