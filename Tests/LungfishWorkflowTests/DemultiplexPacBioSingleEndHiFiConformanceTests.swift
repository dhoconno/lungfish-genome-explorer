// DemultiplexPacBioSingleEndHiFiConformanceTests.swift - PacBio single-end kits on 15,000-base HiFi reads, real cutadapt
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane HIFI, row HIFI-PACBIO-SINGLE-END-ANYWHERE (ruling HIFI-R item 7, probe HIFI). M13 Universal Primers and a custom
// single-end PacBio kit took a barcode found anywhere in a read. At 15,000-base inserts the probe measured 11 of 100
// barcoded reads in another sample and 303 of 2,000 reads with no barcode placed for a kit of the 16 Sequel v3 barcodes,
// and 42 of 2,000 placed for M13, with no words. The reads are built as the probe built them: true reads of the kit's
// first barcode (barcode + 15,000 random bases + reverse complement of the barcode, every second read reverse-complemented)
// and 2,000 random 15,000-base reads with no barcode, from fixed seeds, run as `fastq demultiplex` runs them with no
// option: error rate 0.15, the platform's overlap, Both Ends. Each read keeps its name, so the samples say where each
// kind of read went. The stand-in is `DemultiplexPacBioSingleEndAnchoredTests`.
//
// The test runs the managed cutadapt and seqkit, so it is a Conformance class.

