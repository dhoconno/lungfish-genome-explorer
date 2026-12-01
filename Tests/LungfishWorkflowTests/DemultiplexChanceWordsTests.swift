// DemultiplexChanceWordsTests.swift - The limit line of the chance floor
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Stable job lane DECOYWORDS, DEMUX-FLOOR-DECOY-MAX (ruling BIO-DECOY-MAX-STABLE, words set by UX in STB-R2-UX section D).
// A barcode that is not in the pool can still pass the chance floor and become a sample file with reads, in about one
// run in 1,000 for each such barcode. The app says so in words, and these tests pin the words byte for byte.

import XCTest
import LungfishWorkflow

final class DemultiplexChanceWordsTests: XCTestCase {
    /// A run that published no sample file has nothing to say about a barcode that is not in the pool.
    func testNotInPoolLimitIsNilWhenNoBarcodePassed() {
        XCTAssertNil(DemultiplexChanceWords.notInPoolLimit(publishedBarcodes: 0))
    }

    /// The line is the same for one published barcode and for several, and it keeps BIO's figure and the amplicon clause.
    func testNotInPoolLimitIsTheWholeLineWhenABarcodePassed() {
        let line = "A barcode that is not in your pool can still pass as a sample. For each such barcode this happens in "
            + "about one run in 1,000, and more often in amplicon files. Check samples with few reads against your "
            + "sample sheet."
        XCTAssertEqual(DemultiplexChanceWords.notInPoolLimit(publishedBarcodes: 1), line)
        XCTAssertEqual(DemultiplexChanceWords.notInPoolLimit(publishedBarcodes: 12), line)
    }

    // MARK: - A record that kept no line (DEMUX-DECOY-LINE-OLDER-RECORDS, lane X5-2)

    /// The `chanceFloor` block of builds 2026.11.7 to 2026.11.24, which holds the floor's measures and no `summaryLine`.
    private func olderRecord(null: String?) -> [String: ParameterValue] {
        var floor: [String: ParameterValue] = [
            "kitTail": .number(1e-6), "chanceTrials": .integer(84_882), "margin": .number(86.92),
            "compositionReads": .integer(84_882), "barcodesWithinChance": .dictionary([:]), "optIn": .boolean(false),
        ]
        if let null { floor["null"] = .string(null) }
        return ["engine": .string("cutadapt"), "chanceFloor": .dictionary(floor)]
    }

    /// A block holds a floor only for a run that published a sample the floor passed, so an older record says the limit of
    /// the floor, the line its run printed, in the words of its null: the unchecked-kit line for a kit the floor could not
    /// judge and the limit line for every other. A block with no null reads as the floor reads it, as random bases.
    func testARecordWithTheBlockAndNoKeptLineGivesTheLimitItsRunPrinted() {
        let limit = DemultiplexChanceWords.notInPoolLimit(publishedBarcodes: 1)
        XCTAssertNotNil(limit)
        XCTAssertEqual(DemultiplexChanceWords.recordedLine(in: olderRecord(null: "start-composition")), limit)
        XCTAssertEqual(DemultiplexChanceWords.recordedLine(in: olderRecord(null: "random-bases")), limit)
        XCTAssertEqual(DemultiplexChanceWords.recordedLine(in: olderRecord(null: nil)), limit)
        XCTAssertEqual(DemultiplexChanceWords.recordedLine(in: olderRecord(null: "saturated-kit")), DemultiplexChanceWords.uncheckedKitLine)
    }

    /// A record that kept its line keeps the words its run printed, and a record with no block has no line to give.
    func testARecordThatKeptALineKeepsItAndOneWithNoBlockGivesNone() {
        var kept = olderRecord(null: "start-composition")
        guard case .dictionary(var floor)? = kept["chanceFloor"] else { return XCTFail("the block is a dictionary") }
        floor[DemultiplexChanceWords.recordedLineKey] = .string("The line the run printed.")
        kept["chanceFloor"] = .dictionary(floor)
        XCTAssertEqual(DemultiplexChanceWords.recordedLine(in: kept), "The line the run printed.")
        XCTAssertNil(DemultiplexChanceWords.recordedLine(in: ["engine": .string("exact-bare")]))
    }
}
