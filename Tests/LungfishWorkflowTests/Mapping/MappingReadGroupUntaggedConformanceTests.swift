// MappingReadGroupUntaggedConformanceTests.swift - One read-group rule for records that carry no RG tag
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishTestSupport
@testable import LungfishIO
@testable import LungfishWorkflow

/// RG-FILTER-UNTAGGED-RECORDS (W7-7 ruling, "BIO no-SM" section 3). samtools' `-r` and `-R`
/// keep a record that carries no RG tag, and `-n` drops it. Consensus adds `-n`, so a sample's
/// mapping row, the read view and region extraction counted every untagged record in each
/// sample while consensus for that row left them out. These tests run the managed samtools on
/// small BAMs made here. `MappingSummaryBuilderSpawnPinTests` and `BAMRegionExtractionTests`
/// pin the same argv with stand-ins.
final class MappingReadGroupUntaggedConformanceTests: XCTestCase {
    private static let contigLength = 60
    private static let readLength = 10

    /// @RG a (SM:A) and @RG b (SM:B). chr1 holds a1 and a2 at 1-10, b1 and b2 at 21-30 and
    /// u1 at 41-50, which carries no RG tag.
    private static let mixedRecords: [(name: String, position: Int, base: Character, group: String?)] = [
        ("a1", 1, "A", "a"), ("a2", 1, "A", "a"),
        ("b1", 21, "C", "b"), ("b2", 21, "C", "b"),
        ("u1", 41, "G", nil),
    ]

    // MARK: - The red test

    func testASamplesRowCountsOnlyTheRecordsTaggedWithItsReadGroups() async throws {
        let fixture = try await makeFixture(readGroups: ["a": "A", "b": "B"], records: Self.mixedRecords)
        defer { fixture.remove() }
        for (group, expected) in [("a", ["a1", "a2"]), ("b", ["b1", "b2"])] {
            let table = try await MappingSummaryBuilder.build(
                sortedBAMURL: fixture.bam, totalReads: 5, readGroupIDs: [group], runner: fixture.runner, timeout: 300
            )
            let row = try XCTUnwrap(table.rows.first { $0.contigName == "chr1" }, group)
            XCTAssertEqual(row.mappedReads, expected.count, "the row of read group \(group) counted a record with no RG tag")
            XCTAssertEqual(row.mappedReadPercent, 100, accuracy: 0.001, group)
        }
    }

    /// The read view, its depth and consensus for one row hold the same records.
    func testTheReadViewAndItsDepthHoldTheRecordsConsensusIsBuiltFrom() async throws {
        let fixture = try await makeFixture(readGroups: ["a": "A", "b": "B"], records: Self.mixedRecords)
        defer { fixture.remove() }
        let provider = fixture.provider
        let reads = try await provider.fetchReads(chromosome: "chr1", start: 0, end: Self.contigLength, readGroups: ["a"])
        XCTAssertEqual(reads.map(\.name).sorted(), ["a1", "a2"])

        let consensus = try await provider.fetchConsensus(AlignmentConsensusRequest(
            chromosome: "chr1", start: 0, end: Self.contigLength,
            filters: AlignmentConsensusFilters(
                minimumDepth: 1, minimumMapQ: 0, minimumBaseQuality: 0, excludedFlags: 0x904, readGroups: ["a"]
            ),
            mode: .simple, useAmbiguity: false, insertionPolicy: .omit, deletionPolicy: .n
        ))
        let called = Set(consensus.sequence.enumerated().filter { $0.element != "N" }.map(\.offset))
        XCTAssertEqual(called, Set(0..<Self.readLength), "consensus for read group a calls only a1 and a2")
        let viewed = Set(reads.flatMap { $0.position..<($0.position + Self.readLength) })
        XCTAssertEqual(viewed, called, "the view shows records that consensus for the same row leaves out")

        let depth = try await provider.fetchReadFilterDepth(
            chromosome: "chr1", start: 0, end: Self.contigLength, excludeFlags: 0x904, minMapQ: 0, readGroups: ["a"]
        )
        XCTAssertEqual(Set(depth.filter { $0.depth > 0 }.map(\.position)), called)
    }

    func testRegionExtractionForAReadGroupLeavesOutRecordsWithNoRGTag() async throws {
        let fixture = try await makeFixture(readGroups: ["a": "A", "b": "B"], records: Self.mixedRecords)
        defer { fixture.remove() }
        XCTAssertEqual(try fixture.extractedCount(readGroups: ["a"]), 2)
        XCTAssertEqual(try fixture.extractedCount(readGroups: ["a", "b"]), 4)
    }

    // MARK: - What stays

    func testABAMThatTagsEveryRecordGivesTheSameCountsAsBefore() async throws {
        let records = Self.mixedRecords.map { record in
            (name: record.name, position: record.position, base: record.base, group: record.group ?? "a")
        }
        let fixture = try await makeFixture(readGroups: ["a": "A", "b": "B"], records: records)
        defer { fixture.remove() }
        let table = try await MappingSummaryBuilder.build(
            sortedBAMURL: fixture.bam, totalReads: 5, readGroupIDs: ["a"], runner: fixture.runner, timeout: 300
        )
        XCTAssertEqual(table.rows.first { $0.contigName == "chr1" }?.mappedReads, 3)
        let reads = try await fixture.provider.fetchReads(chromosome: "chr1", start: 0, end: Self.contigLength, readGroups: ["a"])
        XCTAssertEqual(reads.map(\.name).sorted(), ["a1", "a2", "u1"])
        XCTAssertEqual(try fixture.extractedCount(readGroups: ["a"]), 3)
    }

