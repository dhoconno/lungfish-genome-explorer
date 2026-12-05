// DemultiplexCLIPacBioOverlapDefaultConformanceTests.swift - lungfish-cli fastq demultiplex searches a PacBio kit at the
// platform's overlap when --overlap is left out
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane PBOV, DEMUX-PACBIO-FULL-CONSTRUCT-OVERLAP-3 (ruling PRB5-A, panel P5 row P4). With --overlap left out, and so with
// the dialog's Min Overlap blank, a PacBio kit that searches the whole construct at both read ends was searched at 3. Reads
// with no barcode went into samples, and with a single-end kit's `--times 2` some reads with a barcode went into the wrong
// sample. Plans and Detect search the same kit at the platform's overlap (14, cut to the shortest barcode less 4).
//
// The read sets are built as PRB5-A built them: true reads of the kit's first barcode (barcode + 300 random bases +
// reverse complement of the barcode, every second read reverse-complemented) and random 300-base reads with no barcode.
// Each set runs on its own, so the manifest's counts say where each kind of read went.
//
// The test runs the managed cutadapt and seqkit, so it is a Conformance class.

import ArgumentParser
import Foundation
import XCTest
@testable import LungfishCLI
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class DemultiplexCLIPacBioOverlapDefaultConformanceTests: XCTestCase {
    private var root: URL!
    private static let trueReadCount = 100
    private static let barcodeFreeReadCount = 2_000
    /// PRB5-A measured 2 of 2,000 (M13, overlap 13) and 3 of 2,000 (custom single-end, overlap 12) at the plan's overlap,
    /// against 206 and 584 at 3. A quarter of a percent holds either with room for another random set.
    private static let barcodeFreeBound = 5

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "demultiplex-cli-pacbio-overlap")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    private func requireTools() async throws {
        guard await NativeToolRunner.shared.isToolAvailable(.cutadapt),
              await NativeToolRunner.shared.isToolAvailable(.seqkit) else {
            try ToolAvailability.skipOrFail("managed cutadapt or seqkit is not installed")
        }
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

    /// True reads of `barcode`, as PRB5-A wrote them.
    private func trueReads(of barcode: String) -> [String] {
        randomSequences(count: Self.trueReadCount, length: 300, seed: 7).enumerated().map { index, insert in
            let read = barcode + insert + PlatformAdapters.reverseComplement(barcode)
            return index % 2 == 1 ? PlatformAdapters.reverseComplement(read) : read
        }
    }

    private var barcodeFreeReads: [String] {
        randomSequences(count: Self.barcodeFreeReadCount, length: 300, seed: 11)
    }

    /// A custom single-end PacBio kit: the 16 Sequel v3 barcodes as rows of a definition made on M13 Universal Primers, the
    /// one built-in single-end PacBio kit, which the definition's `# kit:` line names.
    private func customSingleEndPacBioKit() throws -> (path: String, firstBarcode: BarcodeEntry) {
        let sequel = try XCTUnwrap(BarcodeKitRegistry.kit(byID: "pacbio-sequel-16-v3"))
        let rows = sequel.barcodes.map { "\($0.id),\($0.i7Sequence)\n" }.joined()
        let url = root.appendingPathComponent("custom-pacbio-single.csv")
        try ("# kit: m13-universal-primers\n" + rows).write(to: url, atomically: true, encoding: .utf8)
        let kit = try BarcodeKitRegistry.loadCustomKit(data: Data(contentsOf: url), name: "custom-pacbio-single")
        XCTAssertEqual(kit.platform, .pacbio)
        XCTAssertEqual(kit.pairingMode, .singleEnd)
        XCTAssertTrue(kit.searchesFullPlatformConstruct)
        return (url.path, try XCTUnwrap(sequel.barcodes.first))
    }

    /// Runs `fastq demultiplex` on `reads`, and returns the reads each barcode holds and the run's record.
    private func demultiplex(
        _ reads: [String], kit: String, overlap: Int?, extra: [String] = [], label: String
    ) async throws -> (perBarcode: [String: Int], record: ProvenanceEnvelope) {
        let project = root.appendingPathComponent("\(label)/Project.lungfish", isDirectory: true)
        let imports = project.appendingPathComponent("Imports", isDirectory: true)
        try FileManager.default.createDirectory(at: imports, withIntermediateDirectories: true)
        let input = imports.appendingPathComponent("reads.fastq")
        try reads.enumerated().map { record("r\($0.offset)", $0.element) }.joined()
            .write(to: input, atomically: true, encoding: .utf8)
        let output = project.appendingPathComponent("Analyses/demux", isDirectory: true)

        var arguments = [input.path, "--kit", kit, "--output", output.path] + extra
        if let overlap { arguments += ["--overlap", String(overlap)] }
        var command = try FastqDemultiplexSubcommand.parse(arguments)
        try await command.run()

        let manifest = try XCTUnwrap(DemultiplexManifest.load(from: output))
        var perBarcode: [String: Int] = [:]
        for barcode in manifest.barcodes where barcode.readCount > 0 {
            perBarcode[barcode.barcodeID] = barcode.readCount
        }
        return (perBarcode, try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(from: output)))
    }

    private func recordedOverlap(_ record: ProvenanceEnvelope) -> String? {
        guard let at = record.argv.firstIndex(of: "--overlap"), at + 1 < record.argv.count else { return nil }
        return record.argv[at + 1]
    }

    /// M13 Universal Primers with no `--overlap`: PRB5-A put 206 of 2,000 barcode-free reads in a sample at 3, and 2 at 13.
    func testM13WithNoOverlapPutsAlmostNoBarcodeFreeReadInASample() async throws {
        try await requireTools()
        let kit = try XCTUnwrap(BarcodeKitRegistry.kit(byID: "m13-universal-primers"))
        let free = try await demultiplex(barcodeFreeReads, kit: kit.id, overlap: nil, label: "m13-free")
        let placed = free.perBarcode.values.reduce(0, +)
        let truth = try await demultiplex(trueReads(of: kit.barcodes[0].i7Sequence), kit: kit.id, overlap: nil, label: "m13-true")
        print("PROBE m13 no --overlap: barcode-free placed \(placed) of \(Self.barcodeFreeReadCount) "
              + "\(free.perBarcode.sorted { $0.key < $1.key }), true reads \(truth.perBarcode.sorted { $0.key < $1.key }), "
              + "recorded --overlap \(recordedOverlap(free.record) ?? "none")")
        XCTAssertLessThanOrEqual(placed, Self.barcodeFreeBound, "barcode-free reads put in a sample: \(free.perBarcode)")
        XCTAssertEqual(truth.perBarcode, ["M13F": Self.trueReadCount], "the true reads sit in their own sample")
        XCTAssertEqual(recordedOverlap(free.record), String(kit.platform.recommendedMinimumOverlap), "\(free.record.argv)")
        XCTAssertEqual(free.record.options.explicit["overlap"], .integer(kit.platform.recommendedMinimumOverlap))
    }

    /// A custom single-end PacBio kit with no `--overlap`: PRB5-A put 28 of 100 true reads in another sample at 3, and 0 at
    /// 12. The second round of `--times 2` took a 3-base match at the insert start, and cutadapt names a read by its last.
    func testACustomSingleEndPacBioKitWithNoOverlapPutsNoTrueReadInAnotherSample() async throws {
        try await requireTools()
        let custom = try customSingleEndPacBioKit()
        let truth = try await demultiplex(trueReads(of: custom.firstBarcode.i7Sequence), kit: custom.path, overlap: nil, label: "pb-true")
        let elsewhere = truth.perBarcode.filter { $0.key != custom.firstBarcode.id }.values.reduce(0, +)
        let free = try await demultiplex(barcodeFreeReads, kit: custom.path, overlap: nil, label: "pb-free")
        let placed = free.perBarcode.values.reduce(0, +)
        print("PROBE custom single-end PacBio no --overlap: true reads in another sample \(elsewhere) of \(Self.trueReadCount) "
              + "\(truth.perBarcode.sorted { $0.key < $1.key }), barcode-free placed \(placed) of \(Self.barcodeFreeReadCount), "
              + "recorded --overlap \(recordedOverlap(truth.record) ?? "none")")
        XCTAssertEqual(elsewhere, 0, "true reads in another sample: \(truth.perBarcode)")
        XCTAssertEqual(truth.perBarcode[custom.firstBarcode.id], Self.trueReadCount, "\(truth.perBarcode)")
        // 16 barcodes give eight times the chance lines of M13's two. This set placed 7 at 13 (PRB5-A's placed 3 at 12), so
        // the bound is half a percent, against 601 at 3. The chance floor does not check a PacBio kit (PRB5-A item 5, backlog).
        XCTAssertLessThanOrEqual(placed, 10, "barcode-free reads put in a sample: \(free.perBarcode)")
    }

    /// A typed `--overlap 3` on a PacBio kit runs at 3 and says so. Until lane HIFI it placed PRB5-A's chance matches (206 of
    /// 2,000). M13 now searches each primer whole within the first 20 bases of either end (ruling HIFI-R item 2, Q2), so
    /// the overlap no longer adds end partials and almost no read with no barcode is placed.
    func testATypedOverlapOf3OnAPacBioKitStillRunsAt3() async throws {
        try await requireTools()
        let free = try await demultiplex(barcodeFreeReads, kit: "m13-universal-primers", overlap: 3, label: "m13-typed-3")
        let placed = free.perBarcode.values.reduce(0, +)
        print("PROBE m13 --overlap 3: barcode-free placed \(placed) of \(Self.barcodeFreeReadCount)")
        XCTAssertLessThanOrEqual(placed, Self.barcodeFreeBound, "barcode-free reads put in a sample: \(free.perBarcode)")
        XCTAssertEqual(recordedOverlap(free.record), "3", "\(free.record.argv)")
        XCTAssertEqual(free.record.options.explicit["overlap"], .integer(3))
    }

    /// Green before and after: Fluidigm Access Array with no `--overlap` still runs and records 3 (D6 byte identity, P4b).
    func testFluidigmWithNoOverlapStillRecords3() async throws {
        try await requireTools()
        let kit = BarcodeKitRegistry.fluidigmAccessArray
        let run = try await demultiplex(
            Array(trueReads(of: kit.barcodes[0].i7Sequence).prefix(20)), kit: kit.id, overlap: nil,
            extra: ["--keep-unchecked-samples"], label: "fluidigm"
        )
        XCTAssertEqual(recordedOverlap(run.record), "3", "\(run.record.argv)")
        XCTAssertEqual(run.record.options.explicit["overlap"], .integer(3))
        XCTAssertEqual(run.record.options.defaults["overlap"], .integer(3))
    }
}

