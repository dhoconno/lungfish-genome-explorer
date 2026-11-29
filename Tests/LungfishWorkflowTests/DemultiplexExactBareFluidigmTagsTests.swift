// DemultiplexExactBareFluidigmTagsTests.swift - Exact Bare Barcode refuses reads that carry the Fluidigm CS1 or CS2 tag
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane FLD, ruling FLD-BIO section 2. Exact Bare Barcode searches the whole read for every barcode of the kit
// on both strands, and the leftmost hit wins. CS1 holds `TGACGACATG`, the reverse complement of FLD0018, so with a kit that
// holds FLD0018 every CS1-first read went to FLD0018, and with the built-in kit all 3,000 real MHC reads went to wrong samples
// (section 2b). Preflight now reads the first 1,000 reads, counts those that hold a 14-base core of CS1 or CS2 on either
// strand, and refuses at 5% or more before any sample file, in words that name the ONT Fluidigm route (decision (b), 2c).

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class DemultiplexExactBareFluidigmTagsTests: XCTestCase {
    private typealias Pins = ONTFluidigmRoutePinTests

    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "demux-exactbare-fluidigm-tags")
    }

    override func tearDown() {
        if let root { TestTempDirectory.cleanup(root) }
        super.tearDown()
    }

    /// FLD0001 to FLD0048 as a Custom Definition with no `# kit:` line.
    static func fld48Kit() throws -> BarcodeKitDefinition {
        let rows = Pins.listed.map { "\($0.sample),\($0.barcode)" }
        return try BarcodeKitRegistry.loadCustomKit(text: (["id,sequence"] + rows).joined(separator: "\n") + "\n", name: "FLD48")
    }

    /// The ruling's input: `ONT + PE1 + CS1 + 195-base insert + rc(CS2) + barcode as listed + rc(PE2)` for FLD0001 to FLD0010,
    /// once on each strand, 20 reads.
    static func taggedReads() -> [String] {
        (0..<10).map { Pins.ont + Pins.top($0) } + (0..<10).map { Pins.ont + Pins.bottom($0) }
    }

    /// `count` reads of 150 seeded random bases.
    static func randomReads(_ count: Int, seed: UInt64) -> [String] {
        var state = seed
        let letters = Array("ACGT")
        return (0..<count).map { _ in
            String((0..<150).map { _ -> Character in
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return letters[Int((state >> 33) % 4)]
            })
        }
    }

    private func write(_ reads: [String], name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try reads.enumerated().map { "@r\($0.offset)\n\($0.element)\n+\n\(String(repeating: "I", count: $0.element.count))\n" }
            .joined().write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func config(_ input: URL, kit: BarcodeKitDefinition, output: String = "out") -> DemultiplexConfig {
        DemultiplexConfig(
            inputURL: input, barcodeKit: kit, outputDirectory: root.appendingPathComponent(output, isDirectory: true),
            threads: 1, engine: .exactBareBarcode
        )
    }

    private func bundles(in output: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: output.path)) ?? [])
            .filter { $0.hasSuffix(".\(FASTQBundle.directoryExtension)") }
    }

    // MARK: - The red test (section 2c)

    /// At the base the run completed and FLD0018 held the CS1-first reads. It must refuse before any file, in words that say
    /// why and name the ONT Fluidigm route and its command.
    func testExactBareOnFluidigmTaggedReadsIsRefusedBeforeAnyFile() async throws {
        let config = config(try write(Self.taggedReads(), name: "tagged.fastq"), kit: try Self.fld48Kit())
        do {
            let result = try await DemultiplexingPipeline().run(config: config, progress: { _, _ in })
            let counts = result.manifest.barcodes.filter { $0.readCount > 0 }.map { "\($0.barcodeID) \($0.readCount)" }
            XCTFail("Exact Bare ran on Fluidigm-tagged reads and wrote \(counts.sorted())")
        } catch {
            XCTAssertTrue(String(describing: error).hasPrefix("exactBareFluidigmTags("), "\(error)")
            let words = error.localizedDescription
            XCTAssertTrue(words.contains("20 of the first 20 reads carry the Fluidigm CS1 or CS2 tag"), words)
            XCTAssertTrue(words.contains("FLD0018"), words)
            XCTAssertTrue(words.contains("ONT Fluidigm Sample Split"), words)
            XCTAssertTrue(words.contains("lungfish-cli fastq ont-fluidigm-samples"), words)
            XCTAssertTrue(words.contains("--engine header-index"), words)
            XCTAssertTrue(words.contains("nothing was run"), words)
        }
        XCTAssertEqual(bundles(in: config.outputDirectory), [], "a refusal writes no sample file")
    }

    // MARK: - The 5% line

    /// 50 tagged reads of the first 1,000 are refused and 49 are not. Only the first 1,000 reads are read, so 1,000 untagged
    /// reads ahead of 1,000 tagged ones pass. Half the tagged reads carry only CS1 and half only CS2, on either strand.
    func testTheRefusalStartsAtFivePercentOfTheFirstThousandReads() async throws {
        let kit = try Self.fld48Kit()
        let random = Self.randomReads(2_000, seed: 29)
        func tagged(_ index: Int) -> String {
            let tag = index % 2 == 0 ? Pins.cs1 : Pins.reverseComplement(Pins.cs2)
            let read = String(random[index].prefix(60)) + tag + String(random[index].dropFirst(60))
            return index % 4 < 2 ? read : Pins.reverseComplement(read)
        }
        let cases: [(name: String, reads: [String], refused: Bool)] = [
            ("fifty", (0..<1_000).map { $0 < 50 ? tagged($0) : random[$0] }, true),
            ("forty-nine", (0..<1_000).map { $0 < 49 ? tagged($0) : random[$0] }, false),
            ("tagged-after-the-first-thousand", (0..<2_000).map { $0 < 1_000 ? random[$0] : tagged($0) }, false),
        ]
        for item in cases {
            let input = try write(item.reads, name: "\(item.name).fastq")
            do {
                try await DemultiplexingPipeline().preflight(config: config(input, kit: kit, output: item.name))
                XCTAssertFalse(item.refused, "\(item.name): passed")
            } catch {
                XCTAssertTrue(item.refused, "\(item.name): \(error)")
                XCTAssertEqual(String(describing: error), "exactBareFluidigmTags(tagged: 50, read: 1000)", item.name)
            }
        }
    }

    /// Fix-first round. Of the 864 barcodes of the built-in table, only FLD0018 sits in a Fluidigm tag or adapter (CS1, either
    /// strand), so a kit without FLD0018 or its reverse complement is not refused: the 47 others of the 48-plex pass.
    func testAKitWithoutFLD0018IsNotRefused() async throws {
        let rows = Pins.listed.filter { $0.sample != "FLD0018" }.map { "\($0.sample),\($0.barcode)" }
        let kit = try BarcodeKitRegistry.loadCustomKit(text: (["id,sequence"] + rows).joined(separator: "\n") + "\n", name: "FLD47")
        XCTAssertEqual(kit.barcodes.count, 47)
        try await DemultiplexingPipeline().preflight(config: config(try write(Self.taggedReads(), name: "tagged.fastq"), kit: kit))
    }

    /// Reads that carry no Fluidigm tag pass: the SARS-CoV-2 amplicon reads of `Tests/Fixtures/sarscov2` and real ONT reads
    /// of `Tests/Fixtures/ont/nrg1-run`, with the 48 Fluidigm barcodes and with the built-in kit.
    func testAmpliconAndONTFixtureReadsWithoutTheTagsAreNotRefused() async throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures", isDirectory: true)
        let inputs = [
            fixtures.appendingPathComponent("sarscov2/test_1.fastq.gz"),
            fixtures.appendingPathComponent("ont/nrg1-run/fastq_pass/barcode85/nrg1_pass_barcode85_0.fastq.gz"),
        ]
        for input in inputs {
            for kit in [try Self.fld48Kit(), BarcodeKitRegistry.fluidigmAccessArray] {
                try await DemultiplexingPipeline().preflight(config: config(input, kit: kit))
            }
        }
    }
}
