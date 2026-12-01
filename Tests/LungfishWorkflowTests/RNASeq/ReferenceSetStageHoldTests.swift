// ReferenceSetStageHoldTests.swift - A stage whose lock fails goes with its attempt (lane X5-8, REFSET-STAGE-LEFT-WHEN-FLOCK-FAILS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Darwin
import XCTest
@testable import LungfishWorkflow

final class ReferenceSetStageHoldTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("refset-hold-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func names() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    /// A volume without flock answers ENOTSUP and not EWOULDBLOCK, so no build holds the stage and no sweep can take it
    /// either, since the sweep takes the same lock. Each attempt goes with its own stage, and another build's stage stays.
    func testAStageWhoseLockFailsForAnotherReasonThanAHeldLockIsRemovedAtEachAttempt() throws {
        let other = folder.appendingPathComponent(".busy.lungfishrefset.creating-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        var attempts = 0
        XCTAssertThrowsError(try ReferenceSetStageHold.make(in: folder, id: "set-a", lock: { _ in
            attempts += 1
            errno = ENOTSUP
            return -1
        }))
        XCTAssertEqual(attempts, 3, "three stages are tried")
        XCTAssertEqual(try names(), [other.lastPathComponent], "no stage of a failed attempt is left, and the other build's stays")
    }

    /// A sweep of another build can take a stage between its mkdir and its flock (EWOULDBLOCK). The stage is made again,
    /// and the attempt that was lost leaves nothing behind.
    func testALostStageIsMadeAgainAndOnlyTheHeldStageStays() throws {
        var attempts = 0
        let hold = try ReferenceSetStageHold.make(in: folder, id: "set-b", lock: { descriptor in
            attempts += 1
            guard attempts > 1 else {
                errno = EWOULDBLOCK
                return -1
            }
            return flock(descriptor, LOCK_EX | LOCK_NB)
        })
        defer { hold.release() }
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(try names(), [hold.url.lastPathComponent], "the lost stage is gone and the held one stays")
    }

    /// The lock a build passes is the exclusive flock that `removeAbandonedStages` tries, so a second descriptor cannot take it.
    func testTheDefaultLockHoldsTheStageAgainstASecondDescriptor() throws {
        let hold = try ReferenceSetStageHold.make(in: folder, id: "set-c")
        defer { hold.release() }
        let second = open(hold.url.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        XCTAssertGreaterThanOrEqual(second, 0)
        defer { close(second) }
        XCTAssertEqual(flock(second, LOCK_EX | LOCK_NB), -1, "a held stage is one the sweep cannot take")
        XCTAssertEqual(errno, EWOULDBLOCK)
    }
}
