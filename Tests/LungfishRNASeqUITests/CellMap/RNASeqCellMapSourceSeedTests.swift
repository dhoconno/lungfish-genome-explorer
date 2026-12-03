// RNASeqCellMapSourceSeedTests.swift - The Source fact of a computed embedding names its seed and threads (X9-5, SC-VIEW-SOURCE-SEED)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// UX U-A4 words the Source row "Computed by <tool> <version>, seed <s>, threads <t>", and the Labels row the same way. The
// seed and the thread count are the manifest's `origin.settings`, which `rnaseq cell-map compute` writes
// (`docs/formats/rnaseq-cell-map.md`, the `origin` row). A key the record lacks reads Not recorded (UX 5). The words of an
// imported map do not change.

import AppKit
@testable import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishRNASeqUI
@testable import LungfishWorkflow

@MainActor
final class RNASeqCellMapSourceSeedTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "x9-5-source-seed") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    /// A computed cell map of the 200-cell cut, with the origin a compute run writes and `settings` as given.
    private func computedMap(name: String, parent: URL, settings: [String: String]) throws -> URL {
        let all = Array(1...Int32(200))
        let drawn = all.filter { !RNASeqCellMapViewFixtures.leftOut.contains($0) }
        let labelled = all.filter { !RNASeqCellMapViewFixtures.unlabelled.contains($0) }
        let table = "source/compute/embedding.tsv"
        let request = RNASeqResultWriter.CellMapRequest(
            name: name, parent: parent, origin: .init(kind: .computed, tool: "scanpy", toolVersion: "1.11.5", settings: settings),
            embeddings: [.init(name: "UMAP", method: "UMAP", source: .computed, sourceFile: table, otherCounts: false, dimensions: 2, cells: drawn,
                               values: drawn.flatMap { [RNASeqCellMapViewFixtures.umap($0).x, RNASeqCellMapViewFixtures.umap($0).y] })],
            labelSets: [.init(name: "leiden", source: .computed, sourceFile: table, cells: labelled,
                              labels: labelled.map(RNASeqCellMapViewFixtures.label))],
            createdAt: Date(timeIntervalSince1970: 1_800_000_000))
        let map = root.appendingPathComponent("\(name).lungfishrnaseq", isDirectory: true)
        try RNASeqCellMapViewFixtures.write(request, to: map)
        return map
    }

    private func open(_ map: URL) async throws -> (RNASeqResultSurface, RNASeqCellMapViewController) {
        let surface = RNASeqResultSurface()
        let outcome = RNASeqResultSurface.read(map)
        guard case .loaded(let result) = outcome else {
            XCTFail("the cell map does not read: \(outcome)")
            throw CocoaError(.fileReadCorruptFile)
        }
        surface.present(outcome, bundleURL: map, cellMap: await RNASeqCellMapLoader.load(result: result, bundleURL: map))
        let controller = try XCTUnwrap(surface.controller.cellMap)
        surface.controller.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        surface.controller.view.layoutSubtreeIfNeeded()
        return (surface, controller)
    }

    func testTheSourceAndLabelsFactsOfAComputedMapNameTheSeedAndThreads() async throws {
        let parent = try RNASeqCellMapViewFixtures.parent(RNASeqCellMapViewFixtures.starsolo, name: "pbmc_1k_v3", in: root)
        let (surface, controller) = try await open(try computedMap(name: "pbmc-computed", parent: parent, settings: ["seed": "7", "threads": "4"]))
        defer { withExtendedLifetime(surface) {} }
        let shown = try XCTUnwrap(controller.snapshot)
        let facts = controller.factLines(shown)
        XCTAssertEqual(facts.first { $0.label == "Source" }?.value, "Computed by scanpy 1.11.5, seed 7, threads 4")
        XCTAssertEqual(facts.first { $0.label == "Labels" }?.value, "leiden, computed by scanpy 1.11.5, seed 7, threads 4",
                       "the Labels row is written the same way as Source")
        let lines = Dictionary(controller.wordLines(shown).map { ($0.id, $0.text) }, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(lines["rnaseq-cell-map-computed-by"], "Computed by scanpy 1.11.5, seed 7, threads 4")
        XCTAssertEqual(lines["rnaseq-cell-map-labels-computed-by"], "Computed by scanpy 1.11.5, seed 7, threads 4")
    }

    func testASettingTheRecordLacksReadsNotRecorded() async throws {
        let parent = try RNASeqCellMapViewFixtures.parent(RNASeqCellMapViewFixtures.starsolo, name: "pbmc_1k_v3", in: root)
        let (surface, controller) = try await open(try computedMap(name: "pbmc-seed-only", parent: parent, settings: ["seed": "0"]))
        defer { withExtendedLifetime(surface) {} }
        let shown = try XCTUnwrap(controller.snapshot)
        XCTAssertEqual(controller.factLines(shown).first { $0.label == "Source" }?.value,
                       "Computed by scanpy 1.11.5, seed 0, threads \(RNASeqResultBundle.notRecordedText)")
    }

    func testTheSourceOfAnImportedMapGainsNoSeed() async throws {
        let (_, map) = try RNASeqCellMapViewFixtures.cellMap(in: root)
        let (surface, controller) = try await open(map)
        defer { withExtendedLifetime(surface) {} }
        let shown = try XCTUnwrap(controller.snapshot)
        let source = try XCTUnwrap(controller.factLines(shown).first { $0.label == "Source" }?.value)
        XCTAssertTrue(source.hasPrefix("Imported from "), source)
        XCTAssertTrue(source.hasSuffix(", not computed by LGE"), source)
        XCTAssertFalse(source.contains("seed"), source)
    }
}
