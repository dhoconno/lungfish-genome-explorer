// RNASeqPlanRefusalWordsTests.swift - The plan sheets name their own fields, not command-line flags, in a refusal (lane W11-4, RNASEQ-PLAN-REFUSAL-NAMES-FLAGS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The plan commands refuse in words that name flags (`--request-memory-mib`, `--barcode-list`, `--tenx-filter`) and, for a STAR
// index that no Linux run has built and adopted, the steps `rnaseq index-plan` and `rnaseq index-adopt`, which have no route in
// the app. The sheet shows the refusal with each flag as the field of the same name and with those steps marked as steps for
// the command line. A sentence that names `lungfish-cli` is a command line, so it keeps its flags. The Operations row and the
// CLI keep the command's own words, since a person at a terminal reads them there. Each refusal below is copied from the source
// named above it.

import SwiftUI
import ViewInspector
import XCTest
@testable import LungfishApp

@MainActor
final class RNASeqPlanRefusalWordsTests: XCTestCase {
    private static let marker = "This app has no step for lungfish-cli rnaseq index-plan or rnaseq index-adopt, so run them on the command line."

    /// What the sheet shows after `words`, checked against what the model holds.
    private func shown(_ words: String, model: RNASeqPlanSheetModel) throws -> String {
        model.finish(.refused(words))
        let failure = try XCTUnwrap(model.failure)
        let text = try RNASeqPlanSheet(model: model).inspect().find(viewWithAccessibilityIdentifier: "rnaseq-plan-failure").text().string()
        XCTAssertEqual(text, failure, "the sheet shows the words the model holds")
        return failure
    }

    // SoloPlanSubmit.swift:17-19, the three figures a 10x plan needs.
    func testTheRequestFiguresAreNamedByTheirFields() throws {
        let words = try shown(
            "LGE has no measured figures for STARsolo on GRCh38, which is the genome of the set ensembl-107, or on any genome. "
                + "Run one library on a small job, read STAR's own peak memory and the job's disk, and give --request-memory-mib, "
                + "--request-cpus, --request-disk-gib.",
            model: RNASeqPlanSheetFixtures.tenXModel())
        XCTAssertTrue(words.hasSuffix("and give Memory (MiB), CPUs a job asks for, Disk (GiB)."), words)
        XCTAssertFalse(words.contains("--request"), "no flag the sheet lacks: \(words)")
    }

    // SoloPlan+Barcodes.swift:59-63.
    func testTheBarcodeListIsNamedByItsField() throws {
        let words = try shown(
            "The tool image holds no barcode list 3M-february-2018.txt, which the preset tenx-3p-v3 reads, and LGE takes a list from "
                + "nowhere else. Give that whole list with --barcode-list, which LGE checks by SHA-256 and never copies.",
            model: RNASeqPlanSheetFixtures.tenXModel())
        XCTAssertTrue(words.contains("Give that whole list in Barcode list, which LGE checks by SHA-256 and never copies."), words)
        XCTAssertFalse(words.contains("--barcode-list"), words)
    }

