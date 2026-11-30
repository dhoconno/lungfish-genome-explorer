// DemultiplexExactBareCancelTests.swift - A cancelled exact-bare split throws and publishes no part of the file
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W5-1, row DEMUXSPLIT-CANCEL-PARTIAL-RESULT. The line stream ends quietly when its task is cancelled,
// and the exact-bare pass went on to write bundles of the reads it had seen and returned them as a finished result. The
// chance pass throws instead (`DemultiplexChanceFloorTests.testACancelledPassThrowsInsteadOfReturningPartOfTheFile`).
// No route cancels the split today, so the row is latent. No tool runs.

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class DemultiplexExactBareCancelTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "demux-exactbare-cancel")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    /// `count` names whose index alternates between D701 and D702 of the TruSeq kit.
    private static func names(_ count: Int, prefix: String = "r") -> [String] {
        (0..<count).map { "\(prefix)\($0) 1:N:0:\($0 % 2 == 0 ? "ATTACTCG" : "TCCGGAGA")" }
    }

    /// Runs the split by the names in a task that cancels itself at the first progress message starting with `message`,
    /// and expects a `CancellationError` and no file in the output folder.
    private func expectCancelled(_ input: URL, at message: String, _ name: String) async {
        let output = root.appendingPathComponent("out-\(name)", isDirectory: true)
        let config = DemultiplexConfig(
            inputURL: input, barcodeKit: BarcodeKitRegistry.truseqSingleA, outputDirectory: output, errorRate: 0.15, threads: 1
        )
        let run = Task {
            try await DemultiplexingPipeline().run(config: config, progress: { _, words in
                if words.hasPrefix(message) { withUnsafeCurrentTask { $0?.cancel() } }
            })
        }
        do {
            let result = try await run.value
            XCTFail("\(name): a cancelled split returned \(result.manifest.inputReadCount) reads in \(result.outputBundleURLs.count) bundles")
        } catch is CancellationError {
        } catch {
            XCTFail("\(name): \(error)")
        }
        let left = (try? FileManager.default.contentsOfDirectory(atPath: output.path)) ?? []
        XCTAssertEqual(left, [], "\(name): a cancelled split left files")
    }

    /// One file is read in one stream. The task is cancelled at the progress message of its 100,000th read, so the
    /// stream ends there and the last 50,000 reads are never read.
    func testACancelledSplitOfOneStreamThrowsAndPublishesNothing() async throws {
        let input = root.appendingPathComponent("reads.fastq")
        try DemuxFloorFixtures.write(names: Self.names(150_000), seed: 7, length: 20, to: input)
        await expectCancelled(input, at: "Processed 100000 reads", "one stream")
    }

    /// The files of a bundle are read as shards. The task is cancelled once the first of two shards is in.
    func testACancelledSplitOfShardsThrowsAndPublishesNothing() async throws {
        let bundle = root.appendingPathComponent("pool.\(FASTQBundle.directoryExtension)", isDirectory: true)
        let chunks = bundle.appendingPathComponent("chunks", isDirectory: true)
        try FileManager.default.createDirectory(at: chunks, withIntermediateDirectories: true)
        for (index, file) in ["a", "b"].enumerated() {
            try DemuxFloorFixtures.write(
                names: Self.names(20_000, prefix: file), seed: UInt64(index + 1), length: 20,
                to: chunks.appendingPathComponent("\(file).fastq")
            )
        }
        let files = ["a", "b"].map {
            "{\"filename\": \"chunks/\($0).fastq\", \"originalPath\": \"/tmp/\($0).fastq\", \"sizeBytes\": 1, \"isSymlink\": false}"
        }
        try "{\"version\": 1, \"files\": [\(files.joined(separator: ", "))]}"
            .write(to: bundle.appendingPathComponent("source-files.json"), atomically: true, encoding: .utf8)
        await expectCancelled(bundle, at: "Processed 1 of 2 chunks", "two shards")
    }
}
