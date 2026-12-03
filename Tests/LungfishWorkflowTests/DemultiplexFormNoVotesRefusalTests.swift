// DemultiplexFormNoVotesRefusalTests.swift - The "not the cause" sentence needs a choice of form that a row carried
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishIO
@testable import LungfishWorkflow

/// Backlog zero lane W8-1, DEMUX-FORM-NOT-THE-CAUSE-NO-VOTES (BIO-a L2). The chance refusal of a run that chose the form of
/// its secondary sequences says the way they are written is not the cause. A choice that no row carried, `rowsCarrying` 0,
/// read the column as written because too few reads told the form, so in a pool of a few reads a row the form could be
/// the cause. That run now gives the plain floor refusal. No tool runs: the floor is called with counts of 0.
final class DemultiplexFormNoVotesRefusalTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DemultiplexFormNoVotesRefusalTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let dir { try? FileManager.default.removeItem(at: dir) }
    }

    /// Whether the floor's refusal of a Custom Definition of dual indexes at Both Ends, with no read in any row, says the
    /// form is not the cause, for the choice `choice`.
    func refusalSaysTheFormIsNotTheCause(_ choice: DemultiplexingPipeline.SecondaryFormChoice?) async throws -> Bool? {
        let csv = dir.appendingPathComponent("K.csv")
        try "id,i7_sequence,i5_sequence\nX-1,TGGGCGAA,AGGAGTTA\nX-5,TGGGCGAA,GTAAGGAG\n"
            .write(to: csv, atomically: true, encoding: .utf8)
        let kit = try BarcodeKitRegistry.loadCustomKit(from: csv, name: "K")
        let adapters = dir.appendingPathComponent("adapters.fasta")
        try ">X-1\n^TGGGCGAA...TAACTCCT$\n>X-5\n^TGGGCGAA...CTCCTTAC$\n".write(to: adapters, atomically: true, encoding: .utf8)
        let config = DemultiplexConfig(
            inputURL: dir.appendingPathComponent("in.fastq"), barcodeKit: kit, outputDirectory: dir.appendingPathComponent("out"),
            barcodeLocation: .bothEnds, errorRate: 0, maxDistanceFrom5Prime: 0, maxDistanceFrom3Prime: 0,
            trimBarcodes: true, threads: 1
        )
        do {
            _ = try await DemultiplexingPipeline().requireBarcodesAboveChance(
                config: config, adapterFASTA: adapters, counts: ["X-1": 0, "X-5": 0], readsSearched: 40, unassigned: 40,
                paired: false, unassignedReadsURL: nil, secondaryForm: choice
            )
            return nil
        } catch DemultiplexError.noBarcodeAboveChance(_, let readsSecondaryBothWays, _, _, _) {
            return readsSecondaryBothWays
        }
    }

    func testAChoiceThatNoRowCarriedGivesThePlainFloorRefusal() async throws {
        let none = DemultiplexingPipeline.SecondaryFormChoice(
            form: .asWritten, readsRead: 40, asWritten: 2, reverseComplemented: 1, disputed: 0, rowsCarrying: 0
        )
        let refused = try await refusalSaysTheFormIsNotTheCause(none)
        XCTAssertEqual(refused, false, "a choice with rowsCarrying 0 gives the plain refusal: \(none)")
    }

    func testAChoiceThatARowCarriedStillSaysTheFormIsNotTheCause() async throws {
        let carried = DemultiplexingPipeline.SecondaryFormChoice(
            form: .reverseComplemented, readsRead: 40, asWritten: 0, reverseComplemented: 8, disputed: 0, rowsCarrying: 2
        )
        let refused = try await refusalSaysTheFormIsNotTheCause(carried)
        XCTAssertEqual(refused, true, "\(carried)")
        let noChoice = try await refusalSaysTheFormIsNotTheCause(nil)
        XCTAssertEqual(noChoice, false, "a run that made no choice of form")
    }
}
