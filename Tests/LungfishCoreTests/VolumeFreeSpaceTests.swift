// VolumeFreeSpaceTests.swift - One rule for the free bytes of a volume, so an external drive never reads as full
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCore

/// A volume where the system keeps no purgeable-space accounting, such as an exFAT or HFS+ external drive, reads 0 for
/// the bytes available for important usage and not nil (lane VFS). A 128 MB exFAT image on galah read 0 for important
/// usage and 133,988,352 bytes plain. A value counts only when it is above 0: important usage first, then the plain
/// available capacity.
final class VolumeFreeSpaceTests: XCTestCase {

    private let fiveGB: Int64 = 5_000_000_000
    private let sevenGB: Int64 = 7_000_000_000

    func testImportantUsageZeroFallsToThePlainCapacity() {
        XCTAssertEqual(VolumeFreeSpace.bytes(importantUsage: 0, available: fiveGB), fiveGB)
    }

    func testImportantUsageAboveZeroWinsOverThePlainCapacity() {
        XCTAssertEqual(VolumeFreeSpace.bytes(importantUsage: sevenGB, available: fiveGB), sevenGB)
    }

    /// A full disk reads 0 in both values and stays full, so every disk check still refuses it.
    func testBothValuesZeroIsAFullDisk() {
        XCTAssertEqual(VolumeFreeSpace.bytes(importantUsage: 0, available: 0), 0)
    }

    /// A volume that gives neither value has no answer, and each caller keeps its own handling of that.
    func testNeitherValueIsNoAnswer() {
        XCTAssertNil(VolumeFreeSpace.bytes(importantUsage: nil, available: nil))
    }

    func testOneMissingValueLeavesTheOther() {
        XCTAssertEqual(VolumeFreeSpace.bytes(importantUsage: nil, available: fiveGB), fiveGB)
        XCTAssertEqual(VolumeFreeSpace.bytes(importantUsage: sevenGB, available: nil), sevenGB)
        XCTAssertEqual(VolumeFreeSpace.bytes(importantUsage: 0, available: nil), 0)
    }

    /// The reader answers for a folder on this Mac's disk and gives nil for a path that does not exist.
    func testTheReaderAnswersForAFolderThatExistsAndNotForOneThatDoesNot() throws {
        let folder = FileManager.default.temporaryDirectory
        XCTAssertGreaterThan(VolumeFreeSpace.bytes(at: folder) ?? -1, 0)
        let missing = folder.appendingPathComponent("volume-free-space-\(UUID().uuidString)/none", isDirectory: true)
        XCTAssertNil(VolumeFreeSpace.bytes(at: missing))
    }
}
