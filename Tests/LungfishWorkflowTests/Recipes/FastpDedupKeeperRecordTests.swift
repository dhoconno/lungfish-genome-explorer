// FastpDedupKeeperRecordTests.swift - a fused fastp step's record says which copy of a duplicate `--dedup` keeps
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero wave 2, lane X6-8, row FASTP-DEDUP-KEEPER (ruling BIO-PROBES-E item 11). fastp `--dedup` keeps the first
// copy of each duplicate in the order it reads the pairs, so the reads that survive move with that order (84,590 or
// 84,592 reads across four orders of SRR36291587). Each set is a valid dedup, and the record has to say which copy is
// kept. The engine reads the pairs in the order they were stored in, since the staging of lane FASTQ-TRIM-RECIPE was not
// taken (ruling ARCH-BIO-RECIPE-TRIM item 11). The words ride on the dedup component of a fused step. No argument, step
// name or read moves.

import XCTest
import LungfishIO
@testable import LungfishWorkflow

final class FastpDedupKeeperRecordTests: XCTestCase {

    /// The words the record adds to the dedup component, as the row gives them. Other tests that pin a fused dedup
    /// component's name read them here.
    static let keeperWords = "keeps the first copy of each duplicate in the order fastp reads the pairs, "
        + "which is the order the reads were stored in"

    private func fusedStep(
        _ steps: [RecipeStep]
    ) throws -> (args: [String], label: String, components: [RecipeLogicalComponent]) {
        let recipe = Recipe(
            formatVersion: 1, id: "keeper-recipe", name: "Keeper Recipe", platforms: [.illumina],
            requiredInput: .paired, steps: steps
        )
        let plan = try RecipeEngine().plan(recipe: recipe, inputFormat: .pairedR1R2)
        guard case .fusedFastp(let args, _, let label, let components) = try XCTUnwrap(plan.first) else {
            XCTFail("Expected a fused fastp plan, got \(plan)")
            throw CancellationError()
        }
        return (args, label, components)
    }

    /// Red at the base, where the dedup component is named by its label alone and the record names no copy.
    func testFusedDedupComponentSaysWhichCopyIsKept() throws {
        let step = try fusedStep([
            RecipeStep(type: "fastp-dedup", label: "Remove duplicate reads"),
            RecipeStep(type: "fastp-trim", label: "Adapter + quality trim"),
        ])

        XCTAssertEqual(step.components.map(\.typeID), ["fastp-dedup", "fastp-trim"])
        XCTAssertEqual(
            step.components.first?.displayName,
            "Remove duplicate reads (\(Self.keeperWords))"
        )
        XCTAssertEqual(
            step.components.last?.displayName, "Adapter + quality trim",
            "only the dedup component says which copy is kept"
        )
    }

    /// A step the recipe leaves unlabelled keeps its default name, and the words follow it.
    func testUnlabelledFusedDedupNamesTheCopyAfterItsDefaultName() throws {
        let step = try fusedStep([RecipeStep(type: "fastp-dedup"), RecipeStep(type: "fastp-trim")])

        XCTAssertEqual(
            step.components.first?.displayName,
            "PCR Duplicate Removal (\(Self.keeperWords))"
        )
        XCTAssertEqual(step.components.last?.displayName, "Adapter + Quality Trim")
    }

    /// The words are in the record only. The fused step keeps its name and its flags, so no recorded step title, plan
    /// digest or fastp argument moves.
    func testTheWordsMoveNeitherTheStepNameNorTheFlags() throws {
        let step = try fusedStep([
            RecipeStep(type: "fastp-dedup", label: "Remove duplicate reads"),
            RecipeStep(type: "fastp-trim", label: "Adapter + quality trim"),
        ])

        XCTAssertEqual(step.label, "Remove duplicate reads + Adapter + quality trim")
        XCTAssertEqual(Array(step.args.prefix(3)), ["--dedup", "--dup_calc_accuracy", "3"])
        XCTAssertFalse(step.args.contains { $0.contains("keeps") }, "no flag carries the words: \(step.args)")
    }
}
