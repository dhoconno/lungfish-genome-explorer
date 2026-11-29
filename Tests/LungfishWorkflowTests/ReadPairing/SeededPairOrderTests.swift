// SeededPairOrderTests.swift - the seeded staging refuses a bucket whose scratch file vanished before the drain
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row SEEDED-STAGING-VANISHED-BUCKET (review FASTP-MEM-BIO, Ruling 5). SeededPairOrder.write and writeReads spill the
// reads to bucket files and then read each bucket back. A bucket file missing at the drain read as a bucket no read
// fell into (ENOENT returned 0), and both returned the count taken at the partition. So the staged files lacked that
// bucket's reads, fastp exited 0 and the trim read as complete. The entries each bucket gives back are now counted
// against those it was given, and a short bucket throws scratchDamaged.

import XCTest
import LungfishPortable
import LungfishTestSupport
@testable import LungfishWorkflow

final class SeededPairOrderTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "seeded-pair-order")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    private static let bucketPrefix = "bucket-"

    /// Removes the lowest-numbered bucket file of `scratch` and returns its bucket number.
    private static func removeFirstBucket(in scratch: URL) throws -> Int {
        let buckets = try FileManager.default.contentsOfDirectory(atPath: scratch.path)
            .filter { $0.hasPrefix(bucketPrefix) }
            .compactMap { Int($0.dropFirst(bucketPrefix.count)) }
            .sorted()
        let bucket = try XCTUnwrap(buckets.first, "the partition wrote a bucket file")
        try FileManager.default.removeItem(at: scratch.appendingPathComponent("\(bucketPrefix)\(bucket)"))
        return bucket
    }

    /// An empty file at `name` under the test folder and a handle that writes it.
    private func sink(_ name: String) throws -> (url: URL, handle: FileHandle) {
        let url = root.appendingPathComponent(name)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        return (url, try FileHandle(forWritingTo: url))
    }

    // The pairs of an interleaved file are spilled to four buckets, and the first bucket file is removed after the
    // partition and before the drain. At the base write returned the 200 pairs it partitioned while the staged R1 and
    // R2 lacked that bucket's pairs.
    func testWriteRefusesABucketFileRemovedBeforeTheDrain() throws {
        let input = root.appendingPathComponent("pairs.fastq")
        try InterleavedFASTQFixture.write(pairCount: 200, naming: .casava, to: input)
        let r1 = try sink("staged_R1.fastq")
        let r2 = try sink("staged_R2.fastq")
        defer {
            try? r1.handle.close()
            try? r2.handle.close()
        }
        var removed: Int?
        do {
            let pairs = try SeededPairOrder.write(
                .interleaved(input), r1: r1.handle, r2: r2.handle, scratch: root.appendingPathComponent("order"),
                bucketCount: 4, afterPartition: { removed = try Self.removeFirstBucket(in: $0) }
            )
            let held1 = try FASTQPairInterleaver.countRecords(in: r1.url)
            let held2 = try FASTQPairInterleaver.countRecords(in: r2.url)
            XCTFail(
                "write returned \(pairs) pairs with bucket \(removed.map(String.init) ?? "none") removed, and the staged R1 holds \(held1) reads and R2 \(held2)"
            )
        } catch let error as SeededPairOrder.StagingError {
            XCTAssertEqual(error, .scratchDamaged(bucket: try XCTUnwrap(removed)))
        }
    }

    // The single-read form, as Viral Recon stages single reads.
    func testWriteReadsRefusesABucketFileRemovedBeforeTheDrain() throws {
        let input = root.appendingPathComponent("reads.fastq")
        try InterleavedFASTQFixture.write(pairCount: 100, naming: .casava, to: input)
        let staged = try sink("staged.fastq")
        defer { try? staged.handle.close() }
        var removed: Int?
        do {
            let reads = try SeededPairOrder.writeReads(
                [input], to: staged.handle, scratch: root.appendingPathComponent("order"), bucketCount: 4,
                afterPartition: { removed = try Self.removeFirstBucket(in: $0) }
            )
            let held = try FASTQPairInterleaver.countRecords(in: staged.url)
            XCTFail(
                "writeReads returned \(reads) reads with bucket \(removed.map(String.init) ?? "none") removed, and the staged file holds \(held)"
            )
        } catch let error as SeededPairOrder.StagingError {
            XCTAssertEqual(error, .scratchDamaged(bucket: try XCTUnwrap(removed)))
        }
    }

    // A bucket no read fell into has no file, and that is no damage: 10 pairs in 64 buckets leave most buckets empty,
    // and every read is staged.
    func testEmptyBucketsStageEveryReadWithoutAnError() throws {
        let input = root.appendingPathComponent("few.fastq")
        try InterleavedFASTQFixture.write(pairCount: 10, naming: .casava, to: input)
        let r1 = try sink("few_R1.fastq")
        let r2 = try sink("few_R2.fastq")
        let pairs = try SeededPairOrder.write(
            .interleaved(input), r1: r1.handle, r2: r2.handle, scratch: root.appendingPathComponent("order-pairs"),
            bucketCount: 64
        )
        try r1.handle.close()
        try r2.handle.close()
        XCTAssertEqual(pairs, 10)
        XCTAssertEqual(try FASTQPairInterleaver.countRecords(in: r1.url), 10)
        XCTAssertEqual(try FASTQPairInterleaver.countRecords(in: r2.url), 10)

        let staged = try sink("few.fastq.staged")
        let reads = try SeededPairOrder.writeReads(
            [input], to: staged.handle, scratch: root.appendingPathComponent("order-reads"), bucketCount: 64
        )
        try staged.handle.close()
        XCTAssertEqual(reads, 20)
        XCTAssertEqual(try FASTQPairInterleaver.countRecords(in: staged.url), 20)
    }
}
