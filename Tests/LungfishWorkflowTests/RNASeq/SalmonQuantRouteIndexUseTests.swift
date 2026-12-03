// SalmonQuantRouteIndexUseTests.swift - A result whose index use cannot be recorded is still a result (lane X3-7)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Darwin
import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

extension SalmonQuantRouteTests {
    // MARK: - SALMON-INDEX-USE-WRITE-THROWS-AFTER-RESULT

    /// The index's use file holds the sha256 of the result's written record, so it comes after the result. An index whose
    /// `uses/` cannot be written leaves a true result, which the route returns with one warning and does not refuse, and the
    /// set's use is still tried.
    func testAResultWhoseIndexUseCannotBeRecordedIsReturnedWithOneWarningThatNamesTheIndex() async throws {
        try XCTSkipIf(getuid() == 0, "root writes into a folder whatever its mode")
        let set = try await makeSetAndIndex()
        let cache = SalmonIndexCache(
            storageRoot: root, runner: runner, provenanceWriter: ProvenanceWriter(signingProvider: nil), host: Self.roomy,
            freeSpace: { _ in 1_000_000_000_000 })
        let index = try XCTUnwrap(try cache.published(
            SalmonIndexKey(setID: set, salmonVersion: "2.11.0", k: 31, decoys: .genome)), "the set has its index")
        let uses = index.url.appendingPathComponent(SalmonIndexCache.usesFolderName, isDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: uses.path), "a built index has its uses folder")
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: uses.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: uses.path) }

        let outcome = try await quant([try pairBundle("A")], set: set)
        XCTAssertNoThrow(try RNASeqResultBundle.load(from: outcome.resultURL), "the result is written")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: uses.path), [], "no use of the index was recorded")
        XCTAssertEqual(outcome.warnings.count, 1, "\(outcome.warnings)")
        XCTAssertTrue(outcome.warnings.first?.contains(index.url.path) ?? false, "the warning names the index's folder: \(outcome.warnings)")
        XCTAssertTrue(outcome.warnings.first?.contains("An index cleanup may not see this result") ?? false, "\(outcome.warnings)")
        let setUses = ReferenceSetOwner(storageRoot: root).setsFolder
            .appendingPathComponent("\(set).\(ReferenceSetManifest.folderExtension)/\(ReferenceSetOwner.usesFolderName)", isDirectory: true)
        let recorded = ((try? FileManager.default.contentsOfDirectory(atPath: setUses.path)) ?? []).filter { $0.hasSuffix(".json") }
        XCTAssertEqual(recorded.count, 1, "the set's use was still recorded: \(recorded)")
    }
}
