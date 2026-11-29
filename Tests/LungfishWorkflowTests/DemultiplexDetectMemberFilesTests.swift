// DemultiplexDetectMemberFilesTests.swift - Detect Barcodes reads every member of a multi-file bundle, as the run does
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W1-6, row DEMUX-DETECT-FIRST-MEMBER (ruling BIO-DEMUX-MEMBER-FILE items 2 and 3, S3). Detect in the Demux tab gets
// the first member of a bundle that lists its files in `source-files.json` (an ONT import's chunks, a merge's members),
// and it read that file alone, while the run reads the bundle whole. These tests call Detect on the bundle and on its
// first member, the drawer's URL, through the count of the read names, which starts no tool.

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class DemultiplexDetectMemberFilesTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "demux-detect-members")
    }

    override func tearDown() {
        if let root { TestTempDirectory.cleanup(root) }
        super.tearDown()
    }

    /// A bundle in a project with two members of 3,000 reads each, listed in `source-files.json`. Every name of the first
    /// member carries D701's index and every name of the second carries D702's.
    private func twoMemberBundle() throws -> URL {
        let bundle = root.appendingPathComponent("Project.lungfish", isDirectory: true)
            .appendingPathComponent("two.\(FASTQBundle.directoryExtension)", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        for (member, index) in [("run_0.fastq", "ATTACTCG"), ("run_1.fastq", "TCCGGAGA")] {
            try DemuxFloorFixtures.write(
                names: (0..<3_000).map { "\(member)-r\($0) 1:N:0:\(index)" }, seed: 7,
                to: bundle.appendingPathComponent(member)
            )
        }
        let entries = ["run_0.fastq", "run_1.fastq"].map {
            FASTQSourceFileManifest.SourceFileEntry(filename: $0, originalPath: "/original/\($0)", sizeBytes: 1, isSymlink: false)
        }
        try FASTQSourceFileManifest(files: entries).save(to: bundle)
        XCTAssertTrue(FASTQBundle.isMultiFileBundle(bundle))
        return bundle
    }

    private func detect(_ input: URL, readLimit: Int = 10_000) async throws -> (scanned: Int, hits: [String: Int]) {
        let result = try await DemultiplexingPipeline().scout(
            inputURL: input, kit: BarcodeKitRegistry.truseqSingleA, errorRate: 0.15, readLimit: readLimit,
            progress: { _, _ in }
        )
        let hits = Dictionary(result.detections.map { ($0.barcodeID, $0.hitCount) }, uniquingKeysWith: +)
        print("DETECTMEMBERS \(input.lastPathComponent) limit \(readLimit): scanned \(result.readsScanned), "
              + "hits \(hits.sorted { $0.key < $1.key })")
        return (result.readsScanned, hits)
    }

    /// Detect of the bundle, and of its first member, the URL the drawer passes (`ViewerViewController+FASTQDrawer.swift:115`),
    /// scans the 6,000 reads of both members and counts both barcodes. With a limit of 4,000 it reads the first member
    /// whole and the first 1,000 reads of the second. At the base each read the first member alone, 3,000 reads, and
    /// counted D701 alone.
    func testDetectOfATwoMemberBundleScansEveryMember() async throws {
        let bundle = try twoMemberBundle()
        let first = try XCTUnwrap(FASTQBundle.resolvePrimaryFASTQURL(for: bundle))
        XCTAssertEqual(first.lastPathComponent, "run_0.fastq")
        for input in [bundle, first] {
            let whole = try await detect(input)
            XCTAssertEqual(whole.scanned, 6_000, input.lastPathComponent)
            XCTAssertEqual(whole.hits, ["D701": 3_000, "D702": 3_000], input.lastPathComponent)
        }
        let limited = try await detect(first, readLimit: 4_000)
        XCTAssertEqual(limited.scanned, 4_000)
        XCTAssertEqual(limited.hits, ["D701": 3_000, "D702": 1_000])
    }

    /// A file that is in no multi-file bundle is read as at the base.
    func testDetectOfAFileInNoBundleReadsThatFile() async throws {
        let project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let file = project.appendingPathComponent("one.fastq")
        try DemuxFloorFixtures.write(names: (0..<2_000).map { "r\($0) 1:N:0:ATTACTCG" }, seed: 7, to: file)
        let result = try await detect(file)
        XCTAssertEqual(result.scanned, 2_000)
        XCTAssertEqual(result.hits, ["D701": 2_000])
    }
}
