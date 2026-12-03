// SeededPairOrderReadBackWordsTests.swift - the words of a scratch file that cannot be read back end in a step to try
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row SEEDED-STAGING-READBACK-NO-NEXT-STEP (review W1-2-BIO). The staging spills the reads to bucket files beside the
// output and reads each back. A bucket file that is gone or short stopped the run with "the scratch file N of the read
// staging could not be read back, so nothing was staged", which says what happened and not what to try. The usual cause
// is a cleaner that removed the hidden folder while the run was going, so the words now say to run it again and to keep
// disk cleaners away from the folder beside the output.

import XCTest
import LungfishPortable
import LungfishTestSupport
@testable import LungfishWorkflow

final class SeededPairOrderReadBackWordsTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "seeded-pair-order-words")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    /// Removes the lowest-numbered bucket file of `scratch` and returns its bucket number.
    private static func removeFirstBucket(in scratch: URL) throws -> Int {
        let buckets = try FileManager.default.contentsOfDirectory(atPath: scratch.path)
            .filter { $0.hasPrefix("bucket-") }
            .compactMap { Int($0.dropFirst("bucket-".count)) }
            .sorted()
        let bucket = try XCTUnwrap(buckets.first, "the partition wrote a bucket file")
        try FileManager.default.removeItem(at: scratch.appendingPathComponent("bucket-\(bucket)"))
        return bucket
    }

    // A bucket file removed after the partition is the cleaner's case. The words the run stops with name the bucket,
    // say nothing was staged, and end with the two steps of the row.
    func testAMissingBucketFileStopsWithWordsThatSayWhatToTryNext() throws {
        let input = root.appendingPathComponent("pairs.fastq")
        try InterleavedFASTQFixture.write(pairCount: 200, naming: .casava, to: input)
        let out1 = root.appendingPathComponent("staged_R1.fastq")
        let out2 = root.appendingPathComponent("staged_R2.fastq")
        FileManager.default.createFile(atPath: out1.path, contents: nil)
        FileManager.default.createFile(atPath: out2.path, contents: nil)
        let sink1 = try FileHandle(forWritingTo: out1)
        let sink2 = try FileHandle(forWritingTo: out2)
        defer {
            try? sink1.close()
            try? sink2.close()
        }
        var removed: Int?
        XCTAssertThrowsError(
            try SeededPairOrder.write(
                .interleaved(input), r1: sink1, r2: sink2, scratch: root.appendingPathComponent("order"),
                bucketCount: 4, afterPartition: { removed = try Self.removeFirstBucket(in: $0) }
            )
        ) { error in
            XCTAssertEqual(
                error.localizedDescription,
                "the scratch file \(removed ?? -1) of the read staging could not be read back, so nothing was staged. "
                    + "Run it again, and keep disk cleaners away from the folder beside the output while it runs."
            )
        }
    }
}
