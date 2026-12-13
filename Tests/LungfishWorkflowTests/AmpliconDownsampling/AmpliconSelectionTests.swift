// AmpliconSelectionTests.swift - Cap, quality floor, top-up, the unassigned rule and determinism (P-QA T1, T2, T4, T5)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishWorkflow

final class AmpliconSelectionTests: XCTestCase {

    /// A table of `qualities.count` single-read units named u0, u1 and so on, every read 100 bp unless given.
    private func table(qualities: [Float], lengths: [UInt32]? = nil, names: [String]? = nil) -> AmpliconUnitTable {
        let ids = names ?? qualities.indices.map { "u\($0)" }
        return AmpliconUnitTable(
            layout: .single,
            idHashes: ids.map { AmpliconUnitKey.idHash(of: $0) },
            lengths: lengths ?? Array(repeating: 100, count: qualities.count),
            meanQualities: qualities,
            inputIsGzip: false
        )
    }

    private func settings(cap: Int, seed: UInt64 = 1, minQ: Double? = 20, unassigned: AmpliconUnassignedPolicy = .cap,
                          minLength: Double? = nil, maxLength: Double? = nil,
                          wholeShare: Double = AmpliconDownsamplingDefaults.unassignedWholeShare) -> AmpliconSelectionSettings {
        AmpliconSelectionSettings(
            cap: cap, seed: seed, minMeanQuality: minQ, minLengthFraction: minLength, maxLengthFraction: maxLength,
            unassigned: unassigned, unassignedWholeShare: wholeShare
        )
    }

    // MARK: T1 cap

    func testAGroupOfExactlyTheCapKeepsAllAndOneMoreKeepsTheCap() {
        let atCap = table(qualities: Array(repeating: 30, count: 10))
        let all = AmpliconSelector.select(table: atCap, groupOfUnit: Array(repeating: 0, count: 10), groupCount: 1,
                                          settings: settings(cap: 10))
        XCTAssertEqual(all.groups[0].kept, 10)
        XCTAssertFalse(all.groups[0].isCapped)

        let overCap = table(qualities: Array(repeating: 30, count: 11))
        let capped = AmpliconSelector.select(table: overCap, groupOfUnit: Array(repeating: 0, count: 11), groupCount: 1,
                                             settings: settings(cap: 10))
        XCTAssertEqual(capped.groups[0].kept, 10)
        XCTAssertEqual(capped.kept.filter { $0 }.count, 10)
        XCTAssertTrue(capped.groups[0].isCapped)
    }

    func testAnUnderCapGroupKeepsItsLowQualityReads() {
        let under = table(qualities: [5, 5, 5, 40])
        let selection = AmpliconSelector.select(table: under, groupOfUnit: [0, 0, 0, 0], groupCount: 1,
                                                settings: settings(cap: 10))
        XCTAssertEqual(selection.kept, [true, true, true, true])
        XCTAssertEqual(selection.groups[0].droppedByQuality, 0)
    }

    // MARK: T2 floor

    func testTheQualityFloorDropsBelowTheThresholdAndKeepsItExactly() {
        // 6 units at Q19.99 and 6 at exactly Q20, cap 6: the floor drops the six below and keeps the six at the line.
        let qualities: [Float] = Array(repeating: 19.99, count: 6) + Array(repeating: 20, count: 6)
        let selection = AmpliconSelector.select(table: table(qualities: qualities), groupOfUnit: Array(repeating: 0, count: 12),
                                                groupCount: 1, settings: settings(cap: 6))
        XCTAssertEqual(Array(selection.kept[6...]), Array(repeating: true, count: 6))
        XCTAssertEqual(selection.groups[0].droppedByQuality, 6)
        XCTAssertEqual(selection.groups[0].toppedUp, 0)
    }

    func testTooFewAboveTheFloorAreToppedUpBestQualityFirst() {
        let qualities: [Float] = [30, 30, 12, 18, 5, 15]
        let selection = AmpliconSelector.select(table: table(qualities: qualities), groupOfUnit: Array(repeating: 0, count: 6),
                                                groupCount: 1, settings: settings(cap: 4))
        XCTAssertEqual(selection.kept, [true, true, false, true, false, true])
        XCTAssertEqual(selection.groups[0].toppedUp, 2)
        XCTAssertEqual(selection.groups[0].kept, 4)
    }

    func testTheLengthFloorCountsBothSidesWhenSet() {
        // Mean length 100: 80 sits exactly on 0.8 of the mean and stays, 79 is under it and goes.
        let lengths: [UInt32] = [79, 80, 121, 100, 100, 100, 100, 100, 100, 120]
        let selection = AmpliconSelector.select(
            table: table(qualities: Array(repeating: 30, count: 10), lengths: lengths),
            groupOfUnit: Array(repeating: 0, count: 10), groupCount: 1,
            settings: settings(cap: 8, minLength: 0.8, maxLength: 1.2)
        )
        XCTAssertFalse(selection.kept[0])
        XCTAssertTrue(selection.kept[1])
        XCTAssertFalse(selection.kept[2])
        XCTAssertTrue(selection.kept[9])
        XCTAssertEqual(selection.groups[0].droppedByLength, 2)
    }

