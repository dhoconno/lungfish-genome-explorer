// DemultiplexChanceMemoTests.swift - Each side's chance on random bases is worked out once, and no verdict moves
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// QA-DEMUX-CHANCE-MEMO (S3, ux-text/rulings/QA-DEMUX-CHANCE.md:86-94). Preflight sums a kit's chance share several times
// a run before the first word, and each sum ran a regular-expression replace and a dynamic program for every side of
// every line, though the distance lines of a pair repeat its two sides. Each side's number with no start composition is
// now kept, keyed by its text, the error rate and the indel rule, so a second sum works nothing out. The verdicts are
// pinned bit for bit to the numbers of the base, f6f53ea1f, printed by this file's probe there (lane W12-6).
//
// The ruling timed the built-in TruSeq HT kit at 8/8, 15,552 lines. The line cap now refuses that run before any sum
// (`DemultiplexingPipeline+SearchLines.swift`, 6,000 lines), so the pins take TruSeq HT at 5/4, 5,760 lines, the most
// the cap lets through for its 96 pairs.

import Foundation
import Synchronization
import XCTest
import LungfishIO
@testable import LungfishWorkflow

final class DemultiplexChanceMemoTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("demux-chance-memo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// The cutadapt lines of the built-in TruSeq HT kit at Both Ends with a 5' Distance of 5 and a 3' Distance of 4, as
    /// preflight reads them from the adapter file the route writes.
    private func truSeqLines(errorRate: Double) async throws -> [String: [String]] {
        let input = folder.appendingPathComponent("reads.fastq")
        try "@r1\nACGTACGTACGT\n+\nIIIIIIIIIIII\n".write(to: input, atomically: true, encoding: .utf8)
        let config = DemultiplexConfig(
            inputURL: input, barcodeKit: BarcodeKitRegistry.truseqHTDual, outputDirectory: folder,
            barcodeLocation: .bothEnds, errorRate: errorRate, maxDistanceFrom5Prime: 5, maxDistanceFrom3Prime: 4,
            engine: .cutadapt
        )
        let work = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let pipeline = DemultiplexingPipeline()
        let adapters = try await pipeline.createAdapterConfiguration(for: config, workDirectory: work)
        return try pipeline.chancePatterns(in: adapters.adapterFASTA)
    }

    /// One number for a list in order, by its bits (FNV-1a over each value).
    private func fold(_ values: [UInt64]) -> UInt64 {
        values.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ $1) &* 0x0000_0100_0000_01B3 }
    }

    private var sidesWorkedOut: Int { DemultiplexChanceFloor.uniformSideChances.withLock { $0.workedOut } }

    /// The ruling's counter: a preflight's two sums, unit 1 then unit 2, work out each distinct side at most once, and a
    /// second preflight works out none. At the base every sum worked out every side of every line, 11,520 a sum here.
    /// The error rate is one no other test uses, so the first sum has to work its sides out. A count that stayed 0 would
    /// mean the kept numbers were never read, which a count of "at most" alone cannot tell (W12-6 review SF1).
    func testASecondSumOfTheKitWorksOutNoSide() async throws {
        let patterns = try await truSeqLines(errorRate: 0.1371)
        let lines = patterns.values.joined()
        let sides = Set(lines.flatMap { ($0.split(separator: ";", maxSplits: 1).first.map(String.init) ?? $0).components(separatedBy: "...") })
        XCTAssertEqual(lines.count, 5_760)

        let before = sidesWorkedOut
        for unit in [1, 2] {
            XCTAssertFalse(DemultiplexChanceFloor.isSaturated(patterns: patterns, errorRate: 0.1371, allowsIndels: true, unit: unit))
        }
        let firstSum = sidesWorkedOut - before
        XCTAssertGreaterThan(firstSum, 0, "the first sum at a new error rate works sides out, so the kept numbers are in use")
        XCTAssertLessThanOrEqual(firstSum, sides.count, "each of the \(sides.count) sides once at most")

        let warm = sidesWorkedOut
        for unit in [1, 2] {
            XCTAssertFalse(DemultiplexChanceFloor.isSaturated(patterns: patterns, errorRate: 0.1371, allowsIndels: true, unit: unit))
        }
        XCTAssertEqual(sidesWorkedOut - warm, 0, "a second preflight works nothing out")
    }

    /// The floor's verdicts on TruSeq HT at 5/4 and error rate 0.15 equal the base's: each barcode's chance in bits, the
    /// kit's share, the saturated verdict, the chance trials and each barcode's chance ceiling for a fixed set of counts.
    func testTheFloorVerdictsEqualTheBase() async throws {
        let patterns = try await truSeqLines(errorRate: 0.15)
        let ids = patterns.keys.sorted()
        XCTAssertEqual(ids.count, 96)
        let counts = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, ($0 * 7) % 40) })
        // Base: per-barcode fold; then for unit 1 and 2 the share, trials, barcodes beating the floor and verdict fold.
        let base: [Bool: (each: UInt64, units: [(share: Double, trials: Int, beating: Int, verdicts: UInt64)])] = [
            true: (0x084B_BD48_4518_5AA5, [
                (0.0036045536398887634, 150_543, 35, 0x81DD_AA21_7E13_F5DD),
                (0.007208971150065802, 151_090, 0, 0x35B8_E0A9_10DA_93E5),
            ]),
            false: (0xBB1D_FBA8_4518_5AA5, [
                (0.0008381903171539307, 150_126, 64, 0xFFA1_5D8F_6C52_9575),
                (0.0016763733159379512, 150_252, 35, 0xFDAA_4DFC_FB3E_5BE5),
            ]),
        ]
        for indels in [true, false] {
            let pinned = try XCTUnwrap(base[indels])
            // Twice, so the second pass reads every side from the kept numbers.
            for pass in 1...2 {
                let each = ids.map {
                    DemultiplexChanceFloor.chanceProbability(ofLines: patterns[$0] ?? [], errorRate: 0.15, allowsIndels: indels).bitPattern
                }
                XCTAssertEqual(fold(each), pinned.each, "each barcode's chance, indels \(indels), pass \(pass)")
                for (index, unit) in [1, 2].enumerated() {
                    let setting = "indels \(indels), unit \(unit), pass \(pass)"
                    let share = DemultiplexChanceFloor.uniformKitShare(patterns: patterns, errorRate: 0.15, allowsIndels: indels, unit: unit)
                    // Bit for bit: the pinned doubles are the base probe's shortest round-trip prints (W12-6 review SF1).
                    XCTAssertEqual(share.bitPattern, pinned.units[index].share.bitPattern, setting)
                    XCTAssertFalse(DemultiplexChanceFloor.isSaturated(patterns: patterns, errorRate: 0.15, allowsIndels: indels, unit: unit))
                    let outcome = DemultiplexChanceFloor.evaluate(
                        patterns: patterns, counts: counts, readsSearched: 200_000, unassigned: 150_000, errorRate: 0.15,
                        allowsIndels: indels, pairedFragments: unit == 2
                    )
                    XCTAssertEqual(outcome.chanceTrials, pinned.units[index].trials, setting)
                    XCTAssertEqual(outcome.barcodes.filter(\.beatsTheFloor).count, pinned.units[index].beating, setting)
                    let verdicts = fold(outcome.barcodes.flatMap { [UInt64($0.readCount), UInt64($0.chanceCeiling)] })
                    XCTAssertEqual(verdicts, pinned.units[index].verdicts, setting)
                }
            }
        }
    }
}
