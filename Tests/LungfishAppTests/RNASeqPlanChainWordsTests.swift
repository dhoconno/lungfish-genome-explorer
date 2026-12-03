// RNASeqPlanChainWordsTests.swift - The Chain pop-up of the bulk plan sheet says what each chain counts and which index it needs (lane W4-1, RNASEQ-PLAN-CHAIN-WORDS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The pop-up listed six raw ids. The command's help says what each counts and which salmon or STAR index it pins, so the
// sheet shows the chosen chain's words under the pop-up, in the app's terms and with no command to run.

import SwiftUI
import ViewInspector
import XCTest
@testable import LungfishApp

@MainActor
final class RNASeqPlanChainWordsTests: XCTestCase {
    /// The index each chain pins and the tool or option its caption names, from the help of `rnaseq quant --chain`.
    private static let facts: [String: (index: String, counts: String)] = [
        "salmon": ("salmon index", "salmon"),
        "star-salmon": ("STAR 2.7.11b index", "salmon"),
        "star-salmon-errormodel": ("STAR 2.7.11b index", "--errorModel"),
        "star-2.7.11b-genecounts": ("STAR 2.7.11b index", "GeneCounts"),
        "star-2.7.3a-genecounts": ("STAR 2.7.3a index", "GeneCounts"),
        "star-2.7.11b-featurecounts": ("STAR 2.7.11b index", "featureCounts"),
    ]

    private func caption(of chain: String) throws -> String {
        let model = RNASeqPlanSheetFixtures.bulkModel()
        model.chain = chain == "salmon" ? nil : chain
        return try RNASeqPlanSheet(model: model).inspect()
            .find(viewWithAccessibilityIdentifier: "rnaseq-plan-chain-words").text().string()
    }

    func testEveryChainSaysWhatItCountsAndWhichIndexItNeeds() throws {
        XCTAssertEqual(Set(RNASeqPlanSheetModel.chains), Set(Self.facts.keys), "a new chain needs its words here")
        var captions: [String] = []
        for chain in RNASeqPlanSheetModel.chains {
            let words = try caption(of: chain)
            let fact = try XCTUnwrap(Self.facts[chain], chain)
            XCTAssertTrue(words.contains(fact.index), "\(chain) names its index: \(words)")
            XCTAssertTrue(words.contains(fact.counts), "\(chain) names what it counts with: \(words)")
            // The app has a route to the salmon index and none to a STAR index, so only a STAR caption names the two command
            // line steps (`RNASeqPlanCaptionRouteTests`, lane X9-7).
            if chain == "salmon" { XCTAssertFalse(words.contains("lungfish-cli"), "\(chain) sends no one to a terminal: \(words)") }
            captions.append(words)
        }
        XCTAssertEqual(Set(captions).count, captions.count, "each chain has words of its own")
    }

    func testTheTenXSheetHasNoChainWords() throws {
        let inspected = try RNASeqPlanSheet(model: RNASeqPlanSheetFixtures.tenXModel()).inspect()
        XCTAssertNoThrow(try inspected.find(viewWithAccessibilityIdentifier: "rnaseq-plan-preset-words"), "the 10x sheet shows its preset words")
        XCTAssertThrowsError(try inspected.find(viewWithAccessibilityIdentifier: "rnaseq-plan-chain-words"), "a 10x plan has no chain")
    }
}