    // RNASeqSoloPlanSubcommand+Write.swift:109-114, a set whose adopted indexes carry other 10x filters.
    func testTheTenXRefusalKeepsItsCommandLinesAndMarksThemAsSuchAndNamesTheFilterField() throws {
        let plan = "lungfish-cli rnaseq index-plan --set ensembl-107 --star 2.7.11b --tenx-filter mkgtf-3.0.0"
        let adopt = "lungfish-cli rnaseq index-adopt --tenx-filter mkgtf-3.0.0"
        let words = try shown(
            "The set ensembl-107 has no adopted STAR 2.7.11b index with the 10x filter list mkgtf-3.0.0 in this storage root, and a "
                + "plan never builds one. Plan it with \(plan), run that plan on the Linux machine, record the run with \(adopt), "
                + "then write the plan again. Its adopted STAR 2.7.11b indexes are star-gencode (--tenx-filter gencode-2020-A) and "
                + "star-bulk (no --tenx-filter), so to map on one of them, choose the 10x filter named beside it, or none for the one "
                + "with no 10x filter.",
            model: RNASeqPlanSheetFixtures.tenXModel())
        XCTAssertTrue(words.contains(plan) && words.contains(adopt), "a command line keeps every flag it needs: \(words)")
        XCTAssertTrue(words.contains("star-gencode (10x filter gencode-2020-A) and star-bulk (no 10x filter)"), words)
        // The CLI's closing clause fits the pop-up as it stands (lane X9-7, RNASEQ-SOLO-PLAN-10X-REFUSAL-CLI-WORDS).
        XCTAssertTrue(words.contains("so to map on one of them, choose the 10x filter named beside it, or none for the one with no 10x filter."), words)
        XCTAssertFalse(words.contains("option as written"), "the sheet has no option to give as written: \(words)")
        XCTAssertTrue(words.hasSuffix(" " + Self.marker), "the steps are marked as steps for the command line: \(words)")
    }

    // RNASeqSoloPlanSubcommand+Write.swift, a set whose adopted indexes all carry a 10x filter (X9-7 SF2): none of them is "with no 10x
    // filter", so the sentence does not offer one.
    func testTheTenXRefusalOfASetWithOnlyFilteredIndexesOffersNoUnfilteredOne() throws {
        let plan = "lungfish-cli rnaseq index-plan --set ensembl-107 --star 2.7.11b --tenx-filter mkgtf-3.0.0"
        let adopt = "lungfish-cli rnaseq index-adopt --tenx-filter mkgtf-3.0.0"
        let words = try shown(
            "The set ensembl-107 has no adopted STAR 2.7.11b index with the 10x filter list mkgtf-3.0.0 in this storage root, and a "
                + "plan never builds one. Plan it with \(plan), run that plan on the Linux machine, record the run with \(adopt), "
                + "then write the plan again. Its adopted STAR 2.7.11b indexes are star-gencode (--tenx-filter gencode-2020-A), "
                + "so to map on one of them, choose the 10x filter named beside it.",
            model: RNASeqPlanSheetFixtures.tenXModel())
        XCTAssertTrue(
            words.contains("star-gencode (10x filter gencode-2020-A), so to map on one of them, choose the 10x filter named beside it."),
            words)
        XCTAssertFalse(words.contains("or none"), words)
        XCTAssertTrue(words.hasSuffix(" " + Self.marker), "the steps are marked as steps for the command line: \(words)")
    }

    // ExecutorPlanStagedIndex.swift:26-27, a STAR chain of the bulk sheet.
    func testABulkStarChainRefusalMarksTheSameTwoSteps() throws {
        let words = try shown(
            "Build it on Linux with lungfish-cli rnaseq index-plan --set ensembl-107 --star 2.7.11b, run that plan, record the index "
                + "it left with lungfish-cli rnaseq index-adopt, then write this plan again.",
            model: RNASeqPlanSheetFixtures.bulkModel())
        XCTAssertTrue(words.hasPrefix("Build it on Linux with lungfish-cli rnaseq index-plan --set ensembl-107 --star 2.7.11b,"), words)
        XCTAssertTrue(words.hasSuffix(" " + Self.marker), words)
    }

    // STARIndexRecordStore.swift:96-98.
    func testAStorageRootFlagIsNamedAsTheStorageLocation() throws {
        let words = try shown(
            "To record the run, adopt with another --storage-root, or remove that file and adopt again.",
            model: RNASeqPlanSheetFixtures.tenXModel())
        XCTAssertEqual(words, "To record the run, adopt with another storage location, or remove that file and adopt again.")
    }

    func testAWordsRefusalThatNamesNoFlagAndNoStepIsShownAsItIs() throws {
        let words = "The job asks for 4 CPUs and its plan runs salmon with -p 8. Write the plan with the CPUs the job asks for."
        XCTAssertEqual(try shown(words, model: RNASeqPlanSheetFixtures.bulkModel()), words)
    }
}
