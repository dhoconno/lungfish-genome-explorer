// DemultiplexDistanceWordsTests.swift - The distance words of the chance refusal and the line-cap refusals
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row DEMUX-DISTANCE-WORDS (S3), lane W12-5, ruling UX-a line 37 with the coordinator's rulings of 2026-11-30.
// (a) The chance refusal of every run that searched the read sequences says to set the distance, and names only the
// Distance the run reads: both at Both Ends, one at 5' End or 3' End. A Read Names run, or an error with no engine, never
// gets the sentence. (b) At distance 0, or when the pairs alone pass the cap, the cap words stop saying to lower the
// distances and name the step that helps. (c) "trim that sequence" names Adapter Removal or Trim Fixed Bases.
// No tool runs: the floor is called with counts of 0.

import XCTest
@testable import LungfishIO
@testable import LungfishWorkflow

final class DemultiplexDistanceWordsTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DemultiplexDistanceWordsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let dir { try? FileManager.default.removeItem(at: dir) }
    }

    static let causes = "No barcode of K matched more reads than chance alone gives, so Demultiplex Barcodes made no sample "
        + "files. The index in the read names may match no barcode of this kit, the index may sit in index reads that are "
        + "not in this file, the reads may already be split into one file per sample, or a barcode may be on too few "
        + "reads to stand above chance."
    static let steps = " Choose the kit the library was made with, check the barcode sequences and the end of the read you "
        + "chose for a Custom Definition, or import this file as one sample."
    static let bothEnds = " If your barcodes sit some bases in from the read ends, set 5' Distance and 3' Distance to that "
        + "many bases (on the command line, --max-distance-5prime and --max-distance-3prime)."
    static let fivePrime = " If your barcodes sit some bases in from the start of the read, set 5' Distance to that many "
        + "bases (on the command line, --max-distance-5prime)."
    static let threePrime = " If your barcodes sit some bases in from the end of the read, set 3' Distance to that many "
        + "bases (on the command line, --max-distance-3prime)."

    /// The words of the floor's refusal of a Custom Definition searched at `location` with `engine`, with no read in any row.
    func floorRefusal(location: BarcodeLocation, engine: DemultiplexEngine?) async throws -> String {
        let csv = dir.appendingPathComponent("K.csv")
        try "id,i7_sequence,i5_sequence\nX-1,TGGGCGAA,AGGAGTTA\nX-5,TGGGCGAA,GTAAGGAG\n"
            .write(to: csv, atomically: true, encoding: .utf8)
        let kit = try BarcodeKitRegistry.loadCustomKit(from: csv, name: "K")
        let adapters = dir.appendingPathComponent("adapters.fasta")
        let lines: String
        switch location {
        case .fivePrime: lines = ">X-1\n^TGGGCGAA\n>X-5\n^GTAAGGAG\n"
        case .threePrime: lines = ">X-1\nTAACTCCT$\n>X-5\nCTCCTTAC$\n"
        default: lines = ">X-1\n^TGGGCGAA...TAACTCCT$\n>X-5\n^TGGGCGAA...CTCCTTAC$\n"
        }
        try lines.write(to: adapters, atomically: true, encoding: .utf8)
        let config = DemultiplexConfig(
            inputURL: dir.appendingPathComponent("in.fastq"), barcodeKit: kit, outputDirectory: dir.appendingPathComponent("out"),
            barcodeLocation: location, errorRate: 0, maxDistanceFrom5Prime: 0, maxDistanceFrom3Prime: 0,
            trimBarcodes: true, threads: 1, engine: engine
        )
        do {
            _ = try await DemultiplexingPipeline().requireBarcodesAboveChance(
                config: config, adapterFASTA: adapters, counts: ["X-1": 0, "X-5": 0], readsSearched: 40, unassigned: 40,
                paired: false, unassignedReadsURL: nil
            )
            XCTFail("the floor refused nothing at \(location)")
            return ""
        } catch let error as DemultiplexError {
            return error.errorDescription ?? ""
        }
    }

    // MARK: - (a) The distance sentence

    /// A run that searched the read sequences gets the sentence for the Distance it reads. At the base only the route that
    /// reads the secondary sequence both ways got it.
    func testARunThatSearchedTheReadSequencesNamesTheDistanceItReads() async throws {
        let both = try await floorRefusal(location: .bothEnds, engine: nil)
        XCTAssertEqual(both, Self.causes + Self.bothEnds + Self.steps, "Both Ends names both distances")
        let five = try await floorRefusal(location: .fivePrime, engine: .cutadapt)
        XCTAssertEqual(five, Self.causes + Self.fivePrime + Self.steps, "5' End names only the 5' Distance")
        XCTAssertFalse(five.contains("3' Distance"), five)
        let three = try await floorRefusal(location: .threePrime, engine: .cutadapt)
        XCTAssertEqual(three, Self.causes + Self.threePrime + Self.steps, "3' End names only the 3' Distance")
        XCTAssertFalse(three.contains("5' Distance"), three)
        for words in [both, five, three] {
            XCTAssertFalse(words.contains("\u{2014}") || words.contains(";"), words)
        }
    }

    /// A Read Names run reads no read sequence, so its refusal names no distance.
    func testAReadNamesRunGetsNoDistanceSentence() async throws {
        let words = try await floorRefusal(location: .bothEnds, engine: .headerIndex)
        XCTAssertEqual(words, Self.causes + Self.steps)
        XCTAssertFalse(words.contains("Distance"), words)
    }

    // MARK: - (b) The cap at distance 0, or pairs that pass the cap alone

    /// 3,001 pairs at 0/0 take 6,002 lines, so lowering the distances cannot help. The words say the most a run takes and
    /// name the sample sheet. At the base they told the person to lower the distances.
    func testPairsThatPassTheCapAtZeroAreNotToldToLowerTheDistances() {
        let cases: [DemultiplexError] = [
            .tooManySearchLines(kitName: "K", pairs: 3_001, maxDistanceFrom5Prime: 0, maxDistanceFrom3Prime: 0, lines: 6_002),
            .tooManySearchLines(kitName: "K", pairs: 3_001, maxDistanceFrom5Prime: 1, maxDistanceFrom3Prime: 1, lines: 24_008),
        ]
        for error in cases {
            let words = error.errorDescription ?? ""
            XCTAssertFalse(words.contains("lower the"), words)
            XCTAssertTrue(words.hasSuffix(" A run at Both Ends takes at most 3,000 barcode pairs, even with both distances "
                + "at 0. List only this pool's pairs in a sample sheet and run again."), words)
        }
        let oneEnd = DemultiplexError.tooManyOneEndSearchLines(
            kitName: "K", barcodes: 6_001, fromThreePrime: false, distance: 0, lines: 6_001
        ).errorDescription ?? ""
        XCTAssertFalse(oneEnd.contains("lower the"), oneEnd)
        XCTAssertTrue(oneEnd.hasSuffix(" A run at one end takes at most 6,000 search lines, even with the 5' Distance at 0. "
            + "List only this pool's barcodes in a sample sheet and run again."), oneEnd)
    }

    // MARK: - (c) The tools that trim a known adapter

    func testTheTrimStepNamesTheTools() {
        let both = DemultiplexError.tooManySearchLines(
            kitName: "K", pairs: 96, maxDistanceFrom5Prime: 8, maxDistanceFrom3Prime: 8, lines: 15_552
        ).errorDescription ?? ""
        XCTAssertTrue(both.contains("trim that sequence from the reads first with Adapter Removal or Trim Fixed Bases, and "
            + "run again with both distances at 0, or lower the 5' Distance and 3' Distance until the lines fit"), both)
        let oneEnd = DemultiplexError.tooManyOneEndSearchLines(
            kitName: "K", barcodes: 96, fromThreePrime: true, distance: 100, lines: 9_696
        ).errorDescription ?? ""
        XCTAssertTrue(oneEnd.contains("trim that sequence from the reads first with Adapter Removal or Trim Fixed Bases, "
            + "and run again with the 3' Distance at 0, or lower the 3' Distance until the lines fit"), oneEnd)
    }
}
