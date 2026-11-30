// FastpMixedRecordAdapterSequencesTests.swift - a mixed fastp run records the adapters its unpaired step named
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row FASTP-MIXED-RECORD-NO-ADAPTER-SEQUENCES (backlog zero X3-4). A single-read trim that names no adapter of its own
// names TruSeq Read 1 and the bundled known adapters, and its record keeps the adapters' sequences
// (`FastpPairedRunOutcome.singleReadAdapters`). The unpaired step of a mixed run names the same adapters in its argv,
// but the outcome held nil, so the record kept `-a` and the FASTA path and none of the sequences. A record that names a
// path on one Mac and no sequence cannot say which adapters were trimmed.

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class FastpMixedRecordAdapterSequencesTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fastp-mixed-adapters-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// A stand-in fastp that copies each input named by -i and -I to the output named by -o and -O.
    private static let copyingFastp: FastpPairedRunner.Executor = { _, arguments in
        func value(_ flag: String) -> String? {
            arguments.firstIndex(of: flag).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        }
        for (source, destination) in [(value("-i"), value("-o")), (value("-I"), value("-O"))] {
            guard let source, let destination else { continue }
            try? FileManager.default.removeItem(atPath: destination)
            try FileManager.default.copyItem(atPath: source, toPath: destination)
        }
        return NativeToolResult(exitCode: 0, stdout: "", stderr: "", arguments: ["fastp"] + arguments)
    }

    private func run(_ input: URL, detect: Bool) async throws -> FastpPairedRunOutcome {
        let plan = try FastpReadLayoutPlan.resolve(inputURL: input, pairAware: true)
        return try await FastpPairedRunner.run(
            inputURL: input, outputPath: root.appendingPathComponent("out.fastq").path, plan: plan,
            options: ["-w", "1"], detectPairedAdapters: detect, failureLabel: "fastp adapter trim",
            stepNamePrefix: "lungfish fastq adapter-trim", execute: Self.copyingFastp
        )
    }

    func testAMixedRunKeepsTheSequencesOfTheAdaptersItsUnpairedStepNamed() async throws {
        let input = root.appendingPathComponent("mixed.fastq")
        try InterleavedFASTQFixture.writeMixed(pairCount: 9, mergedCount: 4, naming: .slashSuffix, to: input)

        let outcome = try await run(input, detect: true)

        guard case .splitMixed = outcome.plan else { return XCTFail("the fixture is a mixed file, got \(outcome.plan)") }
        let unpairedStep = try XCTUnwrap(outcome.extraSteps.first { $0.toolName == "fastp" }, "the unpaired reads ran their own fastp step")
        XCTAssertTrue(unpairedStep.argv.contains("--adapter_fasta"), "the unpaired step names the adapters in its argv, \(unpairedStep.argv)")

        let adapters = try XCTUnwrap(
            outcome.singleReadAdapters,
            "the record of a mixed run keeps the adapters its unpaired step named, as a single-read record does"
        )
        XCTAssertEqual(adapters.adapterSequence, FastpPairedRunner.SingleReadAdapters.truSeqRead1)
        XCTAssertEqual(adapters.fastaSequences["TruSeq_R1"], FastpPairedRunner.SingleReadAdapters.truSeqRead1)
        guard case .dictionary(let value) = adapters.provenanceValue,
              case .dictionary(let sequences)? = value["adapterFastaSequences"] else {
            return XCTFail("the record value holds the FASTA's sequences, \(adapters.provenanceValue)")
        }
        XCTAssertFalse(sequences.isEmpty)
    }

    /// A run that names no adapter detection, or whose reads are all pairs, has no unpaired step to name adapters
    /// for, so its record holds none (the single-read record is unchanged).
    func testARunWithNoUnpairedStepKeepsNoAdapters() async throws {
        let strict = root.appendingPathComponent("strict.fastq")
        try InterleavedFASTQFixture.write(pairCount: 8, naming: .casava, to: strict)
        let paired = try await run(strict, detect: true)
        XCTAssertNil(paired.singleReadAdapters, "an all-pairs run names no single-read adapters")

        let mixed = root.appendingPathComponent("mixed-own-adapter.fastq")
        try InterleavedFASTQFixture.writeMixed(pairCount: 5, mergedCount: 3, naming: .slashSuffix, to: mixed)
        let named = try await run(mixed, detect: false)
        XCTAssertNil(named.singleReadAdapters, "a caller that names its own adapter gets no bundled adapters")
    }
}
