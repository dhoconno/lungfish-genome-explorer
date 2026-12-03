// DemultiplexFloorNullPairedConformanceTests.swift - The chance floor's null on paired input leaves out the fragments the check set aside
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishTestSupport
@testable import LungfishIO
@testable import LungfishWorkflow

/// Backlog zero lane X2-1, DEMUX-FLOOR-NULL-PAIRED-SET-ASIDE (W8-1 review 4.4). On interleaved input the floor measures its
/// null on Unassigned after the mate pass, which holds both mates of each fragment whose first mate the check set aside,
/// and those mates start with real barcodes. The red test is W8-1's own. The test runs Cutadapt.
final class DemultiplexFloorNullPairedConformanceTests: XCTestCase {
    var project: URL!
    var dir: URL!

    override func setUpWithError() throws {
        project = FileManager.default.temporaryDirectory
            .appendingPathComponent("DemultiplexFloorNullPairedConformanceTests-\(UUID().uuidString).lungfish", isDirectory: true)
        dir = project.appendingPathComponent("workspace", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let project { try? FileManager.default.removeItem(at: project) }
    }

    /// Rows P `ACGACGAC` and Q `GACGACGA` at 5' End, 5' Distance 3, error 0, on an interleaved file of 1,220 fragments.
    /// The first mate of 1,200 fragments ties between P and Q, so the check sets it aside, and the first mate of 10
    /// fragments of each row carries its barcode. No second mate carries a barcode. The fragments Cutadapt left
    /// unassigned hold no barcode, so both rows stand above the floor.
    func testAnInterleavedRunWhoseFirstMatesMostlyTieIsNotRefusedAsChance() async throws {
        guard await NativeToolRunner.shared.isToolAvailable(.cutadapt) else {
            try ToolAvailability.skipOrFail("managed cutadapt is not installed")
        }
        var bases = DemultiplexDualFormTests.Bases()
        var text = ""
        func fragment(_ name: String, _ first: String) {
            for (mate, sequence) in [(1, first + "TT" + bases.next(60)), (2, bases.next(75))] {
                text += "@\(name)/\(mate)\n\(sequence)\n+\n\(String(repeating: "I", count: sequence.count))\n"
            }
        }
        for index in 0..<600 {
            fragment("tieP-\(index)", "ACGACGACGACGA")
            fragment("tieQ-\(index)", "GACGACGACGAC")
        }
        for index in 0..<10 {
            fragment("P-\(index)", "ACGACGAC")
            fragment("Q-\(index)", "GACGACGA")
        }
        let input = dir.appendingPathComponent("reads.fastq")
        try text.write(to: input, atomically: true, encoding: .utf8)
        let csv = dir.appendingPathComponent("K.csv")
        try "id,sequence\nP,ACGACGAC\nQ,GACGACGA\n".write(to: csv, atomically: true, encoding: .utf8)
        let kit = try BarcodeKitRegistry.loadCustomKit(from: csv, name: "K")
        let config = DemultiplexConfig(
            inputURL: input, barcodeKit: kit, outputDirectory: dir.appendingPathComponent("demux", isDirectory: true),
            barcodeLocation: .fivePrime, errorRate: 0, maxDistanceFrom5Prime: 3, maxDistanceFrom3Prime: 0, trimBarcodes: true,
            threads: 1, engine: .cutadapt
        )
        let result: DemultiplexResult
        do {
            result = try await DemultiplexingPipeline().run(config: config, progress: { _, _ in })
        } catch {
            print("FLOORNULLPAIRED refused: \(error.localizedDescription)")
            return XCTFail("the run refused: \(error.localizedDescription)")
        }
        let placed = Dictionary(uniqueKeysWithValues: result.manifest.barcodes.map { ($0.barcodeID, $0.readCount) })
        print("FLOORNULLPAIRED placed \(placed.sorted { $0.key < $1.key }), unassigned \(result.manifest.unassigned.readCount), "
              + "null \(String(describing: result.chanceFloor?.null)), trials \(result.chanceFloor?.chanceTrials ?? -1)")
        XCTAssertEqual(placed, ["P": 20, "Q": 20])
        XCTAssertEqual(result.manifest.unassigned.readCount, 2_400, "Unassigned still holds both mates of each set-aside fragment")
    }
}