    func testFloorNoneKeepsTheLowestKeys() {
        let selection = AmpliconSelector.select(table: table(qualities: [1, 1, 1, 1]), groupOfUnit: [0, 0, 0, 0], groupCount: 1,
                                                settings: settings(cap: 2, minQ: nil))
        XCTAssertEqual(selection.groups[0].droppedByQuality, 0)
        XCTAssertEqual(selection.kept.filter { $0 }.count, 2)
    }

    // MARK: T4 determinism

    func testShuffledUnitsKeepTheSameSetAndANewSeedChangesIt() {
        let names = (0..<200).map { "SRR42166022.\($0 + 1)" }
        let qualities = names.indices.map { Float(15 + ($0 % 20)) }
        let forward = table(qualities: qualities, names: names)
        var generator = FixedGenerator()
        let order = Array(names.indices.reversed().shuffled(using: &generator))
        let shuffled = table(qualities: order.map { qualities[$0] }, names: order.map { names[$0] })
        let groups = Array(repeating: Int32(0), count: 200)
        let first = AmpliconSelector.select(table: forward, groupOfUnit: groups, groupCount: 1, settings: settings(cap: 50))
        let second = AmpliconSelector.select(table: shuffled, groupOfUnit: groups, groupCount: 1, settings: settings(cap: 50))
        let keptFirst = Set(names.indices.filter { first.kept[$0] }.map { names[$0] })
        let keptSecond = Set(order.indices.filter { second.kept[$0] }.map { names[order[$0]] })
        XCTAssertEqual(keptFirst, keptSecond)

        let reseeded = AmpliconSelector.select(table: forward, groupOfUnit: groups, groupCount: 1,
                                               settings: settings(cap: 50, seed: 2))
        XCTAssertNotEqual(first.kept, reseeded.kept)
    }

    // MARK: T5 degenerate and the unassigned group

    func testEmptyInputSelectsNothing() {
        let selection = AmpliconSelector.select(table: table(qualities: []), groupOfUnit: [], groupCount: 0,
                                                settings: settings(cap: 50))
        XCTAssertEqual(selection.kept, [])
        XCTAssertEqual(selection.unassignedShare, 0)
    }

    func testUnassignedStaysWholeAtOnePercentOrLessAndIsCappedAbove() {
        // A whole share of 1% (the setting R-BIO-1 item 4 turned off): 2 of 200 units unassigned (1%) stay whole even
        // though 2 is over a cap of 1.
        var groups = Array(repeating: Int32(0), count: 198) + [-1, -1]
        let small = AmpliconSelector.select(table: table(qualities: Array(repeating: 30, count: 200)), groupOfUnit: groups,
                                            groupCount: 1, settings: settings(cap: 1, wholeShare: 0.01))
        XCTAssertTrue(small.unassignedKeptWhole)
        XCTAssertEqual(small.unassigned.kept, 2)
        XCTAssertEqual(small.unassignedShare, 0.01, accuracy: 1e-12)
        // At the default (off), the same 1% is capped as one amplicon.
        let capped = AmpliconSelector.select(table: table(qualities: Array(repeating: 30, count: 200)), groupOfUnit: groups,
                                             groupCount: 1, settings: settings(cap: 1))
        XCTAssertFalse(capped.unassignedKeptWhole)
        XCTAssertEqual(capped.unassigned.kept, 1)

        // 10 of 100 unassigned with a cap of 4: over 1%, so it is capped like any group.
        groups = Array(repeating: Int32(0), count: 90) + Array(repeating: -1, count: 10)
        let large = AmpliconSelector.select(table: table(qualities: Array(repeating: 30, count: 100)), groupOfUnit: groups,
                                            groupCount: 1, settings: settings(cap: 4))
        XCTAssertFalse(large.unassignedKeptWhole)
        XCTAssertEqual(large.unassigned.kept, 4)
    }

    func testUnassignedKeepAndDropPolicies() {
        let groups = Array(repeating: Int32(0), count: 50) + Array(repeating: -1, count: 50)
        let units = table(qualities: Array(repeating: 30, count: 100))
        let keep = AmpliconSelector.select(table: units, groupOfUnit: groups, groupCount: 1,
                                           settings: settings(cap: 5, unassigned: .keep))
        XCTAssertEqual(keep.unassigned.kept, 50)
        let drop = AmpliconSelector.select(table: units, groupOfUnit: groups, groupCount: 1,
                                           settings: settings(cap: 5, unassigned: .drop))
        XCTAssertEqual(drop.unassigned.kept, 0)
        XCTAssertEqual(drop.groups[0].kept, 5)
    }

    func testAllUnassignedIsOneGroup() {
        let selection = AmpliconSelector.select(table: table(qualities: Array(repeating: 30, count: 30)),
                                                groupOfUnit: Array(repeating: -1, count: 30), groupCount: 0,
                                                settings: settings(cap: 10))
        XCTAssertEqual(selection.groups.count, 0)
        XCTAssertEqual(selection.unassigned.unitsIn, 30)
        XCTAssertEqual(selection.unassigned.kept, 10)
    }
}

/// A fixed generator, so the shuffle is the same on every run.
struct FixedGenerator: RandomNumberGenerator {
    private var state: UInt64 = 42
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state
    }
}
