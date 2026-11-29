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

    /// A gzip FASTQ at `name` under the test folder with one read per name.
    private func gzipFASTQ(_ name: String, _ names: [String]) throws -> URL {
        let plain = root.appendingPathComponent("\(name).plain")
        try ReadSetFixtures.fastq(names).write(to: plain, atomically: true, encoding: .utf8)
        let url = root.appendingPathComponent(name)
        try ViralReconWorkflowTestFixtures.gzip(plain, to: url)
        return url
    }

    // VIRALRECON-STAGING-GUARDS. Two gzip files of the same number of reads whose names are not those of mates, as the
    // R1 of one sample and the R2 of another are, are staged as one separate pair. At the base write compared the
    // counts and nothing else, so it returned the pairs. It now gives the files the check an interleaved file gets, so
    // the first record that is not a pair stops it and names both files and the record. Mates, in the two forms
    // the importers write, still stage.
    func testWriteRefusesTwoMateFilesWhoseReadNamesDiffer() throws {
        let r1Input = try gzipFASTQ("a_R1.fastq.gz", ["sampleA_read1", "sampleA_read2"])
        let r2Input = try gzipFASTQ("b_R2.fastq.gz", ["sampleB_read1", "sampleB_read2"])
        let r1 = try sink("staged_R1.fastq")
        let r2 = try sink("staged_R2.fastq")
        defer {
            try? r1.handle.close()
            try? r2.handle.close()
        }
        XCTAssertThrowsError(
            try SeededPairOrder.write(
                .separate(r1: r1Input, r2: r2Input), r1: r1.handle, r2: r2.handle, scratch: root.appendingPathComponent("order")
            )
        ) { error in
            XCTAssertEqual(
                error as? FASTQPairInterleaver.InterleaveError,
                .mateNameMismatch(
                    recordNumber: 1, r1File: "a_R1.fastq.gz", r1Name: "sampleA_read1", r2File: "b_R2.fastq.gz", r2Name: "sampleB_read1"
                )
            )
        }

        let casava1 = try gzipFASTQ("c_R1.fastq.gz", ["M1:1:A:1:1101:1:1 1:N:0:ACGT", "M1:1:A:1:1101:2:1 1:N:0:ACGT"])
        let casava2 = try gzipFASTQ("c_R2.fastq.gz", ["M1:1:A:1:1101:1:1 2:N:0:ACGT", "M1:1:A:1:1101:2:1 2:N:0:ACGT"])
        XCTAssertEqual(
            try SeededPairOrder.write(
                .separate(r1: casava1, r2: casava2), r1: r1.handle, r2: r2.handle, scratch: root.appendingPathComponent("order")
            ),
            2, "Casava mates stage"
        )
        let slash1 = try gzipFASTQ("d_R1.fastq.gz", ["x1/1", "x2/1"])
        let slash2 = try gzipFASTQ("d_R2.fastq.gz", ["x1/2", "x2/2"])
        XCTAssertEqual(
            try SeededPairOrder.write(
                .separate(r1: slash1, r2: slash2), r1: r1.handle, r2: r2.handle, scratch: root.appendingPathComponent("order")
            ),
            2, "slash mates stage"
        )
    }

    // VIRALRECON-STAGING-GUARDS, no false refusal. The mate-name forms of SRA tools and sequencers stage as pairs.
    func testWriteStagesTheMateNameFormsOfSRAAndIllumina() throws {
        let r1 = try sink("forms_R1.fastq")
        let r2 = try sink("forms_R2.fastq")
        defer {
            try? r1.handle.close()
            try? r2.handle.close()
        }
        let forms: [(label: String, first: [String], second: [String])] = [
            ("SRA, one read ID in both files, no mate mark",
             ["SRR1.1 NB:1 length=100", "SRR1.2 NB:2 length=100"], ["SRR1.1 NB:1 length=100", "SRR1.2 NB:2 length=100"]),
            ("SRA dotted, fastq-dump --readids",
             ["SRR1.7.1 NB:1 length=100", "SRR1.8.1 NB:2 length=100"], ["SRR1.7.2 NB:1 length=100", "SRR1.8.2 NB:2 length=100"]),
            ("read ID .1 and .2", ["x1.1", "x2.1"], ["x1.2", "x2.2"]),
            ("read ID _1 and _2", ["y1_1", "y2_1"], ["y1_2", "y2_2"]),
            ("ENA, /1 and /2 ending the comment", ["ERR1.1 NB:1/1", "ERR1.2 NB:2/1"], ["ERR1.1 NB:1/2", "ERR1.2 NB:2/2"]),
        ]
        for (index, form) in forms.enumerated() {
            let first = try gzipFASTQ("form\(index)_R1.fastq.gz", form.first)
            let second = try gzipFASTQ("form\(index)_R2.fastq.gz", form.second)
            XCTAssertEqual(
                try SeededPairOrder.write(
                    .separate(r1: first, r2: second), r1: r1.handle, r2: r2.handle, scratch: root.appendingPathComponent("order")
                ),
                2, form.label
            )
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