/// The stand-in beside the Conformance class, with no tool run: the overlap a run without `--overlap` takes, per kit, and the
/// effective overlap `DemultiplexConfig` cuts it to.
final class DemultiplexCLIPacBioOverlapDefaultTests: XCTestCase {
    private func kit(_ id: String) throws -> BarcodeKitDefinition { try XCTUnwrap(BarcodeKitRegistry.kit(byID: id), id) }

    func testEveryPacBioKitTakesThePlatformsOverlapAndFluidigmAndIlluminaKeep3() throws {
        XCTAssertEqual(try kit("m13-universal-primers").defaultMinimumOverlap, 14)
        XCTAssertEqual(try kit("pacbio-sequel-16-v3").defaultMinimumOverlap, 14, "combinatorialDual moves too (ARCH P4)")
        XCTAssertEqual(try kit("pacbio-sequel-96-v2").defaultMinimumOverlap, 14)
        XCTAssertEqual(try kit("ont-nbd114").defaultMinimumOverlap, 20, "the ONT rule of W3C-2 row 1")
        XCTAssertEqual(try kit("fluidigm-access-array").defaultMinimumOverlap, 3, "Fluidigm keeps 3 (P4b, D6)")
        XCTAssertEqual(try kit("truseq-single-a").defaultMinimumOverlap, 3, "Illumina keeps 3")
        let m13 = try kit("m13-universal-primers")
        let config = DemultiplexConfig(
            inputURL: URL(fileURLWithPath: "/tmp/reads.fastq"), barcodeKit: m13,
            outputDirectory: URL(fileURLWithPath: "/tmp/demux"), minimumOverlap: m13.defaultMinimumOverlap
        )
        XCTAssertEqual(config.effectiveMinimumOverlap, 13, "17-base primers run at 17 less 4")
    }
}
