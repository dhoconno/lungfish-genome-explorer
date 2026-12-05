// DemultiplexSheetAnchoredTests.swift - A dual sample sheet read on one strand is searched at the read ends
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W10-1, row DEMUX-SHEET-UNANCHORED (ruling BIO-a L3). The dual sample-sheet arm of
// `createAdapterConfiguration` wrote `fwd...rc(rev)` and `rev...rc(fwd)` with no anchor on every platform and ignored
// `--location`, so on a platform that reads one strand Cutadapt searched each side anywhere in the read (the
// unanchored form placed 8.1% to 11.3% of real reads with no barcode at error 0, cutadapt 5.2). On such a platform the
// arm now writes the anchored lines of DEMUX-DUAL-ANCHOR, `^N{a}fwd...rc(rev)N{b}$` and the other strand, at the
// location the run names. Long-read lines stay as they were, and the second test pins their bytes, with Fluidigm's.

import CryptoKit
import Foundation
import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class DemultiplexSheetAnchoredTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "demux-sheet-anchored")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    private func adapterText(_ config: DemultiplexConfig) async throws -> String {
        let work = root.appendingPathComponent("work-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let adapters = try await DemultiplexingPipeline().createAdapterConfiguration(for: config, workDirectory: work)
        return try String(contentsOf: adapters.adapterFASTA, encoding: .utf8)
    }

    private func specs(_ text: String) -> [String] {
        text.split(separator: "\n").filter { !$0.hasPrefix(">") }.map(String.init)
    }

    private func config(
        kit: BarcodeKitDefinition, location: BarcodeLocation = .bothEnds, fivePrime: Int = 0, threePrime: Int = 0,
        searchReverseComplement: Bool? = nil, sheet: [FASTQSampleBarcodeAssignment]
    ) -> DemultiplexConfig {
        DemultiplexConfig(
            inputURL: root.appendingPathComponent("reads.fastq"),
            barcodeKit: kit,
            outputDirectory: root.appendingPathComponent("out", isDirectory: true),
            barcodeLocation: location,
            maxDistanceFrom5Prime: fivePrime,
            maxDistanceFrom3Prime: threePrime,
            searchReverseComplement: searchReverseComplement,
            sampleAssignments: sheet
        )
    }

    private func customDual(_ pairing: BarcodePairingMode) -> BarcodeKitDefinition {
        BarcodeKitDefinition(
            id: "custom-dual-sheet", displayName: "Custom dual", vendor: "custom", kitType: .custom,
            isDualIndexed: true, pairingMode: pairing,
            barcodes: [BarcodeEntry(id: "P01", i7Sequence: "ACGTACGTAC", i5Sequence: "TTGGCCAAGG")]
        )
    }

    func testAOneStrandDualSheetWritesAnchoredLinesAndObeysTheLocation() async throws {
        let sheet = [FASTQSampleBarcodeAssignment(sampleID: "S1", forwardSequence: "ACGTACGTAC", reverseSequence: "TTGGCCAAGG")]
        // The strand as written reads fwd ... rc(rev), and the other strand reads rev ... rc(fwd).
        let (front, back) = ("ACGTACGTAC", "CCTTGGCCAA")
        let (otherFront, otherBack) = ("TTGGCCAAGG", "GTACGTACGT")
        let expected: [(BarcodeLocation, Int, Int, Set<String>)] = [
            (.bothEnds, 0, 0, ["^\(front)...\(back)$", "^\(otherFront)...\(otherBack)$"]),
            (.bothEnds, 1, 1, [
                "^\(front)...\(back)$", "^\(front)...\(back)N{1}$", "^N{1}\(front)...\(back)$", "^N{1}\(front)...\(back)N{1}$",
                "^\(otherFront)...\(otherBack)$", "^\(otherFront)...\(otherBack)N{1}$",
                "^N{1}\(otherFront)...\(otherBack)$", "^N{1}\(otherFront)...\(otherBack)N{1}$",
            ]),
            (.fivePrime, 1, 0, [
                "^\(front)...\(back)", "^N{1}\(front)...\(back)", "^\(otherFront)...\(otherBack)", "^N{1}\(otherFront)...\(otherBack)",
            ]),
            (.threePrime, 0, 1, [
                "\(front)...\(back)$", "\(front)...\(back)N{1}$", "\(otherFront)...\(otherBack)$", "\(otherFront)...\(otherBack)N{1}$",
            ]),
        ]
        for kit in [customDual(.fixedDual), customDual(.combinatorialDual)] {
            XCTAssertFalse(kit.platform.readsCanBeReverseComplemented, "the kit is read on one strand")
            for (location, fivePrime, threePrime, lines) in expected {
                let text = try await adapterText(
                    config(kit: kit, location: location, fivePrime: fivePrime, threePrime: threePrime, sheet: sheet)
                )
                let label = "\(kit.pairingMode) at \(location) \(fivePrime)/\(threePrime)"
                XCTAssertEqual(Set(specs(text)), lines, "\(label): got \(specs(text))")
                XCTAssertEqual(specs(text).count, lines.count, "\(label): one line each")
                XCTAssertTrue(text.split(separator: "\n").filter { $0.hasPrefix(">") }.allSatisfy { $0 == ">S1" }, label)
            }
        }
    }

    /// The bytes of the adapter files the long-read routes wrote at the base, Fluidigm and the ONT/PacBio sample sheet that
    /// the MHC genotyping route passes among them. A long-read line keeps its form (ruling BIO-a L3, the lane's hard rule).
    private static let longReadAdapterHashes: [String: String] = [
        "fluidigm-access-array revcomp false": "c988f4252e03104115a1852f94c68bff84b2d3bde594a4034b652efbbfc345a9",
        "fluidigm-access-array revcomp true": "fc9cd55f796c7376d8e9bb334ca43f4801b572ddb53d5dfb6631741a9406c12f",
        "fluidigm-access-array sheet revcomp false": "2ebaa8f32e7d14089fca8f6ca40d1ec6ccccd02d0a7895085afe01c9436296ea",
        "fluidigm-access-array sheet revcomp true": "09dc1df679be03e98c8998b2ad5f2aaf816b6d2026915640f0184773f65d4513",
        "m13-universal-primers revcomp false": "0fad87e7cee87ba7913e9ae940b09da64724516afddbb5a7deb29f8599542600",
        // Lane HIFI moved M13 with reverse complements on to anchored lines (ruling HIFI-R item 2), so its two files changed.
        "m13-universal-primers revcomp true": "1a3b6aa7b3922f1b3d58de5e7f2ca206fa25c0cef723468025ca90e9f22e26d6",
        "m13-universal-primers sheet revcomp false": "7e387872c86fb1a71bd6cd2030e0e63020189a9a253d0145e6fdec4192e400a1",
        "m13-universal-primers sheet revcomp true": "bf359cdebad5d7930d3e5e3903be05f7566b7fe8831012a28f528d0340cd6389",
        "ont-16s114-24 revcomp false": "73ea6adece05004b0f05a0bf5b168c4fbab5e71f2afef1e4b96ea08cf9ccae15",
        "ont-16s114-24 revcomp true": "eba804187e5d8fe5c72fbdf8b2c14c03e76c041521a1b9a14f1d785a9c8b2276",
        "ont-16s114-24 sheet revcomp false": "3904162020178b8bc00559a64da09cac3aafd837c620f45c3b67987669460c2b",
        "ont-16s114-24 sheet revcomp true": "cce65e7e9d8bdef03d3f750448520b7b3c5a848aaa23a1480ad65745bfc52858",
        "ont-nbd104 revcomp false": "c2330ba802e9d6e1588086dc327b958e0a668d3eb5fb3f552abbb99683b35ca2",
        "ont-nbd104 revcomp true": "121680f626d3490cab40a17e29b59e32ec4891b121679e688cb6b3005693bf41",
        "ont-nbd104 sheet revcomp false": "7ec1aed70aab6794c81161f55d40b15a57dfbc0123ee940a6a5f60dcf8434f2b",
        "ont-nbd104 sheet revcomp true": "1dfffce98e8e632ecd1d40e945becf2707daa411c553448c9e612582a639d178",
        "ont-nbd104-114 revcomp false": "50404ac9c6f22e3a84e36ccc76e4d30aa32036eaebfa74272403ebdedbae8cfb",
        "ont-nbd104-114 revcomp true": "c3f0fe439c568f523816d5152897e2a9f85a33f1c7c7c294c060cf9a43c60fbe",
        "ont-nbd104-114 sheet revcomp false": "7ec1aed70aab6794c81161f55d40b15a57dfbc0123ee940a6a5f60dcf8434f2b",
        "ont-nbd104-114 sheet revcomp true": "1dfffce98e8e632ecd1d40e945becf2707daa411c553448c9e612582a639d178",
        "ont-nbd114 revcomp false": "9d15b1c4882195987f59fdf4d49a28998e7a69079f14c77ea322cbd2642a3c7d",
        "ont-nbd114 revcomp true": "b94fd731f76b73d993942e24234812582205f4b02c360475ee444e7b9a1e092d",
        "ont-nbd114 sheet revcomp false": "0745fb022cf4e3768f99ede8a06ed80a6ef2e1c681734ac8264fbd9bd81b849f",
        "ont-nbd114 sheet revcomp true": "960e72e8baaec0e8327147cc54b795df3597cc293638f9c79ca5f1e93f0a6142",
        "ont-nbd114-96 revcomp false": "0e52e21ba707ef2b9e23965d04866b012bd90322e36c26e625fa997760bc80ea",
        "ont-nbd114-96 revcomp true": "0aa09062c9568f39c29ac0d803a790c04a1f4afe10f068c53fd87b1cb1e91b1f",
        "ont-nbd114-96 sheet revcomp false": "7ec1aed70aab6794c81161f55d40b15a57dfbc0123ee940a6a5f60dcf8434f2b",
        "ont-nbd114-96 sheet revcomp true": "1dfffce98e8e632ecd1d40e945becf2707daa411c553448c9e612582a639d178",
        "ont-pbc096 revcomp false": "a3d52637a6a5dfd9d1493d5693ac5a71158bbe4e9eacc6202c58027e3ce46d6a",
        "ont-pbc096 revcomp true": "1b4203f4068cc850fa8a3ffd61662f1ae3a43b690f236731f1aa456e45da1038",
        "ont-pbc096 sheet revcomp false": "3904162020178b8bc00559a64da09cac3aafd837c620f45c3b67987669460c2b",
        "ont-pbc096 sheet revcomp true": "cce65e7e9d8bdef03d3f750448520b7b3c5a848aaa23a1480ad65745bfc52858",
        "ont-rab204-214 revcomp false": "73ea6adece05004b0f05a0bf5b168c4fbab5e71f2afef1e4b96ea08cf9ccae15",
        "ont-rab204-214 revcomp true": "eba804187e5d8fe5c72fbdf8b2c14c03e76c041521a1b9a14f1d785a9c8b2276",
        "ont-rab204-214 sheet revcomp false": "3904162020178b8bc00559a64da09cac3aafd837c620f45c3b67987669460c2b",
        "ont-rab204-214 sheet revcomp true": "cce65e7e9d8bdef03d3f750448520b7b3c5a848aaa23a1480ad65745bfc52858",
        "ont-rbk004 revcomp false": "01ef5c041b0042bde288c59e9c92f05c554a21db3b8764506eff0da6cc452fbc",
        "ont-rbk004 revcomp true": "96fbae74ba275ab04bf0c750ff78d2444b023dba7401e6e40efdec154e33840e",
        "ont-rbk004 sheet revcomp false": "fbd128f949c3c2c341ffadef6c551a22c19eac3158b25dfb045447603010500c",
        "ont-rbk004 sheet revcomp true": "2c4b4a8b3f3459eeece8ccfe30230378f01a1c35e17030bf5364b9748585e041",
        "ont-rbk114-24 revcomp false": "c0ec7a787506cea436b1609a906a7c55b3d039c2ec0afdcf9f44e017e35bb5c8",
        "ont-rbk114-24 revcomp true": "75b5c09416f159a948c9b4f371a0996839acbe1df8796fb097cced50675f117f",
        "ont-rbk114-24 sheet revcomp false": "fbd128f949c3c2c341ffadef6c551a22c19eac3158b25dfb045447603010500c",
        "ont-rbk114-24 sheet revcomp true": "2c4b4a8b3f3459eeece8ccfe30230378f01a1c35e17030bf5364b9748585e041",
        "ont-rbk114-96 revcomp false": "63a11224bc9d75a0ef80818ff6bfe201e20a205514c60c72de90e4993d44c420",
        "ont-rbk114-96 revcomp true": "efda9496b0bd1b9c1a04c235b870371ac62f2b961987d9435b055a3eaa80cd89",
        "ont-rbk114-96 sheet revcomp false": "fbd128f949c3c2c341ffadef6c551a22c19eac3158b25dfb045447603010500c",
        "ont-rbk114-96 sheet revcomp true": "2c4b4a8b3f3459eeece8ccfe30230378f01a1c35e17030bf5364b9748585e041",
        "pacbio-sequel-16-v3 sheet revcomp false": "2178afa0195a69b3adacd7eadca8b8c1d4e3bd5f65e9ad3e0af349f688538766",
        "pacbio-sequel-16-v3 sheet revcomp true": "2178afa0195a69b3adacd7eadca8b8c1d4e3bd5f65e9ad3e0af349f688538766",
        "pacbio-sequel-384-v1 sheet revcomp false": "729b2360eac22c10414ab8ed60e2e84b0f6277ebf3a6c0ff5d6701ac9ceb969a",
        "pacbio-sequel-384-v1 sheet revcomp true": "729b2360eac22c10414ab8ed60e2e84b0f6277ebf3a6c0ff5d6701ac9ceb969a",
        "pacbio-sequel-96-v2 sheet revcomp false": "729b2360eac22c10414ab8ed60e2e84b0f6277ebf3a6c0ff5d6701ac9ceb969a",
        "pacbio-sequel-96-v2 sheet revcomp true": "729b2360eac22c10414ab8ed60e2e84b0f6277ebf3a6c0ff5d6701ac9ceb969a",
    ]

    func testFluidigmMHCAndLongReadAdapterFilesStayByteIdentical() async throws {
        var cases: [(String, DemultiplexConfig)] = []
        for kit in BarcodeKitRegistry.builtinKits() where kit.platform.readsCanBeReverseComplemented {
            let (first, second) = (kit.barcodes[0], kit.barcodes[1])
            let sheet = [
                FASTQSampleBarcodeAssignment(sampleID: "S1", forwardBarcodeID: first.id, reverseBarcodeID: second.id),
                FASTQSampleBarcodeAssignment(sampleID: "S2", forwardBarcodeID: second.id, reverseBarcodeID: second.id),
            ]
            for revcomp in [true, false] {
                if kit.pairingMode != .combinatorialDual {
                    cases.append(("\(kit.id) revcomp \(revcomp)", config(kit: kit, searchReverseComplement: revcomp, sheet: [])))
                }
                cases.append(("\(kit.id) sheet revcomp \(revcomp)", config(kit: kit, searchReverseComplement: revcomp, sheet: sheet)))
            }
        }
        XCTAssertTrue(cases.contains { $0.0 == "fluidigm-access-array sheet revcomp true" }, "Fluidigm is among them")
        XCTAssertTrue(cases.contains { $0.0 == "pacbio-sequel-16-v3 sheet revcomp true" }, "the MHC sheet's kit is among them")
        var got: [String: String] = [:]
        for (label, config) in cases {
            let text = try await adapterText(config)
            got[label] = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        let listing = got.keys.sorted().map { "\"\($0)\": \"\(got[$0]!)\"," }.joined(separator: "\n")
        XCTAssertEqual(got, Self.longReadAdapterHashes, "the long-read adapter files changed:\n\(listing)")
    }
}
