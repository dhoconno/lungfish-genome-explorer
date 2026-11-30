// DemultiplexSplitOutputPinTests.swift - The files, reads and counts of finished exact-bare, name and pair splits
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W5-1. The lane changes the exact-bare pass's cancel, its read-ID joins and its refusal, and reads the
// placeholder mark once a run. None of that may move what a finished run writes, since the MHC team relies on the current
// Fluidigm and exact-bare outputs. This pin lists every file a finished run writes with a digest of its bytes (a JSON
// file by its name only, since it holds the run's time), the counts of the run's manifest and the figures and mark of
// each child's derived manifest. It was recorded at the lane's base and holds at its head. No tool runs.

import CryptoKit
import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class DemultiplexSplitOutputPinTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "demux-split-output-pin")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    /// Every regular file under `output` by its path there, with the first 8 bytes of its SHA-256, then the counts of
    /// the run and each child's derived manifest.
    static func snapshot(of output: URL, result: DemultiplexResult) throws -> [String] {
        let base = output.resolvingSymlinksInPath().path + "/"
        var files: [String] = []
        var children: [String] = []
        let enumerator = FileManager.default.enumerator(at: output, includingPropertiesForKeys: [.isRegularFileKey])
        while let url = enumerator?.nextObject() as? URL {
            let relative = url.resolvingSymlinksInPath().path.replacingOccurrences(of: base, with: "")
            if url.pathExtension == FASTQBundle.directoryExtension, let manifest = FASTQBundle.loadDerivedManifest(in: url) {
                let stats = manifest.cachedStatistics
                children.append(
                    "\(relative) reads \(stats.readCount) bases \(stats.baseCount) meanQ \(stats.meanQuality) "
                        + "histogram \(stats.qualityScoreHistogram.count) positions \(stats.perPositionQuality.count) "
                        + "mark \(manifest.qualityScoresArePlaceholders.map(String.init(describing:)) ?? "none")"
                )
            }
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            if url.pathExtension == "json" {
                files.append("\(relative) json")
                continue
            }
            let digest = SHA256.hash(data: try Data(contentsOf: url)).prefix(8).map { String(format: "%02x", $0) }.joined()
            files.append("\(relative) \(digest)")
        }
        let manifest = result.manifest
        let counts = manifest.barcodes.map { "\($0.barcodeID) \($0.readCount) \($0.baseCount) \($0.bundleRelativePath)" }
        return ["input \(manifest.inputReadCount)"] + counts
            + ["unassigned \(manifest.unassigned.readCount) \(manifest.unassigned.baseCount) \(manifest.unassigned.bundleRelativePath ?? "none")"]
            + files.sorted() + children.sorted()
    }

    private func check(_ name: String, _ lines: [String], _ expected: [String], file: StaticString = #filePath, line: UInt = #line) {
        if lines != expected {
            print("PINSNAP \(name)\n" + lines.map { "            \"\($0)\"," }.joined(separator: "\n"))
        }
        XCTAssertEqual(lines, expected, name, file: file, line: line)
    }

    private func writeFASTQ(_ sequences: [String], to url: URL) throws {
        try sequences.enumerated()
            .map { "@read\($0.offset + 1)\n\($0.element)\n+\n\(String(repeating: "I", count: $0.element.count))\n" }
            .joined().write(to: url, atomically: true, encoding: .utf8)
    }

    /// A one-file bundle whose derived manifest holds the placeholder mark when `marked`, as a child of Fluidigm reads does.
    private func sourceBundle(_ name: String, sequences: [String], marked: Bool) throws -> URL {
        let bundle = root.appendingPathComponent("\(name).\(FASTQBundle.directoryExtension)", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try writeFASTQ(sequences, to: bundle.appendingPathComponent("reads.fastq"))
        let operation = FASTQDerivativeOperation(kind: .subsampleCount, count: sequences.count)
        try FASTQBundle.saveDerivedManifest(FASTQDerivedBundleManifest(
            name: name, parentBundleRelativePath: ".", rootBundleRelativePath: ".", rootFASTQFilename: "reads.fastq",
            payload: .full(fastqFilename: "reads.fastq"), lineage: [operation], operation: operation,
            cachedStatistics: .empty, pairingMode: .singleEnd, qualityScoresArePlaceholders: marked ? true : nil
        ), in: bundle)
        return bundle
    }

    // MARK: - The split by the index in the read names

    /// One file, read in one stream, and the same names as a bundle of two files, read as two shards.
    func testANameSplitWritesTheSameFilesAndCounts() async throws {
        let names = DemuxFloorFixtures.mixedHeaderNames(seed: 11)
        let single = root.appendingPathComponent("mixed.fastq")
        try DemuxFloorFixtures.write(names: names, seed: 11, to: single)
        let singleOutput = root.appendingPathComponent("single", isDirectory: true)
        let singleResult = try await DemultiplexingPipeline().run(
            config: DemultiplexConfig(inputURL: single, barcodeKit: BarcodeKitRegistry.truseqSingleA,
                                      outputDirectory: singleOutput, errorRate: 0.15, threads: 1),
            progress: { _, _ in }
        )
        check("one stream", try Self.snapshot(of: singleOutput, result: singleResult), [
            "input 1130",
            "D701 1020 153000 D701.lungfishfastq",
            "D702 100 15000 D702.lungfishfastq",
            "unassigned 10 1500 unassigned.lungfishfastq",
            "D701.lungfishfastq/D701.fastq a94d3914aab640ad",
            "D701.lungfishfastq/preview.fastq 784d5cbadd000703",
            "D701.lungfishfastq/read-ids.txt 40305d5632faf9ac",
            "D702.lungfishfastq/D702.fastq e124103f8004486b",
            "D702.lungfishfastq/preview.fastq e124103f8004486b",
            "D702.lungfishfastq/read-ids.txt c17d00cb28afcb01",
            "demux-manifest.json json",
            "unassigned.lungfishfastq/preview.fastq cbb93f4315c678d1",
            "unassigned.lungfishfastq/read-ids.txt 00622cad52f7652d",
            "unassigned.lungfishfastq/unassigned.fastq cbb93f4315c678d1",
        ])

        let bundle = root.appendingPathComponent("pool.\(FASTQBundle.directoryExtension)", isDirectory: true)
        let chunks = bundle.appendingPathComponent("chunks", isDirectory: true)
        try FileManager.default.createDirectory(at: chunks, withIntermediateDirectories: true)
        try DemuxFloorFixtures.write(names: Array(names.prefix(565)), seed: 4, to: chunks.appendingPathComponent("a.fastq"))
        try DemuxFloorFixtures.write(names: Array(names.dropFirst(565)), seed: 5, to: chunks.appendingPathComponent("b.fastq"))
        let files = ["a", "b"].map {
            "{\"filename\": \"chunks/\($0).fastq\", \"originalPath\": \"/tmp/\($0).fastq\", \"sizeBytes\": 1, \"isSymlink\": false}"
        }
        try "{\"version\": 1, \"files\": [\(files.joined(separator: ", "))]}"
            .write(to: bundle.appendingPathComponent("source-files.json"), atomically: true, encoding: .utf8)
        let pooledOutput = root.appendingPathComponent("pooled", isDirectory: true)
        let pooledResult = try await DemultiplexingPipeline().run(
            config: DemultiplexConfig(inputURL: bundle, barcodeKit: BarcodeKitRegistry.truseqSingleA,
                                      outputDirectory: pooledOutput, errorRate: 0.15, threads: 1),
            progress: { _, _ in }
        )
        check("two shards", try Self.snapshot(of: pooledOutput, result: pooledResult), [
            "input 1130",
            "D701 1020 153000 D701.lungfishfastq",
            "D702 100 15000 D702.lungfishfastq",
            "unassigned 10 1500 unassigned.lungfishfastq",
            "D701.lungfishfastq/D701.fastq 1e3a61829a586f39",
            "D701.lungfishfastq/preview.fastq e2de7edc4c9bfc9d",
            "D701.lungfishfastq/read-ids.txt 40305d5632faf9ac",
            "D702.lungfishfastq/D702.fastq f04cfd7cf38c0ad0",
            "D702.lungfishfastq/preview.fastq f04cfd7cf38c0ad0",
            "D702.lungfishfastq/read-ids.txt c17d00cb28afcb01",
            "demux-manifest.json json",
            "unassigned.lungfishfastq/preview.fastq 02dc37f283fd5cb8",
            "unassigned.lungfishfastq/read-ids.txt 00622cad52f7652d",
            "unassigned.lungfishfastq/unassigned.fastq 02dc37f283fd5cb8",
        ])
    }

    // MARK: - Children of scored and of placeholder reads

    /// The exact bare-barcode route and the exact barcode-pair route, each on scored reads and on reads that carry the
    /// placeholder mark, write virtual children whose read IDs, previews and figures stay as they were.
    func testExactBareAndPairChildrenOfScoredAndMarkedReadsKeepTheirFiles() async throws {
        let fld0001 = "GTATCGTCGT"
        let forward = "ACGTACGT"
        let reverse = "TGCATGCA"
        let insert = "GATTACA"
        var snapshots: [String: [String]] = [:]
        for marked in [false, true] {
            let tag = marked ? "marked" : "scored"
            let bareSource = try sourceBundle("bare-\(tag)", sequences: [
                "AAAAA" + fld0001 + "CCCCCGGGGG",
                "TTTTT" + PlatformAdapters.reverseComplement(fld0001) + "GGGGGCCCCC",
                "AAAAAAAAAACCCCCCCCCC",
            ], marked: marked)
            let bareOutput = root.appendingPathComponent("bare-out-\(tag)", isDirectory: true)
            let bare = try await DemultiplexingPipeline().run(config: DemultiplexConfig(
                inputURL: bareSource,
                barcodeKit: BarcodeKitDefinition(
                    id: "custom-pin", displayName: "Custom Pin", vendor: "custom", isDualIndexed: false,
                    pairingMode: .singleEnd, barcodes: [BarcodeEntry(id: "FLD0001", i7Sequence: fld0001)]
                ),
                outputDirectory: bareOutput, barcodeLocation: .bothEnds, maxDistanceFrom5Prime: 0, maxDistanceFrom3Prime: 0,
                trimBarcodes: true, threads: 1, engine: .exactBareBarcode,
                rootBundleURL: bareSource, rootFASTQFilename: "reads.fastq"
            ), progress: { _, _ in })
            snapshots["bare \(tag)"] = try Self.snapshot(of: bareOutput, result: bare)

            let pairSource = try sourceBundle("pair-\(tag)", sequences: [
                forward + insert + PlatformAdapters.reverseComplement(reverse),
                "CCCCCCCCCCCCCCCCCCCCCCCC",
            ], marked: marked)
            let pairOutput = root.appendingPathComponent("pair-out-\(tag)", isDirectory: true)
            let pair = try await DemultiplexingPipeline().run(config: DemultiplexConfig(
                inputURL: pairSource,
                barcodeKit: BarcodeKitDefinition(
                    id: "exact-pin-pair", displayName: "Exact Pin Pair", vendor: "custom", isDualIndexed: true,
                    pairingMode: .fixedDual, barcodes: [BarcodeEntry(id: "PAIR1", i7Sequence: forward, i5Sequence: reverse)]
                ),
                outputDirectory: pairOutput, errorRate: 0.0, minimumOverlap: 4, trimBarcodes: true, threads: 1,
                sampleAssignments: [
                    FASTQSampleBarcodeAssignment(sampleID: "sample1", forwardSequence: forward, reverseSequence: reverse),
                ],
                rootBundleURL: pairSource, rootFASTQFilename: "reads.fastq", minimumInsert: insert.count
            ), progress: { _, _ in })
            snapshots["pair \(tag)"] = try Self.snapshot(of: pairOutput, result: pair)
        }
        // The scored and the marked children hold the same files; only their figures and the mark part.
        let bareFiles = [
            "input 3",
            "FLD0001 2 50 FLD0001.lungfishfastq",
            "unassigned 1 20 unassigned.lungfishfastq",
            "FLD0001.lungfishfastq/derived.manifest.json json",
            "FLD0001.lungfishfastq/preview.fastq 42bf47dc86c94eb6",
            "FLD0001.lungfishfastq/read-ids.txt abe7ac0ca0a19469",
            "demux-manifest.json json",
            "unassigned.lungfishfastq/derived.manifest.json json",
            "unassigned.lungfishfastq/preview.fastq fbc246874f1193cf",
            "unassigned.lungfishfastq/read-ids.txt e6e4ef15f4d5e1b3",
        ]
        check("bare scored", snapshots["bare scored"] ?? [], bareFiles + [
            "FLD0001.lungfishfastq reads 2 bases 50 meanQ 40.0 histogram 1 positions 25 mark none",
            "unassigned.lungfishfastq reads 1 bases 20 meanQ 40.0 histogram 1 positions 20 mark none",
        ])
        check("bare marked", snapshots["bare marked"] ?? [], bareFiles + [
            "FLD0001.lungfishfastq reads 2 bases 50 meanQ 0.0 histogram 0 positions 0 mark true",
            "unassigned.lungfishfastq reads 1 bases 20 meanQ 0.0 histogram 0 positions 0 mark true",
        ])
        let pairFiles = [
            "input 2",
            "sample1 1 23 sample1.lungfishfastq",
            "unassigned 1 24 unassigned.lungfishfastq",
            "demux-manifest.json json",
            "sample1.lungfishfastq/derived.manifest.json json",
            "sample1.lungfishfastq/preview.fastq aac5b1aa70a10929",
            "sample1.lungfishfastq/read-ids.txt 628187b2214a95e6",
            "unassigned.lungfishfastq/derived.manifest.json json",
            "unassigned.lungfishfastq/preview.fastq 12c645d3b10907e0",
            "unassigned.lungfishfastq/read-ids.txt 5cd87b8c63580b3c",
        ]
        check("pair scored", snapshots["pair scored"] ?? [], pairFiles + [
            "sample1.lungfishfastq reads 1 bases 23 meanQ 40.0 histogram 1 positions 23 mark none",
            "unassigned.lungfishfastq reads 1 bases 24 meanQ 40.0 histogram 1 positions 24 mark none",
        ])
        check("pair marked", snapshots["pair marked"] ?? [], pairFiles + [
            "sample1.lungfishfastq reads 1 bases 23 meanQ 0.0 histogram 0 positions 0 mark true",
            "unassigned.lungfishfastq reads 1 bases 24 meanQ 0.0 histogram 0 positions 0 mark true",
        ])
    }
}
