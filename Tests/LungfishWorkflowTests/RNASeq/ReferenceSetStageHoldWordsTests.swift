// ReferenceSetStageHoldWordsTests.swift - A stage lock that fails names its cause and Settings (lane W3A-15, REFSET-STAGE-HOLD-WORDS-NO-CAUSE)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Darwin
import XCTest
@testable import LungfishWorkflow

final class ReferenceSetStageHoldWordsTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("refset-words-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A storage disk that cannot lock files answers ENOTSUP at every attempt. The words name that cause and the place to
    /// choose another storage folder, not only the folder.
    func testAStageLockThatFailsNamesTheCauseAndSettings() throws {
        XCTAssertThrowsError(try ReferenceSetStageHold.make(in: folder, id: "set-a", lock: { _ in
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
}
