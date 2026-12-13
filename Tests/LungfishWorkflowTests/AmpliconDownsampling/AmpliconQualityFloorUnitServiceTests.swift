// AmpliconQualityFloorUnitServiceTests.swift - The ONT floor in Dorado's unit, the Illumina floor in mean Phred
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

/// R-BIO-3 Q4 (SCR reports/R-BIO-3-ont-modes.md items 1 and 2): an ONT read's mean quality is the Phred of its mean error
/// probability over every base, as Dorado and MinKNOW take it, against the ONT floor of Q10. An Illumina unit keeps the
/// arithmetic mean of its Phred scores (P-BIO K6). The record names the unit beside `minMeanQuality`.
final class AmpliconQualityFloorUnitServiceTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try TestTempDirectory.make(prefix: "amplicon-floor-unit")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(folder)
    }

    /// Three 100-base single reads. `q1x` holds 50 bases at Q40 then 50 at Q2: arithmetic mean 21, Dorado-style 5.0.
    /// `q2x` and `q3x` hold Q15 on every base, 15 in both units. The names make no pair and no CASAVA or ONT header,
    /// so the platform rule calls the reads Illumina by their length (step 6), soft evidence a given ONT overrides.
    private func writeReads() throws -> URL {
        func record(_ name: String, _ phreds: [Int]) -> String {
            let bases = String(repeating: "ACGT", count: 25)
            return "@\(name)\n\(bases)\n+\n\(String(phreds.map { Character(UnicodeScalar(UInt8(33 + $0))) }))\n"
        }
        let mixed = Array(repeating: 40, count: 50) + Array(repeating: 2, count: 50)
        let text = record("q1x", mixed) + record("q2x", Array(repeating: 15, count: 100))
            + record("q3x", Array(repeating: 15, count: 100))
        let url = folder.appendingPathComponent("reads.fastq")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// Runs the service with a cap of 2 on a route that places nothing, so the three reads form one over-cap
    /// `unassigned` group and the floor decides first. Returns the kept IDs, the units dropped by quality and the record.
    private func run(platform: AmpliconPlatform) async throws -> (kept: [String], droppedByQuality: Int, record: Any) {
        var options = AmpliconDownsampleOptions()
        options.cap = 2
        options.threads = 1
        options.platform = platform
        let child = folder.appendingPathComponent("child-\(platform.rawValue).lungfishfastq", isDirectory: true)
        let request = AmpliconDownsampleRequest(input: AmpliconDownsampleInput(reads: .single(try writeReads())),
                                                output: child, options: options)
        let result = try await AmpliconDownsamplingService(toolRunner: AmpliconNoToolRunner())
            .run(request, binning: .stages(name: "test", [AmpliconPlaceNothingStage()]))
        let kept = try String(contentsOf: child.appendingPathComponent("kept-ids.txt"), encoding: .utf8)
            .split(separator: "\n").map(String.init).sorted()
        let rows = try String(contentsOf: child.appendingPathComponent("amplicons.tsv"), encoding: .utf8)
            .split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
        let column = try XCTUnwrap(rows.first?.firstIndex(of: "dropped_by_quality"))
        let dropped = rows.dropFirst().reduce(0) { $0 + (Int($1[column]) ?? 0) }
        let data = try Data(contentsOf: try XCTUnwrap(result.recordURL))
        return (kept, dropped, try JSONSerialization.jsonObject(with: data))
    }

    private func setting(_ key: String, _ record: Any) -> Any? {
        AmpliconPlatformRuleServiceTests.setting(key, in: record)
    }

    /// Half Q40, half Q2 is 5.0 in Dorado's unit, under the ONT floor of 10, so ONT drops it. The arithmetic mean of 21
    /// would have kept it.
    func testAReadOfHalfQ40AndHalfQ2IsDroppedUnderTheOntFloor() async throws {
        let ont = try await run(platform: .ont)
        XCTAssertEqual(ont.droppedByQuality, 1, "only the half Q2 read is under Q10 as Dorado takes it")
        XCTAssertEqual(ont.kept, ["q2x", "q3x"], "the two Q15 reads fill the cap of 2")
        XCTAssertEqual(setting("minMeanQuality", ont.record) as? Double, 10)
        XCTAssertEqual(setting("qualityFloorUnit", ont.record) as? String, "mean-error-phred")
    }

    /// Illumina keeps the arithmetic mean: 21 passes the floor of 20 and the two Q15 reads do not, so the half Q2 read
    /// stays and one Q15 read tops the group up to the cap.
    func testTheSameReadIsKeptUnderTheIlluminaFloor() async throws {
        let illumina = try await run(platform: .illumina)
        XCTAssertEqual(illumina.droppedByQuality, 2, "both Q15 reads are under Q20")
        XCTAssertTrue(illumina.kept.contains("q1x"), "\(illumina.kept): arithmetic mean 21 passes Q20")
        XCTAssertEqual(illumina.kept.count, 2)
        XCTAssertEqual(setting("minMeanQuality", illumina.record) as? Double, 20)
        XCTAssertEqual(setting("qualityFloorUnit", illumina.record) as? String, "mean-phred")
    }
}
