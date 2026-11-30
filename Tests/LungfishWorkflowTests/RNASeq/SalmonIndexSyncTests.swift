// SalmonIndexSyncTests.swift - An index cut short by a crash is not settled (lane W9-3, RNASEQ-INDEX-NOT-SYNCED)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCore
@testable import LungfishWorkflow
import LungfishTestSupport

final class SalmonIndexSyncTests: XCTestCase {
    var base: URL!
    var root: URL!
    var capture: URL!
    var stand: ManagedTestStandIn!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("salmon-sync-\(UUID().uuidString)", isDirectory: true)
        root = base.appendingPathComponent("root", isDirectory: true)
        capture = base.appendingPathComponent("capture", isDirectory: true)
        for folder in [root!, capture!, base.appendingPathComponent("inputs", isDirectory: true)] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        stand = try ManagedTestStandIn(prefix: "salmon-sync-home")
        try stand.install("salmon", script: SalmonIndexCacheTests.salmonScript(capture: capture))
        let meta = stand.home.appendingPathComponent(".lungfish/conda/envs/salmon/conda-meta", isDirectory: true)
        try FileManager.default.createDirectory(at: meta, withIntermediateDirectories: true)
        try Data(#"{"name":"salmon","version":"2.11.0","build":"h0_0"}"#.utf8).write(to: meta.appendingPathComponent("salmon-2.11.0-h0_0.json"))
        try Data("2.11.0".utf8).write(to: capture.appendingPathComponent("version"))
    }

    override func tearDownWithError() throws {
        stand?.remove()
        try? FileManager.default.removeItem(at: base)
    }

    func cache() -> SalmonIndexCache {
        SalmonIndexCache(
            storageRoot: root, runner: NativeToolRunner(toolsDirectory: nil, homeDirectory: stand.home, appIdentity: .preview),
            provenanceWriter: ProvenanceWriter(signingProvider: nil), host: SalmonIndexCacheTests.roomy, freeSpace: { _ in 1_000_000_000_000 })
    }

    /// The root record names each file of `index/` with its size, so a file a crash cut short is not an index to reuse.
    func testAnIndexWithACutFileIsNotSettled() async throws {
        let set = try await buildSyncTestSet(
            root: root, inputs: base.appendingPathComponent("inputs", isDirectory: true), annotation: ReferenceSetOwnerTests.annotation)
        let first = try await cache().ensure(SalmonIndexRequest(setID: set.manifest.id), linuxRoute: SalmonIndexCacheTests.route)
        XCTAssertNoThrow(try cache().published(first.key), "a whole index settles")
        try cutFileShort(first.indexURL.appendingPathComponent("refseq.bin"))
        XCTAssertThrowsError(try cache().published(first.key), "an index with a cut file must not settle") { error in
            XCTAssertEqual(error as? SalmonIndexError, .publishedIndexDiffers(path: first.url.path))
        }
    }
}
