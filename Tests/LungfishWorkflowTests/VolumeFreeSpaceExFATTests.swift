// VolumeFreeSpaceExFATTests.swift - The disk checks read a real exFAT volume's free space, not 0
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import Darwin
@testable import LungfishWorkflow
import LungfishCore

/// An exFAT volume reads 0 for the bytes available for important usage and its real free space for the plain available
/// capacity (lane VFS). A 128 MB exFAT image on galah read 0 and 133,988,352. Each disk check of the workflow layer must
/// read the real figure there. Run it on an exFAT volume with `scripts/testing/exfat-tests.sh VolumeFreeSpaceExFAT`, or
/// set `LUNGFISH_EXFAT_TEST_ROOT` to an exFAT volume root. Without it every test skips.
final class VolumeFreeSpaceExFATTests: XCTestCase {

    private var root: URL?

    override func setUpWithError() throws {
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
        guard typeName == "exfat" else {
            throw XCTSkip("LUNGFISH_EXFAT_TEST_ROOT is \(typeName), not exfat.")
        }
        let folder = URL(fileURLWithPath: volume, isDirectory: true)
            .appendingPathComponent("volume-free-space-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        root = folder
    }

    override func tearDownWithError() throws {
        if let root {
            try? FileManager.default.removeItem(at: root)
        }
    }

    /// The import's reader, the run preflight's reader and the cell map's check each read more than 0 bytes free.
    func testEachReaderReadsTheFreeSpaceOfAnExFATVolume() throws {
        let folder = try XCTUnwrap(root)
        XCTAssertGreaterThan(ClumpifyDiskNeed.volumeFreeSpace(folder) ?? -1, 0, "the import's reader")
        XCTAssertGreaterThan(RunFitPreflight.volumeFreeSpace(folder) ?? -1, 0, "the run preflight's reader")
        XCTAssertGreaterThan(try RNASeqResultWriter.availableBytes(folder), 0, "the cell map's check")
    }

    /// A small sample on an exFAT volume with room for it passes the free-disk check before clumpify.
    func testClumpifyDiskCheckPassesASmallSampleOnAnExFATVolume() throws {
        let folder = try XCTUnwrap(root)
        let reads = folder.appendingPathComponent("barcode49.fastq")
        try Data(repeating: 0x41, count: 4_096).write(to: reads)
        let verdict = ClumpifyDiskNeed.verdict(
            inputFiles: [reads], folder: folder, freeSpace: ClumpifyDiskNeed.volumeFreeSpace
        )
        XCTAssertEqual(verdict, .enough)
    }

    /// A small paired trim and a small Viral Recon staging on an exFAT volume pass the free-disk check before staging, read
    /// through the staging check's own reader (ruling VFS-SEVERITY, item 2).
    func testStagingScratchCheckPassesASmallRunOnAnExFATVolume() throws {
        let folder = try XCTUnwrap(root)
        let reads = folder.appendingPathComponent("sample_R1.fastq")
        try Data(repeating: 0x41, count: 4_096).write(to: reads)
        for route in [StagingScratchNeed.Route.fastpTrim, .viralReconStaging] {
            let verdict = StagingScratchNeed.verdict(
                route: route, inputFiles: [reads], folder: folder, freeSpace: StagingScratchNeed.freeSpaceReader
            )
            XCTAssertEqual(verdict, .enough, "\(route)")
        }
    }
}
