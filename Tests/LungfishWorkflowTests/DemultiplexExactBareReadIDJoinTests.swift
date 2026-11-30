// DemultiplexExactBareReadIDJoinTests.swift - The exact-bare pass writes only this run's read IDs into a bundle
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W5-1, rows DEMUXSPLIT-READIDS-STALE-APPEND and DEMUXSPLIT-NOINDEX-STRAY-IDS. The pass joins each
// shard's read IDs into the `read-ids.txt` of its bundle. It appended to a file it found there, so a caller that reused a
// folder got old and new IDs in one list, and a split by the names that found no index had moved the unassigned IDs into
// `unassigned.lungfishfastq` before it refused. `run(config:)` writes into a fresh staging folder and discards it on a
// refusal, so these tests call the pass the way `run` does, on a folder of their own, in virtual mode. No tool runs.

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class DemultiplexExactBareReadIDJoinTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "demux-exactbare-readid-join")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    /// A bundle of the names, as one `reads.fastq`, or as two files listed in `source-files.json` when `files` is 2.
    private func bundle(_ name: String, names: [String], files: Int) throws -> URL {
        let bundle = root.appendingPathComponent("\(name).\(FASTQBundle.directoryExtension)", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        guard files == 2 else {
            try DemuxFloorFixtures.write(names: names, seed: 3, length: 30, to: bundle.appendingPathComponent("reads.fastq"))
            return bundle
        }
        let half = names.count / 2
        try DemuxFloorFixtures.write(names: Array(names.prefix(half)), seed: 4, length: 30, to: bundle.appendingPathComponent("a.fastq"))
        try DemuxFloorFixtures.write(names: Array(names.dropFirst(half)), seed: 5, length: 30, to: bundle.appendingPathComponent("b.fastq"))
        let entries = ["a", "b"].map {
            "{\"filename\": \"\($0).fastq\", \"originalPath\": \"/tmp/\($0).fastq\", \"sizeBytes\": 1, \"isSymlink\": false}"
        }
        try "{\"version\": 1, \"files\": [\(entries.joined(separator: ", "))]}"
            .write(to: bundle.appendingPathComponent("source-files.json"), atomically: true, encoding: .utf8)
        return bundle
    }

    /// The exact-bare pass split by the names, in virtual mode, into `output`.
    private func split(_ input: URL, into output: URL) async throws -> DemultiplexResult {
        let config = DemultiplexConfig(
            inputURL: input, barcodeKit: BarcodeKitRegistry.truseqSingleA, outputDirectory: output, errorRate: 0.15,
            threads: 1, rootBundleURL: input, rootFASTQFilename: "reads.fastq"
        )
        let pipeline = DemultiplexingPipeline()
        return try await pipeline.runExactBareBarcodeDemux(
            config: config, inputFASTQ: pipeline.resolveInputFASTQ(input), runClock: ProvenanceRunClock(),
            byReadNames: true, progress: { _, _ in }
        )
    }

    private func lines(_ url: URL) throws -> [String] {
        try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
    }

    // MARK: - DEMUXSPLIT-READIDS-STALE-APPEND

    /// A folder that holds `read-ids.txt` files of an older run: each bundle lists this run's IDs alone, in the order of
    /// the reads, read in one stream and read as two shards.
    func testASplitIntoAFolderWithOlderReadIDsListsOnlyItsOwn() async throws {
        let names = (0..<40).map { "r\($0) 1:N:0:\($0 % 4 == 3 ? "NNNNNNNN" : ($0 % 2 == 0 ? "ATTACTCG" : "TCCGGAGA"))" }
        for files in [1, 2] {
            let input = try bundle("pool-\(files)", names: names, files: files)
            let output = root.appendingPathComponent("out-\(files)", isDirectory: true)
            for sample in ["D701", "D702", "unassigned"] {
                let folder = output.appendingPathComponent("\(sample).\(FASTQBundle.directoryExtension)", isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try "old-\(sample)-1\nold-\(sample)-2\n".write(
                    to: folder.appendingPathComponent("read-ids.txt"), atomically: true, encoding: .utf8
                )
            }
            let result = try await split(input, into: output)
            let expected: [String: [String]] = [
                "D701": (0..<40).filter { $0 % 2 == 0 }.map { "r\($0)" },
                "D702": (0..<40).filter { $0 % 4 == 1 }.map { "r\($0)" },
                "unassigned": (0..<40).filter { $0 % 4 == 3 }.map { "r\($0)" },
            ]
            XCTAssertEqual(result.manifest.inputReadCount, 40, "\(files) files")
            for (sample, ids) in expected {
                let list = output.appendingPathComponent("\(sample).\(FASTQBundle.directoryExtension)", isDirectory: true)
                    .appendingPathComponent("read-ids.txt")
                XCTAssertEqual(try lines(list), ids, "\(sample), \(files) files")
            }
        }
    }

    // MARK: - DEMUXSPLIT-NOINDEX-STRAY-IDS

    /// Names that carry no index of the kit: the split refuses, and the folder holds no bundle of unassigned reads.
    func testASplitThatFindsNoIndexLeavesNoUnassignedBundle() async throws {
        let input = try bundle("no-index", names: (0..<30).map { "r\($0) 1:N:0:NNNNNNNN" }, files: 1)
        let output = root.appendingPathComponent("out-no-index", isDirectory: true)
        do {
            let result = try await split(input, into: output)
            XCTFail("a split that found no index returned \(result.manifest.unassigned.readCount) unassigned reads")
        } catch {
            XCTAssertTrue(String(describing: error).hasPrefix("noReadNameIndex("), "\(error)")
        }
        let bundles = ((try? FileManager.default.contentsOfDirectory(atPath: output.path)) ?? [])
            .filter { $0.hasSuffix(".\(FASTQBundle.directoryExtension)") }
        XCTAssertEqual(bundles, [], "a refused split left a bundle")
    }
}
