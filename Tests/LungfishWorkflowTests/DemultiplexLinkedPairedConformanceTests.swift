// DemultiplexLinkedPairedConformanceTests.swift - An interleaved pair on the built-in dual route, one mate a tie
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishTestSupport
@testable import LungfishIO
@testable import LungfishWorkflow

/// Backlog zero lane W8-1, DEMUX-PAIRED-AMBIGUOUS-COUNT (BIO-a L2) with QA's DEMUX-LINKED-PAIRED-NO-TEST as its pin. The
/// check of placed reads runs before `placeMates`, so on an interleaved file it counted a mate it set aside, and the mate
/// pass could put the fragment back in a row: the record said a read went to Unassigned when none did. A paired run now
/// writes no `ambiguousReads` and no line until a recount after `placeMates`. The test runs Cutadapt.
final class DemultiplexLinkedPairedConformanceTests: XCTestCase {
    var project: URL!
    var dir: URL!

    override func setUpWithError() throws {
        project = FileManager.default.temporaryDirectory
            .appendingPathComponent("DemultiplexLinkedPairedConformanceTests-\(UUID().uuidString).lungfish", isDirectory: true)
        dir = project.appendingPathComponent("workspace", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let project { try? FileManager.default.removeItem(at: project) }
    }

    typealias Read = DemultiplexDualFormTests.Read

    func records(_ url: URL) async throws -> [String] {
        var names: [String] = []
        for try await record in FASTQReader(validateSequence: false).records(from: url) { names.append(record.identifier) }
        return names
    }

    /// The built-in Nextera XT Index Kit v2 at Both Ends, 3/3, error 0, on an interleaved file. The first mate of pair 1 is
    /// the read of `DemultiplexLinkedOffsetShiftTests` (d), which N711-S502 and N703-S502 fit equally, so the check sets it
    /// aside. Its second mate is a read only N711-S502 fits, so the mate pass puts the fragment in N711-S502. Two more pairs
    /// of each row's own reads let each row beat the floor. Every record lands in a row, Unassigned is empty, and the run
    /// names no `ambiguousReads`.
    func testAnInterleavedPairWhoseFirstMateTiesLandsWithItsMateAndNamesNoAmbiguousReads() async throws {
        guard await NativeToolRunner.shared.isToolAvailable(.cutadapt),
              await NativeToolRunner.shared.isToolAvailable(.seqkit) else {
            try ToolAvailability.skipOrFail("managed cutadapt or seqkit is not installed")
        }
        let insert = DemultiplexLinkedOffsetShiftTests.nexteraInsert
        let tied = "AAGAGGCA" + "GAA" + insert + "ATAGAGAG" + "GT"
        func own(_ i7: String) -> String { i7 + "CCC" + insert + "ATAGAGAG" + "GT" }
        let n711 = own("AAGAGGCA"), n703 = own("AGGCAGAA")
        let reads: [Read] = [
            ("N711-S502|pair-1/1", tied), ("N711-S502|pair-1/2", n711),
            ("N711-S502|pair-2/1", n711), ("N711-S502|pair-2/2", n711),
            ("N711-S502|pair-3/1", n711), ("N711-S502|pair-3/2", n711),
            ("N703-S502|pair-4/1", n703), ("N703-S502|pair-4/2", n703),
            ("N703-S502|pair-5/1", n703), ("N703-S502|pair-5/2", n703),
        ]
        let input = dir.appendingPathComponent("reads.fastq")
        try reads.map { "@\($0.name)\n\($0.sequence)\n+\n\(String(repeating: "I", count: $0.sequence.count))\n" }.joined()
            .write(to: input, atomically: true, encoding: .utf8)
        FASTQMetadataStore.save(
            PersistedFASTQMetadata(ingestion: IngestionMetadata(
                isClumpified: false, isCompressed: false, pairingMode: .interleaved, originalFilenames: [input.lastPathComponent]
            )),
            for: input
        )
        let output = dir.appendingPathComponent("demux", isDirectory: true)
        let config = DemultiplexConfig(
            inputURL: input, barcodeKit: BarcodeKitRegistry.nexteraXTv2, outputDirectory: output, barcodeLocation: .bothEnds,
            errorRate: 0, maxDistanceFrom5Prime: 3, maxDistanceFrom3Prime: 3, trimBarcodes: true, threads: 1, engine: .cutadapt
        )
        let result = try await DemultiplexingPipeline().run(config: config, progress: { _, _ in })
        var placed: [String: [String]] = [:]
        for barcode in result.manifest.barcodes {
            let bundle = output.appendingPathComponent(barcode.bundleRelativePath, isDirectory: true)
            placed[barcode.barcodeID] = try await records(try XCTUnwrap(FASTQBundle.resolvePrimaryFASTQURL(for: bundle)))
        }
        print("LINKEDPAIRED placed \(placed.mapValues { $0.count }.sorted { $0.key < $1.key }), "
              + "unassigned \(result.manifest.unassigned.readCount), "
              + "ambiguousReads \(result.ambiguousReads.map(String.init) ?? "nil"), mateCalls \(String(describing: result.manifest.mateCalls))")
        let n711Names = placed["N711-S502"] ?? []
        XCTAssertTrue(n711Names.contains("N711-S502|pair-1/1"), "the tied mate goes with its fragment: \(n711Names)")
        XCTAssertTrue(n711Names.contains("N711-S502|pair-1/2"), "\(n711Names)")
        XCTAssertEqual(n711Names.count, 6)
        XCTAssertEqual(placed["N703-S502"]?.count, 4)
        XCTAssertEqual(result.manifest.unassigned.readCount, 0)
        XCTAssertNil(result.ambiguousReads, "a paired run names no ambiguousReads before a recount after placeMates")
        XCTAssertNil(result.ambiguousReadsEnds)
        XCTAssertNil(DemultiplexingPipeline.ambiguousReadsLine(result.ambiguousReads ?? 0, ends: result.ambiguousReadsEnds ?? .both))
    }
}
