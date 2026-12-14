// AmpliconChildDurabilityTests.swift - The amplicon child's checksums, durable publish, root and scratch sweep
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Darwin
import XCTest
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
