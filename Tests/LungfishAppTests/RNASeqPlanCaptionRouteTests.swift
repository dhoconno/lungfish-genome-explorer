// RNASeqPlanCaptionRouteTests.swift - The captions of the plan sheets name the route an app user has (lane X9-7, RNASEQ-PLAN-SHEET-CAPTIONS-NO-ROUTE)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The Chain captions said that an index is needed and not how to get it, and the introns caption sent a person to read files
// from a folder. The salmon index comes from a reference set that Plugin Manager downloaded. The app has no step that plans or
// records a STAR index, and no step that reads `Solo.out/GeneFull_Ex50pAS` (`SingleCellFolderReader` reads
// `Solo.out/Gene/filtered`), so those captions say so and name the one route that exists.

import SwiftUI
import ViewInspector
import XCTest
@testable import LungfishApp

@MainActor
final class RNASeqPlanCaptionRouteTests: XCTestCase {
    /// The STAR chains and the version of the index each pins, from the help of `rnaseq quant --chain`.
    private static let starChains = [
        ("star-salmon", "2.7.11b"), ("star-salmon-errormodel", "2.7.11b"), ("star-2.7.11b-genecounts", "2.7.11b"),
        ("star-2.7.3a-genecounts", "2.7.3a"), ("star-2.7.11b-featurecounts", "2.7.11b"),
    ]

    private func chainCaption(_ chain: String) throws -> String {
        let model = RNASeqPlanSheetFixtures.bulkModel()
        model.chain = chain == "salmon" ? nil : chain
        return try RNASeqPlanSheet(model: model).inspect()
            .find(viewWithAccessibilityIdentifier: "rnaseq-plan-chain-words").text().string()
    }

    func testTheSalmonCaptionSaysWhereTheIndexComesFromAndSendsNoOneToATerminal() throws {
        let words = try chainCaption("salmon")
        XCTAssertTrue(words.contains("Plugin Manager"), "the salmon index comes from a set downloaded there: \(words)")
        XCTAssertFalse(words.contains("lungfish-cli"), "an app user is not sent to a terminal for it: \(words)")
    }

    func testEachStarCaptionSaysHowToGetItsIndexAndThatTheAppHasNoStepForIt() throws {
        XCTAssertEqual(
            Set(Self.starChains.map { $0.0 }), Set(RNASeqPlanSheetModel.chains.dropFirst()), "a new STAR chain needs its version here")
        for (chain, version) in Self.starChains {
            let words = try chainCaption(chain)
            XCTAssertTrue(words.contains("This app has no step"), "\(chain) says the app has no step for the index: \(words)")
            XCTAssertTrue(words.contains("rnaseq index-plan --star \(version)"), "\(chain) names the plan of its index: \(words)")
            XCTAssertTrue(words.contains("rnaseq index-adopt"), "\(chain) names the record of its index: \(words)")
        }
    }

    func testTheIntronsCaptionSaysNoStepReadsGeneFullAndNamesTheCardThatKeepsTheExonMatrix() throws {
        let model = RNASeqPlanSheetFixtures.tenXModel()
        model.preset = .threePrimeV3Introns
        let words = try RNASeqPlanSheet(model: model).inspect()
            .find(viewWithAccessibilityIdentifier: "rnaseq-plan-preset-words").text().string()
        XCTAssertFalse(words.contains("Read its Solo.out/GeneFull_Ex50pAS files"), "no step for a person to take: \(words)")
        XCTAssertTrue(
            words.contains("no step that reads the Solo.out/GeneFull_Ex50pAS"), "it says the app does not read that matrix: \(words)")
        XCTAssertTrue(words.contains("Existing Single-cell Counts"), "it names the card that keeps the exon matrix: \(words)")
        XCTAssertTrue(words.contains("<result folder>/solo"), "it names the folder to choose: \(words)")
    }
}
