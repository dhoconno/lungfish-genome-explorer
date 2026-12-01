// DemultiplexDuplicatePairRowsTests.swift - Two rows of a dual Custom Definition with one pair of barcodes are refused
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero wave 2 lane X5-1, row DEMUX-DUPLICATE-PAIR-ROWS. No read can be told to belong to one of two rows that hold
// the same pair, so at 0/0 the first row took every read with no word, and above 0 the placed-read check tied the two rows
// and sent every read of both to Unassigned in words that named no row. Preflight now refuses the pair before any read is
// read, in words that name both rows.

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class DemultiplexDuplicatePairRowsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "demux-duplicate-pair-rows")
    }

    override func tearDown() {
        if let root { TestTempDirectory.cleanup(root) }
        super.tearDown()
    }

    /// D03 repeats D01's pair, written in lower case, so the pair is the same by its bases and not by its letters.
    private static let repeated = [
        "D01,ACGGTCAT,TTAGCCGA", "D02,GCTAAGTC,CATTGCCA", "D03,ACGGTCAT,ttagccga", "D04,TGACCATG,GGCATAAC",
    ]

    private func writeReads() throws -> URL {
        var state: UInt64 = 11
        let letters = Array("ACGT")
        var text = ""
        for index in 0..<200 {
            let bases = String((0..<100).map { _ -> Character in
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return letters[Int((state >> 33) % 4)]
            })
            text += "@r\(index)\n\(bases)\n+\n\(String(repeating: "I", count: 100))\n"
        }
        let project = root.appendingPathComponent("plate.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let input = project.appendingPathComponent("reads.fastq")
        try text.write(to: input, atomically: true, encoding: .utf8)
        return input
    }

    private func config(_ kit: BarcodeKitDefinition, input: URL, distance: Int) -> DemultiplexConfig {
        DemultiplexConfig(
            inputURL: input, barcodeKit: kit,
            outputDirectory: input.deletingLastPathComponent().appendingPathComponent("Analyses/demultiplex", isDirectory: true),
            barcodeLocation: .bothEnds, errorRate: 0.15, maxDistanceFrom5Prime: distance, maxDistanceFrom3Prime: distance,
            engine: .cutadapt
        )
    }

    /// The red test, at the distance 0 and above it. The words name D01 and D03, say they hold the same pair, and name no
    /// row that is fine.
    func testTwoRowsWithOnePairAreRefusedInWordsThatNameBothRows() async throws {
        let kit = try BarcodeKitRegistry.loadCustomKit(text: Self.repeated.joined(separator: "\n") + "\n", name: "Plate")
        let input = try writeReads()
        for distance in [0, 3] {
            do {
                try await DemultiplexingPipeline().preflight(config: config(kit, input: input, distance: distance))
                XCTFail("distance \(distance): a repeated pair passed preflight")
            } catch {
                let words = error.localizedDescription
                for needed in ["D01", "D03", "same pair", "nothing was run"] {
                    XCTAssertTrue(words.contains(needed), "distance \(distance), \(needed): \(words)")
                }
                XCTAssertFalse(words.contains("D02") || words.contains("D04"), "distance \(distance): \(words)")
            }
        }
    }

    /// The same rows with D03's pair changed pass, so the refusal is of the repeat and not of the kit.
    func testRowsWithDistinctPairsPassPreflight() async throws {
        var rows = Self.repeated
        rows[2] = "D03,CCATGGTA,AGTCCGTT"
        let kit = try BarcodeKitRegistry.loadCustomKit(text: rows.joined(separator: "\n") + "\n", name: "Plate")
        let input = try writeReads()
        for distance in [0, 3] {
            try await DemultiplexingPipeline().preflight(config: config(kit, input: input, distance: distance))
        }
    }
}
