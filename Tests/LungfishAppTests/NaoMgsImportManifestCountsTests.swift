// NaoMgsImportManifestCountsTests.swift - A whole NAO-MGS import writes read pairs and placed mates apart
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// W3D-2 review SF1. The lane tested the stream, a manifest round trip with literal values and the CLI words of a
// hand-made result. These run `MetagenomicsImportService.importNaoMgs` on the ruling's three-pair table
// (`Tests/Fixtures/naomgs/mate-counts/with_rev_start.tsv`, W3-BIO-A) and read the result and `manifest.json`, so the
// per-sample sums of the service are under test too.

import Foundation
import XCTest
@testable import LungfishApp
import LungfishCore
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class NaoMgsImportManifestCountsTests: XCTestCase {
    private var root: URL!
    private var storageBefore: ManagedSamtoolsGate.SavedRoots?

    override func setUp() async throws {
        root = try TestTempDirectory.make(prefix: "naomgs-import-manifest-counts")
        storageBefore = NaoMgsNvdAppFixtures.useStorage(try await NaoMgsNvdAppFixtures.installFixtureTaxonomy(in: root))
    }

    override func tearDownWithError() throws {
        NaoMgsNvdAppFixtures.restoreStorage(storageBefore)
        TestTempDirectory.cleanup(root)
    }

    /// The ruling's table, whose three rows each place both mates.
    private static let withRevStart = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/naomgs/mate-counts/with_rev_start.tsv")

    /// The same table with its last column, `prim_align_ref_start_rev`, left out, as `NaoMgsMateCountFixtures.noRevStart`.
    private static func noRevStartText() throws -> String {
        let lines = try String(contentsOf: withRevStart, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: true)
        return lines.map { $0.split(separator: "\t", omittingEmptySubsequences: false).dropLast().joined(separator: "\t") }
            .joined(separator: "\n") + "\n"
    }

    private struct Imported {
        let result: NaoMgsImportResult
        let manifest: NaoMgsManifest
    }

    private func importTable(_ text: String) async throws -> Imported {
        let incoming = root.appendingPathComponent("Incoming/S1", isDirectory: true)
        let imports = root.appendingPathComponent("Imports", isDirectory: true)
        try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: imports, withIntermediateDirectories: true)
        try text.write(to: incoming.appendingPathComponent("virus_hits_final.tsv"), atomically: true, encoding: .utf8)
        let result = try await MetagenomicsImportService.importNaoMgs(
            inputURL: incoming, outputDirectory: imports, fetchReferences: false,
            provenanceCommand: ["lungfish-cli", "import", "nao-mgs"]
        )
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(
            NaoMgsManifest.self, from: Data(contentsOf: result.resultDirectory.appendingPathComponent("manifest.json")))
        return Imported(result: result, manifest: manifest)
    }

    func testImportWritesReadPairsAndPlacedMatesToTheManifest() async throws {
        try ManagedSamtoolsGate.requireForXCTest()
        let imported = try await importTable(String(contentsOf: Self.withRevStart, encoding: .utf8))
        XCTAssertEqual(imported.result.totalHitReads, 3, "three rows are three read pairs")
        XCTAssertEqual(imported.result.placedReadCount, 6, "each row places both mates")
        XCTAssertEqual(imported.result.warnings, [])
        XCTAssertEqual(imported.manifest.hitCount, 3)
        XCTAssertEqual(imported.manifest.placedReadCount, 6)
    }

    func testImportOfATableWithNoSecondMateStartWarnsAndCountsFirstMates() async throws {
        try ManagedSamtoolsGate.requireForXCTest()
        let imported = try await importTable(try Self.noRevStartText())
        XCTAssertEqual(imported.result.warnings, [NaoMgsDatabase.noSecondMateStartWarning])
        XCTAssertEqual(imported.result.totalHitReads, 3)
        XCTAssertEqual(imported.result.placedReadCount, 3, "a second mate with no start is not placed")
        XCTAssertEqual(imported.manifest.hitCount, 3)
        XCTAssertEqual(imported.manifest.placedReadCount, 3)
    }
}
