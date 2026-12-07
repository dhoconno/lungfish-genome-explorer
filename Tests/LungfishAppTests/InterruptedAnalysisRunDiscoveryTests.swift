// InterruptedAnalysisRunDiscoveryTests.swift - Remove Partial Output on a folder that was deleted or completed meanwhile
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Issue 37, lane H-WORDS, ruling R-UX-CLEAR item 6 and H-RESTORE-fix F3. The rows are made as discovery makes them, with a
// center of the test's own, so nothing here reads or writes the saved list of a project.

import Foundation
import XCTest
@testable import LungfishApp
import LungfishCore
import LungfishKit
import LungfishTestSupport

@MainActor
final class InterruptedAnalysisRunDiscoveryTests: XCTestCase {
    private var scratch: URL!

    override func setUp() async throws {
        try await super.setUp()
        scratch = try TestTempDirectory.make(prefix: "interrupted-run-removal")
    }

    override func tearDown() async throws {
        if let scratch { TestTempDirectory.cleanup(scratch) }
        scratch = nil
        try await super.tearDown()
    }

    /// An Interrupted row of its own center that holds a run folder of a project made here.
    private func interruptedRow(in center: OperationCenter) throws -> (id: UUID, folder: URL) {
        let project = scratch.appendingPathComponent("A.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let folder = try SavedOperationsFixture.makeRun(in: project)
        let run = OperationCenter.InterruptedAnalysisRun(
            directory: folder, record: AnalysisRunRecord.load(from: folder), sizeOnDiskBytes: 0, projectURL: project,
            scratchDirectories: [], scratchSizeOnDiskBytes: 0)
        return (try XCTUnwrap(center.registerInterruptedAnalysisRun(run)), folder)
    }

    /// The person deleted the run's folder in the Finder while the drive stayed attached. Nothing is left to remove, so the
    /// row clears and no alert follows.
    func testRemovePartialOutputOnAFolderDeletedInTheFinderClearsTheRowWithNoAlert() throws {
        let center = OperationCenter()
        let (id, folder) = try interruptedRow(in: center)
        try FileManager.default.removeItem(at: folder)

        XCTAssertNoThrow(try InterruptedAnalysisRunDiscovery.removePartialOutput(itemID: id, center: center), "no alert")
        XCTAssertFalse(center.items.contains { $0.id == id }, "the row is gone")
    }

    /// The run finished after all, so its record is gone and the folder holds a result. It is never deleted, and the words
    /// do not call it an interrupted run, since the row may be a Failed or a Cancelled one (H-RESTORE-fix F3).
    func testRemovePartialOutputOnACompletedFolderLeavesItInPlace() throws {
        let center = OperationCenter()
        let (id, folder) = try interruptedRow(in: center)
        try FileManager.default.removeItem(at: AnalysisRunRecord.url(in: folder))

        XCTAssertThrowsError(try InterruptedAnalysisRunDiscovery.removePartialOutput(itemID: id, center: center)) { error in
            let words = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            XCTAssertEqual(words, "This run's folder is no longer a partial output, so it was left in place and the row was cleared.")
            XCTAssertFalse(words.contains("interrupted"), "the row may be Failed or Cancelled: \(words)")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path), "the folder is still there")
    }
}
