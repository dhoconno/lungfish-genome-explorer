// AmpliconUnitKeyTests.swift - Golden keys and unit IDs of per-amplicon downsampling
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

/// The A2 fixtures in Tests/Fixtures/amplicon-downsampling and small FASTQ writers the amplicon suites share.
enum AmpliconFixtures {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/amplicon-downsampling", isDirectory: true)

    static func url(_ relative: String) -> URL {
        root.appendingPathComponent(relative)
    }

    /// read_id to truth amplicon of a fixture's truth.tsv.
    static func truth(_ set: String) throws -> [String: String] {
        let text = try String(contentsOf: url("\(set)/truth.tsv"), encoding: .utf8)
        var map: [String: String] = [:]
        for line in text.split(separator: "\n").dropFirst() {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count >= 3 else { continue }
            map[String(fields[0])] = String(fields[2])
        }
        return map
    }

    /// Writes FASTQ records, each `(header, sequence, quality)`, with a quality of "I" repeated when none is given.
    static func writeFASTQ(_ records: [(String, String, String?)], to url: URL) throws {
        var text = ""
        for (header, sequence, quality) in records {
            text += "@\(header)\n\(sequence)\n+\n\(quality ?? String(repeating: "I", count: sequence.count))\n"
        }
        try Data(text.utf8).write(to: url)
    }

    /// A sequence of `length` bases from a seeded walk, so different seeds give different reads.
    static func sequence(length: Int, seed: UInt64) -> String {
        var state = seed &+ 0x9E37_79B9_7F4A_7C15
        let bases: [Character] = ["A", "C", "G", "T"]
        var out = ""
        for _ in 0..<length {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            out.append(bases[Int((state >> 33) & 3)])
        }
        return out
    }
}

final class AmpliconUnitKeyTests: XCTestCase {

    func testFNV1aMatchesItsPublishedVector() {
        XCTAssertEqual(AmpliconUnitKey.idHash(of: "a"), 0xAF63_DC4C_8601_EC8C)
        XCTAssertEqual(AmpliconUnitKey.idHash(of: ""), 0xCBF2_9CE4_8422_2325)
    }

    /// Keys computed apart from Swift (FNV-1a 64 of the unit ID, then the SplitMix64 finalizer of the hash mixed with
    /// the seed). A change to any of these values changes every kept set, so it needs a new key name.
    func testGoldenKeysOfVersionOne() {
        XCTAssertEqual(AmpliconUnitKey.name, "amplicon-unit-key-v1")
        XCTAssertEqual(AmpliconUnitKey.idHash(of: "SRR42166022.1"), 0x3FDF_F7D8_E746_E1F8)
        XCTAssertEqual(AmpliconUnitKey.key(of: "SRR42166022.1", seed: 1), 0xB9FD_4BE2_9F52_C40B)
        XCTAssertEqual(AmpliconUnitKey.key(of: "SRR42166022.2", seed: 1), 0xE83E_3691_1F49_70A8)
        XCTAssertEqual(AmpliconUnitKey.key(of: "ERR10745611.1", seed: 1), 0x4DD9_2EFE_7FA4_419F)
        XCTAssertEqual(AmpliconUnitKey.key(of: "ERR10745611.2", seed: 1), 0x700B_12F5_F9FF_30A0)
        XCTAssertEqual(AmpliconUnitKey.key(of: "SRR42166022.1", seed: 2), 0x1533_9D60_7E23_955D)
        XCTAssertEqual(
            AmpliconUnitKey.key(of: "A2SIM:1:HSIMS8NAMES:1:1101:1000:1000", seed: 1), 0x48A2_CB88_1930_9426
        )
    }

    func testEveryMateStyleGivesOneUnitID() {
        XCTAssertEqual(AmpliconUnitID.pairUnitID("frag7/1", "frag7/2"), "frag7")
        XCTAssertEqual(AmpliconUnitID.pairUnitID("frag7/1 extra", "frag7/2 extra"), "frag7")
        XCTAssertEqual(
            AmpliconUnitID.pairUnitID(
                "A2SIM:1:HSIMS8NAMES:1:1101:1000:1000 1:N:0:ATCACG",
                "A2SIM:1:HSIMS8NAMES:1:1101:1000:1000 2:N:0:ATCACG"
            ),
            "A2SIM:1:HSIMS8NAMES:1:1101:1000:1000"
        )
        XCTAssertEqual(AmpliconUnitID.pairUnitID("SRR99000001.1 1 length=150", "SRR99000001.1 1 length=150"), "SRR99000001.1")
        XCTAssertEqual(
            AmpliconUnitID.pairUnitID("SRR99000001.1.1 1 length=150", "SRR99000001.1.2 1 length=150"), "SRR99000001.1"
        )
    }

    func testSpotsOfSingleReadsStayTwoUnits() {
        XCTAssertNil(AmpliconUnitID.pairUnitID("SRR42166022.1", "SRR42166022.2"))
        XCTAssertNil(AmpliconUnitID.pairUnitID("ERR10745611.1 runid=x", "ERR10745611.2 runid=x"))
        XCTAssertEqual(AmpliconUnitID.singleUnitID("SRR42166022.1 length=150"), "SRR42166022.1")
        XCTAssertEqual(AmpliconUnitID.singleUnitID("ERR10745611.2"), "ERR10745611.2")
        XCTAssertNotEqual(
            AmpliconUnitKey.key(of: AmpliconUnitID.singleUnitID("SRR42166022.1"), seed: 1),
            AmpliconUnitKey.key(of: AmpliconUnitID.singleUnitID("SRR42166022.2"), seed: 1)
        )
    }

    func testReadsOutOfStepAreNotMates() {
        XCTAssertNil(AmpliconUnitID.pairUnitID("frag7/1", "frag8/2"))
        XCTAssertNil(AmpliconUnitID.pairUnitID("frag7/2", "frag7/1"))
    }

    func testTheSeedChangesTheKeyAndTheKeyNeedsOnlyTheID() {
        let id = "A2SIM:1:HSIMF1A:1:1101:1000:1000"
        XCTAssertNotEqual(AmpliconUnitKey.key(of: id, seed: 1), AmpliconUnitKey.key(of: id, seed: 7))
        XCTAssertEqual(
            AmpliconUnitKey.key(of: id, seed: 1),
            AmpliconUnitKey.key(idHash: AmpliconUnitKey.idHash(of: id), seed: 1)
        )
    }
}
