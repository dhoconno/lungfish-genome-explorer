// SPDX-License-Identifier: MIT
import Foundation
@testable import LungfishApp
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow
import XCTest

@MainActor
final class PangenomeMappingPaneTests: XCTestCase {
    func testReadSelectionFindsProjectGraphWithoutOpeningIt() async throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let project = root.appendingPathComponent("Lesson.lungfish", isDirectory: true)
        let bundle = project.appendingPathComponent("Reads/Sample.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: project.appendingPathComponent("metadata.json"))
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/user-manual/fixtures/pangenomes/Practice.gbz")
        let names = ["read_R1.fastq", "read_R2.fastq"]
        for name in names {
            try Data("@a\nACGT\n+\nIIII\n".utf8).write(to: bundle.appendingPathComponent(name))
        }
        do {
            _ = try await PangenomeMappingPane.resolve([bundle], project: project)
            XCTFail("Should require an imported graph")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Import Pangenome"))
        }
        let graph = try PangenomeBundle.importFile(source, into: project)
        let (reads, graphs, preset, interleaved) = try await PangenomeMappingPane.resolve([bundle], project: project)
        XCTAssertEqual(reads.map(\.lastPathComponent), names)
        XCTAssertEqual(graphs, [graph])
        XCTAssertEqual(preset, "short")
        XCTAssertFalse(interleaved)
        let interleavedFile = project.appendingPathComponent("pairs.fastq")
        try Data("@a/1\nACGT\n+\nIIII\n@a/2\nTGCA\n+\nIIII\n".utf8).write(to: interleavedFile)
        let (_, _, pairedPreset, foundPairs) = try await PangenomeMappingPane.resolve([interleavedFile], project: project)
        XCTAssertEqual(pairedPreset, "short")
        XCTAssertTrue(foundPairs)
        let state = FASTQOperationsDialogPresenter.makeState(
            selectedInputURLs: [bundle], initialCategory: .mapping, initialToolID: .giraffe, projectURL: project)
        state.updateEmbeddedReadiness(true, for: .giraffe)
        XCTAssertTrue(state.isRunEnabled)
        state.prepareForRun()
        XCTAssertEqual(state.embeddedRunTrigger, 1)
        state.pendingPangenomeRequest = PangenomeReadMapping(
            project: project, graph: graph, reads: reads, sample: nil, paired: true, preset: "short", threads: 1)
        XCTAssertEqual(state.pendingPangenomeRequest?.arguments.first, "map-pangenome")
        XCTAssertNil(state.pendingMappingRequest)
        state.selectTool(.minimap2)
        XCTAssertNil(state.pendingPangenomeRequest)
        XCTAssertFalse(state.isRunEnabled)
    }
}
