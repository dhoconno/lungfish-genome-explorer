// FastpMixedPairAdaptersTests.swift - a mixed fastp run reads the pair run's report for the adapters it found
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row FASTP-MIXED-RECORD-PAIR-ADAPTER-MISSING (backlog zero W3D-6, ruling W3-BIO-A.md:29). The pair run of a mixed file
// sent fastp's JSON report to /dev/null, so nothing of the adapters fastp detected for the pairs reached the record. The
// pair run now writes `fastp-pairs.json` in the scratch folder, and the outcome carries the report's two adapter keys
// as fastp wrote them, nil when a key is absent. This is the stand-in beside
// `FastqTrimMixedPairAdaptersConformanceTests`, which runs the real fastp.

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class FastpMixedPairAdaptersTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fastp-mixed-pair-adapters-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// The `adapter_cutting` keys fastp 1.3.6 wrote for pairs read into TruSeq (`tmp-W3-BIO-A/pe/report.json:47-48`).
    private static let truSeqCutting: [String: String] = [
        "read1_adapter_sequence": "AGATCGGAAGAGCACACGTCTGAACTCCAGTCA",
        "read2_adapter_sequence": "AGATCGGAAGAGCGTCGTGTAGGGAAAGAGTGT",
    ]

    /// The argv of each paired call the stand-in received.
    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var paired: [[String]] = []
        func record(_ arguments: [String]) { lock.withLock { paired.append(arguments) } }
        var pairedCalls: [[String]] { lock.withLock { paired } }
    }

    /// A stand-in fastp that copies -i to -o and -I to -O, and on a paired call writes `cutting` as the report's
    /// `adapter_cutting` to the file `--json` names, unless that is /dev/null.
    private static func standIn(cutting: [String: String], calls: Calls) -> FastpPairedRunner.Executor {
        let report = (try? JSONSerialization.data(withJSONObject: ["adapter_cutting": cutting])) ?? Data()
        return { _, arguments in
            func value(_ flag: String) -> String? {
                arguments.firstIndex(of: flag).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
            }
            for (source, destination) in [(value("-i"), value("-o")), (value("-I"), value("-O"))] {
                guard let source, let destination else { continue }
                try? FileManager.default.removeItem(atPath: destination)
                try FileManager.default.copyItem(atPath: source, toPath: destination)
            }
            if value("-I") != nil {
                calls.record(arguments)
                if let json = value("--json"), json != "/dev/null" { try report.write(to: URL(fileURLWithPath: json)) }
            }
            return NativeToolResult(exitCode: 0, stdout: "", stderr: "", arguments: ["fastp"] + arguments)
        }
    }

    private func run(_ input: URL, cutting: [String: String], calls: Calls) async throws -> FastpPairedRunOutcome {
        let plan = try FastpReadLayoutPlan.resolve(inputURL: input, pairAware: true)
        return try await FastpPairedRunner.run(
            inputURL: input, outputPath: root.appendingPathComponent("out.fastq").path, plan: plan,
            options: FastpTrimOptions.options(
                for: .combined(threshold: 20, window: 4, mode: .cutRight, adapterTrimming: true, adapterSequence: nil),
                threads: 1
            ),
            detectPairedAdapters: true, failureLabel: "fastp combined trim", stepNamePrefix: "lungfish fastq trim",
            execute: Self.standIn(cutting: cutting, calls: calls)
        )
    }

    /// The case of the row. The pair run of a mixed file writes its report in the scratch folder, and the outcome
    /// carries the two adapters as the report holds them. The scratch folder goes after the run.
    func testAMixedRunCarriesTheAdaptersThePairRunsReportHolds() async throws {
        let input = root.appendingPathComponent("mixed.fastq")
        try InterleavedFASTQFixture.writeMixed(pairCount: 9, mergedCount: 4, naming: .slashSuffix, to: input)
        let calls = Calls()

        let outcome = try await run(input, cutting: Self.truSeqCutting, calls: calls)

        guard case .splitMixed = outcome.plan else { return XCTFail("the fixture is a mixed file, got \(outcome.plan)") }
        let paired = try XCTUnwrap(calls.pairedCalls.first, "fastp ran on the pairs")
        let json = try XCTUnwrap(paired.firstIndex(of: "--json").map { paired[$0 + 1] }, "\(paired)")
        XCTAssertEqual(URL(fileURLWithPath: json).lastPathComponent, "fastp-pairs.json")
        XCTAssertTrue(
            URL(fileURLWithPath: json).deletingLastPathComponent().lastPathComponent.hasPrefix(".fastp-pairs-"), json
        )
        XCTAssertEqual(paired.filter { $0 == "--json" }.count, 1, "the pair run names one report, \(paired)")
        let adapters = try XCTUnwrap(outcome.pairedReadAdapters, "a mixed run carries the pairs' adapters")
        XCTAssertEqual(adapters.read1, "AGATCGGAAGAGCACACGTCTGAACTCCAGTCA")
        XCTAssertEqual(adapters.read2, "AGATCGGAAGAGCGTCGTGTAGGGAAAGAGTGT")
        XCTAssertNotNil(outcome.singleReadAdapters, "the unpaired reads' adapters stay beside them")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix(".fastp-pairs-") }
        XCTAssertEqual(leftovers, [], "the scratch folder goes, report and all")
    }

    /// A key the report does not hold reads nil, with no value made up for it.
    func testAKeyTheReportDoesNotHoldReadsNil() async throws {
        let input = root.appendingPathComponent("mixed.fastq")
        try InterleavedFASTQFixture.writeMixed(pairCount: 5, mergedCount: 3, naming: .slashSuffix, to: input)
        var cutting = Self.truSeqCutting
        cutting["read2_adapter_sequence"] = nil

        let outcome = try await run(input, cutting: cutting, calls: Calls())
        let adapters = try XCTUnwrap(outcome.pairedReadAdapters)

        XCTAssertEqual(adapters.read1, "AGATCGGAAGAGCACACGTCTGAACTCCAGTCA")
        XCTAssertNil(adapters.read2)
    }

    /// A run whose reads are all pairs is not a mixed record, so its pair run keeps its report at /dev/null and the
    /// outcome carries no pair adapters.
    func testAnAllPairsRunCarriesNoPairAdapters() async throws {
        let input = root.appendingPathComponent("strict.fastq")
        try InterleavedFASTQFixture.write(pairCount: 8, naming: .casava, to: input)
        let calls = Calls()

        let outcome = try await run(input, cutting: Self.truSeqCutting, calls: calls)

        XCTAssertNil(outcome.pairedReadAdapters)
        let paired = try XCTUnwrap(calls.pairedCalls.first)
        XCTAssertEqual(paired.firstIndex(of: "--json").map { paired[$0 + 1] }, "/dev/null")
    }
}
