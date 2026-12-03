// SalmonIndexUsesTests.swift - What the uses of a salmon index mean to its removal (lane X3-7)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Darwin
import XCTest
@testable import LungfishWorkflow

extension SalmonIndexCacheTests {
    // MARK: - SALMON-INDEX-DAMAGED-USE-FILE-COUNTS-DEAD

    /// A use file the cache cannot decode may name a result that still needs the index, so it holds the index as a live use
    /// does, and the refusal names the file.
    func testAUseFileThatCannotBeDecodedHoldsTheIndexAndTheRemovalNamesIt() async throws {
        let set = try await makeSet()
        let built = try await ensure(SalmonIndexRequest(setID: set.manifest.id))
        let damaged = built.url.appendingPathComponent("\(SalmonIndexCache.usesFolderName)/\(String(repeating: "a", count: 64)).json")
        // A write that a crash cut short is not JSON.
        try Data(#"{"schemaVersion": 1, "resultPath": "/Proje"#.utf8).write(to: damaged)

        XCTAssertEqual(cache().liveUses(of: built.url, hashes: built.hashes), [damaged.path], "the damaged file holds the index")
        XCTAssertThrowsError(try cache().remove(built.key), "an index with a damaged use file must not be removed") { error in
            XCTAssertTrue(error.localizedDescription.contains(damaged.path), "the refusal names the damaged file: \(error.localizedDescription)")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: built.url.path), "the index is still there")
    }

    /// A use file that is there but cannot be read holds the index too, though it would be dead if it were read.
    func testAUseFileThatCannotBeReadHoldsTheIndexEvenWhenItsRecordWouldBeDead() async throws {
        try XCTSkipIf(getuid() == 0, "root reads a file whatever its mode")
        let set = try await makeSet()
        let built = try await ensure(SalmonIndexRequest(setID: set.manifest.id))
        let other = try result("other-result", naming: ["other1", "other2"])
        let use = try cache().recordUse(of: built, resultFolder: other)
        XCTAssertEqual(cache().liveUses(of: built.url, hashes: built.hashes), [], "a use of other hashes is dead when it is read")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: use.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: use.path) }

        XCTAssertThrowsError(try cache().remove(built.key), "an index with a use file nobody can read must not be removed") { error in
            XCTAssertTrue(error.localizedDescription.contains(use.path), "the refusal names the file: \(error.localizedDescription)")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: built.url.path), "the index is still there")
    }
}
