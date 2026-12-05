// FreeSpaceReaderCopiesTests.swift - One reader for the free bytes of a volume, read through a new URL every time
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishTestSupport
import XCTest

@testable import LungfishWorkflow

/// Four places read a volume's free bytes with one key, and only `RunFitPreflight.volumeFreeSpace` read through a new URL
/// (FREE-SPACE-READER-COPIES). A URL answers `resourceValues` from the values it kept of an earlier read, so a caller that
/// checks twice with one URL was shown the first figure again, and a refusal or a sheet then quoted free space that was no
/// longer true. The clumpify check, the first of the three copies, now reads as the run-fit check does.
final class FreeSpaceReaderCopiesTests: XCTestCase {

    /// Writes `bytes` of real data into `folder`, flushed, so the volume has less free space after it.
    private func fill(_ folder: URL, bytes: Int) throws {
        let file = folder.appendingPathComponent("filler.bin")
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: nil))
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.write(contentsOf: Data(repeating: 0xA5, count: bytes))
        try handle.synchronize()
    }

    /// A second read after a write sees the new value. The clumpify check read through the URL its caller handed over, so a
    /// caller that kept one folder URL across two checks was shown the first figure again.
    func testASecondClumpifyReadAfterAWriteSeesTheNewFigure() throws {
        let root = try TestTempDirectory.make(prefix: "free-space-copies-write")
        defer { TestTempDirectory.cleanup(root) }
        let written = 64 * 1_048_576
        _ = try XCTUnwrap(ClumpifyDiskNeed.volumeFreeSpace(root))  // a reader that keeps the URL's values caches this one
        try fill(root, bytes: written)
        let second = try XCTUnwrap(ClumpifyDiskNeed.volumeFreeSpace(root))
        // A read through a URL made now, right after the second read, so space another process frees or takes during the
        // write does not move the comparison. A cached second read is off by the whole write.
        let freshValues = try URL(fileURLWithPath: root.path).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        let fresh = try XCTUnwrap(freshValues.volumeAvailableCapacityForImportantUsage)
        XCTAssertLessThan(abs(second - fresh), Int64(written / 4), "second read \(second), a fresh read \(fresh), after \(written) bytes")
    }

    /// The clumpify check and the run-fit check read one way, so they give one figure for one folder.
    func testTheClumpifyCheckAndTheRunFitCheckAnswerAlike() throws {
        let root = try TestTempDirectory.make(prefix: "free-space-copies-alike")
        defer { TestTempDirectory.cleanup(root) }
        let runFitBefore = try XCTUnwrap(RunFitPreflight.volumeFreeSpace(root))
        let clumpify = try XCTUnwrap(ClumpifyDiskNeed.volumeFreeSpace(root))
        let runFit = try XCTUnwrap(RunFitPreflight.volumeFreeSpace(root))
        // Free space moves between two reads when another test process writes or removes a file at the same time (the
        // unit tier's failure had the later read exactly 64 MiB lower than the first), so the clumpify figure need only be
        // close to the run-fit read taken just before it or the one taken just after it.
        XCTAssertLessThan(
            min(abs(clumpify - runFitBefore), abs(clumpify - runFit)), 64 * 1_048_576,
            "clumpify \(clumpify), run-fit \(runFitBefore) before and \(runFit) after")
    }

    /// The folder of a clumpify run is often made after the check, so its volume is the one of the nearest folder above it
    /// that exists, as the run-fit check reads it.
    func testTheClumpifyCheckFindsTheVolumeOfAFolderThatDoesNotExistYet() throws {
        let root = try TestTempDirectory.make(prefix: "free-space-copies-missing")
        defer { TestTempDirectory.cleanup(root) }
        let notYet = root.appendingPathComponent("work/sample", isDirectory: true)
        XCTAssertNotNil(ClumpifyDiskNeed.volumeFreeSpace(notYet), "the volume of the nearest folder that exists answers")
        XCTAssertFalse(FileManager.default.fileExists(atPath: notYet.path), "the check creates nothing")
    }
}
