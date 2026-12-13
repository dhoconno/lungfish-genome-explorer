// AmpliconPlatformRuleServiceTests.swift - The R-PLAT-1 platform rule through the service, its refusals and its record
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishTestSupport
@testable import LungfishIO
@testable import LungfishWorkflow

/// A stage that places no unit, so every unit is `unassigned`. The route is not de novo, so ONT reads may run.
struct AmpliconPlaceNothingStage: AmpliconBinningStage {
    var name: String { "place nothing" }
    var isEnabled: Bool { true }
    func run(_ state: inout AmpliconBinningState, context: AmpliconStageContext) async throws {}
}

/// R-PLAT-1: the platform comes from six steps on the first records, first match wins. "unknown" and a given platform
/// that hard evidence contradicts are refused (exit 65) before any tool runs, and the record says how the platform
/// was decided.
final class AmpliconPlatformRuleServiceTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try TestTempDirectory.make(prefix: "amplicon-platform")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(folder)
    }

    /// The first records of three SRA ONT runs whose headers lost their run fields (land-F2 R1).
    static let sraOntRuns = ["ERR10745611", "ERR16055095", "ERR18261395"]

    private func options(platform: AmpliconPlatform? = nil) -> AmpliconDownsampleOptions {
        var options = AmpliconDownsampleOptions()
        options.cap = 50
        options.threads = 1
        options.platform = platform
        return options
    }

    /// Runs the service and returns the error it threw, failing when it threw none.
    private func refusal(
        _ reads: AmpliconDownsampleInput.Reads, platform: AmpliconPlatform? = nil,
        binning: AmpliconBinningRoute = .deNovo, file: StaticString = #filePath, line: UInt = #line
    ) async throws -> (error: AmpliconDownsampleError?, toolCalls: Int, child: URL) {
        let counter = AmpliconToolCallCounter()
        let child = folder.appendingPathComponent("child-\(UUID().uuidString).lungfishfastq", isDirectory: true)
        let request = AmpliconDownsampleRequest(input: AmpliconDownsampleInput(reads: reads), output: child,
                                                options: options(platform: platform))
        do {
            _ = try await AmpliconDownsamplingService(toolRunner: AmpliconCountingRunner(counter: counter))
                .run(request, binning: binning)
            XCTFail("the run must be refused", file: file, line: line)
            return (nil, counter.calls, child)
        } catch let error as AmpliconDownsampleError {
            return (error, counter.calls, child)
        }
    }

    /// Runs the service on a route that places nothing and returns the record's JSON.
    private func record(_ reads: AmpliconDownsampleInput.Reads, platform: AmpliconPlatform? = nil) async throws -> Any {
        let child = folder.appendingPathComponent("child-\(UUID().uuidString).lungfishfastq", isDirectory: true)
        let request = AmpliconDownsampleRequest(input: AmpliconDownsampleInput(reads: reads), output: child,
                                                options: options(platform: platform))
        let result = try await AmpliconDownsamplingService(toolRunner: AmpliconNoToolRunner())
            .run(request, binning: .stages(name: "test", [AmpliconPlaceNothingStage()]))
        let data = try Data(contentsOf: try XCTUnwrap(result.recordURL))
        return try JSONSerialization.jsonObject(with: data)
    }

    /// The value of the first setting named `key` anywhere in a record, as `{"type": ..., "value": ...}` holds it.
    static func setting(_ key: String, in json: Any) -> Any? {
        if let dictionary = json as? [String: Any] {
            if let entry = dictionary[key] as? [String: Any], let value = entry["value"] { return value }
            for value in dictionary.values { if let found = setting(key, in: value) { return found } }
        } else if let array = json as? [Any] {
            for value in array { if let found = setting(key, in: value) { return found } }
        }
        return nil
    }

    /// Writes FASTQ records named `q<i>x`, so no two neighbours read as mates and no header is CASAVA or ONT.
    private func writeReads(_ name: String, lengths: [Int], phreds: [Int]) throws -> URL {
        var text = ""
        for (index, length) in lengths.enumerated() {
            let bases = String(repeating: "ACGT", count: length / 4 + 1).prefix(length)
            let scores = (0..<length).map { Character(UnicodeScalar(UInt8(33 + phreds[($0 + index) % phreds.count]))) }
            text += "@q\(index + 1)x\n\(bases)\n+\n\(String(scores))\n"
        }
        let url = folder.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// Merged pairs: 330 to 486 bases, 13 scores up to Q41, as vsearch writes them. No step can place them.
    private func mergedPairReads() throws -> URL {
        try writeReads("merged.fastq", lengths: (0..<40).map { 330 + 4 * $0 },
                       phreds: [2, 5, 10, 15, 20, 25, 27, 30, 33, 35, 37, 39, 41])
    }

    /// Single-end Illumina reads trimmed at Q20 with SRA names: 240 to 300 bases, scores up to Q41.
    private func trimmedSingleEndReads() throws -> URL {
        try writeReads("trimmed.fastq", lengths: (0..<40).map { 300 - ($0 % 7) * 10 }, phreds: Array(12...41))
    }

    // MARK: - Refusals before any tool runs

    func testTheThreeSRAOntRunsAreReadAsOntAndRefusedDeNovo() async throws {
        for run in Self.sraOntRuns {
            let outcome = try await refusal(.single(AmpliconFixtures.url("platform/\(run).fastq")))
            XCTAssertEqual(outcome.error?.exitCode, 65, run)
            XCTAssertEqual(outcome.error?.localizedDescription, AmpliconDownsampleMessages.ontDeNovoNotValidated, run)
            XCTAssertEqual(outcome.toolCalls, 0, "\(run): no tool runs")
            XCTAssertFalse(FileManager.default.fileExists(atPath: outcome.child.path), "\(run): no child folder")
        }
    }

    func testReadsNoStepCanPlaceAreRefusedOnEveryRouteAndAskForAPlatform() async throws {
        let merged = try mergedPairReads()
        let words = "Lungfish cannot tell Illumina from Oxford Nanopore in the first 40 reads (longest read 486 bases, "
            + "13 distinct quality scores, highest Q41). Run again with --platform illumina or --platform ont."
        for binning in [AmpliconBinningRoute.deNovo, .stages(name: "primer-bed", [AmpliconPlaceNothingStage()])] {
            let outcome = try await refusal(.single(merged), binning: binning)
            XCTAssertEqual(outcome.error?.exitCode, 65, binning.name)
            XCTAssertEqual(outcome.error?.localizedDescription, words, binning.name)
            XCTAssertEqual(outcome.toolCalls, 0, "\(binning.name): no tool runs")
            XCTAssertFalse(FileManager.default.fileExists(atPath: outcome.child.path), binning.name)
        }
    }

    func testIlluminaGivenForReadsWithOntScoresIsRefusedNamingBoth() async throws {
        let outcome = try await refusal(.single(AmpliconFixtures.url("platform/ERR10745611.fastq")), platform: .illumina)
        XCTAssertEqual(outcome.error?.exitCode, 65)
        XCTAssertEqual(outcome.error?.localizedDescription,
                       "The reads were given as Illumina (--platform illumina), but 57 of the first 59 have a quality "
                           + "score over Q42, with 48 distinct scores, and Illumina writes Q41 at most. "
                           + "Run again with --platform ont.")
        XCTAssertEqual(outcome.toolCalls, 0)
    }

    func testOntGivenForReadPairsIsRefusedNamingBoth() async throws {
        let set = "set1a_ill2x150"
        let outcome = try await refusal(
            .paired(r1: AmpliconFixtures.url("\(set)/R1.fastq"), r2: AmpliconFixtures.url("\(set)/R2.fastq")),
            platform: .ont, binning: .stages(name: "primer-bed", [AmpliconPlaceNothingStage()])
        )
        XCTAssertEqual(outcome.error?.exitCode, 65)
        XCTAssertEqual(outcome.error?.localizedDescription,
                       "The reads were given as Oxford Nanopore (--platform ont), but they are read pairs, which Oxford "
                           + "Nanopore does not write. Run again with --platform illumina.")
        XCTAssertEqual(outcome.toolCalls, 0)
    }

    // MARK: - The record (R-PLAT-1 Q3)

    func testThePairsRecordTheirPlatformTheStepAndTheEvidence() async throws {
        let set = "set1a_ill2x150"
        let json = try await record(.paired(r1: AmpliconFixtures.url("\(set)/R1.fastq"), r2: AmpliconFixtures.url("\(set)/R2.fastq")))
        XCTAssertEqual(Self.setting("platformRequested", in: json) as? String, "auto")
        XCTAssertEqual(Self.setting("platformOrigin", in: json) as? String, "cli")
        XCTAssertEqual(Self.setting("platformDetected", in: json) as? String, "illumina")
        XCTAssertEqual(Self.setting("platformRule", in: json) as? String, "paired")
        XCTAssertEqual(Self.setting("platformUsed", in: json) as? String, "illumina")
        XCTAssertEqual(Self.setting("platformConflict", in: json) as? Bool, false)
        XCTAssertEqual(Self.setting("platformDetectorVersion", in: json) as? String, "amplicon-platform-v2")
        let evidence = try XCTUnwrap(Self.setting("platformEvidence", in: json))
        XCTAssertEqual(Self.setting("recordsRead", in: evidence) as? Int, 502, "251 pairs, both files")
        XCTAssertEqual(Self.setting("longestRead", in: evidence) as? Int, 150)
        XCTAssertEqual(Self.setting("maxPhred", in: evidence) as? Int, 41)
        XCTAssertEqual(Self.setting("placeholderScores", in: evidence) as? Bool, false)
    }

    func testInterleavedPairsAreIlluminaByTheirLayout() async throws {
        let json = try await record(.single(AmpliconFixtures.url("set8_degenerate/interleaved/interleaved.fastq")))
        XCTAssertEqual(Self.setting("platformDetected", in: json) as? String, "illumina")
        XCTAssertEqual(Self.setting("platformRule", in: json) as? String, "paired")
    }

    func testTrimmedSingleEndReadsAreIlluminaByTheirLength() async throws {
        let json = try await record(.single(try trimmedSingleEndReads()))
        XCTAssertEqual(Self.setting("platformDetected", in: json) as? String, "illumina")
        XCTAssertEqual(Self.setting("platformRule", in: json) as? String, "short-reads")
        let evidence = try XCTUnwrap(Self.setting("platformEvidence", in: json))
        XCTAssertEqual(Self.setting("longestRead", in: evidence) as? Int, 300)
    }

    func testAnSRAOntRunRecordsTheQualityAlphabetStep() async throws {
        let json = try await record(.single(AmpliconFixtures.url("platform/ERR16055095.fastq")))
        XCTAssertEqual(Self.setting("platformDetected", in: json) as? String, "ont")
        XCTAssertEqual(Self.setting("platformRule", in: json) as? String, "quality-alphabet")
        XCTAssertEqual(Self.setting("platformUsed", in: json) as? String, "ont")
        let evidence = try XCTUnwrap(Self.setting("platformEvidence", in: json))
        XCTAssertEqual(Self.setting("distinctQualitySymbols", in: evidence) as? Int, 48)
        XCTAssertEqual(Self.setting("recordsRead", in: evidence) as? Int, 60)
    }

    /// A given platform that only soft evidence disagrees with runs, and the record names the override.
    func testAGivenPlatformThatOverridesASoftStepRunsAndIsRecorded() async throws {
        let json = try await record(.single(try trimmedSingleEndReads()), platform: .ont)
        XCTAssertEqual(Self.setting("platformRequested", in: json) as? String, "ont")
        XCTAssertEqual(Self.setting("platformDetected", in: json) as? String, "illumina")
        XCTAssertEqual(Self.setting("platformUsed", in: json) as? String, "ont")
        XCTAssertEqual(Self.setting("platformConflict", in: json) as? Bool, true)
    }
}
