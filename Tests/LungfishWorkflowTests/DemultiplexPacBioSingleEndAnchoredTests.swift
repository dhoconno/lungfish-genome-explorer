// DemultiplexPacBioSingleEndAnchoredTests.swift - A PacBio single-end kit searches for its barcodes near the read ends
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane HIFI, row HIFI-PACBIO-SINGLE-END-ANYWHERE (ruling HIFI-R items 2, 3 and 8). M13 Universal Primers and a custom
// single-end PacBio kit wrote one bare line for each barcode under `-g`, so Cutadapt took a barcode found anywhere in a
// read. In 15,000-base HiFi reads a 16-barcode kit put 11 of 100 barcoded reads in the wrong sample and 303 of 2,000
// reads with no barcode in samples (probe HIFI). The run and Detect now write `^N{k}` and the barcode for k = 0 to D,
// where D is the typed 5' distance or min(20, 6,000 / lines - 1), whichever is larger. This is the stand-in of
// `DemultiplexPacBioSingleEndHiFiConformanceTests`: it reads the adapter files and runs no real tool. The last test pins
// the bytes other kits wrote at the base 043b91a2b.

import CryptoKit
import Foundation
import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class DemultiplexPacBioSingleEndAnchoredTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "demux-pacbio-single-anchored")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    private func config(
        kit: BarcodeKitDefinition, fivePrime: Int = 0, searchReverseComplement: Bool? = nil,
        sheet: [FASTQSampleBarcodeAssignment] = []
    ) -> DemultiplexConfig {
        DemultiplexConfig(
            inputURL: root.appendingPathComponent("reads.fastq"),
            barcodeKit: kit,
            outputDirectory: root.appendingPathComponent("out", isDirectory: true),
            barcodeLocation: .bothEnds,
            maxDistanceFrom5Prime: fivePrime,
            searchReverseComplement: searchReverseComplement,
            sampleAssignments: sheet
        )
    }

    private func adapterText(_ config: DemultiplexConfig) async throws -> String {
        let work = root.appendingPathComponent("work-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let adapters = try await DemultiplexingPipeline().createAdapterConfiguration(for: config, workDirectory: work)
        return try String(contentsOf: adapters.adapterFASTA, encoding: .utf8)
    }

    private func lines(_ text: String) -> [String] {
        text.split(separator: "\n").map(String.init)
    }

    /// The lines of the ruling, `>name` and `^N{k}X` for k = 0...distance, barcode by barcode.
    private func anchored(_ entries: [(name: String, sequence: String)], upTo distance: Int) -> [String] {
        entries.flatMap { entry in
            (0...distance).flatMap { k in [">\(entry.name)", "^" + (k == 0 ? "" : "N{\(k)}") + entry.sequence.uppercased()] }
        }
    }

    private func kit(_ id: String) throws -> BarcodeKitDefinition {
        try XCTUnwrap(BarcodeKitRegistry.kit(byID: id), id)
    }

    /// A custom single-end PacBio kit: the barcodes of the built-in kit `id` as rows of a definition made on M13 Universal
    /// Primers, the one built-in single-end PacBio kit, as lane PBOV builds it.
    private func customSingleEndKit(from id: String) throws -> BarcodeKitDefinition {
        let rows = try kit(id).barcodes.map { "\($0.id),\($0.i7Sequence)\n" }.joined()
        let custom = try BarcodeKitRegistry.loadCustomKit(text: "# kit: m13-universal-primers\n" + rows, name: "custom-\(id)")
        XCTAssertEqual(custom.platform, .pacbio)
        XCTAssertEqual(custom.pairingMode, .singleEnd)
        return custom
    }

    private func sheet(of kit: BarcodeKitDefinition) -> [FASTQSampleBarcodeAssignment] {
        let (first, second) = (kit.barcodes[0], kit.barcodes[1])
        return [
            FASTQSampleBarcodeAssignment(sampleID: "S1", forwardBarcodeID: first.id, reverseBarcodeID: second.id),
            FASTQSampleBarcodeAssignment(sampleID: "S2", forwardBarcodeID: second.id, reverseBarcodeID: second.id),
        ]
    }

    /// Red at the base, which wrote one bare line for each barcode, found anywhere in a read.
    func testM13AndACustomSingleEndPacBioKitWriteOnlyAnchoredLinesUpTo20Bases() async throws {
        for kit in [try kit("m13-universal-primers"), try customSingleEndKit(from: "pacbio-sequel-16-v3")] {
            let run = config(kit: kit)
            let spec = { (sequence: String) in run.demuxAdapterContext.fivePrimeSpec(barcodeSequence: sequence) }
            let text = try await adapterText(run)
            XCTAssertEqual(lines(text), anchored(kit.barcodes.map { ($0.id, spec($0.i7Sequence)) }, upTo: 20), "\(kit.id), no sheet")

            let sheetText = try await adapterText(config(kit: kit, sheet: sheet(of: kit)))
            let rows = [("S1", spec(kit.barcodes[0].i7Sequence)), ("S2", spec(kit.barcodes[1].i7Sequence))]
            XCTAssertEqual(lines(sheetText), anchored(rows, upTo: 20), "\(kit.id), a single-end sheet")
        }
    }

    /// Red at the base. The window shrinks so the lines fit the cap of 6,000, a typed distance above it is kept, and a typed
    /// distance whose lines pass the cap is refused in words that name it.
    func testTheWindowShrinksToFitTheCapAndATypedDistanceIsKept() async throws {
        let big = try customSingleEndKit(from: "pacbio-sequel-384-v1")
        XCTAssertEqual(big.barcodes.count, 384)
        let bigLines = lines(try await adapterText(config(kit: big)))
        XCTAssertEqual(bigLines.count / 2, 15 * 384, "384 barcodes run at 14 bases, 6,000 / 384 - 1")
        XCTAssertTrue(bigLines.contains { $0.hasPrefix("^N{14}") }, "the window reaches 14")
        XCTAssertFalse(bigLines.contains { $0.hasPrefix("^N{15}") }, "and no further")

        let custom = try customSingleEndKit(from: "pacbio-sequel-16-v3")
        let typed = config(kit: custom, fivePrime: 30)
        let entries = custom.barcodes.map { ($0.id, typed.demuxAdapterContext.fivePrimeSpec(barcodeSequence: $0.i7Sequence)) }
        let typedText = try await adapterText(typed)
        XCTAssertEqual(lines(typedText), anchored(entries, upTo: 30), "a typed 30 runs at 30")
        do {
            _ = try await adapterText(config(kit: custom, fivePrime: 400))
            XCTFail("401 offsets of 16 barcodes are 6,416 lines, past the cap of 6,000")
        } catch DemultiplexError.tooManyOneEndSearchLines(_, let barcodes, let fromThreePrime, let distance, let count) {
            XCTAssertEqual([barcodes, distance, count], [16, 400, 6_416])
            XCTAssertFalse(fromThreePrime, "the lines search the 5' end")
        }
    }

    /// Detect searches a PacBio single-end kit with the lines the run writes (ruling HIFI-R item 3). A stand-in seqkit copies
    /// the reads, and a stand-in cutadapt prints the adapter file it was given and fails.
    func testDetectWritesTheAnchoredLinesTheRunWrites() async throws {
        for kit in [try kit("m13-universal-primers"), try customSingleEndKit(from: "pacbio-sequel-16-v3")] {
            let detect = try await detectAdapterLines(kit)
            let runText = try await adapterText(config(kit: kit))
            XCTAssertEqual(detect, lines(runText), "\(kit.id): Detect searches as the run does")
            XCTAssertTrue(detect.allSatisfy { $0.hasPrefix(">") || $0.hasPrefix("^") }, "\(kit.id): \(detect.prefix(4))")
        }
    }

    /// The SHA-256 of the adapter files other kits wrote at the base 043b91a2b: an ONT single-end kit, Fluidigm Access
    /// Array, a custom symmetric PacBio kit, a Sequel kit with a sheet (the MHC route's) and M13 with reverse complements
    /// off. Green before and after: the fix reaches none of them (ruling HIFI-R items 5 and 8).
    private static let baseHashes: [String: String] = [
        "custom pacbio symmetric": "889308e306b0b5e5a94f98f6a9cc0816d63c632c59ff0fd87b8f12dd53df1387",
        "custom pacbio symmetric sheet": "4deb77be2e9453098f30c1240994d8091b0bbf7090a355d800c8e27d3985a4b9",
        "fluidigm-access-array": "fc9cd55f796c7376d8e9bb334ca43f4801b572ddb53d5dfb6631741a9406c12f",
        "fluidigm-access-array sheet": "09dc1df679be03e98c8998b2ad5f2aaf816b6d2026915640f0184773f65d4513",
        "m13-universal-primers revcomp false": "0fad87e7cee87ba7913e9ae940b09da64724516afddbb5a7deb29f8599542600",
        "m13-universal-primers revcomp false sheet": "7e387872c86fb1a71bd6cd2030e0e63020189a9a253d0145e6fdec4192e400a1",
        "ont-rbk114-24": "75b5c09416f159a948c9b4f371a0996839acbe1df8796fb097cced50675f117f",
        "ont-rbk114-24 5' 3": "75b5c09416f159a948c9b4f371a0996839acbe1df8796fb097cced50675f117f",
        "ont-rbk114-24 sheet": "2c4b4a8b3f3459eeece8ccfe30230378f01a1c35e17030bf5364b9748585e041",
        "pacbio-sequel-16-v3 sheet": "2178afa0195a69b3adacd7eadca8b8c1d4e3bd5f65e9ad3e0af349f688538766",
    ]

    func testOtherKitsWriteTheBytesTheyWroteAtTheBase() async throws {
        let sequel = try kit("pacbio-sequel-16-v3")
        let symmetric = BarcodeKitDefinition(
            id: "custom-pacbio-symmetric", displayName: "Custom PacBio symmetric", vendor: "pacbio", platform: .pacbio,
            pairingMode: .symmetric, barcodes: sequel.barcodes
        )
        let (ont, fluidigm) = (BarcodeKitRegistry.ontRapidBarcoding24, BarcodeKitRegistry.fluidigmAccessArray)
        let m13 = try kit("m13-universal-primers")
        XCTAssertEqual(ont.pairingMode, .singleEnd)
        let cases: [(String, DemultiplexConfig)] = [
            ("ont-rbk114-24", config(kit: ont)),
            ("ont-rbk114-24 5' 3", config(kit: ont, fivePrime: 3)),
            ("ont-rbk114-24 sheet", config(kit: ont, sheet: sheet(of: ont))),
            ("fluidigm-access-array", config(kit: fluidigm)),
            ("fluidigm-access-array sheet", config(kit: fluidigm, sheet: sheet(of: fluidigm))),
            ("custom pacbio symmetric", config(kit: symmetric)),
            ("custom pacbio symmetric sheet", config(kit: symmetric, sheet: sheet(of: symmetric))),
            ("pacbio-sequel-16-v3 sheet", config(kit: sequel, sheet: sheet(of: sequel))),
            ("m13-universal-primers revcomp false", config(kit: m13, searchReverseComplement: false)),
            ("m13-universal-primers revcomp false sheet", config(kit: m13, searchReverseComplement: false, sheet: sheet(of: m13))),
        ]
        var got: [String: String] = [:]
        for (label, config) in cases {
            let text = try await adapterText(config)
            got[label] = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        let listing = got.keys.sorted().map { "\"\($0)\": \"\(got[$0]!)\"," }.joined(separator: "\n")
        XCTAssertEqual(got, Self.baseHashes, "an adapter file of another kit changed:\n\(listing)")
    }

    private func makeManagedTool(_ runnerRoot: URL, environment: String, script: String) throws {
        let directory = runnerRoot.appendingPathComponent(".lungfish/conda/envs/\(environment)/bin", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(environment)
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    /// The lines of the adapter file Detect gave cutadapt for `kit`.
    private func detectAdapterLines(_ kit: BarcodeKitDefinition) async throws -> [String] {
        let runnerRoot = root.appendingPathComponent("tools-\(UUID().uuidString)", isDirectory: true)
        try makeManagedTool(runnerRoot, environment: "seqkit", script: """
            #!/bin/sh
            case "$1" in
              version|--version) echo "seqkit v2.8.2"; exit 0 ;;
              head) cp "$6" "$5"; exit 0 ;;
            esac
            exit 0
            """)
        try makeManagedTool(runnerRoot, environment: "cutadapt", script: """
            #!/bin/sh
            case "$1" in
              --version|version) echo "cutadapt 5.2"; exit 0 ;;
            esac
            for argument in "$@"; do
              case "$argument" in
                file:*) sed 's/^/FASTA /' "${argument#file:}" >&2 ;;
              esac
            done
            exit 3
            """)
        let project = root.appendingPathComponent("Detect-\(UUID().uuidString).lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let input = project.appendingPathComponent("reads.fastq")
        let bases = String(repeating: "ACGTTGCAGGATCCATTGACC", count: 5)
        try "@r1\n\(bases)\n+\n\(String(repeating: "I", count: bases.count))\n".write(to: input, atomically: true, encoding: .utf8)
        let pipeline = DemultiplexingPipeline(
            runner: NativeToolRunner(toolsDirectory: nil, homeDirectory: runnerRoot, appIdentity: .preview),
            cutadaptVersionOverride: "5.2"
        )
        do {
            _ = try await pipeline.scout(inputURL: input, kit: kit, errorRate: 0.15, progress: { _, _ in })
        } catch DemultiplexError.cutadaptFailed(_, let stderr) {
            return stderr.split(separator: "\n").filter { $0.hasPrefix("FASTA ") }.map { String($0.dropFirst(6)) }
        }
        XCTFail("the stand-in cutadapt fails, so Detect must stop with cutadaptFailed")
        return []
    }
}
