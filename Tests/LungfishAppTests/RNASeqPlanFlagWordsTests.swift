// RNASeqPlanFlagWordsTests.swift - A plan refusal names the sheet's own fields for each flag the sheet sets (lane X9-7, RNASEQ-PLAN-SHEET-UNMAPPED-FLAGS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// `RNASeqPlanRefusalWordsTests` holds the flags of the request figures, the barcode list, the 10x filter and the storage root.
// The sheet also sets the chain, the staging folder, the executor manifest, the image and its tool manifest, the staged reads
// list and the sample sheet, and a refusal of the command can name each as the flag it takes. The sheet has no field for the
// k-mer length or the decoys, so a refusal that names them gets words and no flag. Each refusal below is copied from the
// source named above it.

import SwiftUI
import ViewInspector
import XCTest
@testable import LungfishApp

@MainActor
final class RNASeqPlanFlagWordsTests: XCTestCase {
    /// What the sheet shows after `words`, checked against what the model holds.
    private func shown(_ words: String) throws -> String {
        let model = RNASeqPlanSheetFixtures.bulkModel()
        model.finish(.refused(words))
        let failure = try XCTUnwrap(model.failure)
        let text = try RNASeqPlanSheet(model: model).inspect().find(viewWithAccessibilityIdentifier: "rnaseq-plan-failure").text().string()
        XCTAssertEqual(text, failure, "the sheet shows the words the model holds")
        return failure
    }

    private struct Refusal {
        let flags: [String]
        let source: String
        let command: String
        let sheet: String
    }

    private static let refusals: [Refusal] = [
        Refusal(
            flags: ["--chain"], source: "RNASeqQuantSubcommand+PlanFolder.swift:98",
            command: "The sample sheet's kit column picks the UMI branch, whose steps the kit's preset fixes, so leave out --chain.",
            sheet: "The sample sheet's kit column picks the UMI branch, whose steps the kit's preset fixes, so choose salmon (the default) in Chain."),
        Refusal(
            flags: ["--chain"], source: "STARPlan+Salmon.swift:45",
            command: "The STAR then salmon route, --chain star-salmon and star-salmon-errormodel, was measured on read pairs only.",
            sheet: "The STAR then salmon route, Chain star-salmon and star-salmon-errormodel, was measured on read pairs only."),
        Refusal(
            flags: ["--k", "--decoys"], source: "RNASeqQuantSubcommand+PlanFolder.swift:101",
            command: "The sample sheet's kit column picks the UMI branch, whose steps the kit's preset fixes on a STAR index, and --k and "
                + "--decoys pick a salmon index, so leave out --k and --decoys.",
            sheet: "The sample sheet's kit column picks the UMI branch, whose steps the kit's preset fixes on a STAR index, and the "
                + "k-mer length and the decoys pick a salmon index, so leave out the k-mer length and the decoys."),
        Refusal(
            flags: ["--staging-folder"], source: "RNASeqSoloPlanSubcommand+Write.swift:21",
            command: "--staging-folder must be an absolute path.",
            sheet: "Staging folder must be an absolute path."),
        Refusal(
            flags: ["--executor-manifest"], source: "RNASeqSoloPlanSubcommand+Write.swift:178",
            command: "The file /data/manifest.json given to --executor-manifest is not a manifest.json, so name the manifest.json beside "
                + "the executor you built.",
            sheet: "The file /data/manifest.json given to Executor manifest is not a manifest.json, so name the manifest.json beside "
                + "the executor you built."),
        Refusal(
            flags: ["--image"], source: "RNASeqSoloPlanSubcommand+Write.swift:184",
            command: "The file /data/image.json given to --image is not an image.json, so name the image.json written when the image was built.",
            sheet: "The file /data/image.json given to Image is not an image.json, so name the image.json written when the image was built."),
        // `--image` starts `--image-tool-manifest`, so the one must not turn the other into "Image-tool-manifest".
        Refusal(
            flags: ["--image-tool-manifest"], source: "RNASeqSoloPlanSubcommand+Write.swift:181",
            command: "The file /data/tools.json given to --image-tool-manifest is not a tool manifest, so name the tool manifest that image.json pins.",
            sheet: "The file /data/tools.json given to Image tool manifest is not a tool manifest, so name the tool manifest that image.json pins."),
        Refusal(
            flags: ["--staged-reads", "--samplesheet"], source: "RNASeqQuantSubcommand+Plan.swift:146",
            command: "Reads in the staging folder take --staged-reads with --samplesheet and no bundles, and bundles take neither.",
            sheet: "Reads in the staging folder take Staged reads list with Sample sheet and no bundles, and bundles take neither."),
    ]

    func testEachFlagTheSheetSetsIsNamedByItsFieldAndNoFlagIsLeftInARefusal() throws {
        for refusal in Self.refusals {
            let words = try shown(refusal.command)
            XCTAssertEqual(words, refusal.sheet, "\(refusal.flags) in \(refusal.source)")
            XCTAssertFalse(words.contains("--"), "no flag is left from \(refusal.source): \(words)")
        }
    }

    /// The row names seven flags, so the refusals above must name each of them.
    func testTheRefusalsNameEachOfTheSevenFlagsOfTheRow() {
        let named = Set(Self.refusals.flatMap(\.flags))
        let row = ["--chain", "--k", "--decoys", "--staging-folder", "--executor-manifest", "--image", "--samplesheet"]
        XCTAssertTrue(named.isSuperset(of: row), "missing: \(Set(row).subtracting(named).sorted())")
    }

    /// A sentence that names `lungfish-cli` is a command line, so it keeps every flag it needs (`RNASeqPlanRefusalWordsTests`),
    /// the new flags among them.
    func testACommandLineKeepsTheNewFlagsToo() throws {
        let line = "Run lungfish-cli rnaseq quant --chain star-salmon --k 31 --staging-folder /staging --samplesheet s.csv again."
        XCTAssertEqual(try shown(line), line)
    }
}
