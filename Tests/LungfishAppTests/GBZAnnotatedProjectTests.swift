// SPDX-License-Identifier: MIT
import AppKit
@testable import LungfishApp
import LungfishIO
@testable import LungfishPangenomeUI
import LungfishTestSupport
import XCTest

extension PangenomeRouteTests {
    /// Optional integration check for externally prepared, annotated assemblies.
    /// No paths, sample names, source sequences or species are embedded here.
    func testAnnotatedAssemblyProject() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["LUNGFISH_PAN_ANNOTATED_PROJECT"],
              env["LUNGFISH_PAN_ANNOTATED_FEATURE"] != nil else {
            throw XCTSkip("Supply an annotated project and a feature on its first coordinate path.")
        }
        _ = NSApplication.shared
        let project = URL(fileURLWithPath: path, isDirectory: true)
        let imports = try FileManager.default.contentsOfDirectory(at: project.appendingPathComponent("Imports"),
                                                                    includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "lungfishpan" }
        let graphs = try imports.filter { try PangenomeBundle.read($0).sourceName.hasSuffix(".gbz") }
        XCTAssertEqual(graphs.count, 1)
        let bundle = try XCTUnwrap(graphs.first)
        let source = try PangenomeBundle.read(bundle).sourceName
        try await exerciseProject(project, inputs: [URL(fileURLWithPath: source)], imports: [bundle], human: true)
    }

    func exerciseAnnotatedGraph(_ workspace: PangenomeWorkspace, query: String, host: PangenomeSurface, window: NSWindow, shots: URL?) async throws {
        let state = try XCTUnwrap(workspace.gbzState)
        let genes = state.genes
        let cohort = GBZCohortIndex.eligible(state.archive.graph)
        let expected = Set(state.archive.tracks.map(\.reference))
        func ready(_ name: String) async throws {
            let start = ContinuousClock.now
            let ok = await LungfishTestSupport.waitUntil(timeout: .seconds(150)) {
                let mapped = cohort ? state.cohort.ready == GBZCohortSession.Request(state) :
                    state.transitResult?.key == state.transitKey
                return state.loadError != nil || (state.loaded && state.snapshot?.key == state.selection &&
                    mapped && genes.source != nil)
            }
            XCTAssertTrue(ok)
            XCTAssertNil(state.loadError)
            print("Annotated graph", name, start.duration(to: .now), state.cohort.map?.members.count ?? state.transitResult?.plan?.walk.lines.count ?? 0)
            if let shots { try await capture(window, at: shots.appendingPathComponent(name + ".png")) }
        }
        try await ready("initial")
        let source = try XCTUnwrap(genes.source)
        let tracks = state.archive.tracks.filter { $0.reference == state.track.reference }
        let results = try await PangenomeAnnotations.search(source: source, tracks: tracks, query: query,
                                                            range: nil, confirmed: false)
        let hit = try XCTUnwrap(results.first { $0.name.hasPrefix(query) })
        state.text = query
        state.submit()
        XCTAssertNil(state.inputError)
        let found = await LungfishTestSupport.waitUntil(timeout: .seconds(30)) {
            host.isDrawerOpen && host.features?.drawer?.displayedAnnotations.contains {
                $0.type == "gene" && $0.start + 1 == hit.range.lowerBound && $0.end == hit.range.upperBound
            } == true
        }
        XCTAssertTrue(found, host.features?.problem ?? "The Go to field should route a complete feature name to the drawer.")
        let drawer = try XCTUnwrap(host.features?.drawer)
        let row = try XCTUnwrap(drawer.displayedAnnotations.firstIndex {
            $0.type == "gene" && $0.start + 1 == hit.range.lowerBound && $0.end == hit.range.upperBound
        })
        drawer.tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        if let shots { try await capture(window, at: shots.appendingPathComponent("feature-search.png")) }
        host.toggleDrawer()
        try await ready("feature")
        XCTAssertEqual(genes.selected?.range, hit.range)
        XCTAssertTrue(hit.range.contains(state.position))
        for width in [25_000, 100_000, 1_000, 1] {
            state.preset(width)
            try await ready("interval-\(width)")
            if cohort {
                let map = try XCTUnwrap(state.cohort.map)
                XCTAssertEqual(map.range.count, width)
                XCTAssertEqual(map.feature, hit.range)
                XCTAssertEqual(map.members.count, expected.count)
                XCTAssertEqual(Set(map.members.map(\.id)), expected)
                XCTAssertEqual(map.members.filter(\.isReference).count, 1)
                XCTAssertEqual(map.members.flatMap(\.fragments).sorted(), Array(state.archive.graph.paths.indices))
                XCTAssertTrue(map.members.allSatisfy { $0.labels != nil })
                let groups = Dictionary(grouping: map.members, by: \.group)
                print("Comparison", width, groups.mapValues(\.count), "placed", map.members.compactMap(\.trace).count,
                      "crossings", map.members.flatMap(\.crossings).count, "matches", map.members.flatMap(\.copies).count)
                if let oracle = ProcessInfo.processInfo.environment["LUNGFISH_PAN_EXPECT_\(width)"] {
                    let metrics = [map.members.count, map.members.compactMap(\.trace).count,
                                   map.members.flatMap(\.crossings).count, map.members.flatMap(\.copies).count,
                                   map.members.compactMap(\.labels).flatMap { $0 }.count]
                    XCTAssertEqual(metrics, oracle.split(separator: ",").compactMap { Int($0) })
                    XCTAssertFalse(map.limited)
                }
                if let expected = ProcessInfo.processInfo.environment["LUNGFISH_PAN_SHARED_COUNTS"] {
                    let counts = Dictionary(grouping: map.members, by: { $0.consensus?.group ?? "Unavailable" }).mapValues(\.count)
                    XCTAssertEqual(counts.keys.sorted().map { "\($0)=\(counts[$0]!)" }.joined(separator: ","), expected)
                    print("Shared candidates", width, counts)
                }
                if width >= 25_000, let shots {
                    let matrix = try XCTUnwrap(state.cohort.comparison)
                    XCTAssertFalse(matrix.limited)
                    let ref = try XCTUnwrap(map.members.firstIndex(where: \.isReference))
                    for block in matrix.blocks {
                        XCTAssertEqual(block.cells.count, expected.count)
                        XCTAssertEqual(block.cells[ref], .same)
                    }
                    print("Comparison blocks", width, matrix.blocks.count,
                          matrix.blocks.flatMap(\.cells).filter { $0 == .same }.count,
                          matrix.blocks.flatMap(\.cells).filter { $0 == .unresolved }.count)
                    if let b = matrix.blocks.indices.first(where: { n in
                        matrix.blocks[n].cells.contains { if case .alternative = $0 { return true }; return false }
                    }), let row = matrix.blocks[b].cells.firstIndex(where: { if case .alternative = $0 { return true }; return false }) {
                        state.cohort.pinned = [map.members[row].id]
                        state.cohort.selectedID = map.members[row].id
                        state.cohort.selectedBlock = b
                        try await capture(window, at: shots.appendingPathComponent("pinned-\(width).png"))
                        state.cohort.pinned = []
                        state.cohort.selectedID = nil
                        state.cohort.selectedBlock = nil
                    }
                    state.cohort.comparing = false
                    try await capture(window, at: shots.appendingPathComponent("subway-\(width).png"))
                    if map.canCompareGenes {
                        state.cohort.acrossGenes = true
                        try await capture(window, at: shots.appendingPathComponent("shared-\(width).png"))
                        state.cohort.acrossGenes = false
                    }
                    state.cohort.grouped = false
                    try await capture(window, at: shots.appendingPathComponent("all-\(width).png"))
                    state.cohort.grouped = true
                    state.cohort.expanded.insert(try XCTUnwrap(map.members.first?.group))
                    try await capture(window, at: shots.appendingPathComponent("expanded-\(width).png"))
                    state.cohort.expanded.removeAll()
                    state.cohort.comparing = true
                }
            } else {
                let result = try XCTUnwrap(state.transitResult)
                XCTAssertEqual(result.key.range.count, width)
                XCTAssertNotNil(result.plan, result.message ?? "No walk")
            }
        }
        state.preset(25_000)
        try await ready("feature-region")
        await genes.trace(try XCTUnwrap(genes.selected), archive: state.archive)
        let paths = try XCTUnwrap(genes.result, genes.pathError ?? "No feature result")
        XCTAssertGreaterThan(paths.spanningVisits, 0)
        print("Feature flanks", paths.leftVisits, paths.rightVisits, paths.spanningVisits, paths.distinctSpanningPaths)
        genes.showsPaths = true
        if let shots { try await capture(window, at: shots.appendingPathComponent("paths.png")) }
        genes.showsPaths = false
        let names = Set(state.archive.tracks.map(\.reference))
        let sources = try await PangenomeAnnotations.sources(project: workspace.project)
        for name in names {
            let matches = sources.filter { PangenomeAnnotations.matches(source: $0, reference: name) }
            XCTAssertEqual(matches.count, 1)
            let mapped = state.archive.tracks.filter { $0.reference == name }
            let index = try await PangenomeAnnotations.index(source: XCTUnwrap(matches.first), tracks: mapped, confirmed: false)
            XCTAssertEqual(Set(index.tracks.values), Set(mapped))
        }
        print("Matched coordinate assemblies", names.count, "tracks", state.archive.tracks.count)
        let env = ProcessInfo.processInfo.environment
        if let reference = env["LUNGFISH_PAN_BYPASS_REFERENCE"], let contig = env["LUNGFISH_PAN_BYPASS_CONTIG"],
           let value = env["LUNGFISH_PAN_BYPASS_POSITION"], let position = Int(value) {
            state.navigate(reference: reference, contig: contig, position: position)
            let bound = await LungfishTestSupport.waitUntil(timeout: .seconds(20)) {
                genes.source != nil && genes.reference == reference && state.loaded && state.position == position
            }
            XCTAssertTrue(bound)
            state.preset(25_000)
            let region = try await PangenomeAnnotations.search(source: XCTUnwrap(genes.source), tracks: [state.track],
                                                              query: "", range: state.overviewRange, confirmed: false)
            let target = try XCTUnwrap(region.first { $0.range.contains(position) })
            genes.open(target, in: state)
            state.preset(25_000)
            try await ready("bypass")
            let evidence = try XCTUnwrap(state.cohort.map)
            let bypasses = evidence.members.filter { $0.trace?.bypass == true }
            XCTAssertFalse(bypasses.isEmpty)
            state.cohort.comparing = false
            for m in bypasses {
                state.cohort.expanded.insert(m.group)
                let trace = try XCTUnwrap(m.trace)
                XCTAssertTrue(trace.bends.contains { $0.lowerBound <= target.range.lowerBound && $0.upperBound > target.range.upperBound })
            }
            print("Bypasses", bypasses.count, "of", evidence.members.count, "feature", target.range)
            try await ready("bypass-expanded")
        }
    }
}
