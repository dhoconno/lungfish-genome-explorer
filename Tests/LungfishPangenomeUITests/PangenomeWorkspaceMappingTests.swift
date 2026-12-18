// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
@testable import LungfishPangenomeUI
import Testing

/// Uses the public synthetic practice graph from the user manual. Nothing here runs a mapper.
@MainActor
struct PangenomeWorkspaceMappingTests {
    private final class Scratch {
        let project: URL
        init() throws {
            project = FileManager.default.temporaryDirectory
                .appendingPathComponent("WorkspaceMapping-" + UUID().uuidString + ".lungfish", isDirectory: true)
            try FileManager.default.createDirectory(at: project, withIntermediateDirectories: false)
            try Data(#"{"name":"Example"}"#.utf8).write(to: project.appendingPathComponent("metadata.json"))
        }
        deinit { try? FileManager.default.removeItem(at: project) }
    }

    private static func fixture(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/user-manual/fixtures/pangenomes/" + name)
    }

    private func workspace(_ name: String, readOnly: Bool = false, in scratch: Scratch) throws -> PangenomeWorkspace {
        let bundle = try PangenomeBundle.importFile(Self.fixture(name), into: scratch.project)
        let document = try PangenomeBundle.read(bundle)
        return PangenomeWorkspace(document, project: scratch.project, readOnly: readOnly, window: nil)
    }

    @Test func readOnlyGraphStillShowsSavedResults() async throws {
        let scratch = try Scratch()
        let model = try workspace("Walk125.gbz", readOnly: true, in: scratch)
        model.reloadMappings()
        await model.readMappings.task?.value
        #expect(model.readMappings.failure == nil)
        #expect(model.readMappings.screen == .graph)
    }

    @Test func changingSampleRetainsTheGuideButClearsSampleSpecificState() throws {
        let scratch = try Scratch()
        let model = try workspace("Practice.gbz", in: scratch)
        let graph = try #require(model.gbzState)
        let results = model.readMappings
        let old = results.pileup
        old.enter(graph)
        old.filter = .init(copy: 2, minimum: 30, match: .shared)
        old.selected = 4
        results.selected = scratch.project.appendingPathComponent("Analyses/Pangenome-next")
        let next = results.pileup
        #expect(next !== old)
        #expect(next.place == old.place)
        #expect(next.filter == PanPileupFilter(minimum: 30, match: .shared))
        #expect(next.selected == nil)
        #expect(next.layout == nil)
    }

    @Test func otherFormatsNeverOfferMappingOrScan() throws {
        let scratch = try Scratch()
        let model = try workspace("Families.Rtab", in: scratch)
        #expect(model.readMappings.screen == .graph)
        model.reloadMappings()
        #expect(model.readMappings.task == nil)
    }

    @Test func switchingToReadMappingKeepsTheGraphState() throws {
        let scratch = try Scratch()
        let model = try workspace("Walk125.gbz", in: scratch)
        let graph = model.gbzState
        model.readMappings.screen = .mappings
        #expect(model.readMappings.screen == .mappings)
        model.readMappings.screen = .graph
        #expect(model.gbzState === graph)
    }

    @Test func reloadListsNothingForAnEmptyProjectAndReportsAnUnreadableResult() async throws {
        let scratch = try Scratch()
        let model = try workspace("Walk125.gbz", in: scratch)
        model.reloadMappings()
        await model.readMappings.task?.value
        #expect(model.readMappings.listing.entries.isEmpty)
        #expect(!model.readMappings.loading)
        #expect(model.readMappings.failure == nil)

        let folder = scratch.project.appendingPathComponent("Analyses/Pangenome-broken", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: folder.appendingPathComponent("mapping.json"))
        model.reloadMappings()
        await model.readMappings.task?.value
        #expect(model.readMappings.listing.entries.isEmpty)
        #expect(model.readMappings.listing.unreadable.map(\.folder.lastPathComponent) == ["Pangenome-broken"])
    }

    @Test func deactivatingCancelsAScan() throws {
        let scratch = try Scratch()
        let model = try workspace("Walk125.gbz", in: scratch)
        model.reloadMappings()
        model.deactivate()
        #expect(model.readMappings.task == nil)
        #expect(!model.readMappings.loading)
    }

    @Test func drawerAndFeatureSelectionFollowTheAlignmentGuideInsteadOfTheMountedGraph() throws {
        let scratch = try Scratch()
        let model = try workspace("Practice.gbz", in: scratch)
        let graph = try #require(model.gbzState)
        let original = graph.track
        let destination = try #require(graph.archive.tracks.first { $0.reference != original.reference })
        model.readMappings.screen = .mappings
        model.readMappings.alignments = true
        let pileup = model.readMappings.pileup
        pileup.navigate(.init(destination, anchor: destination.first, width: 1000))
        pileup.selected = 3
        #expect(model.annotationTrack == destination)
        #expect(model.featureContig == destination.contig)
        #expect(graph.track == original)
        let source = GBZGeneSource(url: scratch.project, name: "Synthetic", assembly: destination.reference,
                                   accession: nil, project: scratch.project)
        graph.genes.bind(source, to: destination.reference)
        let context = try #require(model.featureContext)
        #expect(context.tracks.contains(destination))
        #expect(!context.tracks.contains(original))
        func open(_ track: PanGBZ.Track) {
            model.navigateFeature(track: track, start: track.first - 1, end: track.first, name: "Regulatory",
                                  id: "1", type: "regulatory_region", strand: "-", key: "track:1",
                                  trackID: "track", qualifiers: [:], blocks: [track.first...track.first])
        }
        open(original)
        #expect(graph.genes.selected == nil)
        #expect(pileup.selected == 3)
        open(destination)
        #expect(pileup.selected == nil)
        #expect(graph.genes.selected?.type == "regulatory_region")
        #expect(pileup.place?.range.contains(destination.first) == true)
        #expect(graph.track == original)
        pileup.back()
        pileup.navigate(.init(original, anchor: original.first, width: 500))
        #expect(model.featureContext == nil)
    }
}
