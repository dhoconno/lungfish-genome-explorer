// RNASeqSoloIntrosWordsTests.swift - The 10x plan sheet names the Import Center's card and no terminal after the introns preset (lane W4-1, RNASEQ-SOLO-INTROS-ADOPT-NAMES-CLI)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The words under the introns preset were the CLI's sentence, which sends a person to `lungfish-cli import rnaseq`. The
// Import Center's single-cell card takes the same `<result folder>/solo`, so the sheet names that card in its own words. The
// CLI keeps its sentence, since a terminal user reads it there.

import SwiftUI
import ViewInspector
import XCTest
@testable import LungfishApp
import LungfishWorkflow

@MainActor
final class RNASeqSoloIntrosWordsTests: XCTestCase {
    private func card() throws -> ImportCardInfo {
        try XCTUnwrap(ImportCenterViewModel().allCards.first { $0.id == "rnaseq-single-cell" }, "the single-cell card")
    }

    func testTheIntronsWordsNameTheImportCenterCardAndNoTerminal() throws {
        let words = RNASeqPlanWords.introsAdopt
        let title = try card().title
        XCTAssertTrue(words.contains(title), "the sentence names the card \"\(title)\": \(words)")
        XCTAssertTrue(words.contains("<result folder>/solo"), "the sentence names the folder to choose: \(words)")
        XCTAssertFalse(words.contains("lungfish-cli"), "an app user is not sent to a terminal: \(words)")
        XCTAssertFalse(words.contains("--adopt"), "an app user is not shown a command option: \(words)")
    }

    func testTheSheetShowsThoseWordsUnderTheIntronsPresetOnly() throws {
        let model = RNASeqPlanSheetFixtures.tenXModel()
        model.preset = .threePrimeV3Introns
        let shown = try RNASeqPlanSheet(model: model).inspect()
            .find(viewWithAccessibilityIdentifier: "rnaseq-plan-preset-words").text().string()
        XCTAssertTrue(shown.contains(RNASeqPlanWords.introsAdopt), shown)
        XCTAssertTrue(shown.contains(try card().title), shown)
        model.preset = .threePrimeV3
        let plain = try RNASeqPlanSheet(model: model).inspect()
            .find(viewWithAccessibilityIdentifier: "rnaseq-plan-preset-words").text().string()
        XCTAssertFalse(plain.contains(RNASeqPlanWords.introsAdopt), "only the introns preset sends the person to the card: \(plain)")
    }
}
