// FASTQCLIMaterializerRootRepairDurabilityTests.swift - The materializer's durable rewrite of an older full child's root
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishTestSupport
@testable import LungfishIO
@testable import LungfishWorkflow

/// Lane L5 of the bundle panel, review fix SWIFT SF2. When the CLI materializer reads an older `full` or `fullFASTA`
/// child, it rewrites the child's manifest to the one root rule (root `"."`, the child's own member) and publishes the
/// rewrite through ``DurableReplace`` (`FASTQBundle.publishDerivedManifest`), under `try?`. The class name holds
/// "Durability", so `scripts/testing/exfat-tests.sh --simulate FASTQCLIMaterializerRootRepairDurability` runs these
/// tests with the ExFAT rename fallback. The base rewrote with `.atomic`, so these tests pass there as well. They pin
/// the rewrite and its durable publish and give the simulated run its target.
final class FASTQCLIMaterializerRootRepairDurabilityTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try TestTempDirectory.make(prefix: "materializer-root-repair")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(folder)
    }

    /// A `full` child whose manifest names its parent's root is rewritten to root `"."` with its own member, and nothing
    /// else in the manifest changes.
    func testAnOlderFullChildIsRewrittenToTheRootRuleThroughTheDurablePublish() async throws {
        try await assertRewrittenToTheRootRule(fasta: false)
    }

    /// A `fullFASTA` child is rewritten the same way.
    func testAFullFASTAChildIsRewrittenTheSameWay() async throws {
        try await assertRewrittenToTheRootRule(fasta: true)
    }

    private func assertRewrittenToTheRootRule(fasta: Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        let member = fasta ? "reads.fasta" : "reads.fastq"
        let records = (1...4).map { number in
            fasta ? ">r\(number)\nACGTACGT\n" : "@r\(number)\nACGTACGT\n+\nIIIIIIII\n"
        }.joined()
        let bundle = folder.appendingPathComponent("p.lungfish/older.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try Data(records.utf8).write(to: bundle.appendingPathComponent(member))
        let digest = try PayloadChecksum.sha256Hex(fileAt: bundle.appendingPathComponent(member))
        let operation = FASTQDerivativeOperation(kind: .orient)
        try FASTQBundle.saveDerivedManifest(
            FASTQDerivedBundleManifest(
                name: "older", createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                parentBundleRelativePath: "@/root.lungfishfastq", rootBundleRelativePath: "@/root.lungfishfastq",
                rootFASTQFilename: "root.fastq",
                payload: fasta ? .fullFASTA(fastaFilename: member) : .full(fastqFilename: member),
                lineage: [operation], operation: operation,
                cachedStatistics: .countsOnlyFixture(readCount: 4, baseCount: 32), pairingMode: .singleEnd,
                sequenceFormat: fasta ? .fasta : .fastq,
                payloadChecksums: PayloadChecksum(checksums: [member: digest]),
                materializationState: .materialized(checksum: digest),
                qualityScoresArePlaceholders: true
            ),
            in: bundle
        )
        let before = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: bundle), file: file, line: line)
        XCTAssertEqual(before.rootBundleRelativePath, "@/root.lungfishfastq", "the fixture starts in the older form",
                       file: file, line: line)

        let output = try await FASTQCLIMaterializer(runner: NativeToolRunner.shared)
            .materialize(bundleURL: bundle, tempDirectory: folder, progress: nil)

        let after = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: bundle), file: file, line: line)
        XCTAssertEqual(after.rootBundleRelativePath, ".", "the rewrite roots the child at itself", file: file, line: line)
        XCTAssertEqual(after.rootFASTQFilename, member, "and names its own member", file: file, line: line)
        XCTAssertEqual(after.id, before.id, file: file, line: line)
        XCTAssertEqual(after.createdAt, before.createdAt, file: file, line: line)
        XCTAssertEqual(try encoded(after.lineage), try encoded(before.lineage), "lineage", file: file, line: line)
        XCTAssertEqual(try encoded(after.operation), try encoded(before.operation), "operation", file: file, line: line)
        XCTAssertEqual(after.payloadChecksums, before.payloadChecksums, file: file, line: line)
        XCTAssertEqual(after.materializationState, before.materializationState, file: file, line: line)
        XCTAssertEqual(after.qualityScoresArePlaceholders, true, "the placeholder mark survives", file: file, line: line)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: bundle.path)
            .filter { $0.contains(DurableReplace.stageInfix) }
        XCTAssertEqual(leftovers, [], "the durable publish leaves no stage file", file: file, line: line)

        let text = try String(contentsOf: output, encoding: .utf8)
        XCTAssertEqual(text, records, "the output holds the member's records", file: file, line: line)
        let lines = text.split(separator: "\n")
        let recordCount = fasta ? lines.filter { $0.hasPrefix(">") }.count : lines.count / 4
        XCTAssertEqual(recordCount, 4, "the output has 4 records", file: file, line: line)
    }

    private func encoded<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }
}
