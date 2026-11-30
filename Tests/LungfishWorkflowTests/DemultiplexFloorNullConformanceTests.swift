// DemultiplexFloorNullConformanceTests.swift - The chance floor's null leaves out the reads the check set aside
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishTestSupport
@testable import LungfishIO
@testable import LungfishWorkflow

/// Backlog zero lane W8-1, DEMUX-FLOOR-NULL-HOLDS-SET-ASIDE-READS (BIO-a L2). The chance floor measures the start composition
/// of its null on the run's Unassigned reads, and the check of placed reads writes there the reads it sets aside: the reads
/// two rows fit equally well and those another row fits as well just past the distance. Each starts with a real barcode,
/// so a run where most reads are set aside measured its null on barcodes and refused with "no barcode above chance". The
/// null now leaves them out, and Unassigned still holds them. The test runs Cutadapt.
final class DemultiplexFloorNullConformanceTests: XCTestCase {
    var project: URL!
    var dir: URL!

    override func setUpWithError() throws {
        project = FileManager.default.temporaryDirectory
            .appendingPathComponent("DemultiplexFloorNullConformanceTests-\(UUID().uuidString).lungfish", isDirectory: true)
        dir = project.appendingPathComponent("workspace", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let project { try? FileManager.default.removeItem(at: project) }
    }

    typealias Read = DemultiplexDualFormTests.Read

    /// Rows P `ACGACGAC` and Q `GACGACGA`, one barcode a row, at 5' End with a 5' Distance of 3 and error 0. A read that
    /// starts `ACGACGACGACGA` holds P at 0 and Q at 2, and one that starts `GACGACGACGAC` holds Q at 0 and P at 1, so the
    /// check sets each aside as a tie. 1,200 such reads, half of each, and 10 reads of each row whose barcode `TT` ends.
    /// At the base the null of the 1,200 set-aside reads gave each barcode a chance share of about 1 in 64 and the run
    /// refused. Cutadapt's own unassigned reads, none here, leave the floor on random bases, so both rows stand above it.
    func testARunWhoseReadsMostlyTieEndsInTheDistanceWordsNotTheChanceRefusal() async throws {
        guard await NativeToolRunner.shared.isToolAvailable(.cutadapt) else {
            try ToolAvailability.skipOrFail("managed cutadapt is not installed")
        }
        var bases = DemultiplexDualFormTests.Bases()
        var reads: [Read] = []
        for index in 0..<600 {
            reads.append(("tie-P|\(index)", "ACGACGACGACGA" + "TT" + bases.next(60)))
            reads.append(("tie-Q|\(index)", "GACGACGACGAC" + "TT" + bases.next(60)))
        }
        for index in 0..<10 {
            reads.append(("P|\(index)", "ACGACGAC" + "TT" + bases.next(60)))
            reads.append(("Q|\(index)", "GACGACGA" + "TT" + bases.next(60)))
        }
        let input = dir.appendingPathComponent("reads.fastq")
        try reads.map { "@\($0.name)\n\($0.sequence)\n+\n\(String(repeating: "I", count: $0.sequence.count))\n" }.joined()
            .write(to: input, atomically: true, encoding: .utf8)
        let csv = dir.appendingPathComponent("K.csv")
        try "id,sequence\nP,ACGACGAC\nQ,GACGACGA\n".write(to: csv, atomically: true, encoding: .utf8)
        let kit = try BarcodeKitRegistry.loadCustomKit(from: csv, name: "K")
        let output = dir.appendingPathComponent("demux", isDirectory: true)
        let config = DemultiplexConfig(
            inputURL: input, barcodeKit: kit, outputDirectory: output, barcodeLocation: .fivePrime, errorRate: 0,
            maxDistanceFrom5Prime: 3, maxDistanceFrom3Prime: 0, trimBarcodes: true, threads: 1, engine: .cutadapt
        )
        let result: DemultiplexResult
        do {
            result = try await DemultiplexingPipeline().run(config: config, progress: { _, _ in })
        } catch {
            return XCTFail("the run refused: \(error.localizedDescription)")
        }
        let placed = Dictionary(uniqueKeysWithValues: result.manifest.barcodes.map { ($0.barcodeID, $0.readCount) })
        print("FLOORNULL placed \(placed.sorted { $0.key < $1.key }), unassigned \(result.manifest.unassigned.readCount), "
              + "ambiguousReads \(result.ambiguousReads.map(String.init) ?? "nil"), null \(String(describing: result.chanceFloor?.null))")
        XCTAssertEqual(placed, ["P": 10, "Q": 10])
        XCTAssertEqual(result.manifest.unassigned.readCount, 1_200, "Unassigned still holds the set-aside reads")
        XCTAssertEqual(result.ambiguousReads, 1_200)
        XCTAssertEqual(result.ambiguousReadsEnds, .fivePrime)
    }
}
