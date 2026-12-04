// FastqTrimMixedPairAdaptersConformanceTests.swift - a mixed trim records the adapters fastp found for the pairs
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row FASTP-MIXED-RECORD-PAIR-ADAPTER-MISSING (backlog zero W3D-6, ruling W3-BIO-A.md:29). A mixed interleaved file
// runs fastp twice: once on the pairs and once on the unpaired reads. The record kept the adapters named for the
// unpaired reads (`singleReadAdapters`) and nothing of the adapters fastp detected on the pairs, since the pair run sent
// its report to /dev/null. The pair run now writes its report to the scratch folder, and the record keeps the two
// adapter keys of that report under `pairedReadAdapters`. The real fastp runs here. The stand-in beside it is
// `FastpMixedPairAdaptersTests` in LungfishWorkflowTests.

import ArgumentParser
import Foundation
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

final class FastqTrimMixedPairAdaptersConformanceTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        let folder = try TestTempDirectory.make(prefix: "fastq-trim-mixed-pair-adapters")
        addTeardownBlock { TestTempDirectory.cleanup(folder) }
        root = folder
    }

    /// TruSeq read 1 and read 2, as fastp 1.3.6 wrote them for these reads (`tmp-W3-BIO-A/pe/report.json:47-48`).
    private static let truSeqRead1 = "AGATCGGAAGAGCACACGTCTGAACTCCAGTCA"
    private static let truSeqRead2 = "AGATCGGAAGAGCGTCGTGTAGGGAAAGAGTGT"

    /// The reads of `tmp-W3-BIO-A/make_pe.py`, interleaved by name, followed by a few unpaired reads. Each pair holds an
    /// insert of 50 to 90 bases read into the TruSeq adapter of its own read, then a poly-A tail, cut to 100 bases.
    private func writeMixedTruSeqReads(pairs: Int, unpaired: Int, to url: URL) throws {
        var state: UInt64 = 7
        func next(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(bound))
        }
        let bases: [Character] = ["A", "C", "G", "T"]
        let complement: [Character: Character] = ["A": "T", "C": "G", "G": "C", "T": "A"]
        let quality = String(repeating: "I", count: 100)
        let tail = String(repeating: "A", count: 100)
        var text = ""
        text.reserveCapacity((pairs * 2 + unpaired) * 230)
        for index in 0..<pairs {
            let insert = String((0..<(50 + next(41))).map { _ in bases[next(4)] })
            let reverse = String(insert.reversed().map { complement[$0]! })
            let read1 = String((insert + Self.truSeqRead1 + tail).prefix(100))
            let read2 = String((reverse + Self.truSeqRead2 + tail).prefix(100))
            text += "@p\(index)/1\n\(read1)\n+\n\(quality)\n@p\(index)/2\n\(read2)\n+\n\(quality)\n"
        }
        for index in 0..<unpaired {
            let read = String((0..<100).map { _ in bases[next(4)] })
            text += "@u\(index)\n\(read)\n+\n\(quality)\n"
        }
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    func testMixedTrimRecordsTheAdaptersFastpFoundForThePairs() async throws {
        guard await NativeToolRunner.shared.isToolAvailable(.fastp) else {
            try ToolAvailability.skipOrFail("fastp is not available in this test environment")
        }
        let input = root.appendingPathComponent("mixed.fastq")
        try writeMixedTruSeqReads(pairs: 20_000, unpaired: 4, to: input)
        let output = root.appendingPathComponent("mixed.trimmed.fastq")

        try await FastqTrimSubcommand.parse([input.path, "-o", output.path]).run()

        let sidecar = try XCTUnwrap(
            ProvenanceEnvelopeReader.load(fromSidecar: ProvenanceRecorder.fileSidecarURL(for: output))
        )
        XCTAssertEqual(sidecar.options.resolvedDefaults["fastpLayoutPlan"], .string("split_mixed"))
        XCTAssertNotEqual(sidecar.options.resolvedDefaults["singleReadAdapters"], .null, "the unpaired reads' adapters stay")
        XCTAssertEqual(
            sidecar.options.resolvedDefaults["pairedReadAdapters"],
            .dictionary(["read1": .string(Self.truSeqRead1), "read2": .string(Self.truSeqRead2)]),
            "the record keeps the adapters fastp detected for the pairs"
        )
        let run = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(from: root))
        XCTAssertEqual(run.options.resolvedDefaults["pairedReadAdapters"], sidecar.options.resolvedDefaults["pairedReadAdapters"])
    }
}
