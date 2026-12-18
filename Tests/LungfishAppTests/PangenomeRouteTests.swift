// SPDX-License-Identifier: MIT
import AppKit
import LungfishCore
import LungfishIO
import LungfishKit
import LungfishKitTestSupport
@testable import LungfishCLI
@testable import LungfishPangenomeUI
import LungfishTestSupport
import LungfishWorkflow
import ScreenCaptureKit
import XCTest
@testable import LungfishApp

@MainActor
final class PangenomeRouteTests: XCTestCase {
    private func importItem() throws -> NSMenuItem {
        let items = MainMenu.createMainMenu().items.flatMap { $0.submenu?.items ?? [] }
        return try XCTUnwrap(items.first { $0.action == #selector(AppDelegate.openPangenomeExplorer(_:)) })
    }

    func testPangenomeMappingRecordsBothMatesAndTheGraph() throws {
        let reporter = RecordingOperationReporter()
        let project = URL(fileURLWithPath: "/tmp/Study A.lungfish", isDirectory: true)
        let graph = project.appendingPathComponent("Imports/Reference B.lungfishpan")
        let reads = ["Sample R1.fastq.gz", "Sample R2.fastq.gz"].map { project.appendingPathComponent($0) }
        let route = OperationRouteContext(projectURL: project, windowStateScopeID: UUID())
        let job = PangenomeReadMapping(project: project, graph: graph, reads: reads, sample: "A and B",
                                       paired: true, preset: "short", threads: 4)
        let id = try XCTUnwrap(MainSplitViewController.beginPangenomeMapping(job, route: route, reporter: reporter, onCancel: {}))
        let item = try XCTUnwrap(reporter.item(id))
        XCTAssertEqual(item.operationType, .mapping)
        XCTAssertEqual(item.routeContext, route)
        XCTAssertTrue(item.hasCancelCallback)
        XCTAssertEqual(try RecordedCLICommand.arguments(of: item.cliCommand), job.arguments)
        let command = try RecordedCLICommand.parse(item.cliCommand, as: MapPangenomeCommand.self)
        XCTAssertEqual(command.reads, reads.map(\.path))
        XCTAssertEqual(command.graph, graph.path)
        XCTAssertEqual(command.project, project.path)
        XCTAssertEqual(command.sample, job.sample)
        XCTAssertEqual(command.preset, job.preset)
        XCTAssertEqual(command.globalOptions.effectiveThreads, 4)
        XCTAssertTrue(command.paired)
        reporter.lockHeldBy = "Busy"
        XCTAssertNil(MainSplitViewController.beginPangenomeMapping(job, route: route, reporter: reporter, onCancel: {}))
    }

    func testPangenomeImportRecordsTheRunnerCommand() throws {
        let reporter = RecordingOperationReporter()
        let project = URL(fileURLWithPath: "/tmp/Field study.lungfish", isDirectory: true)
        let source = URL(fileURLWithPath: "/tmp/Trial data/Graph A.gbz")
        let context = OperationRouteContext(projectURL: project, windowStateScopeID: UUID())
        let launch = try XCTUnwrap(MainSplitViewController.beginPangenomeImport(
            source: source, project: project, routeContext: context, reporter: reporter, onCancel: {}
        ))
        let item = try XCTUnwrap(reporter.item(launch.id))
        XCTAssertEqual(item.title, "Import Pangenome")
        XCTAssertEqual(item.operationType, .ingestion)
        XCTAssertEqual(item.routeContext, context)
        XCTAssertTrue(item.hasCancelCallback)
        XCTAssertEqual(try RecordedCLICommand.arguments(of: item.cliCommand), launch.arguments)
        let command = try RecordedCLICommand.parse(item.cliCommand, as: ImportCommand.PangenomeSubcommand.self)
        XCTAssertEqual(command.source, source.path)
        XCTAssertEqual(command.project, project.path)
        XCTAssertEqual(command.globalOptions.outputFormat, .json)

        reporter.lockHeldBy = "Another import"
        XCTAssertNil(MainSplitViewController.beginPangenomeImport(
            source: source, project: project, routeContext: context, reporter: reporter, onCancel: {}
        ))
        XCTAssertEqual(reporter.startedItems.count, 1)
    }

    func testImportRequiresAnOpenProject() throws {
        _ = NSApplication.shared
        let delegate = makeAppDelegateWithTemporaryState()
        XCTAssertNil(delegate.mainWindowController)
        XCTAssertFalse(delegate.validateMenuItem(try importItem()))
    }

    func testProjectSidebarOpensPangenomeInViewerAndInspector() async throws {
        _ = NSApplication.shared
        let root = try TestTempDirectory.make(prefix: "PangenomeRoute")
        defer { TestTempDirectory.cleanup(root) }
        let defaults = HostDefaultsRestorer(keysContaining: root.lastPathComponent)
        defer { defaults.restore() }
        let environment = ProcessInfo.processInfo.environment
        let inputs = try sources(directory: environment["LUNGFISH_PAN_INPUTS"], scratch: root)
        let projectURL = root.appendingPathComponent("Pangenome Examples.lungfish", isDirectory: true)
        let imports = try makeProject(at: projectURL, inputs: inputs)
        if let destination = environment["LUNGFISH_PAN_NEW_PROJECT"] {
            let empty = URL(fileURLWithPath: destination, isDirectory: true)
            guard empty.pathExtension == "lungfish" else { return XCTFail("Expected a new .lungfish path.") }
            _ = try makeProject(at: empty, inputs: [])
        }
        try await exerciseProject(projectURL, inputs: inputs, imports: imports, human: false)
    }

    func testWholeGenomeGBZProject() async throws {
        guard let path = ProcessInfo.processInfo.environment["LUNGFISH_PAN_GBZ_EXISTING"] else {
            throw XCTSkip("Supply a test project containing the HPRC GBZ.")
        }
        _ = NSApplication.shared
        let project = URL(fileURLWithPath: path, isDirectory: true)
        let bundle = project.appendingPathComponent("Imports/HPRC.lungfishpan")
        try await exerciseProject(project, inputs: [URL(fileURLWithPath: "HPRC.gbz")], imports: [bundle], human: true)
    }

    /// Opt in with a disposable HPRC project copy, or supply small regional inputs.
    func testHumanProjectRoutes() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["LUNGFISH_PAN_EXISTING"] != nil || env["LUNGFISH_PAN_HUMAN"] != nil else {
            throw XCTSkip("Set LUNGFISH_PAN_HUMAN to exercise the optional HPRC dataset.")
        }
        _ = NSApplication.shared
        let root = try TestTempDirectory.make(prefix: "PangenomeHuman")
        defer { TestTempDirectory.cleanup(root) }
        let defaults = HostDefaultsRestorer(keysContaining: root.lastPathComponent)
        defer { defaults.restore() }
        if let path = env["LUNGFISH_PAN_EXISTING"] {
            let project = URL(fileURLWithPath: path, isDirectory: true)
            let imports = try FileManager.default.contentsOfDirectory(at: project.appendingPathComponent("Imports"),
                                                                      includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "lungfishpan" }.sorted { $0.path < $1.path }
            XCTAssertGreaterThanOrEqual(imports.count, 3)
            let inputs = try imports.map { URL(fileURLWithPath: try PangenomeBundle.read($0).sourceName) }
            try await exerciseProject(project, inputs: inputs, imports: imports, human: true)
        } else {
            let folder = URL(fileURLWithPath: try XCTUnwrap(env["LUNGFISH_PAN_HUMAN"]), isDirectory: true)
            let inputs = ["chr6-cohort.vcf.gz", "chrM.gfa", "GRCh38-chr6-29930001-29960000.gfa",
                          "chr21.sv.gfa.gz"].map { folder.appendingPathComponent($0) }
            let project = root.appendingPathComponent("Human Pangenome.lungfish", isDirectory: true)
            let imports = try makeProject(at: project, inputs: inputs)
            try await exerciseProject(project, inputs: inputs, imports: imports, human: true)
        }
    }

    func exerciseProject(_ projectURL: URL, inputs: [URL], imports: [URL], human: Bool) async throws {
        let environment = ProcessInfo.processInfo.environment
        let delegate = makeAppDelegateWithTemporaryState()
        defer {
            for controller in delegate.testingMainWindowControllers {
                controller.mainSplitViewController?.sidebarController.closeProject()
                controller.projectSession.closeProject()
                controller.close()
            }
        }
        XCTAssertTrue(delegate.openDocument(at: projectURL))
        let controller = try XCTUnwrap(delegate.mainWindowController)
        await delegate.testingWaitForProjectOpen(in: controller)
        let split = try XCTUnwrap(controller.mainSplitViewController)
        let window = try XCTUnwrap(controller.window)
        let sidebar = try XCTUnwrap(split.sidebarController)
        XCTAssertEqual(controller.projectSession.projectURL?.resolvingSymlinksInPath().path,
                       projectURL.resolvingSymlinksInPath().path)
        XCTAssertTrue(delegate.validateMenuItem(try importItem()))

        let shots = environment["LUNGFISH_PAN_PROJECT_SHOTS"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let shots {
            try FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
            window.appearance = NSAppearance(named: .aqua)
            window.setContentSize(NSSize(width: 1650, height: 940))
            window.makeKeyAndOrderFront(nil)
        }
        await sidebar.reloadFromFilesystemAsync(notifyUnchangedSelectionRefresh: false)?.value
        for (input, bundle) in zip(inputs, imports) {
            let started = Date()
            XCTAssertTrue(sidebar.selectItem(forURL: bundle, explicit: true), bundle.lastPathComponent)
            let ready = await LungfishTestSupport.waitUntil(timeout: .seconds(human ? 60 : 10)) {
                split.viewerController.installedSurface?.surfaceKind == .bundle(.pangenome)
                    && split.inspectorController.viewModel.pangenome?.sourceName == input.lastPathComponent
            }
            XCTAssertTrue(ready, "Did not switch to \(input.lastPathComponent)")
            XCTAssertEqual(sidebar.selectedFileURL?.resolvingSymlinksInPath().path, bundle.resolvingSymlinksInPath().path)
            let surface = try XCTUnwrap(split.viewerController.installedSurface)
            XCTAssertEqual(surface.surfaceKind, .bundle(.pangenome))
            XCTAssertTrue(surface.viewController.view.window === window)
            let workspace = try XCTUnwrap(split.inspectorController.viewModel.pangenome)
            XCTAssertEqual(workspace.sourceName, input.lastPathComponent)
            XCTAssertEqual(workspace.isMatrix, input.pathExtension == "Rtab")
            if workspace.isMatrix { workspace.session.threshold = 75 }
            if human {
                print("Sidebar to workspace", input.lastPathComponent, Date().timeIntervalSince(started))
                if input.pathExtension == "gbz", let query = environment["LUNGFISH_PAN_ANNOTATED_FEATURE"],
                   projectURL.path == environment["LUNGFISH_PAN_ANNOTATED_PROJECT"] {
                    try await exerciseAnnotatedGraph(workspace, query: query, host: XCTUnwrap(surface as? PangenomeSurface), window: window, shots: shots)
                } else if input.pathExtension == "gbz" {
                    try await exerciseGBZ(workspace, delegate: delegate, viewer: split.viewerController, host: try XCTUnwrap(surface as? PangenomeSurface), window: window, shots: shots)
                } else {
                    try await exerciseHuman(workspace)
                }
            } else if inputs.count > 2 {
                switch (input.lastPathComponent, workspace.document.content) {
                case ("Variation.gfa", .graph(let graph)):
                    let visit = PanSelection(pathIndex: 0, stepIndex: 0, segmentID: "2",
                                             branch: GFAStep(id: "3", reverse: false))
                    XCTAssertTrue(graph.accepts(visit))
                    workspace.navigate(visit)
                case ("Four copies.gfa", .graph(let graph)):
                    let visit = PanSelection(pathIndex: 0, stepIndex: 1, segmentID: "unit",
                                             branch: GFAStep(id: "block", reverse: true))
                    XCTAssertTrue(graph.accepts(visit))
                    workspace.navigate(visit)
                case ("Families.Rtab", .matrix(let matrix)):
                    workspace.selectedFamily = try XCTUnwrap(matrix.families.firstIndex(of: "rpoB"))
                default: break
                }
            }
            if let shots, ready {
                let name = input.deletingPathExtension().lastPathComponent
                try await capture(window, at: shots.appendingPathComponent("\(name).png"))
                if workspace.isMatrix {
                    window.appearance = NSAppearance(named: .darkAqua)
                    try await capture(window, at: shots.appendingPathComponent("\(name)-dark.png"))
                    window.appearance = NSAppearance(named: .aqua)
                }
            }
        }

        if human { return }

        // Temporary filters survive sidebar navigation but a fresh project still starts at 100%.
        for index in [0, 1] {
            XCTAssertTrue(sidebar.selectItem(forURL: imports[index], explicit: true))
            let ready = await LungfishTestSupport.waitUntil(timeout: .seconds(8)) {
                split.inspectorController.viewModel.pangenome?.sourceName == inputs[index].lastPathComponent
            }
            XCTAssertTrue(ready)
            if index == 0, inputs.count > 2 {
                XCTAssertEqual(split.inspectorController.viewModel.pangenome?.session.selection?.branch,
                               GFAStep(id: "3", reverse: false))
            }
        }
        XCTAssertEqual(split.inspectorController.viewModel.pangenome?.session.threshold, 75)
        XCTAssertEqual(try PangenomeBundle.read(imports[1]).restoringView().session.threshold, 100)

        // Exercise the actual Operations and CLI path when the binary is available.
        if environment["LUNGFISH_PAN_CHECK_CLI"] == "1" {
            var result: Bool?
            split.importPangenome(inputs[0]) { success, error in
                if let error { XCTFail(error) }
                result = success
            }
            let complete = await LungfishTestSupport.waitUntil(timeout: .seconds(25)) { result != nil }
            XCTAssertTrue(complete)
            XCTAssertEqual(result, true)
            let selected = await LungfishTestSupport.waitUntil(timeout: .seconds(10)) {
                split.inspectorController.viewModel.pangenome?.bundleURL.lastPathComponent == "Variation 2.lungfishpan"
            }
            XCTAssertTrue(selected)
        }

        // Keep the optional demo independent of the disposable project's window and viewing history.
        if let path = environment["LUNGFISH_PAN_DEMO"] {
            let demo = URL(fileURLWithPath: path, isDirectory: true)
            guard demo.pathExtension == "lungfish", environment["LUNGFISH_PAN_INPUTS"] != nil else {
                return XCTFail("Set LUNGFISH_PAN_INPUTS and supply a new .lungfish path for LUNGFISH_PAN_DEMO")
            }
            _ = try makeProject(at: demo, inputs: inputs)
        }
    }

    /// Fixed HPRC GBWT oracle. The signature contains the five preceding steps,
    /// the selected visit and five following steps, normalized to the focused strand.
    private func checkSubway(
        _ state: GBZState, splitAfter: Int, visits: Int, followed: Int,
        referenceSupport: [String: Int], departures: [String: Int], routes: [String: Int]
    ) throws {
        let page = try XCTUnwrap(state.page)
        let snapshot = try XCTUnwrap(state.snapshot)
        let map = try XCTUnwrap(snapshot.subway)
        XCTAssertEqual(page.ruler.splitAfter(state.selection), splitAfter)
        XCTAssertEqual(snapshot.splitBase(in: page.graph, reference: page.ruler.pathIndex), UInt64(splitAfter))
        XCTAssertEqual(map.visits, visits)
        XCTAssertTrue(state.onReference)
        XCTAssertEqual(map.routes.flatMap(\.referenceNames).sorted(), referenceSupport.keys.sorted())
        for (name, support) in referenceSupport {
            let lines = map.routes.filter { $0.referenceNames.contains(name) }
            XCTAssertEqual(lines.map(\.count), [support], name)
        }
        // Seven observed signatures compete for six lines at both chr1 sites.
        // File order breaks singleton ties, but each departure must remain represented.
        XCTAssertEqual(map.omitted, routes.count == 7 ? 1 : 0)
        XCTAssertEqual(map.routes.count, 6)
        XCTAssertEqual(map.routes.filter(\.followed).map(\.count), [followed])
        XCTAssertEqual(map.routes.reduce(map.omitted) { $0 + $1.count }, visits)
        var observed = [String: Int]()
        var edges = [String: Int]()
        let layout = SubwayLayout(map.routes)
        for (lane, route) in map.routes.enumerated() {
            XCTAssertEqual(route.center, 5)
            XCTAssertEqual(route.steps.count, 11)
            XCTAssertEqual(layout.columns.compactMap { $0.ordinals[lane] }, Array(route.steps.indices))
            XCTAssertEqual(layout.columns[layout.center].ordinals[lane], route.center)
            for i in route.steps.indices {
                let target = route.target(at: i)
                XCTAssertTrue(page.graph.accepts(target))
                XCTAssertEqual(page.graph.focus(target), route.steps[i])
            }
            let signature = route.steps.map(\.label).joined(separator: ",")
            observed[signature, default: 0] += route.count
            let next = try XCTUnwrap(route.nextStep)
            edges[next.label, default: 0] += route.count
        }
        XCTAssertEqual(observed.count, map.routes.count)
        XCTAssertEqual(Set(edges.keys), Set(departures.keys))
        for (signature, count) in observed {
            XCTAssertEqual(routes[signature], count, signature)
        }
        let hidden = routes.filter { observed[$0.key] == nil }
        XCTAssertEqual(hidden.values.reduce(0, +), map.omitted)
        for (signature, count) in hidden {
            XCTAssertEqual(count, 1)
            let next = try XCTUnwrap(signature.split(separator: ",").dropFirst(6).first)
            edges[String(next), default: 0] += count
        }
        XCTAssertEqual(edges, departures)
        XCTAssertEqual(snapshot.branchVisits.count, departures.count)
        for (step, count) in snapshot.branchVisits {
            XCTAssertEqual(departures[step.label], count)
        }
    }

    private func exerciseGBZ(_ workspace: PangenomeWorkspace, delegate: AppDelegate, viewer: ViewerViewController, host: PangenomeSurface, window: NSWindow, shots: URL?) async throws {
        let state = try XCTUnwrap(workspace.gbzState)
        func waitForDisplay(_ label: String, _ started: Date, shot: Bool = true) async throws {
            let finished = await LungfishTestSupport.waitUntil(timeout: .seconds(45)) {
                state.loadError != nil || (state.loaded && state.selection != nil && state.snapshot?.key == state.selection)
            }
            if let visible = state.overviewRange, visible.count <= 1_000_000 {
                let bin = state.binWidth > 0 && visible.count >= state.binWidth * 2 ? state.binWidth : 0
                let scanned = GBZScan.covering(visible, in: state.trackBounds, bin: bin)
                let key = GBZScan(track: state.track, range: scanned)
                let ready = await LungfishTestSupport.waitUntil(timeout: .seconds(15)) {
                    state.referenceRead?.key == key
                }
                XCTAssertTrue(ready, "Expected exact reference data for " + label)
            }
            print("GBZ display", label, Date().timeIntervalSince(started), state.position)
            XCTAssertTrue(finished)
            XCTAssertNil(state.loadError)
            if shot, let shots { try await capture(window, at: shots.appendingPathComponent(label + ".png")) }
        }
        try await waitForDisplay("suggestion", Date())
        XCTAssertEqual(state.track.reference, "GRCh38")
        XCTAssertEqual(state.track.contig, "chr1")
        XCTAssertFalse(try XCTUnwrap(state.page?.ruler.splits).isEmpty)
        XCTAssertEqual(state.position, 1_000_017)
        try checkSubway(state, splitAfter: 1_000_017, visits: 464, followed: 160,
                        referenceSupport: ["GRCh38": 160, "CHM13": 291],
                        departures: ["945901+": 455, "945902+": 9], routes: [
            "945892+,945894+,945895+,945897+,945898+,945900+,945901+,945903+,945905+,945906+,945908+": 291,
            "945892+,945894+,945895+,945897+,945898+,945900+,945901+,945903+,945904+,945906+,945907+": 160,
            "945892+,945894+,945895+,945897+,945898+,945900+,945902+,945903+,945904+,945906+,945907+": 9,
            "945892+,945894+,945895+,945897+,945898+,945900+,945901+,945903+,945905+,945906+,945907+": 1,
            "945892+,945894+,945895+,945897+,945899+,945900+,945901+,945903+,945905+,945906+,945908+": 1,
            "945892+,945894+,945896+,945897+,945898+,945900+,945901+,945903+,945905+,945906+,945908+": 1,
            "945893+,945894+,945895+,945897+,945898+,945900+,945901+,945903+,945904+,945906+,945907+": 1,
        ])
        let firstMap = try XCTUnwrap(state.snapshot?.subway)
        XCTAssertEqual(firstMap.catalog.count, 7)
        XCTAssertEqual(firstMap.uncataloguedVisits, 0)
        let hiddenRoute = try XCTUnwrap(firstMap.catalog.first { $0.displayLine == nil })
        state.showsCatalogue = true
        try await waitForDisplay("all-routes", Date())
        state.select(hiddenRoute.target(at: hiddenRoute.center))
        try await waitForDisplay("promoted", Date(), shot: false)
        XCTAssertTrue(state.snapshot?.subway?.routes.contains { $0.steps == hiddenRoute.steps && $0.followed } == true)
        state.showsCatalogue = false
        state.goBack()
        try await waitForDisplay("returned", Date(), shot: false)
        let initial = state.selection
        state.navigate(reference: "CHM13", contig: "chr2", position: 90_038_523)
        state.cancel()
        XCTAssertEqual(state.selection, initial)
        XCTAssertEqual(state.track.reference, "GRCh38")
        XCTAssertEqual(state.text, String(state.position))
        let dense = Date()
        state.navigate(reference: "CHM13", contig: "chr2", position: 90_038_523)
        try await waitForDisplay("dense", dense)
        XCTAssertTrue(state.reducedWindow)
        XCTAssertEqual(state.reducedFrom, 1_000)
        XCTAssertEqual(state.span, 100)
        XCTAssertEqual(state.position, 90_038_523)
        XCTAssertEqual(state.graph?.paths.count, 4314)
        try checkSubway(state, splitAfter: 90_038_523, visits: 2_141, followed: 2_135,
                        referenceSupport: ["GRCh38": 2_135, "CHM13": 2_135],
                        departures: ["109559672+": 2137, "109559674-": 3, "109559670+": 1], routes: [
            "109559698+,109559693+,109559687+,109559683+,109559682+,109559675+,109559672+,109559671+,109559667+,109559663+,109559660+": 2135,
            "109559694-,109559690-,109559688-,109559683+,109559677-,109559675+,109559674-,109559668+,109559667+,109559663+,109559659-": 2,
            "109559694-,109559690-,109559688-,109559681-,109559680+,109559675+,109559672+,109559668+,109559667+,109559661-,109559657-": 1,
            "109559694-,109559693+,109559687+,109559683+,109559682+,109559675+,109559670+,109559669-,109559667+,109559662+,109559660+": 1,
            "109559695-,109559693+,109559688-,109559686+,109559682+,109559675+,109559674-,109559671+,109559667+,109559661-,109559660+": 1,
            "109559698+,109559690-,109559688-,109559686+,109559679+,109559675+,109559672+,109559671+,109559667+,109559663+,109559657-": 1,
        ])
        state.showsCatalogue = true
        try await waitForDisplay("dense-routes", Date())
        let denseRoutes = try XCTUnwrap(state.snapshot?.subway?.catalog)
        XCTAssertEqual(denseRoutes.reduce(0) { $0 + $1.oppositeVisits }, 858)
        XCTAssertEqual(denseRoutes.first?.oppositeVisits, 853)
        XCTAssertEqual(denseRoutes.first?.referenceVisits, ["CHM13": 5, "GRCh38": 1])
        XCTAssertEqual(denseRoutes.reduce(0) { $0 + $1.haplotypeCount }, 465)
        XCTAssertEqual(denseRoutes.reduce(0) { $0 + $1.count }, 2141)
        let loaded = state.generation
        state.navigate(reference: "CHM13", contig: "chr2", position: 90_038_523)
        XCTAssertEqual(state.generation, loaded)
        XCTAssertEqual(state.reducedFrom, 1000)
        for (width, recorded, count) in [(25_000, 25_000, 8784), (100_000, 61_115, 14_243)] {
            state.preset(width)
            let range = try XCTUnwrap(state.overviewRange)
            XCTAssertEqual(range.count, width)
            XCTAssertEqual(range.lowerBound, state.position - width / 2 + 1)
            let data = try await state.archive.referenceStrip(for: state.track, range: range)
            XCTAssertEqual(data.splits.count, count)
            XCTAssertEqual(data.recorded, recorded)
            XCTAssertTrue(data.splits.contains(90_038_523))
            XCTAssertEqual(state.generation, loaded)
            try await waitForDisplay("dense-\(width)", Date())
        }
        state.showBins(25_000)
        XCTAssertEqual(state.overviewRange, 89_950_001...90_150_000)
        try await waitForDisplay("fixed-25", Date())
        state.showBins(100_000)
        XCTAssertEqual(state.overviewRange, 89_700_001...90_500_000)
        try await waitForDisplay("fixed-100", Date())
        state.showBins(0)
        state.overviewRange = nil
        state.showsCatalogue = false
        state.navigate(reference: "CHM13", contig: "chr2", position: 90_038_410)
        try await waitForDisplay("single-retry", Date())
        XCTAssertEqual(state.position, 90_038_410)
        XCTAssertEqual(state.reducedFrom, 1000)
        XCTAssertEqual(state.span, 1)
        XCTAssertEqual(state.selection?.segmentID, "109560022")
        XCTAssertEqual(state.graph?.paths.count, 2169)
        XCTAssertEqual(state.page?.ruler.context(at: state.position)?.base, "C")
        state.goBack()
        try await waitForDisplay("restore-dense", Date(), shot: false)
        XCTAssertEqual(state.position, 90_038_523)
        XCTAssertEqual(state.reducedFrom, 1000)
        let reverse = Date()
        state.text = "chr1:103,576,951-103,577,051"
        state.submit()
        try await waitForDisplay("opposite", reverse)
        XCTAssertEqual(state.span, 101)
        XCTAssertEqual(state.selection?.segmentID, "5014898")
        XCTAssertEqual(state.snapshot?.reverseMatches.count, 522)
        XCTAssertEqual(state.snapshot?.matches.count, 324)
        try checkSubway(state, splitAfter: 103_577_003, visits: 846, followed: 519,
                        referenceSupport: ["GRCh38": 519, "CHM13": 519],
                        departures: ["5014896-": 845, "5014897-": 1], routes: [
            "5014906-,5014904-,5014902-,5014901-,5014899-,5014898-,5014896-,5014894-,5014893-,5014891-,5014890-": 519,
            "5014905-,5014904-,5014902-,5014901-,5014899-,5014898-,5014896-,5014894-,5014893-,5014891-,5014890-": 301,
            "5014906-,5014904-,5014902-,5014901-,5014899-,5014898-,5014896-,5014894-,5014893-,5014892-,5014890-": 19,
            "5014905-,5014904-,5014902-,5014901-,5014900+,5014898-,5014896-,5014894-,5014893-,5014891-,5014890-": 3,
            "5014905-,5014904-,5014902-,5014901-,5014899-,5014898-,5014896-,5014895-,5014893-,5014891-,5014890-": 2,
            "5014905-,5014904-,5014903-,5014901-,5014899-,5014898-,5014896-,5014894-,5014893-,5014891-,5014890-": 1,
            "5014906-,5014904-,5014902-,5014901-,5014899-,5014898-,5014897-,5014895-,5014893-,5014891-,5014890-": 1,
        ])
        for (ref, contig, base, node) in [
            ("GRCh38", "chrM", 8859, "203904461"),
            ("CHM13", "chr6", 29_806_930, "163152377"),
            ("GRCh38", "chr6", 29_943_003, "163152377")
        ] {
            let started = Date()
            state.navigate(reference: ref, contig: contig, position: base)
            try await waitForDisplay(ref + "-" + contig, started)
            XCTAssertEqual(state.selection?.segmentID, node)
            XCTAssertEqual(state.position, base)
            XCTAssertEqual(state.track.reference, ref)
        }
        var visit = try XCTUnwrap(state.selection)
        try checkSubway(state, splitAfter: 29_943_023, visits: 464, followed: 217,
                        referenceSupport: ["GRCh38": 217, "CHM13": 105],
                        departures: ["163152378+": 356, "163152379+": 108], routes: [
            "163152369+,163152371+,163152372+,163152374+,163152375+,163152377+,163152378+,163152380+,163152381+,163152383+,163152385+": 217,
            "163152369+,163152371+,163152372+,163152374+,163152375+,163152377+,163152379+,163152380+,163152381+,163152383+,163152385+": 105,
            "163152370+,163152371+,163152373+,163152374+,163152376+,163152377+,163152378+,163152380+,163152381+,163152383+,163152385+": 71,
            "163152369+,163152371+,163152372+,163152374+,163152375+,163152377+,163152378+,163152380+,163152382+,163152383+,163152385+": 48,
            "163152369+,163152371+,163152372+,163152374+,163152375+,163152377+,163152378+,163152380+,163152381+,163152384+,163152385+": 20,
            "163152370+,163152371+,163152373+,163152374+,163152376+,163152377+,163152379+,163152380+,163152381+,163152383+,163152385+": 3,
        ])
        let reference = visit
        let step = GFAStep(id: "163152379", reverse: false)
        visit.branch = step
        let started = Date()
        state.select(visit)
        try await waitForDisplay("branch", started)
        XCTAssertEqual(state.snapshot?.key, visit)
        let map = try XCTUnwrap(state.snapshot?.subway)
        let c = GFAStep(id: "163152378", reverse: false)
        XCTAssertEqual(map.branchCopies, [step: 107, c: 355])
        XCTAssertEqual(map.branchReferences, [step: ["CHM13"], c: ["GRCh38"]])
        XCTAssertEqual(state.snapshot?.branchRecords[step], 108)
        XCTAssertEqual(state.snapshot?.branchRecords[GFAStep(id: "163152378", reverse: false)], 356)

        // A has two observed lines. Both rejoin at 163152380+, and neither
        // continues to 163152382+ despite that edge existing in the graph.
        let lines = try XCTUnwrap(state.snapshot?.subway?.routes).filter { $0.nextStep == step }
        XCTAssertEqual(lines.map(\.count).sorted(), [3, 105])
        for line in lines {
            XCTAssertEqual(line.steps.dropFirst(line.center + 2).prefix(2).map(\.label),
                           ["163152380+", "163152381+"])
        }

        func checkHistory(_ expected: PanSelection, backward: Bool) async throws {
            let start = Date()
            if backward {
                XCTAssertTrue(state.canGoBack)
                state.goBack()
            } else {
                XCTAssertTrue(state.canGoForward)
                state.goForward()
            }
            try await waitForDisplay(backward ? "back" : "forward", start, shot: false)
            XCTAssertEqual(state.selection, expected)
            XCTAssertEqual(state.snapshot?.key, expected)
            XCTAssertEqual(state.position, 29_943_003)
            XCTAssertEqual(state.span, 1_000)
        }
        try await checkHistory(reference, backward: true)
        try await checkHistory(visit, backward: false)

        let rare = try XCTUnwrap(lines.first { $0.count == 3 })
        let sample = rare.target(at: rare.center)
        let page = try XCTUnwrap(state.page)
        XCTAssertNotEqual(sample.pathIndex, page.ruler.pathIndex)
        let example = page.graph.paths[rare.pathIndex]
        XCTAssertFalse(["GRCh38", "CHM13"].contains(try XCTUnwrap(example.sample)))
        let sampleStart = Date()
        state.select(sample)
        try await waitForDisplay("sample", sampleStart)
        XCTAssertEqual(state.selection, sample)
        XCTAssertFalse(state.onReference)
        XCTAssertNil(page.ruler.splitAfter(sample))
        XCTAssertNil(state.snapshot?.splitBase(in: page.graph, reference: page.ruler.pathIndex))
        let updated = try XCTUnwrap(state.snapshot?.subway)
        XCTAssertEqual(updated.routes.map(\.steps), map.routes.map(\.steps))
        XCTAssertEqual(page.referenceBoundary(at: state.position, for: page.graph.focus(sample)), 29_943_023)
        let followed = try XCTUnwrap(updated.routes.first(where: \.followed))
        XCTAssertTrue(followed.followed)
        XCTAssertEqual(followed.steps, rare.steps)
        XCTAssertEqual(followed.pathIndex, rare.pathIndex)
        XCTAssertEqual(followed.stepIndex, rare.stepIndex)
        XCTAssertEqual(followed.count, 3)
        XCTAssertEqual(followed.target(at: followed.center), sample)
        try await checkHistory(visit, backward: true)
        try await checkHistory(sample, backward: false)
        try await checkHistory(visit, backward: true)

        let zoom = Date()
        state.open(state.track, at: state.position, span: 100)
        try await waitForDisplay("zoom", zoom)
        XCTAssertEqual(state.selection?.branch, step)
        XCTAssertEqual(state.span, 100)
        let wide = Date()
        state.text = "chr6:29,443,003-30,443,003"
        state.submit()
        try await waitForDisplay("overview", wide)
        XCTAssertEqual(state.overviewRange, 29_443_003...30_443_003)
        XCTAssertEqual(state.span, 100)
        state.preset(25_000)
        let strip = try await state.archive.referenceStrip(for: state.track, range: XCTUnwrap(state.overviewRange))
        XCTAssertEqual(strip.splits.count, 1717)
        XCTAssertTrue(strip.splits.contains(29_943_023))
        try await waitForDisplay("chr6-wide", Date())
        state.preset(25)
        try await waitForDisplay("letters", Date())
        state.preset(1)
        XCTAssertEqual(state.overviewRange, 29_943_003...29_943_003)
        XCTAssertEqual(state.page?.ruler.context(at: state.position)?.base, "G")
        try await waitForDisplay("base", Date())
        state.goBack()
        XCTAssertEqual(state.overviewRange?.count, 25)
        state.goForward()
        XCTAssertEqual(state.overviewRange?.count, 1)
        let gap = Date()
        state.navigate(reference: "CHM13", contig: "chr9", position: 44_970_000, span: 100)
        try await waitForDisplay("gaps", gap)
        let indexed = try await state.archive.referenceProfile(for: state.track)
        let bins = GBZProfile(spans: indexed).bins(state.track.first...state.track.last, count: 256)
        let profile = GBZProfile(spans: indexed)
        XCTAssertEqual(profile.destination(51_500_000, forward: true), 76_978_319)
        XCTAssertEqual(profile.destination(51_500_000, forward: false), 44_972_986)
        XCTAssertEqual(bins.filter { $0.covered == 0 }.count, 53)
        XCTAssertEqual(bins.reduce(0) { $0 + $1.covered }, 117_879_769)
        XCTAssertNil(state.overviewRange)
        if ProcessInfo.processInfo.environment["LUNGFISH_PAN_GBZ_GENES"] == "1" {
            state.navigate(reference: "GRCh38", contig: "chr6", position: 29_943_003)
            try await waitForDisplay("gene-reference", Date(), shot: false)
            let genes = state.genes
            let discovered = await LungfishTestSupport.waitUntil(timeout: .seconds(15)) {
                genes.source != nil && genes.reference == "GRCh38"
            }
            XCTAssertTrue(discovered)
            guard discovered else { return }
            let source = try XCTUnwrap(genes.source)
            XCTAssertEqual(source.project.standardizedFileURL.path, workspace.project.standardizedFileURL.path)
            XCTAssertEqual(source.assembly, "GRCh38")
            state.preset(25_000)
            let near = try await PangenomeAnnotations.search(source: source, tracks: [state.track], query: "",
                                                            range: state.overviewRange, confirmed: false)
            XCTAssertEqual(near.count, 5)
            let overlaps = near.filter { $0.range.contains(29_943_003) }
            XCTAssertEqual(Set(overlaps.map(\.name)), ["HLA-A", "POLR1HASP", "ENSG00000227766"])
            try await waitForDisplay("gene-navigators", Date())
            let items = MainMenu.createMainMenu().items.flatMap { $0.submenu?.items ?? [] }
            XCTAssertTrue(items.contains { $0.action == #selector(AppDelegate.goToFeature(_:)) })
            delegate.showFeatureSearch(in: viewer)
            XCTAssertTrue(host.isDrawerOpen)
            let shared = try XCTUnwrap(host.features?.drawer)
            for (type, id, interval, blockCount) in [
                ("exon", "exon:ENST00000706892.1:2", 29_942_404...29_942_626, 1),
                ("transcript", "ENST00000376809.10", 29_942_532...29_945_870, 8),
                ("exon", "exon:ENST00000396634.5:1", 29_941_260...29_941_319, 1)
            ] {
                let query = "feature_id=" + id
                XCTAssertEqual(shared.parseAnnotationFilterText(query).featureID, id)
                shared.annotationFilterField.stringValue = query
                shared.filterFieldChanged(shared.annotationFilterField)
                let returned = await LungfishTestSupport.waitUntil(timeout: .seconds(12)) {
                    shared.displayedAnnotations.count == 1 && shared.displayedAnnotations.first?.attributes?["ID"] == id
                }
                XCTAssertTrue(returned, "Expected one row for " + query)
                guard returned else { return }
                shared.tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                XCTAssertEqual(genes.selected?.id, id)
                XCTAssertEqual(genes.selected?.type, type)
                XCTAssertEqual(genes.selected?.range, interval)
                XCTAssertEqual(genes.selected?.blocks.count, blockCount)
                try await waitForDisplay(id.hasSuffix(":2") ? "shared-exon-graph" : type + "-lookup", Date())
            }
            state.text = "HLA-A"
            state.submit()
            XCTAssertTrue(genes.searching)
            XCTAssertEqual(genes.term, "HLA-A")
            let request = try XCTUnwrap(genes.searchRequest(state))
            let list = try await request.read()
            let hit = try XCTUnwrap(list.first)
            XCTAssertEqual(hit.name, "HLA-A")
            XCTAssertEqual(hit.range, 29_941_260...29_949_572)
            XCTAssertEqual(hit.id, "ENSG00000206503.16")
            XCTAssertEqual(hit.strand, "+")
            let ready = await LungfishTestSupport.waitUntil(timeout: .seconds(20)) {
                host.features?.drawer?.displayedAnnotations.contains(where: {
                    $0.type == "gene" && $0.start == 29_941_259
                }) == true
            }
            XCTAssertTrue(ready, host.features?.problem ?? "No matching gene row")
            let drawer = try XCTUnwrap(host.features?.drawer)
            XCTAssertFalse(drawer.allowsAnnotationEditing)
            XCTAssertEqual(drawer.annotationFilterField.stringValue, "HLA-A")
            let index = try XCTUnwrap(host.featureIndex)
            let matches = await index.searchOffMain(query: "HLA-A", limit: 50)
            let match = try XCTUnwrap(matches.first { $0.type == "gene" && host.canShow($0) })
            XCTAssertTrue(host.showFeature(match))
            XCTAssertEqual(genes.selected?.range, hit.range)
            let exon = try XCTUnwrap(drawer.displayedAnnotations.first { $0.type == "exon" })
            XCTAssertTrue(host.showFeature(exon))
            XCTAssertEqual(genes.selected?.type, "exon")
            XCTAssertEqual(genes.selected?.range, (exon.start + 1)...exon.end)
            try await waitForDisplay("exon-drawer", Date())
            let row = try XCTUnwrap(drawer.displayedAnnotations.firstIndex {
                $0.type == "gene" && $0.start == 29_941_259
            })
            drawer.tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            XCTAssertEqual(genes.selected?.range, hit.range)
            XCTAssertFalse(genes.showsPaths)
            XCTAssertEqual(drawer.tableView.selectedRow, row)
            try await waitForDisplay("gene-drawer", Date())
            host.toggleDrawer()
            XCTAssertFalse(host.isDrawerOpen)
            let center = state.position
            genes.select(nil, in: state)
            XCTAssertNil(genes.selected)
            genes.select(hit, in: state)
            XCTAssertEqual(state.position, center)
            XCTAssertFalse(genes.showsPaths)
            let start = Date()
            genes.togglePaths()
            let finished = await LungfishTestSupport.waitUntil(timeout: .seconds(45)) {
                genes.result != nil || genes.pathError != nil
            }
            print("GBZ gene traversal and table", Date().timeIntervalSince(start))
            XCTAssertTrue(finished)
            XCTAssertNil(genes.pathError)
            let result = try XCTUnwrap(genes.result)
            XCTAssertEqual(result.leftVisits, 464)
            XCTAssertEqual(result.rightVisits, 462)
            XCTAssertEqual(result.spanningVisits, 462)
            XCTAssertEqual(result.distinctSpanningPaths, 462)
            XCTAssertEqual(result.rows.count, 464)
            XCTAssertEqual(result.rows.compactMap(\.baseCount).min(), 8307)
            XCTAssertEqual(result.rows.compactMap(\.baseCount).max(), 8345)
            let ref = try XCTUnwrap(result.rows.first { $0.sample == "GRCh38" && $0.status == .spanning })
            XCTAssertEqual(ref.baseCount, hit.range.count)
            genes.row = ref.id
            try await waitForDisplay("gene-paths", start)
            genes.onlySpanning = true
            XCTAssertEqual(genes.displayed.count, 462)
            genes.filter = "GRCh38"
            XCTAssertTrue(genes.displayed.contains { $0.id == ref.id })
            genes.filter = ""
            genes.onlySpanning = false
            genes.togglePaths()
            try await waitForDisplay("gene-map", Date())
            try await exerciseTransit(state, window: window, shots: shots)
            state.navigate(reference: "CHM13", contig: "chr6", position: 29_806_930)
            try await waitForDisplay("other-assembly", Date(), shot: false)
            XCTAssertNil(genes.selected)
            XCTAssertNil(genes.searchRequest(state))
            XCTAssertNil(host.featureIndex)
            XCTAssertFalse(host.canShow(match))
            XCTAssertFalse(genes.showsPaths)
        }
    }

    private func exerciseHuman(_ workspace: PangenomeWorkspace) async throws {
        switch workspace.document.content {
        case .cohort(let cohort):
            let state = try XCTUnwrap(workspace.cohortState)
            XCTAssertEqual(cohort.samples.count, 232)
            if workspace.sourceName == "HPRC.vcf.gz" { XCTAssertEqual(cohort.count, 38_040_016) }
            let started = Date()
            state.navigate(contig: "chr6", start: 29_940_001)
            let ready = await LungfishTestSupport.waitUntil(timeout: .seconds(15)) { state.loaded }
            XCTAssertTrue(ready, state.loadError ?? "No result")
            XCTAssertEqual(state.selectedSite?.pos, 29_940_001)
            XCTAssertGreaterThan(state.visibleSiteCount, 1)
            print("Position to rows", state.visibleSiteCount, Date().timeIntervalSince(started))
        case .graph(let graph):
            guard workspace.sourceName == "chrM.gfa" || workspace.sourceName.hasPrefix("GRCh38-chr6") else { return }
            let mito = workspace.sourceName == "chrM.gfa"
            let query = mito ? "chrM:8,859" : "chr6:29,943,003"
            let matches = try await GraphLocus.find(query, graph: graph, current: graph.initialSelection)
            let hit = try XCTUnwrap(matches.first { $0.name.contains("GRCh38") })
            var visit = hit.target
            XCTAssertEqual(visit.segmentID, mito ? "203904461" : "163152377")
            visit.branch = GFAStep(id: mito ? "203904463" : "163152379", reverse: false)
            XCTAssertTrue(graph.accepts(visit))
            let view = try await PangenomeGraphSnapshot.query(graph, visit, inspector: false)
            XCTAssertEqual(view.branchRecords[try XCTUnwrap(visit.branch)], mito ? 231 : 1)
            if mito {
                let allele = try await GraphLocus.find("8860", graph: graph, current: visit)
                XCTAssertEqual(allele.first?.target.segmentID, "203904462")
            }
            workspace.navigate(visit)
            if ProcessInfo.processInfo.environment["LUNGFISH_PAN_SEED_VIEWS"] == "1" {
                let file = workspace.bundleURL.appendingPathComponent(".viewstate.json")
                guard !FileManager.default.fileExists(atPath: file.path) else {
                    return XCTFail("Use a fresh project to save demonstration views.")
                }
                var session = workspace.session
                session.bookmarks = [visit]
                try workspace.document.remember(session, in: workspace.project)
                XCTAssertEqual(try PangenomeBundle.read(workspace.bundleURL).restoringView().session, session)
            }
        case .gbz: XCTFail("Use the dedicated GBZ project test.")
        case .matrix: XCTFail("Unexpected family matrix.")
        }
    }

    private func sources(directory: String?, scratch: URL) throws -> [URL] {
        if let directory {
            let folder = URL(fileURLWithPath: directory, isDirectory: true)
            return ["Variation.gfa", "Families.Rtab", "Four copies.gfa", "minigraph.gfa"].map {
                folder.appendingPathComponent($0)
            }
        }
        let graph = scratch.appendingPathComponent("Variation.gfa")
        let matrix = scratch.appendingPathComponent("Families.Rtab")
        try Data("S\ta\tAC\nS\tb\tGA\nL\ta\t+\tb\t-\t0M\nP\tone\ta+,b-\t*\n".utf8).write(to: graph)
        try Data("Gene\ta\tb\nshared\t1\t1\nrare\t0\t1\n".utf8).write(to: matrix)
        return [graph, matrix]
    }

    private func makeProject(at url: URL, inputs: [URL]) throws -> [URL] {
        // ProjectFile.create takes an exclusive lease and refuses existing destinations.
        let project = try ProjectFile.create(at: url, name: url.deletingPathExtension().lastPathComponent)
        let bundles = try inputs.map { try PangenomeImport.run(source: $0, project: url) }
        try project.save()
        return bundles
    }

    func capture(_ window: NSWindow, at destination: URL) async throws {
        // The project sidebar uses window-server vibrancy. Render only this test's
        // own window, without enumerating other applications or capturing a display.
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let content = try await SCShareableContent.currentProcess
        let target = try XCTUnwrap(content.windows.first { $0.windowID == CGWindowID(window.windowNumber) })
        let filter = SCContentFilter(desktopIndependentWindow: target)
        let config = SCStreamConfiguration()
        config.width = Int(target.frame.width * window.backingScaleFactor)
        config.height = Int(target.frame.height * window.backingScaleFactor)
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        var lastImage: Data?
        try await waitUntil(pollInterval: .milliseconds(180)) {
            let cg = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            let bitmap = NSBitmapImageRep(cgImage: cg)
            let image = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let stable = lastImage == image
            lastImage = image
            return stable
        }
        try XCTUnwrap(lastImage).write(to: destination, options: .atomic)
    }
}