    func testABAMWithNoReadGroupsGivesEveryRecordAsBefore() async throws {
        let records = Self.mixedRecords.map { record in
            (name: record.name, position: record.position, base: record.base, group: String?.none)
        }
        let fixture = try await makeFixture(readGroups: [:], records: records)
        defer { fixture.remove() }
        let table = try await MappingSummaryBuilder.build(
            sortedBAMURL: fixture.bam, totalReads: 5, readGroupIDs: [], runner: fixture.runner, timeout: 300
        )
        let row = try XCTUnwrap(table.rows.first { $0.contigName == "chr1" })
        XCTAssertEqual(row.mappedReads, 5)
        XCTAssertEqual(row.mappedReadPercent, 100, accuracy: 0.001)
        let reads = try await fixture.provider.fetchReads(chromosome: "chr1", start: 0, end: Self.contigLength)
        XCTAssertEqual(reads.count, 5)
        XCTAssertEqual(try fixture.extractedCount(readGroups: []), 5)
    }

    // MARK: - Fixture

    private struct Fixture {
        let root: URL
        let bam: URL
        let samtools: URL
        let runner: NativeToolRunner

        var provider: AlignmentDataProvider {
            AlignmentDataProvider(alignmentPath: bam.path, indexPath: bam.path + ".bai", samtoolsPath: samtools.path)
        }

        /// The records that region extraction's own argv writes for chr1.
        func extractedCount(readGroups: [String]) throws -> Int {
            let config = BAMRegionExtractionConfig(
                bamURL: bam, indexURL: URL(fileURLWithPath: bam.path + ".bai"), regions: ["chr1"],
                excludedFlags: 0x904, readGroups: readGroups, outputDirectory: root, outputBaseName: "extracted"
            )
            let output = root.appendingPathComponent("extracted-\(UUID().uuidString).bam")
            let view = try ProcessRunner.run(samtools, config.explicitViewArguments(outputBAM: output), timeout: 60)
            XCTAssertEqual(view.status, 0, view.stderr)
            let count = try ProcessRunner.run(samtools, ["view", "-c", output.path], timeout: 60)
            XCTAssertEqual(count.status, 0, count.stderr)
            return Int(count.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) ?? -1
        }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    /// A sorted, indexed BAM of `records` under a fresh folder, and a runner whose managed
    /// samtools is a wrapper that runs the real one.
    private func makeFixture(
        readGroups: [String: String],
        records: [(name: String, position: Int, base: Character, group: String?)]
    ) async throws -> Fixture {
        let samtools = try await ToolAvailability.require("samtools", environment: "samtools")
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rg-untagged-\(UUID().uuidString)", isDirectory: true)
        let bin = root.appendingPathComponent("home/.lungfish/conda/envs/samtools/bin", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let wrapper = bin.appendingPathComponent("samtools")
        try "#!/bin/bash\nexec '\(samtools.path)' \"$@\"\n".write(to: wrapper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wrapper.path)

        var sam = "@HD\tVN:1.6\tSO:unsorted\n@SQ\tSN:chr1\tLN:\(Self.contigLength)\n"
        for (id, sample) in readGroups.sorted(by: { $0.key < $1.key }) {
            sam += "@RG\tID:\(id)\tSM:\(sample)\n"
        }
        let quality = String(repeating: "I", count: Self.readLength)
        for record in records {
            let sequence = String(repeating: record.base, count: Self.readLength)
            sam += "\(record.name)\t0\tchr1\t\(record.position)\t60\t\(Self.readLength)M\t*\t0\t0\t\(sequence)\t\(quality)\tNM:i:0"
            sam += record.group.map { "\tRG:Z:\($0)\n" } ?? "\n"
        }
        let samURL = root.appendingPathComponent("input.sam")
        try sam.write(to: samURL, atomically: true, encoding: .utf8)
        let bam = root.appendingPathComponent("input.sorted.bam")
        let sort = try ProcessRunner.run(samtools, ["sort", "-o", bam.path, samURL.path], timeout: 60)
        XCTAssertEqual(sort.status, 0, sort.stderr)
        let index = try ProcessRunner.run(samtools, ["index", bam.path], timeout: 60)
        XCTAssertEqual(index.status, 0, index.stderr)
        let runner = NativeToolRunner(
            toolsDirectory: nil, homeDirectory: root.appendingPathComponent("home", isDirectory: true), appIdentity: .preview
        )
        return Fixture(root: root, bam: bam, samtools: samtools, runner: runner)
    }
}

/// The stand-in beside the conformance tests: the read view's argv with a stand-in samtools.
final class AlignmentReadGroupFilterArgvTests: XCTestCase {
    func testTheReadViewAddsDashNBesideItsReadGroupsAndOnlyThen() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rg-untagged-argv-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let log = root.appendingPathComponent("samtools.log")
        let samtools = root.appendingPathComponent("samtools")
        try "#!/bin/bash\necho \"$*\" >> '\(log.path)'\nexit 0\n".write(to: samtools, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: samtools.path)
        let provider = AlignmentDataProvider(alignmentPath: "/in.bam", indexPath: "/in.bam.bai", samtoolsPath: samtools.path)

        _ = try await provider.fetchReads(chromosome: "chr1", start: 0, end: 60, readGroups: ["b", "a"])
        _ = try await provider.fetchReads(chromosome: "chr1", start: 0, end: 60)
        _ = try await provider.fetchReadFilterDepth(
            chromosome: "chr1", start: 0, end: 60, excludeFlags: 0x904, minMapQ: 0, readGroups: ["a"]
        )
        let lines = try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.filter { $0.hasPrefix("view") }, [
            "view -F 2308 -r a -r b -n -X /in.bam /in.bam.bai chr1:1-60",
            "view -F 2308 -X /in.bam /in.bam.bai chr1:1-60",
            "view -F 2308 -r a -n -u -X /in.bam /in.bam.bai chr1:1-60",
        ])
    }
}
