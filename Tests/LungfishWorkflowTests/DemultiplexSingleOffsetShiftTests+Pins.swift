// DemultiplexSingleOffsetShiftTests+Pins.swift - The single-index paths of the check, pinned at the seam on outputs made by hand
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishIO
@testable import LungfishWorkflow

/// Backlog zero lane W6-1, DEMUX-SINGLE-TEST-GAPS (QA). `DemultiplexSingleOffsetShiftTests` ran the check on TruSeq Single
/// Index Set A and on Custom Definitions, and had no run at 3' End in which the check moves a read, no run of Set B, no run
/// of a sample sheet and no run of an interleaved pair. Each test here makes, by hand, the plain outputs Cutadapt leaves
/// with each read in the row the test names as Cutadapt's choice, then makes the calls a run makes after Cutadapt, in the
/// run's order: the gate `checksPlacedReadsByFewestErrors`, the pass `placeReadsByFewestErrors` on the adapter file the
/// writer wrote, and for an interleaved file the pass `placeMates`. No test runs a tool. Each passes at the base of the lane
/// and goes red when the line it guards is changed (the report names each).
extension DemultiplexSingleOffsetShiftTests {
    /// The records of a plain FASTQ file as (name, sequence) in file order, and none for a file that was not written.
    func plainRecords(_ url: URL) throws -> [Read] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        var lines = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        return stride(from: 0, to: lines.count, by: 4).map { (String(lines[$0].dropFirst()), lines[$0 + 1]) }
    }

    /// What Cutadapt leaves in its output folder for `reads`: a plain `<row>.fastq` for each row `placement` names, the row it
    /// put each read in by the read's name, or "unassigned", with the reads of each file in input order and whole.
    func cutadaptLeaves(_ reads: [Read], placement: [String: String]) throws -> (input: URL, outputs: URL) {
        let outputs = dir.appendingPathComponent("cutadapt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: outputs, withIntermediateDirectories: true)
        for row in Set(placement.values) {
            let text = reads.filter { placement[$0.name] == row }
                .map { "@\($0.name)\n\($0.sequence)\n+\n\(String(repeating: "I", count: $0.sequence.count))\n" }.joined()
            try text.write(to: outputs.appendingPathComponent("\(row).fastq"), atomically: true, encoding: .utf8)
        }
        return (try writeFASTQ(reads), outputs)
    }

    /// The first two calls a run makes on Cutadapt's outputs, in the run's order: the writer's adapter file, then the gate and,
    /// when it is open, the pass. `counts` is nil when the gate is shut and the run checks nothing.
    func checkedAsTheRunChecks(
        _ config: DemultiplexConfig, _ left: (input: URL, outputs: URL)
    ) async throws -> (counts: DemultiplexingPipeline.OffsetShiftCounts?, adapters: String) {
        let pipeline = DemultiplexingPipeline()
        let work = dir.appendingPathComponent("work-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let adapters = try await pipeline.createAdapterConfiguration(for: config, workDirectory: work)
        let text = try String(contentsOf: adapters.adapterFASTA, encoding: .utf8)
        guard pipeline.checksPlacedReadsByFewestErrors(config) else { return (nil, text) }
        let counts = try pipeline.placeReadsByFewestErrors(
            of: left.input, in: left.outputs, adapterFASTA: adapters.adapterFASTA, config: config, keepsTrimPositions: false
        )
        return (counts, text)
    }

    func adapterRecordCount(_ adapters: String) -> Int {
        adapters.split(separator: "\n").filter { $0.hasPrefix(">") }.count
    }

    func seamConfig(
        _ kit: BarcodeKitDefinition, _ location: BarcodeLocation, fivePrime: Int = 0, threePrime: Int = 0, errorRate: Double,
        sheet: [FASTQSampleBarcodeAssignment] = []
    ) -> DemultiplexConfig {
        DemultiplexConfig(
            inputURL: dir.appendingPathComponent("in.fastq"), barcodeKit: kit,
            outputDirectory: dir.appendingPathComponent("out"), barcodeLocation: location, errorRate: errorRate,
            maxDistanceFrom5Prime: fivePrime, maxDistanceFrom3Prime: threePrime, trimBarcodes: true, threads: 1,
            engine: .cutadapt, sampleAssignments: sheet
        )
    }

    // MARK: - A read the check moves at 3' End

    /// 3' End at a 3' Distance of 3 and error 0.15, rows `GAGTGGGC` and `TGGGCGAA`, and a read of an insert and
    /// `CAGTGGGCGAA`. Row `TGGGCGAA` fits its last 8 bases with no error. Row `GAGTGGGC` fits the 8 bases that end 3 before the
    /// read's end with one mismatch, its first base, and Cutadapt scores its line `GAGTGGGCN{3}$` at 7 matches less 1 for the
    /// mismatch plus 3 for its N's, 9 over the 8 of the exact line, so it places the read in `GAGTGGGC` (BIO-OFFSET-SHIFT Q1,
    /// the scoring that test (c) shows with two exact fits). The check moves the read to `TGGGCGAA`, trimmed before its barcode
    /// as that line trims it, and keeps the ten reads that sit in their own rows at the read end behind `CCCCC`.
    func testAThreePrimeEndReadThatTheLineFurtherInTookMovesToTheRowThatFitsItBetter() async throws {
        let kit = try customKit([("GAGTGGGC", "GAGTGGGC"), ("TGGGCGAA", "TGGGCGAA")])
        var bases = DemultiplexDualFormTests.Bases(state: 0x3E4)
        let insert = bases.next(60)
        let moved: Read = ("TGGGCGAA|moved", insert + "CAGTGGGCGAA")
        let fillers: [Read] = ["GAGTGGGC", "TGGGCGAA"].flatMap { row in
            (0..<5).map { index -> Read in ("\(row)|end-\(index)", bases.next(60) + "CCCCC" + row) }
        }
        var placement = [moved.name: "GAGTGGGC"]
        for read in fillers { placement[read.name] = String(read.name.prefix { $0 != "|" }) }
        let left = try cutadaptLeaves([moved] + fillers, placement: placement)
        let result = try await checkedAsTheRunChecks(seamConfig(kit, .threePrime, threePrime: 3, errorRate: 0.15), left)
        let counts = try XCTUnwrap(result.counts, "3' End at 0/3 is checked")
        XCTAssertEqual(adapterRecordCount(result.adapters), 2 * 4, "two rows at the offsets 0 to 3")
        XCTAssertEqual(counts.checked, 11)
        XCTAssertEqual(counts.moved, 1)
        XCTAssertEqual(counts.ambiguous, 0)
        XCTAssertEqual(counts.ends, .threePrime)
        let own = try plainRecords(left.outputs.appendingPathComponent("TGGGCGAA.fastq"))
        XCTAssertEqual(own.map(\.name), ["TGGGCGAA|moved"] + (0..<5).map { "TGGGCGAA|end-\($0)" })
        XCTAssertEqual(own.first?.sequence, insert + "CAG", "the read is trimmed before the barcode that fits it")
        XCTAssertEqual(
            try plainRecords(left.outputs.appendingPathComponent("GAGTGGGC.fastq")).map(\.name),
            (0..<5).map { "GAGTGGGC|end-\($0)" }
        )
        XCTAssertEqual(try plainRecords(left.outputs.appendingPathComponent("unassigned.fastq")).count, 0)
    }

    // MARK: - TruSeq Single Index Set B

    /// Two reads of each row of Set B at each offset from 0 to 8, as the made reads of Set A are built: the last k bases of the
    /// P7 flank, the index, the bases after it and an insert. At 5' End and at Both Ends, which writes the 5' lines, with the
    /// 5' Distance at 8 and error 0, the check reads every one of the 144 reads, moves none and sends none to Unassigned.
    func testTruSeqSingleIndexSetBReadsAtEachOffsetStayInTheirOwnRows() async throws {
        let kit = BarcodeKitRegistry.truseqSingleB
        XCTAssertEqual(kit.barcodes.count, 8)
        var bases = DemultiplexDualFormTests.Bases(state: 0x5B)
        var reads: [Read] = []
        for barcode in kit.barcodes {
            for k in 0...8 {
                for index in 0..<2 {
                    reads.append((
                        "\(barcode.id)|k\(k)-\(index)",
                        String(Self.truseqBefore.suffix(k)) + barcode.i7Sequence + Self.truseqAfter + bases.next(40)
                    ))
                }
            }
        }
        XCTAssertEqual(reads.count, 144)
        var placement: [String: String] = [:]
        for read in reads { placement[read.name] = String(read.name.prefix { $0 != "|" }) }
        for location in [BarcodeLocation.fivePrime, .bothEnds] {
            let left = try cutadaptLeaves(reads, placement: placement)
            let result = try await checkedAsTheRunChecks(seamConfig(kit, location, fivePrime: 8, errorRate: 0), left)
            let counts = try XCTUnwrap(result.counts, "Set B at \(location) 8/0 is checked")
            XCTAssertEqual(adapterRecordCount(result.adapters), 8 * 9, "\(location): eight rows at the offsets 0 to 8")
            XCTAssertEqual(counts.checked, 144, "\(location)")
            XCTAssertEqual(counts.moved, 0, "\(location)")
            XCTAssertEqual(counts.ambiguous, 0, "\(location)")
            XCTAssertEqual(counts.ends, .fivePrime, "\(location)")
            for barcode in kit.barcodes {
                XCTAssertEqual(
                    try plainRecords(left.outputs.appendingPathComponent("\(barcode.id).fastq")).count, 18, "\(location) \(barcode.id)"
                )
            }
            XCTAssertEqual(try plainRecords(left.outputs.appendingPathComponent("unassigned.fastq")).count, 0, "\(location)")
        }
    }

    // MARK: - A sample sheet

    /// A single-index kit read on one strand with a sample sheet is searched as its kit run is: for each sample a line for each
    /// offset from 0 to the Distance of the run's end, anchored there (W10-1 row 1, DEMUX-ASSIGNMENTS-LINKED-LATENT, ruling
    /// BIO-a L3). The run still stays out of the check at a distance above 0 at every end, since every gate of the check
    /// needs an empty sheet, and the outputs stay as Cutadapt left them. Before W10-1 the sheet's own line, one for each
    /// sample with no offsets, was all the file held, which this test used to pin.
    func testASampleSheetRunAtADistanceAboveZeroWritesTheKitRunsLinesForTheSampleAndIsNotChecked() async throws {
        let kit = BarcodeKitRegistry.truseqSingleA
        let sheet = [FASTQSampleBarcodeAssignment(sampleID: "S1", forwardBarcodeID: try XCTUnwrap(kit.barcodes.first?.id))]
        let read: Read = ("S1|read", kit.barcodes[0].i7Sequence + Self.truseqAfter)
        for (location, fivePrime, threePrime) in [(BarcodeLocation.fivePrime, 3, 0), (.bothEnds, 3, 0), (.threePrime, 0, 3)] {
            let left = try cutadaptLeaves([read], placement: [read.name: "S1"])
            let config = seamConfig(kit, location, fivePrime: fivePrime, threePrime: threePrime, errorRate: 0.15, sheet: sheet)
            let result = try await checkedAsTheRunChecks(config, left)
            XCTAssertNil(result.counts, "\(location) at \(fivePrime)/\(threePrime) with a sample sheet is not checked")
            XCTAssertEqual(adapterRecordCount(result.adapters), 4, "\(location): a line for each offset 0 to 3 of the one sample\n\(result.adapters)")
            XCTAssertEqual(try plainRecords(left.outputs.appendingPathComponent("S1.fastq")).map(\.name), [read.name], "\(location)")
        }
    }

    // MARK: - An interleaved pair

    /// An interleaved file of two pairs, each pair a read with a barcode and its mate with none. The first mate of the first
    /// pair is a read of D703 that Cutadapt places in D701 (test (a) above), and the check moves it to D703, trimmed after its
    /// index. The pass `placeMates` then reads the file and the outputs again and puts each fragment where its called mate is,
    /// so the mate with no barcode follows the first mate into D703, as Cutadapt left it. The second pair's first mate sits in
    /// D705 where Cutadapt put it, and its mate follows it there. The layout of the file is paired, which is what makes a run
    /// call `placeMates` at all.
    func testAnInterleavedPairWhoseFirstMateTheCheckMovesLandsWithItsMateInTheRowTheCheckChose() async throws {
        let kit = BarcodeKitRegistry.truseqSingleA
        let (all, afterIndex) = Self.truseqReads()
        let movedRead = try XCTUnwrap(all.first { $0.name == "D703|k2-0" })
        let stayingRead = try XCTUnwrap(all.first { $0.name == "D705|k0-0" })
        var bases = DemultiplexDualFormTests.Bases(state: 0x1E7)
        let reads: [Read] = [
            (movedRead.name + "/1", movedRead.sequence), (movedRead.name + "/2", bases.next(60)),
            (stayingRead.name + "/1", stayingRead.sequence), (stayingRead.name + "/2", bases.next(60)),
        ]
        let placement = [
            reads[0].name: "D701", reads[1].name: "unassigned", reads[2].name: "D705", reads[3].name: "unassigned",
        ]
        let config = seamConfig(kit, .fivePrime, fivePrime: 8, errorRate: 0.15)
        let left = try cutadaptLeaves(reads, placement: placement)
        let pipeline = DemultiplexingPipeline()
        XCTAssertTrue(try pipeline.demultiplexReadLayout(config: config, inputFASTQ: left.input).isPaired, "the file holds mates")
        let result = try await checkedAsTheRunChecks(config, left)
        let counts = try XCTUnwrap(result.counts)
        XCTAssertEqual(counts.checked, 2, "the two first mates are placed reads, and the two mates in Unassigned are not")
        XCTAssertEqual(counts.moved, 1)
        XCTAssertEqual(counts.ambiguous, 0)
        let calls = try pipeline.placeMates(of: left.input, in: left.outputs, config: config)
        XCTAssertEqual(calls.pairs, 2)
        XCTAssertEqual(calls.oneMateCalled, 2)
        XCTAssertEqual(calls.matesDisagree, 0)
        XCTAssertEqual(calls.singleReads, 0)
        let d703 = try plainRecords(left.outputs.appendingPathComponent("D703.fastq"))
        XCTAssertEqual(d703.map(\.name), [reads[0].name, reads[1].name])
        XCTAssertEqual(d703.first?.sequence, afterIndex[movedRead.name], "the first mate is trimmed after its index")
        XCTAssertEqual(d703.last?.sequence, reads[1].sequence, "the mate keeps the record Cutadapt left it")
        let d705 = try plainRecords(left.outputs.appendingPathComponent("D705.fastq"))
        XCTAssertEqual(d705.map(\.name), [reads[2].name, reads[3].name])
        XCTAssertEqual(d705.last?.sequence, reads[3].sequence)
        XCTAssertEqual(try plainRecords(left.outputs.appendingPathComponent("D701.fastq")).count, 0)
        XCTAssertEqual(try plainRecords(left.outputs.appendingPathComponent("unassigned.fastq")).count, 0)
    }
}
