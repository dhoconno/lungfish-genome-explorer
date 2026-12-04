// SalmonIndexStageHoldTests.swift - A salmon stage whose lock fails goes with its attempt (lane W3A-15, SALMON-STAGE-HOLD-FLOCK-FAIL-PROBE)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Darwin
import XCTest
@testable import LungfishWorkflow

final class SalmonIndexStageHoldTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("salmon-hold-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func names() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    /// A lock that fails leaves a stage that no sweep can take, since `removeAbandonedStages` takes the same lock. Each
    /// attempt goes with its own stage, and another build's stage stays.
    func testAStageWhoseLockFailsIsRemovedAtEachAttempt() throws {
        let other = folder.appendingPathComponent(".salmon-busy.creating-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        var attempts = 0
        XCTAssertThrowsError(try SalmonIndexStageHold.make(in: folder, name: "salmon-a", lock: { _ in
            attempts += 1
            return -1
        }))
        XCTAssertEqual(attempts, 3, "three stages are tried")
        XCTAssertEqual(try names(), [other.lastPathComponent], "no stage of a failed attempt is left, and the other build's stays")
    }

    /// A storage disk that cannot lock files answers ENOTSUP at every attempt. The salmon words are the reference set's,
    /// naming that cause and the place to choose another storage folder (REFSET-STAGE-HOLD-WORDS-NO-CAUSE).
    func testAStageLockThatFailsNamesTheCauseAndSettings() throws {
        XCTAssertThrowsError(try SalmonIndexStageHold.make(in: folder, name: "salmon-c", lock: { _ in
            errno = ENOTSUP
            return -1
        })) { error in
            let words = error.localizedDescription
            let cause = String(cString: strerror(ENOTSUP))
            XCTAssertTrue(words.contains("(\(cause))"), "the words name the cause: \(words)")
            XCTAssertTrue(words.contains("Settings"), "the words name where to choose another folder: \(words)")
            XCTAssertEqual(words, "Lungfish could not lock a staging folder in \(self.folder.path) (\(cause)). The disk that holds "
                + "the storage folder may not support file locks, as some network and ExFAT disks do not. Choose a storage "
                + "folder on another disk in Settings.")
        }
    }

    /// The lock a build passes by default is the exclusive flock that the sweep tries, so a second descriptor cannot take it.
    func testTheDefaultLockHoldsTheStageAgainstASecondDescriptor() throws {
        let hold = try SalmonIndexStageHold.make(in: folder, name: "salmon-b")
        defer { hold.release() }
        XCTAssertEqual(try names(), [hold.url.lastPathComponent])
        let second = open(hold.url.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        XCTAssertGreaterThanOrEqual(second, 0)
        defer { close(second) }
        XCTAssertEqual(flock(second, LOCK_EX | LOCK_NB), -1, "a held stage is one the sweep cannot take")
        XCTAssertEqual(errno, EWOULDBLOCK)
    }
}
