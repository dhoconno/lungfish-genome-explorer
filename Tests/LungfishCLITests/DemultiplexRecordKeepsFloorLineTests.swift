// DemultiplexRecordKeepsFloorLineTests.swift - A demultiplexing run's record keeps the floor's line the run printed
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W13-4 row 1 (DEMUX-FLOOR-DECOY-MAX, folds DECOYWORDS-NO-MARK-AFTER-RUN, ruling BIO-a:41). The line was
// made only at the run, so a result reopened, moved, copied or exported said nothing of a barcode not in the pool. The
// record's `chanceFloor` block now keeps the line, and the Inspector shows it under Warnings
// (`ProvenanceInspectorRecordOnReopenTests`).

import XCTest
@testable import LungfishWorkflow
@testable import LungfishCLI

final class DemultiplexRecordKeepsFloorLineTests: XCTestCase {
    /// BIO's measured false sample (ruling BIO-DECOY-MAX-STABLE section 1), one barcode over its ceiling, measured on `null`.
    private func outcome(null: DemultiplexChanceFloor.Null) -> DemultiplexChanceFloor.Outcome {
        DemultiplexChanceFloor.Outcome(
            readsSearched: 85_199, chanceTrials: 84_882,
            barcodes: [DemultiplexChanceFloor.BarcodeCount(barcodeID: "CAACTGCAACAT", readCount: 317, chanceCeiling: 45)],
            null: null, margin: 86.92, compositionReads: 84_882
        )
    }

    /// Each null's block keeps, under `summaryLine`, the floor's line the summary printed last: the limit of the floor for
    /// a kit the floor judges, and the unchecked-kit line for a kit it could not.
    func testTheRecordKeepsTheFloorLineTheSummaryPrinted() throws {
        for null in [DemultiplexChanceFloor.Null.startComposition, .randomBases, .saturatedKit] {
            let floor = outcome(null: null)
            let printed = try XCTUnwrap(
                FastqDemultiplexSubcommand.chanceSummaryLines(engine: .cutadapt, readCounts: [317, 0], chanceFloor: floor).last,
                null.rawValue
            )
            guard case .dictionary(let block) = FastqDemultiplexSubcommand.chanceFloorParameter(
                floor, optIn: null == .saturatedKit
            ) else {
                return XCTFail("the chanceFloor parameter is a block, \(null.rawValue)")
            }
            XCTAssertEqual(block["summaryLine"], .string(printed), null.rawValue)
        }
    }

    /// The other keys of the block stay as they were, so every reader of the block reads what it read.
    func testTheBlockKeepsItsOtherKeys() throws {
        guard case .dictionary(let block) = FastqDemultiplexSubcommand.chanceFloorParameter(
            outcome(null: .startComposition), optIn: false
        ) else {
            return XCTFail("the chanceFloor parameter is a block")
        }
        XCTAssertEqual(
            Set(block.keys),
            ["kitTail", "chanceTrials", "null", "margin", "compositionReads", "barcodesWithinChance", "optIn", "summaryLine"]
        )
        XCTAssertEqual(block["null"], .string("start-composition"))
        XCTAssertEqual(block["barcodesWithinChance"], .dictionary([:]))
    }
}
