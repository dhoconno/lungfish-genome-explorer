// VolumeFreeSpaceReaderTests.swift - The import's and the staging's disk checks pass an external drive with room
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishWorkflow
import LungfishCore
import LungfishTestSupport

/// A volume where the system keeps no purgeable-space accounting, such as an exFAT or HFS+ external drive, reads 0 for
/// the bytes available for important usage and not nil (lane VFS). A user's import onto a Samsung T7 refused every
/// sample with "has Zero KB free". Each check here gets a reader built on ``VolumeFreeSpace``'s rule and fed the two
/// values such a volume gives. `VolumeFreeSpaceExFATTests` reads a real exFAT volume through the shipped readers.
final class VolumeFreeSpaceReaderTests: XCTestCase {

    private var root: URL!
    private let plenty: Int64 = 50_000_000_000

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "volume-free-space-reader")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    /// A reader on the shared rule, fed the two values a volume gives.
    private func reader(importantUsage: Int64?, available: Int64?) -> ClumpifyDiskNeed.FreeSpaceReader {
        { _ in VolumeFreeSpace.bytes(importantUsage: importantUsage, available: available) }
    }

    private func writeReads(_ name: String) throws -> URL {
        let reads = root.appendingPathComponent(name)
        try Data(repeating: 0x41, count: 4_096).write(to: reads)
        return reads
    }

    /// Important usage 0 with plenty plain lets a sample whose reads fit go on to clumpify.
    func testClumpifyVerdictPassesWhenImportantUsageReadsZero() throws {
        let reads = try writeReads("barcode49.fastq")
        let verdict = ClumpifyDiskNeed.verdict(
            inputFiles: [reads], folder: root, freeSpace: reader(importantUsage: 0, available: plenty)
        )
        XCTAssertEqual(verdict, .enough)
    }

    /// A full disk, both values 0, still refuses the sample.
    func testClumpifyVerdictRefusesWhenBothValuesReadZero() throws {
        let reads = try writeReads("barcode49.fastq")
        let verdict = ClumpifyDiskNeed.verdict(
            inputFiles: [reads], folder: root, freeSpace: reader(importantUsage: 0, available: 0)
        )
        XCTAssertEqual(verdict, .tooLittle(needBytes: 20_480, freeBytes: 0))
    }

    /// Important usage 0 with plenty plain lets the fastp trim and the Viral Recon staging go on (ruling VFS-SEVERITY,
    /// item 2), and a full disk still refuses both.
    func testStagingScratchVerdictPassesWhenImportantUsageReadsZero() throws {
        let reads = try writeReads("sample_R1.fastq")
        for route in [StagingScratchNeed.Route.fastpTrim, .viralReconStaging] {
            let passes = StagingScratchNeed.verdict(
                route: route, inputFiles: [reads], folder: root, freeSpace: reader(importantUsage: 0, available: plenty)
            )
            XCTAssertEqual(passes, .enough, "\(route)")
            let full = StagingScratchNeed.verdict(
                route: route, inputFiles: [reads], folder: root, freeSpace: reader(importantUsage: 0, available: 0)
            )
            guard case .tooLittle(_, let free) = full else {
                return XCTFail("\(route): a full disk gave \(full)")
            }
            XCTAssertEqual(free, 0, "\(route)")
        }
    }

    /// The shipped readers of the import and the staging read a folder on this Mac's disk, which answers.
    func testShippedReadersAnswerForAFolderThatExists() {
        XCTAssertGreaterThan(ClumpifyDiskNeed.volumeFreeSpace(root) ?? -1, 0)
        XCTAssertGreaterThan(StagingScratchNeed.freeSpaceReader(root) ?? -1, 0)
    }
}
