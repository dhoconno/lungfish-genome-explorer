// AmpliconChildDurabilityTests.swift - The amplicon child's checksums, durable publish, root and scratch sweep
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Darwin
import XCTest
import LungfishCore
import LungfishTestSupport
@testable import LungfishIO
@testable import LungfishWorkflow

/// Lane L5 of the bundle panel (exit check X5). The child's manifest carries the SHA-256 of each reads member and roots
/// at the child itself (`"."`, with its own first member), as the importer's full children do. A run sweeps the stale
/// `.amplicon-downsample-*` scratch folders in the output's folder whose lock no run holds, and no other path.
/// `scripts/testing/exfat-tests.sh AmpliconChildDurability` runs the ExFAT case on a real ExFAT image.
final class AmpliconChildDurabilityTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try TestTempDirectory.make(prefix: "amplicon-child-durability")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(folder)
    }

    /// The lock file each run holds in its scratch folder while it runs.
    private static let lockName = ".amplicon-downsample.lock"

    /// `study.lungfish/<name>.lungfishfastq` under `base`, holding copies of the set's `files` as an imported bundle does.
    private func projectParent(in base: URL, set: String, files: [String], name: String = "sample") throws -> (URL, [URL]) {
        let bundle = base.appendingPathComponent("study.lungfish/\(name).lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle.appendingPathComponent("derivatives", isDirectory: true),
                                                withIntermediateDirectories: true)
        let copies = files.map { bundle.appendingPathComponent($0) }
        for copy in copies {
            try FileManager.default.copyItem(at: AmpliconFixtures.url("\(set)/\(copy.lastPathComponent)"), to: copy)
        }
        return (bundle, copies)
    }

    /// Writes the child in `<parent>/derivatives/`, where the App places it, through the truth binner.
    private func child(of parent: URL, reads: AmpliconDownsampleInput.Reads, set: String,
                       output: String = "sample-amplicon-cap-n50.lungfishfastq") async throws -> AmpliconDownsampleResult {
        var options = AmpliconDownsampleOptions()
        options.cap = 50
        options.threads = 1
        let request = AmpliconDownsampleRequest(
            input: AmpliconDownsampleInput(reads: reads, parentBundle: parent),
            output: parent.appendingPathComponent("derivatives/\(output)", isDirectory: true),
            options: options,
            argv: ["lungfish-cli", "fastq", "amplicon-downsample", "--cap", "50"]
        )
        return try await AmpliconDownsamplingService().run(
            request, binning: .stages(name: "test", [AmpliconTruthBinner(truth: try AmpliconFixtures.truth(set))])
        )
    }

    private func checksums(of names: [String], in bundle: URL) throws -> [String: String] {
        try Dictionary(uniqueKeysWithValues: names.map {
            ($0, try PayloadChecksum.sha256Hex(fileAt: bundle.appendingPathComponent($0)))
        })
    }

    // MARK: - Checksums and the root rule

    /// X5: each reads member's SHA-256 is in `payloadChecksums`, the root is the child itself with its own first member,
    /// and the state names R1's checksum, not the empty one a manifest with no checksums reads as.
    func testAPairedChildRecordsTheChecksumOfEachReadsMemberAndRootsAtItself() async throws {
        let set = "set1a_ill2x150"
        let (parent, copies) = try projectParent(in: folder, set: set, files: ["R1.fastq", "R2.fastq"])
        let result = try await child(of: parent, reads: .paired(r1: copies[0], r2: copies[1]), set: set)
        try assertChecksummedSelfRootedChild(result.output, members: ["R1.fastq", "R2.fastq"],
                                             parentPointer: "@/sample.lungfishfastq", lineage: 1)
    }

    /// A gzip parent gives a gzip child. Its checksum is of the bytes on disk, the gzip stream gzip wrote.
    func testAGzipChildRecordsTheChecksumOfTheBytesOnDisk() async throws {
        let bundle = folder.appendingPathComponent("study.lungfish/ont.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle.appendingPathComponent("derivatives", isDirectory: true),
                                                withIntermediateDirectories: true)
        let gz = bundle.appendingPathComponent("reads.fastq.gz")
        try gzip(AmpliconFixtures.url("set3_ont/reads.fastq"), to: gz)
        let result = try await child(of: bundle, reads: .single(gz), set: "set3_ont", output: "ont-cap.lungfishfastq")
        try assertChecksummedSelfRootedChild(result.output, members: ["reads.fastq.gz"],
                                             parentPointer: "@/ont.lungfishfastq", lineage: 1)
    }

    /// A child of a derived parent roots at itself too. Its lineage stays the parent's lineage plus the downsample.
    func testAChildOfADerivedParentRootsAtItselfAndContinuesTheLineage() async throws {
        let set = "set1a_ill2x150"
        _ = try projectParent(in: folder, set: set, files: ["R1.fastq", "R2.fastq"], name: "root")
        let (parent, copies) = try projectParent(in: folder, set: set, files: ["R1.fastq", "R2.fastq"], name: "filtered")
        let earlier = FASTQDerivativeOperation(kind: .lengthFilter)
        try FASTQBundle.saveDerivedManifest(
            FASTQDerivedBundleManifest(
                name: "filtered", parentBundleRelativePath: "@/root.lungfishfastq", rootBundleRelativePath: "@/root.lungfishfastq",
                rootFASTQFilename: "R1.fastq", payload: .fullPaired(r1Filename: "R1.fastq", r2Filename: "R2.fastq"),
                lineage: [earlier], operation: earlier,
                cachedStatistics: .countsOnlyFixture(readCount: 251, baseCount: 0), pairingMode: .pairedEnd, sequenceFormat: .fastq
            ),
            in: parent
        )
        let result = try await child(of: parent, reads: .paired(r1: copies[0], r2: copies[1]), set: set)
        let manifest = try assertChecksummedSelfRootedChild(result.output, members: ["R1.fastq", "R2.fastq"],
                                                            parentPointer: "@/filtered.lungfishfastq", lineage: 2)
        XCTAssertEqual(manifest.lineage.first?.kind, earlier.kind, "the lineage starts with the parent's")
        XCTAssertEqual(manifest.lineage.last?.kind, .ampliconDownsample)
    }

    @discardableResult
    private func assertChecksummedSelfRootedChild(
        _ child: URL, members: [String], parentPointer: String, lineage: Int,
        file: StaticString = #filePath, line: UInt = #line
    ) throws -> FASTQDerivedBundleManifest {
        let manifest = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: child), file: file, line: line)
        let expected = try checksums(of: members, in: child)
        XCTAssertEqual(manifest.payloadChecksums?.checksums, expected, "payloadChecksums", file: file, line: line)
        XCTAssertEqual(manifest.rootBundleRelativePath, ".", "the root of a full child is the child", file: file, line: line)
        XCTAssertEqual(manifest.rootFASTQFilename, members[0], file: file, line: line)
        XCTAssertEqual(manifest.parentBundleRelativePath, parentPointer, file: file, line: line)
        XCTAssertEqual(manifest.resolvedState, .materialized(checksum: expected[members[0]] ?? "-"), file: file, line: line)
        XCTAssertEqual(manifest.lineage.count, lineage, file: file, line: line)
        return manifest
    }

    // MARK: - The scratch sweep

    /// A stale scratch folder whose lock no run holds goes when a run starts. A folder whose lock a run holds, a folder
    /// with no lock (no run of this tool is known to own it), a link and a file of the same prefix, and other folders stay.
    func testARunSweepsOnlyTheStaleScratchWhoseLockIsFree() async throws {
        let set = "set1a_ill2x150"
        let (parent, copies) = try projectParent(in: folder, set: set, files: ["R1.fastq", "R2.fastq"])
        let derivatives = parent.appendingPathComponent("derivatives", isDirectory: true)
        let fm = FileManager.default
        let stale = try scratch(in: derivatives, named: ".amplicon-downsample-STALE", lock: true)
        let live = try scratch(in: derivatives, named: ".amplicon-downsample-LIVE", lock: true)
        let unlocked = try scratch(in: derivatives, named: ".amplicon-downsample-NOLOCK", lock: false)
        let outside = try scratch(in: folder, named: "outside", lock: true)
        try fm.createSymbolicLink(at: derivatives.appendingPathComponent(".amplicon-downsample-LINK"), withDestinationURL: outside)
        try Data("not a folder".utf8).write(to: derivatives.appendingPathComponent(".amplicon-downsample-FILE"))
        let other = try scratch(in: derivatives, named: "keep-me", lock: true)

        // The live run's owner holds its lock, as a running run does.
        let held = open(live.appendingPathComponent(Self.lockName).path, O_RDONLY | O_EXLOCK | O_NONBLOCK | O_CLOEXEC)
        XCTAssertGreaterThanOrEqual(held, 0, "the test holds the live run's lock")
        defer { if held >= 0 { close(held) } }

        _ = try await child(of: parent, reads: .paired(r1: copies[0], r2: copies[1]), set: set)

        XCTAssertFalse(fm.fileExists(atPath: stale.path), "a scratch folder whose lock is free is swept")
        XCTAssertTrue(fm.fileExists(atPath: live.appendingPathComponent("R1.fastq").path), "a held lock keeps its folder")
        XCTAssertTrue(fm.fileExists(atPath: unlocked.appendingPathComponent("R1.fastq").path), "no lock, no sweep")
        XCTAssertTrue(fm.fileExists(atPath: outside.appendingPathComponent("R1.fastq").path), "a link is never followed")
        XCTAssertTrue(fm.fileExists(atPath: other.appendingPathComponent("R1.fastq").path), "another name stays")
        let left = try fm.contentsOfDirectory(atPath: derivatives.path).filter { $0.hasPrefix(".amplicon-downsample-") }.sorted()
        XCTAssertEqual(left, [".amplicon-downsample-FILE", ".amplicon-downsample-LINK", ".amplicon-downsample-LIVE",
                              ".amplicon-downsample-NOLOCK"], "the run leaves no scratch of its own")
    }

    /// A folder like a run's scratch: a partial reads file and, when `lock`, the lock file with no holder.
    private func scratch(in parent: URL, named name: String, lock: Bool) throws -> URL {
        let url = parent.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data("@partial\n".utf8).write(to: url.appendingPathComponent("R1.fastq"))
        if lock {
            XCTAssertTrue(FileManager.default.createFile(atPath: url.appendingPathComponent(Self.lockName).path, contents: nil))
        }
        return url
    }

    // MARK: - ExFAT

    /// The checksums, the root and the sweep on a real ExFAT volume. Run with
    /// `scripts/testing/exfat-tests.sh AmpliconChildDurability`.
    func testExFATChildRecordsItsChecksumsRootsAtItselfAndSweepsAFreeScratch() async throws {
        guard let volume = ProcessInfo.processInfo.environment["LUNGFISH_EXFAT_TEST_ROOT"], !volume.isEmpty else {
            throw XCTSkip("Set LUNGFISH_EXFAT_TEST_ROOT to an ExFAT volume root to run this test.")
        }
        var information = statfs()
        guard statfs(volume, &information) == 0 else {
            throw XCTSkip("LUNGFISH_EXFAT_TEST_ROOT does not name a mounted volume.")
        }
        let typeName = withUnsafeBytes(of: information.f_fstypename) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        guard typeName == "exfat" else { throw XCTSkip("LUNGFISH_EXFAT_TEST_ROOT is \(typeName), not exfat.") }
        let base = URL(fileURLWithPath: volume, isDirectory: true)
            .appendingPathComponent("amplicon-child-durability-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: base) }

        let set = "set1a_ill2x150"
        let (parent, copies) = try projectParent(in: base, set: set, files: ["R1.fastq", "R2.fastq"])
        let stale = try scratch(in: parent.appendingPathComponent("derivatives", isDirectory: true),
                                named: ".amplicon-downsample-STALE", lock: true)
        let result = try await child(of: parent, reads: .paired(r1: copies[0], r2: copies[1]), set: set)
        try assertChecksummedSelfRootedChild(result.output, members: ["R1.fastq", "R2.fastq"],
                                             parentPointer: "@/sample.lungfishfastq", lineage: 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path), "ExFAT takes the lock, so a free scratch is swept")
    }

    // MARK: - The order of the publish

    /// Each reads member is synced, then the child folder is flushed, and only then does the manifest's name exist. A
    /// crash at any sync therefore leaves no manifest, and a crash after the publish leaves the reads on disk.
    func testEachReadsMemberIsOnDiskBeforeTheManifestIsPublished() async throws {
        let set = "set1a_ill2x150"
        let (parent, copies) = try projectParent(in: folder, set: set, files: ["R1.fastq", "R2.fastq"])
        let output = parent.appendingPathComponent("derivatives/sample-amplicon-cap-n50.lungfishfastq", isDirectory: true)
        let manifestURL = FASTQBundle.derivedManifestURL(in: output)
        let probe = SyncProbeLog()
        let result = try await AmpliconChildWriter.$syncProbe.withValue({ url in
            probe.append(url.lastPathComponent, manifestExisted: FileManager.default.fileExists(atPath: manifestURL.path))
        }) {
            try await child(of: parent, reads: .paired(r1: copies[0], r2: copies[1]), set: set)
        }
        XCTAssertEqual(probe.names, ["R1.fastq", "R2.fastq", output.lastPathComponent], "members, then the child folder")
        XCTAssertFalse(probe.anyManifestBeforeSync, "no manifest exists while a member or the folder is synced")
        XCTAssertNotNil(FASTQBundle.loadDerivedManifest(in: result.output))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: result.output.path)
            .filter { $0.contains(DurableReplace.stageInfix) }
        XCTAssertEqual(leftovers, [], "the durable publish leaves no stage file")
    }

    // MARK: - Readers of both root forms

    /// The quality origin and the long-read rule walk the parent chain, so an amplicon child answers alike whether its
    /// root is itself (`"."`, this lane) or names its parent (the form builds before this lane wrote).
    func testQualityOriginAndTheLongReadRuleAnswerAlikeForBothRootForms() async throws {
        let (parent, copies) = try projectParent(in: folder, set: "set3_ont", files: ["reads.fastq"], name: "ont")
        FASTQMetadataStore.save(PersistedFASTQMetadata(sequencingPlatform: .oxfordNanopore), for: copies[0])
        let marked = FASTQDerivativeOperation(kind: .demultiplex)
        try FASTQBundle.saveDerivedManifest(
            FASTQDerivedBundleManifest(
                name: "ont", parentBundleRelativePath: ".", rootBundleRelativePath: ".", rootFASTQFilename: "reads.fastq",
                payload: .full(fastqFilename: "reads.fastq"), lineage: [marked], operation: marked,
                cachedStatistics: .countsOnlyFixture(readCount: 300, baseCount: 0), pairingMode: .singleEnd,
                qualityScoresArePlaceholders: true
            ),
            in: parent
        )
        let result = try await child(of: parent, reads: .single(copies[0]), set: "set3_ont", output: "ont-cap.lungfishfastq")
        func answers() -> (placeholder: Bool, platform: SequencingPlatform?) {
            (FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: result.output.appendingPathComponent("reads.fastq")),
             FASTQLongReadRule.recordedPlatform(of: result.output))
        }
        let current = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: result.output))
        XCTAssertEqual(current.rootBundleRelativePath, ".")
        let now = answers()
        let older = FASTQDerivedBundleManifest(
            id: current.id, name: current.name, createdAt: current.createdAt,
            parentBundleRelativePath: current.parentBundleRelativePath, rootBundleRelativePath: "@/ont.lungfishfastq",
            rootFASTQFilename: "reads.fastq", payload: current.payload, lineage: current.lineage,
            operation: current.operation, cachedStatistics: current.cachedStatistics, pairingMode: current.pairingMode
        )
        try FASTQBundle.saveDerivedManifest(older, in: result.output)
        let before = answers()
        XCTAssertEqual(now.platform, .oxfordNanopore, "the parent's platform reaches the child")
        XCTAssertEqual(now.placeholder, before.placeholder)
        XCTAssertEqual(now.platform, before.platform)
    }

    /// Places every unit on one amplicon, so the next test needs no aligner (copied from AmpliconChildRelocationTests).
    private struct OneAmpliconStage: AmpliconBinningStage {
        var name: String { "one amplicon" }
        var isEnabled: Bool { true }

        func run(_ state: inout AmpliconBinningState, context: AmpliconStageContext) async throws {
            let group = state.addGroup(named: "A41_001")
            for unit in 0..<state.table.count { state.groupOfUnit[unit] = group }
        }
    }

    /// Pins finding F2 of the lane report. The test above compares `false` with `false`, because its parent's reads are
    /// real ONT scores and the quality origin trusts a child's own measured scores over an ancestor's mark
    /// (FLUIDIGM-PARENT-PATH-REUSE). A parent whose placeholder mark is true holds counted reads (`u000001;size=N`, every
    /// base `I`), the child copies the records as they are, and its own reads mark it, so it still reads as placeholder
    /// scores whether its manifest roots at itself (`"."`) or names its parent (the form older builds wrote).
    func testAChildOfACountedReadsParentStillReadsAsPlaceholderScoresInBothRootForms() async throws {
        let parent = folder.appendingPathComponent("study.lungfish/counted.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: parent.appendingPathComponent("derivatives", isDirectory: true),
                                                withIntermediateDirectories: true)
        let reads = parent.appendingPathComponent("reads.fastq")
        let records = (1...60).map { number in
            "@\(String(format: "u%06d;size=3", number))\n\(String(repeating: "ACGT", count: 10))\n+\n\(String(repeating: "I", count: 40))\n"
        }.joined()
        try Data(records.utf8).write(to: reads)
        XCTAssertTrue(FASTQQualityScoreOrigin.fileHoldsCountedReads(reads), "the parent holds counted reads")
        let marked = FASTQDerivativeOperation(kind: .demultiplex)
        try FASTQBundle.saveDerivedManifest(
            FASTQDerivedBundleManifest(
                name: "counted", parentBundleRelativePath: ".", rootBundleRelativePath: ".", rootFASTQFilename: "reads.fastq",
                payload: .full(fastqFilename: "reads.fastq"), lineage: [marked], operation: marked,
                cachedStatistics: .countsOnlyFixture(readCount: 60, baseCount: 0), pairingMode: .singleEnd,
                qualityScoresArePlaceholders: true
            ),
            in: parent
        )

        var options = AmpliconDownsampleOptions()
        options.cap = 50
        options.threads = 1
        options.platform = .illumina
        let request = AmpliconDownsampleRequest(
            input: AmpliconDownsampleInput(reads: .single(reads), parentBundle: parent),
            output: parent.appendingPathComponent("derivatives/counted-cap.lungfishfastq", isDirectory: true),
            options: options,
            argv: ["lungfish-cli", "fastq", "amplicon-downsample", "--cap", "50"]
        )
        let result = try await AmpliconDownsamplingService().run(
            request, binning: .stages(name: "test", [OneAmpliconStage()])
        )

        let childReads = result.output.appendingPathComponent("reads.fastq")
        let current = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: result.output))
        XCTAssertEqual(current.rootBundleRelativePath, ".", "the written manifest roots at the child")
        XCTAssertTrue(FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: childReads),
                      "a child of a counted-reads parent reads as placeholder scores with root \".\"")

        let older = FASTQDerivedBundleManifest(
            id: current.id, name: current.name, createdAt: current.createdAt,
            parentBundleRelativePath: current.parentBundleRelativePath, rootBundleRelativePath: "@/counted.lungfishfastq",
            rootFASTQFilename: "reads.fastq", payload: current.payload, lineage: current.lineage,
            operation: current.operation, cachedStatistics: current.cachedStatistics, pairingMode: current.pairingMode
        )
        try FASTQBundle.saveDerivedManifest(older, in: result.output)
        XCTAssertEqual(FASTQBundle.loadDerivedManifest(in: result.output)?.rootBundleRelativePath, "@/counted.lungfishfastq")
        XCTAssertTrue(FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: childReads),
                      "the same answer with the root the older builds wrote")
    }

    private func gzip(_ source: URL, to destination: URL) throws {
        XCTAssertTrue(FileManager.default.createFile(atPath: destination.path, contents: nil))
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        process.arguments = ["-c", source.path]
        process.standardOutput = handle
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "gzip -c \(source.lastPathComponent)")
    }
}

/// What ``AmpliconChildWriter/syncProbe`` saw, in order.
private final class SyncProbeLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [(name: String, manifestExisted: Bool)] = []

    func append(_ name: String, manifestExisted: Bool) {
        lock.lock(); defer { lock.unlock() }
        entries.append((name, manifestExisted))
    }

    var names: [String] { lock.lock(); defer { lock.unlock() }; return entries.map(\.name) }
    var anyManifestBeforeSync: Bool { lock.lock(); defer { lock.unlock() }; return entries.contains { $0.manifestExisted } }
}
