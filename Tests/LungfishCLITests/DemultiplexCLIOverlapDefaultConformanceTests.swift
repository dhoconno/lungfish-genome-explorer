// DemultiplexCLIOverlapDefaultConformanceTests.swift - lungfish-cli fastq demultiplex places no barcode-free read
// with a flanked ONT kit when --overlap is left out
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Probe DEMUX-CLI-OVERLAP-DEFAULT-VS-DIALOG (BIO, rulings W2-X1-13 item 6, panel R1 2026-12-04). Plans and Detect
// search an ONT kit at the platform's minimum overlap (20), but the CLI and the dialog that runs it searched at 3. A
// read whose end holds only the flank next to the barcode, or random bases whose first three match the end of the
// construct, can then match every barcode of the kit at once. Each run mixes 100 real reads of one barcode with
// reads that carry no barcode, and counts the barcode-free reads that land in a sample.
//
// The test runs the managed cutadapt and seqkit, so it is a Conformance class.

import ArgumentParser
import Foundation
import XCTest
@testable import LungfishCLI
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class DemultiplexCLIOverlapDefaultConformanceTests: XCTestCase {
    private var root: URL!
    private static let realReadCount = 100

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "demultiplex-cli-overlap-default")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    private func record(_ name: String, _ sequence: String) -> String {
        "@\(name)\n\(sequence)\n+\n\(String(repeating: "I", count: sequence.count))\n"
    }

    /// `count` random sequences of `length` bases from a fixed seed, so every run reads the same file.
    private func randomSequences(count: Int, length: Int, seed: UInt64) -> [String] {
        var state = seed
        let bases = Array("ACGT")
        func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        return (0..<count).map { _ in String((0..<length).map { _ in bases[Int(next() % 4)] }) }
    }

    /// Runs `fastq demultiplex` on the real reads plus `barcodeFree`, and returns the barcode-free reads it placed in a
    /// sample: every placed read less the real reads, which all carry the full construct of one barcode.
    private func placedBarcodeFreeReads(
        kitID: String, barcodeFree: [String], overlap: Int?, label: String
    ) async throws -> (placed: Int, perBarcode: [String: Int], output: URL) {
        let kit = try XCTUnwrap(BarcodeKitRegistry.kit(byID: kitID))
        let context = kit.adapterContext
        let realBarcode = kit.barcodes[3]
        let inserts = randomSequences(count: Self.realReadCount, length: 300, seed: 7)
        let realReads = inserts.enumerated().map { index, insert in
            record(
                "real\(index)",
                context.fivePrimeSpec(barcodeSequence: realBarcode.i7Sequence) + insert
                    + context.threePrimeSpec(barcodeSequence: realBarcode.i7Sequence)
            )
        }
        let freeReads = barcodeFree.enumerated().map { record("free\($0.offset)", $0.element) }
        let project = root.appendingPathComponent("\(label)/Project.lungfish", isDirectory: true)
        let imports = project.appendingPathComponent("Imports", isDirectory: true)
        try FileManager.default.createDirectory(at: imports, withIntermediateDirectories: true)
        let input = imports.appendingPathComponent("reads.fastq")
        try (realReads + freeReads).joined().write(to: input, atomically: true, encoding: .utf8)
        let output = project.appendingPathComponent("Analyses/demux", isDirectory: true)

        var arguments = [input.path, "--kit", kitID, "--output", output.path]
        if let overlap { arguments += ["--overlap", String(overlap)] }
        var command = try FastqDemultiplexSubcommand.parse(arguments)
        try await command.run()

        let manifest = try XCTUnwrap(DemultiplexManifest.load(from: output))
        var perBarcode: [String: Int] = [:]
        for barcode in manifest.barcodes where barcode.readCount > 0 {
            perBarcode[barcode.barcodeID] = barcode.readCount
        }
        let placed = manifest.barcodes.reduce(0) { $0 + $1.readCount }
        XCTAssertGreaterThanOrEqual(placed, Self.realReadCount, "\(label): the real reads are placed")
        return (placed - Self.realReadCount, perBarcode, output)
    }

    private func probe(kitID: String, barcodeFree: [String], name: String) async throws {
        guard await NativeToolRunner.shared.isToolAvailable(.cutadapt),
              await NativeToolRunner.shared.isToolAvailable(.seqkit) else {
            try ToolAvailability.skipOrFail("managed cutadapt or seqkit is not installed")
        }
        let platform = try XCTUnwrap(BarcodeKitRegistry.kit(byID: kitID)).platform.recommendedMinimumOverlap
        let atDefault = try await placedBarcodeFreeReads(
            kitID: kitID, barcodeFree: barcodeFree, overlap: nil, label: "\(name)-default"
        )
        let atPlatform = try await placedBarcodeFreeReads(
            kitID: kitID, barcodeFree: barcodeFree, overlap: platform, label: "\(name)-platform"
        )
        print("PROBE \(name) \(kitID): \(barcodeFree.count) barcode-free reads, placed at the default "
              + "\(atDefault.placed) \(atDefault.perBarcode.sorted { $0.key < $1.key }), "
              + "at --overlap \(platform) \(atPlatform.placed) \(atPlatform.perBarcode.sorted { $0.key < $1.key })")
        XCTAssertEqual(atPlatform.placed, 0, "\(name): --overlap \(platform) places no barcode-free read")
        XCTAssertEqual(atDefault.placed, 0, "\(name): the default places no barcode-free read")
        XCTAssertEqual(Array(atPlatform.perBarcode.values), [Self.realReadCount], "\(name): the real reads sit in one barcode at --overlap \(platform): \(atPlatform.perBarcode)")
        XCTAssertEqual(Array(atDefault.perBarcode.values), [Self.realReadCount], "\(name): the real reads sit in one barcode at the default: \(atDefault.perBarcode)")
        // The record of the run without --overlap names the overlap it used and the default it took (ARCH, panel R1).
        let record = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(from: atDefault.output))
        XCTAssertEqual(record.options.explicit["overlap"], .integer(platform), "\(name): \(record.options.explicit)")
        XCTAssertEqual(record.options.defaults["overlap"], .integer(platform), "\(name): \(record.options.defaults)")
        XCTAssertTrue(record.argv.joined(separator: " ").contains("--overlap \(platform)"), "\(name): \(record.argv)")
    }

    /// Native barcoding: each read holds the inner flanks (TTAACCTT ... AAGGTTAA) around random bases, with no barcode.
    func testNativeKitDefaultPlacesNoFlankOnlyRead() async throws {
        let reads = randomSequences(count: 200, length: 300, seed: 11).map {
            PlatformAdapters.ontNativeBarcodeFlank5 + $0 + PlatformAdapters.ontNativeBarcodeFlank3
        }
        try await probe(kitID: "ont-nbd114", barcodeFree: reads, name: "native-flank")
    }

    /// Native barcoding: random bases from the first base on, with no flank and no barcode (BIO, panel R1).
    func testNativeKitDefaultPlacesNoRandomStartRead() async throws {
        let reads = randomSequences(count: 400, length: 300, seed: 13)
        try await probe(kitID: "ont-nbd114", barcodeFree: reads, name: "native-random")
    }

    /// Rapid barcoding: each read holds the transposase mosaic ends around random bases, with no barcode.
    func testRapidKitDefaultPlacesNoFlankOnlyRead() async throws {
        let reads = randomSequences(count: 200, length: 300, seed: 17).map {
            PlatformAdapters.ontTransposaseME + $0 + PlatformAdapters.ontTransposaseMErc
        }
        try await probe(kitID: "ont-rbk114-24", barcodeFree: reads, name: "rapid-flank")
    }

    /// Rapid barcoding: random bases from the first base on, with no flank and no barcode (BIO, panel R1).
    func testRapidKitDefaultPlacesNoRandomStartRead() async throws {
        let reads = randomSequences(count: 400, length: 300, seed: 19)
        try await probe(kitID: "ont-rbk114-24", barcodeFree: reads, name: "rapid-random")
    }
}

/// The stand-in beside the Conformance class, with no tool run: the option is empty when left out, a typed value is
/// kept, and the help gives the default.
final class DemultiplexCLIOverlapDefaultTests: XCTestCase {
    func testTheOptionIsEmptyWhenLeftOutAndTheHelpGivesTheDefault() throws {
        let base = ["reads.fastq", "--kit", "ont-nbd114", "--output", "demux"]
        XCTAssertNil(try FastqDemultiplexSubcommand.parse(base).overlap)
        XCTAssertEqual(try FastqDemultiplexSubcommand.parse(base + ["--overlap", "3"]).overlap, 3)
        let help = FastqDemultiplexSubcommand.helpMessage(columns: 1000)
        XCTAssertTrue(
            help.contains(
                "Cutadapt minimum overlap length (default: the platform's value for an ONT or PacBio kit, 20 for ONT and 14 for "
                    + "PacBio, cut to the shortest barcode's length less 4; 3 for Fluidigm Access Array and every other kit)"
            ),
            help
        )
    }
}
