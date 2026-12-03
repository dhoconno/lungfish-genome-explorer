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

    // MARK: - SALMON-INDEX-OLD-NODECOY-TWO-HASHES

    /// The no-decoys index of a set as a Lungfish before lane W10-3 left it. `index-key.json` holds two hashes and the root
    /// record, which would size the key file, is gone, while salmon's `info.json` holds the decoy pair as the sha256 of empty input.
    func olderNoDecoysIndex() async throws -> SalmonIndexOutcome {
        let set = try await makeSet()
        let built = try await ensure(SalmonIndexRequest(setID: set.manifest.id, decoys: .none))
        let keyURL = built.url.appendingPathComponent(SalmonIndexKeyFile.filename)
        var file = try JSONDecoder().decode(SalmonIndexKeyFile.self, from: Data(contentsOf: keyURL))
        file.indexDecoySeqHash = nil
        file.indexDecoyNameHash = nil
        try JSONEncoder().encode(file).write(to: keyURL)
        for name in [".lungfish-provenance.json", "provenance"] {
            try FileManager.default.removeItem(at: built.url.appendingPathComponent(name))
        }
        let info = try String(contentsOf: built.url.appendingPathComponent("index/info.json"), encoding: .utf8)
        XCTAssertTrue(info.contains("\"decoy_seq_hash\""), "info.json holds the decoy pair: \(info)")
        let older = try XCTUnwrap(try cache().published(built.key), "the older index settles on its key file")
        XCTAssertEqual(older.hashes.all, ["seq1", "name1"], "the key file holds two hashes")
        return older
    }

    /// A result folder whose record names its index by field name, as a quantification's record does.
    func resultRecord(_ name: String, _ fields: [(String, String)]) throws -> URL {
        let folder = base.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let text = "{" + fields.map { "\"\($0.0)\": \"\($0.1)\"" }.joined(separator: ", ") + "}\n"
        try Data(text.utf8).write(to: folder.appendingPathComponent(".lungfish-provenance.json"))
        return folder
    }

    func ownResult() throws -> URL {
        try resultRecord("own-result", [("index_seq_hash", "seq1"), ("index_name_hash", "name1")])
    }

    func decoyAwareResult() throws -> URL {
        try resultRecord("aware-result", [
            ("index_seq_hash", "seq1"), ("index_name_hash", "name1"), ("index_decoy_seq_hash", "dseq1"), ("index_decoy_name_hash", "dname1"),
        ])
    }

    /// A result made through the older index names its two hashes and no pair, and keeps doing so, so it still holds the index.
    /// A result of the decoy-aware index of the set shares those two hashes and names a pair, so it is not a use of it.
    func testADecoyAwareResultIsNotAUseOfAnOlderNoDecoysIndexAndAResultOfTheIndexStillIs() async throws {
        let older = try await olderNoDecoysIndex()
        let own = try ownResult(), aware = try decoyAwareResult()
        try cache().recordUse(of: older, resultFolder: own)
        try cache().recordUse(of: older, resultFolder: aware)

        let ownPath = own.standardizedFileURL.path
        XCTAssertEqual(cache().liveUses(of: older.url, hashes: older.hashes), [ownPath], "only the result of the index holds it")
        XCTAssertThrowsError(try cache().remove(older.key)) { error in
            XCTAssertEqual(error as? SalmonIndexError, .inUse(index: older.url.path, results: [ownPath]), "\(error.localizedDescription)")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: older.url.path), "the index is still there")
    }

    func testAnOlderNoDecoysIndexThatOnlyADecoyAwareResultNamesCanBeRemoved() async throws {
        let older = try await olderNoDecoysIndex()
        try cache().recordUse(of: older, resultFolder: try decoyAwareResult())

        XCTAssertNoThrow(try cache().remove(older.key), "no result of the index is left to hold it")
        XCTAssertFalse(FileManager.default.fileExists(atPath: older.url.path), "the index is removed")
    }

    /// A record that holds a decoy field name only inside a path is still a record of the older index's result.
    func testAResultWhosePathHoldsADecoyFieldNameStillHoldsAnOlderNoDecoysIndex() async throws {
        let older = try await olderNoDecoysIndex()
        let own = try resultRecord("own-result", [
            ("index_seq_hash", "seq1"), ("index_name_hash", "name1"), ("output", "/p/index_decoy_seq_hash-run/genes.tsv"),
        ])
        try cache().recordUse(of: older, resultFolder: own)

        XCTAssertEqual(cache().liveUses(of: older.url, hashes: older.hashes), [own.standardizedFileURL.path], "the result holds the index")
        XCTAssertThrowsError(try cache().remove(older.key), "an index a result needs must not be removed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: older.url.path), "the index is still there")
    }
}