import Foundation
import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class DemultiplexPacBioSingleEndHiFiConformanceTests: XCTestCase {
    private var root: URL!
    private static let insertLength = 15_000
    private static let trueReadCount = 100
    private static let barcodeFreeReadCount = 2_000

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "demux-pacbio-single-hifi")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    private func requireTools() async throws {
        guard await NativeToolRunner.shared.isToolAvailable(.cutadapt),
              await NativeToolRunner.shared.isToolAvailable(.seqkit) else {
            try ToolAvailability.skipOrFail("managed cutadapt or seqkit is not installed")
            return
        }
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

    private func rc(_ sequence: String) -> String { PlatformAdapters.reverseComplement(sequence) }

    private func kit(_ id: String) throws -> BarcodeKitDefinition { try XCTUnwrap(BarcodeKitRegistry.kit(byID: id), id) }

    /// The custom single-end kit of the probe: the 16 Sequel v3 barcodes as rows of a definition made on M13 Universal
    /// Primers, as lane PBOV builds it.
    private func customSingleEndKit() throws -> BarcodeKitDefinition {
        let rows = try kit("pacbio-sequel-16-v3").barcodes.map { "\($0.id),\($0.i7Sequence)\n" }.joined()
        let custom = try BarcodeKitRegistry.loadCustomKit(text: "# kit: m13-universal-primers\n" + rows, name: "custom-pacbio-single")
        XCTAssertEqual(custom.platform, .pacbio)
        XCTAssertEqual(custom.pairingMode, .singleEnd)
        return custom
    }

    /// The probe's true reads of `barcode` (named `true<i>`) and its reads with no barcode (`free<i>`), with the inserts.
    private func probeReads(of barcode: String) -> (reads: [(String, String)], inserts: [String]) {
        let inserts = randomSequences(count: Self.trueReadCount, length: Self.insertLength, seed: 20_261_204)
        let truth = inserts.enumerated().map { index, insert -> (String, String) in
            let read = barcode + insert + rc(barcode)
            return ("true\(index)", index % 2 == 1 ? rc(read) : read)
        }
        let free = randomSequences(count: Self.barcodeFreeReadCount, length: Self.insertLength, seed: 20_261_205)
        return (truth + free.enumerated().map { ("free\($0.offset)", $0.element) }, inserts)
    }

    /// One run of `reads` with `kit`, and each sample's reads by name. A read's name is its header's first word, since
    /// cutadapt adds ` rc` to a read it turned.
    private func demultiplex(
        _ reads: [(String, String)], kit: BarcodeKitDefinition, label: String
    ) async throws -> (input: URL, samples: [String: [String: String]]) {
        let project = root.appendingPathComponent("\(label)/Project.lungfish", isDirectory: true)
        let imports = project.appendingPathComponent("Imports", isDirectory: true)
        try FileManager.default.createDirectory(at: imports, withIntermediateDirectories: true)
        let input = imports.appendingPathComponent("reads.fastq")
        try reads.map { "@\($0.0)\n\($0.1)\n+\n\(String(repeating: "I", count: $0.1.count))\n" }.joined()
            .write(to: input, atomically: true, encoding: .utf8)
        let output = project.appendingPathComponent("Analyses/demux", isDirectory: true)
        let result = try await DemultiplexingPipeline().run(
            config: DemultiplexConfig(
                inputURL: input, barcodeKit: kit, outputDirectory: output, barcodeLocation: .bothEnds, errorRate: 0.15,
                minimumOverlap: kit.defaultMinimumOverlap, trimBarcodes: true, threads: 4
            ),
            progress: { _, _ in }
        )
        var samples: [String: [String: String]] = [:]
        for barcode in result.manifest.barcodes where barcode.readCount > 0 {
            let bundle = output.appendingPathComponent(barcode.bundleRelativePath, isDirectory: true)
            let files = try FileManager.default.subpathsOfDirectory(atPath: bundle.path)
                .filter { $0.hasSuffix(".fastq") || $0.hasSuffix(".fastq.gz") || $0.hasSuffix(".fq.gz") }
            for file in files {
                for record in try ClassifierParityFixtures.fastqRecords(bundle.appendingPathComponent(file)) {
                    let name = String(record[0].dropFirst().prefix { !$0.isWhitespace })
                    samples[barcode.barcodeID, default: [:]][name] = record[1]
                }
            }
        }
        return (input, samples)
    }

    /// Where the probe's reads went: true reads in `own` and elsewhere, those in `own` holding their whole insert, and the
    /// reads with no barcode placed.
    private func tally(
        _ samples: [String: [String: String]], own: String, inserts: [String]
    ) -> (own: Int, whole: Int, elsewhere: Int, freePlaced: Int, freeSamples: Int) {
        var (inOwn, whole, elsewhere, placed, freeSamples) = (0, 0, 0, 0, 0)
        for (sample, reads) in samples {
            let truth = reads.filter { $0.key.hasPrefix("true") }
            let free = reads.count - truth.count
            placed += free
            freeSamples += free > 0 ? 1 : 0
            guard sample == own else { elsewhere += truth.count; continue }
            inOwn += truth.count
            for (name, sequence) in truth {
                guard let index = Int(name.dropFirst(4)) else { continue }
                if sequence.contains(inserts[index]) || sequence.contains(rc(inserts[index])) { whole += 1 }
            }
        }
        return (inOwn, whole, elsewhere, placed, freeSamples)
    }

    /// Detect's hits for each barcode on the run's input, which must equal the run's split (ruling HIFI-R Q3).
    private func detectCounts(_ input: URL, kit: BarcodeKitDefinition) async throws -> [String: Int] {
        let detected = try await DemultiplexingPipeline().scout(inputURL: input, kit: kit, errorRate: 0.15, progress: { _, _ in })
        return Dictionary(detected.detections.filter { $0.hitCount > 0 }.map { ($0.barcodeID, $0.hitCount) }, uniquingKeysWith: +)
    }

    /// (a) Red at the base: the probe put 11 of 100 true reads in another sample and placed 303 of 2,000 reads with no barcode.
    func testACustomSingleEndKitPutsEveryBarcodedReadWholeInItsOwnSampleAndAlmostNoReadWithNoBarcode() async throws {
        try await requireTools()
        let kit = try customSingleEndKit()
        let first = kit.barcodes[0]
        let probe = probeReads(of: first.i7Sequence)
        let run = try await demultiplex(probe.reads, kit: kit, label: "custom")
        let got = tally(run.samples, own: first.id, inserts: probe.inserts)
        print("PROBE HIFI (a) custom single-end: true in own \(got.own) (whole \(got.whole)), elsewhere \(got.elsewhere), "
              + "barcode-free placed \(got.freePlaced) of \(Self.barcodeFreeReadCount) in \(got.freeSamples) samples")
        XCTAssertEqual(got.elsewhere, 0, "true reads in another sample")
        XCTAssertEqual(got.own, Self.trueReadCount, "true reads in their own sample")
        XCTAssertEqual(got.whole, Self.trueReadCount, "true reads with their whole insert")
        XCTAssertLessThanOrEqual(got.freePlaced, 2, "barcode-free reads put in a sample")
        let split = run.samples.mapValues(\.count)
        let detect = try await detectCounts(run.input, kit: kit)
        XCTAssertEqual(detect, split, "Detect counts the reads the run splits")
    }

    /// (b) Red at the base: the probe and the published 2026.11.24 CLI placed 42 of 2,000 reads with no barcode.
    func testM13PutsEveryBarcodedReadInM13FAndAtMostOneReadWithNoBarcode() async throws {
        try await requireTools()
        let kit = try kit("m13-universal-primers")
        let first = kit.barcodes[0]
        let probe = probeReads(of: first.i7Sequence)
        let run = try await demultiplex(probe.reads, kit: kit, label: "m13")
        let got = tally(run.samples, own: first.id, inserts: probe.inserts)
        print("PROBE HIFI (b) M13: true in own \(got.own) (whole \(got.whole)), elsewhere \(got.elsewhere), "
              + "barcode-free placed \(got.freePlaced) of \(Self.barcodeFreeReadCount)")
        XCTAssertLessThanOrEqual(got.freePlaced, 1, "barcode-free reads put in a sample")
        XCTAssertEqual(got.own, Self.trueReadCount, "true reads in M13F")
        let detect = try await detectCounts(run.input, kit: kit)
        XCTAssertEqual(detect, run.samples.mapValues(\.count), "Detect counts the reads the run splits")
    }

    /// (c) A guard of the window: barcodes that start 0, 1, 2, 5, 10, 16 and 20 bases into a read, on either strand, and
    /// M13F behind a 16-base PacBio barcode, each in its own sample.
    func testBarcodesUpTo20BasesInAndM13FBehindABarcodeAreAllPlaced() async throws {
        try await requireTools()
        let custom = try customSingleEndKit()
        let inserts = randomSequences(count: 66, length: Self.insertLength, seed: 20_261_206)
        let leads = randomSequences(count: 56, length: 20, seed: 20_261_207)
        var reads: [(String, String)] = []
        var expected: [String: String] = [:]
        for (step, offset) in [0, 1, 2, 5, 10, 16, 20].enumerated() {
            for index in (step * 8)..<(step * 8 + 8) {
                let barcode = custom.barcodes[index % custom.barcodes.count]
                let read = String(leads[index].prefix(offset)) + barcode.i7Sequence + inserts[index]
                reads.append(("guard\(index)-at\(offset)", index % 2 == 1 ? rc(read) : read))
                expected["guard\(index)-at\(offset)"] = barcode.id
            }
        }
        let m13 = try kit("m13-universal-primers")
        let sequel = try kit("pacbio-sequel-16-v3").barcodes
        var m13Reads: [(String, String)] = []
        for index in 0..<10 {
            let read = sequel[index].i7Sequence + m13.barcodes[0].i7Sequence + inserts[56 + index]
            m13Reads.append(("m13f\(index)-behind-\(sequel[index].id)", index % 2 == 1 ? rc(read) : read))
        }
        var wrong: [String] = []
        let run = try await demultiplex(reads, kit: custom, label: "guard-custom")
        let placed = run.samples.flatMap { sample, held in held.keys.map { ($0, sample) } }
        let at = Dictionary(placed, uniquingKeysWith: { first, _ in first })
        for (name, barcode) in expected.sorted(by: { $0.key < $1.key }) where at[name] != barcode {
            wrong.append("\(name) in \(at[name] ?? "Unassigned"), not \(barcode)")
        }
        let m13Run = try await demultiplex(m13Reads, kit: m13, label: "guard-m13")
        for (name, _) in m13Reads where m13Run.samples[m13.barcodes[0].id]?[name] == nil {
            let sample = m13Run.samples.first { $0.value[name] != nil }?.key
            wrong.append("\(name) in \(sample ?? "Unassigned"), not \(m13.barcodes[0].id)")
        }
        print("PROBE HIFI (c) guard: \(reads.count + m13Reads.count - wrong.count) of \(reads.count + m13Reads.count) placed right")
        XCTAssertEqual(wrong, [], "reads with a barcode a few bases in went elsewhere")
    }

    /// (d) A guard, green before and after: a custom symmetric kit, whose second pass needs both ends, stays at noise.
    func testACustomSymmetricPacBioKitStaysAtNoise() async throws {
        try await requireTools()
        let sequel = try kit("pacbio-sequel-16-v3")
        let kit = BarcodeKitDefinition(
            id: "custom-pacbio-symmetric", displayName: "Custom PacBio symmetric", vendor: "pacbio", platform: .pacbio,
            pairingMode: .symmetric, barcodes: sequel.barcodes
        )
        let first = kit.barcodes[0]
        let probe = probeReads(of: first.i7Sequence)
        let run = try await demultiplex(probe.reads, kit: kit, label: "symmetric")
        let got = tally(run.samples, own: first.id, inserts: probe.inserts)
        print("PROBE HIFI (d) symmetric: true in own \(got.own), elsewhere \(got.elsewhere), "
              + "barcode-free placed \(got.freePlaced) of \(Self.barcodeFreeReadCount)")
        XCTAssertEqual(got.elsewhere, 0, "true reads in another sample")
        XCTAssertLessThanOrEqual(got.freePlaced, 1, "barcode-free reads put in a sample")
    }
}
