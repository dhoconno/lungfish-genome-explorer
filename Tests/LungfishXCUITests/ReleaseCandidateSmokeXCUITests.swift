import AppKit
import CryptoKit
import XCTest

/// Release smoke tasks for the classes of the Phase 2 Stable blockers (3.0 lane UIP). Each runs on the
/// exact candidate through `ReleaseAppSmokeRobot` with fixtures the test builds, and needs no managed tool.
final class ReleaseCandidateSmokeXCUITests: XCTestCase {
    /// obs-22. Selecting a `.lungfishtree` must not grow the window past the visible screen.
    @MainActor
    func testReleaseCandidateTreeWindowStaysOnScreen() throws {
        let robot = try ReleaseAppSmokeRobot()
        let cli = robot.candidateURL.appendingPathComponent("Contents/MacOS/lungfish-cli")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: cli.path), "The candidate embeds lungfish-cli")
        setenv("LUNGFISH_TEST_CLI", cli.path, 1)
        let project = try LungfishProjectFixtureBuilder.makeAlignmentTreeBundleProject(named: "ReleaseTree-\(UUID().uuidString)")
        defer { robot.app.terminate(); try? FileManager.default.removeItem(at: project.deletingLastPathComponent()) }
        try robot.launch()
        robot.openProject(project)
        let browser = BundleBrowserRobot(app: robot.app)
        browser.openBundle(named: "MHC Tree.lungfishtree")
        guard browser.treeNodeTable.waitForExistence(timeout: 15) else {
            robot.failShowingScreen("The tree bundle shows no phylogenetic-tree-node-table")
            return
        }
        browser.waitForPhylogeneticTreeViewer()
        XCTAssertTrue(browser.treeFitButton.waitForExistence(timeout: 10))
        let frame = robot.window(project).frame
        XCTAssertTrue(ReleaseSmokeScreen.fits(frame),
                      "The window \(frame) must stay inside a visible screen \(ReleaseSmokeScreen.visibleFrames())")
    }

    /// OBS-W6. The Inspector shows only the blocks of the result now on screen. A NAO-MGS result's block, titled
    /// "NAO-MGS Result", stayed at the top of the Inspector for the next Kraken2 and TaxTriage result, so the
    /// task opens the NAO-MGS result first and wants that block gone at every later step. "Classification Result"
    /// and "Comprehensive Triage Result" are the sidebar's type names (`InspectorView.swift:810-812`), not
    /// Inspector blocks, so each later step waits for its own viewer and the Inspector's Summary instead.
    @MainActor
    func testReleaseCandidateInspectorShowsOnlyTheCurrentResult() throws {
        let robot = try ReleaseAppSmokeRobot()
        let project = try ReleaseSmokeFixtures.makeClassifierResultsProject(named: "ReleaseInspector-\(UUID().uuidString)")
        defer { robot.app.terminate(); try? FileManager.default.removeItem(at: project.deletingLastPathComponent()) }
        try robot.launch()
        robot.openProject(project)
        let naoMgsBlock = robot.app.staticTexts["NAO-MGS Result"].firstMatch
        ReleaseSmokeFixtures.openSidebarItem(containing: "naomgs", in: robot.app)
        ReleaseSmokeFixtures.closeMissingDatabaseSheet(in: robot)
        XCTAssertTrue(ReleaseSmokeFixtures.showInspectorSummary(robot), "The Inspector shows a Summary for the NAO-MGS result")
        guard naoMgsBlock.waitForExistence(timeout: 10) else {
            robot.failShowingScreen("The Inspector shows no NAO-MGS Result block for the NAO-MGS result")
            return
        }
        let later = [("kraken2", ReleaseSmokeFixtures.kraken2Viewer(in: robot.app)),
                     ("taxtriage", robot.app.descendants(matching: .any)["taxtriage-result-view"].firstMatch)]
        for (folder, viewer) in later {
            ReleaseSmokeFixtures.openSidebarItem(containing: folder, in: robot.app)
            guard viewer.waitForExistence(timeout: 15) else {
                robot.failShowingScreen("The \(folder) result shows no viewer")
                return
            }
            XCTAssertTrue(ReleaseSmokeFixtures.showInspectorSummary(robot), "The Inspector shows a Summary for the \(folder) result")
            XCTAssertTrue(naoMgsBlock.waitForNonExistence(timeout: 5),
                          "The NAO-MGS block stays in the Inspector after the \(folder) result opened")
        }
    }

    /// OBS-W4. Extract from a Kraken2 result renamed in the sidebar reads and writes the result's own folder, not the
    /// folder its sidecar names. Before the fix, Extract handed over the stored folder and the command refused it with
    /// "Classification result not found". The task waits for `extracted-*` in the renamed folder, which the command
    /// makes before it runs any tool, so the fresh home needs no seqkit, and a run that then stops on a missing tool
    /// still passes.
    @MainActor
    func testReleaseCandidateExtractFromARenamedResultUsesTheLoadedFolder() throws {
        let robot = try ReleaseAppSmokeRobot()
        let project = try ReleaseAppSmokeRobot.newProjectURL(named: "ReleaseExtract")
        defer { robot.app.terminate(); try? FileManager.default.removeItem(at: project.deletingLastPathComponent()) }
        let renamed = project.appendingPathComponent("Analyses/kraken2-renamed-smoke", isDirectory: true)
        try robot.launch()
        try robot.openWritableProject(project) { try ReleaseSmokeFixtures.addKraken2Result(to: $0) }
        ReleaseSmokeFixtures.renameSidebarItem(containing: ReleaseSmokeFixtures.kraken2Folder, to: renamed.lastPathComponent,
                                               in: robot)
        let moved = NSPredicate { _, _ in FileManager.default.fileExists(atPath: renamed.path) }
        guard XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: moved, object: nil)], timeout: 30) == .completed else {
            robot.failShowingScreen("The sidebar did not rename the result's folder to \(renamed.lastPathComponent) within 30 s")
            return
        }
        ReleaseSmokeFixtures.openSidebarItem(containing: renamed.lastPathComponent, in: robot.app)
        let drawer = ReleaseSmokeFixtures.kraken2CollectionsToggle(in: robot.app)
        XCTAssertTrue(drawer.waitForExistence(timeout: 15), "The Kraken2 result shows its Collections toggle")
        drawer.click()
        let extract = robot.app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Extract ticked taxa in")).firstMatch
        XCTAssertTrue(extract.waitForExistence(timeout: 10), "The collections drawer offers Extract")
        extract.click()
        let landed = NSPredicate { _, _ in !ReleaseSmokeFixtures.paths(in: renamed, named: "extracted-").isEmpty }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: landed, object: nil)], timeout: 30), .completed,
                       "Extract writes extracted-* inside the renamed result's own folder")
        let refusal = "Classification result not found"
        XCTAssertFalse(robot.app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@",
                                                                  refusal, refusal)).firstMatch.exists,
                       "Extract refuses the renamed result as not found")
        XCTAssertEqual(ReleaseSmokeFixtures.paths(in: project, named: ReleaseSmokeFixtures.kraken2Folder).count, 0,
                       "No folder of the old result name appears in the project")
    }

    /// OBS-W8. A ZIP dropped on the sidebar lands its bundle in the project and leaves no staging folder.
    @MainActor
    func testReleaseCandidateDroppedZipLandsItsBundle() throws {
        let robot = try ReleaseAppSmokeRobot()
        let project = try ReleaseAppSmokeRobot.newProjectURL(named: "ReleaseZip")
        let archive = try ReleaseSmokeFixtures.makeBundleArchive(named: "DroppedGenome")
        defer {
            robot.app.terminate()
            try? FileManager.default.removeItem(at: project.deletingLastPathComponent())
            try? FileManager.default.removeItem(at: archive.deletingLastPathComponent())
        }
        try robot.launch()
        try robot.openWritableProject(project) { try ReleaseSmokeFixtures.addBundleBrowserContents(to: $0) }
        ReleaseSmokeFixtures.dragFromFinder(archive, onto: robot.window(project).outlines["sidebar-outline"], robot: robot, in: self)
        let landed = NSPredicate { _, _ in !ReleaseSmokeFixtures.paths(in: project, named: "DroppedGenome.lungfishref").isEmpty }
        guard XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: landed, object: nil)], timeout: 30) == .completed else {
            robot.failShowingScreen("The dropped bundle did not land in the project outside .tmp within 30 s")
            return
        }
        XCTAssertEqual(ReleaseSmokeFixtures.paths(in: project, named: "sidebar-zip-import", includeStaging: true).count, 0,
                       "No staging folder is left behind")
    }

    /// OBS-W9. A ZIP holding a link out of the archive is refused with words that name it, and changes nothing.
    @MainActor
    func testReleaseCandidateRefusedZipShowsWords() throws {
        let robot = try ReleaseAppSmokeRobot()
        let project = try ReleaseAppSmokeRobot.newProjectURL(named: "ReleaseRefusedZip")
        let archive = try ReleaseSmokeFixtures.makeEscapingLinkArchive()
        defer {
            robot.app.terminate()
            try? FileManager.default.removeItem(at: project.deletingLastPathComponent())
            try? FileManager.default.removeItem(at: archive.deletingLastPathComponent())
        }
        try robot.launch()
        try robot.openWritableProject(project) { try ReleaseSmokeFixtures.addBundleBrowserContents(to: $0) }
        let before = ReleaseSmokeFixtures.listing(of: project)
        ReleaseSmokeFixtures.dragFromFinder(archive, onto: robot.window(project).outlines["sidebar-outline"], robot: robot, in: self)
        // An alert's words are its static texts' values, so the label and the value are both read.
        let named = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", archive.lastPathComponent, archive.lastPathComponent)
        let words = robot.app.staticTexts.matching(named).firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 15), "The refusal names \(archive.lastPathComponent)")
        let link = "link to a file outside the archive"
        let reason = robot.app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", link, link)).firstMatch
        XCTAssertTrue(reason.waitForExistence(timeout: 5), "The refusal says the ZIP holds a link to a file outside the archive")
        robot.clickAlertButton("OK")
        XCTAssertEqual(ReleaseSmokeFixtures.listing(of: project), before, "A refused archive changes nothing in the project")
    }

    /// Exit check 3 of Phases 3.1 and 3.2. One bundle of each kind the smoke can build opens in turn on the candidate,
    /// and the viewer and the Inspector change with the kind: each kind's viewer shows and the one before it goes, and
    /// the NAO-MGS Inspector block shows for the NAO-MGS result only. The kinds come from `ViewSwitchKinds.all`
    /// (Tests/LungfishAppTests/SafetyNets). A kind joins the list when its fixture needs no managed tool and its viewer
    /// carries an accessibility identifier, and a preview kind also shows its status words. Assembly, Genotype, FASTQ,
    /// MHC reference, the FASTA collection and the text, PDF and image previews of Quick Look joined in 3.2, each with
    /// a fixture the test writes or copies from `Tests/Fixtures/analyses`, which the smoke gate stages. The RNA-seq result
    /// joined in Phase 5.4 (lane RS-UI-KIND) with a folder the test writes by hand, because `lungfish-cli import rnaseq`
    /// would need `Tests/Fixtures/rnaseq/salmon-c1`, which `SMOKE_FIXTURES` in `app_smoke_gate.py` does not stage.
    /// `RNASeqSmokeFixtureTests` (Tests/LungfishRNASeqUITests) writes the same bytes and reads them back. Left out: NVD,
    /// CZ ID, 12S, both primer kinds and FASTA document, which have no fixture the smoke can open without managed tools,
    /// as 3.1 found, and Mapping result, whose matrix row is a minimap2 mapping with a viewer bundle, which the smoke cannot
    /// write without a mapping run (Phase 3.4 lane EXBARE). Status only draws no viewer to wait for. The cell map joined in
    /// Phase 5.5 (lane CM-VIEW), copied with its single-cell parent from `Tests/Fixtures/rnaseq/cell-map-smoke`, which
    /// CM-KIND's writer wrote, `RNASeqCellMapViewFixtureTests` reads back and `SMOKE_FIXTURES` stages. On the cell map the
    /// task also clicks legend row 0 and wants the selection count to equal the row's count (Phase 5.5 lane CM-SELECT-APP,
    /// `ReleaseSmokeFixtures.checkThatLegendRowZeroSelectsItsCells`).
    @MainActor
    func testReleaseCandidateViewSwitchPerKind() throws {
        let robot = try ReleaseAppSmokeRobot()
        let cli = robot.candidateURL.appendingPathComponent("Contents/MacOS/lungfish-cli")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: cli.path), "The candidate embeds lungfish-cli")
        setenv("LUNGFISH_TEST_CLI", cli.path, 1)
        let project = try ReleaseSmokeFixtures.makeViewSwitchProject(named: "ReleaseViewSwitch-\(UUID().uuidString)")
        defer { robot.app.terminate(); try? FileManager.default.removeItem(at: project.deletingLastPathComponent()) }
        try robot.launch()
        robot.openProject(project)
        let any = robot.app.descendants(matching: .any)
        let naoMgsBlock = robot.app.staticTexts["NAO-MGS Result"].firstMatch
        // Wait for an imported call in the matrix, since the pangenome loads asynchronously.
        let familyMatrix = robot.app.outlines
            .matching(NSPredicate(format: "label == %@", "Family presence by sample"))
            .containing(NSPredicate(format: "label == %@", "pilA, North, Present"))
            .firstMatch
        let kinds: [(name: String, row: String, viewer: XCUIElement)] = [
            ("Reference", "TestGenome", any["reference-bundle-view"].firstMatch),
            ("Kraken2", "kraken2", ReleaseSmokeFixtures.kraken2Viewer(in: robot.app)),
            ("EsViritu", "esviritu", any["esviritu-result-view"].firstMatch),
            ("TaxTriage", "taxtriage", any["taxtriage-result-view"].firstMatch),
            ("NAO-MGS", "naomgs", naoMgsBlock),
            ("MSA", "MHC Alignment", any["multiple-sequence-alignment-row-gutter"].firstMatch),
            ("Tree", "MHC Tree", any["phylogenetic-tree-node-table"].firstMatch),
            ("Assembly", ReleaseSmokeFixtures.assemblyRow, any["assembly-result-view"].firstMatch),
            ("Genotype", ReleaseSmokeFixtures.genotypeRow, any["genotype-result-view"].firstMatch),
            ("Quick Look", ReleaseSmokeFixtures.previewFile, any["viewer-plain-text-preview"].firstMatch),
            ("FASTA collection", ReleaseSmokeFixtures.fastaRow, any["fasta-collection-table-pane"].firstMatch),
            ("FASTQ", ReleaseSmokeFixtures.fastqRow, any["fastq-dataset-view"].firstMatch),
            ("MHC reference", ReleaseSmokeFixtures.mhcRow, any["mhc-reference-bundle-view"].firstMatch),
            ("PDF", ReleaseSmokeFixtures.pdfFile, any["viewer-pdf-preview"].firstMatch),
            ("Image preview", ReleaseSmokeFixtures.imageFile, any["viewer-quick-look-preview"].firstMatch),
            // The cell map sits inside the RNA-seq result's container, which carries `rnaseq-result-view` for every
            // modality (RNASeqResultSurface.loadView), so it comes before the plain RNA-seq result. The check that the
            // previous viewer goes is then made on `rnaseq-cell-map-view` when the plain result opens.
            ("Cell map", ReleaseSmokeFixtures.cellMapRow, any["rnaseq-cell-map-view"].firstMatch),
            ("RNA-seq", ReleaseSmokeFixtures.rnaseqRow, any["rnaseq-result-view"].firstMatch),
            ("Pangenome", LungfishProjectFixtureBuilder.pangenomeRow, familyMatrix),
        ]
        // A preview's status words come from the status bar under it, as the matrix rows "Nextflow script previews as
        // text", "PDF figure" and "PNG image" say them (RoutingSafetyNetTable+ContainerAndFileRows).
        let statusWords = ["Quick Look": "Previewing: \(ReleaseSmokeFixtures.previewFile)",
                           "PDF": "\(ReleaseSmokeFixtures.pdfFile) (1 page)",
                           "Image preview": "Previewing: \(ReleaseSmokeFixtures.imageFile)"]
        var previous: (name: String, row: String, viewer: XCUIElement)?
        for kind in kinds + [kinds[0]] {
            ReleaseSmokeFixtures.openSidebarItem(containing: kind.row, in: robot.app)
            if kind.name == "NAO-MGS" {
                ReleaseSmokeFixtures.closeMissingDatabaseSheet(in: robot)
                XCTAssertTrue(ReleaseSmokeFixtures.showInspectorSummary(robot), "The Inspector shows the NAO-MGS Summary")
            }
            guard kind.viewer.waitForExistence(timeout: 15) else {
                robot.failShowingScreen("The \(kind.name) bundle shows no viewer after \(previous?.name ?? "the project") ")
                return
            }
            if let words = statusWords[kind.name] {
                let said = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", words, words)
                XCTAssertTrue(robot.app.staticTexts.matching(said).firstMatch.waitForExistence(timeout: 5),
                              "The status bar says \"\(words)\" for the \(kind.name) bundle")
            }
            if kind.name == "Cell map" {
                ReleaseSmokeFixtures.checkThatLegendRowZeroSelectsItsCells(in: robot)
                // The Inspector's Bundle tab names the cell map with its fact lines (5.6 TV-INSPECT).
                XCTAssertTrue(any["inspector-rnaseq-cell-map-cells-drawn"].firstMatch.waitForExistence(timeout: 10),
                              "The Inspector shows the cell map's Cells drawn row")
                let noBundle = NSPredicate(format: "label == %@ OR value == %@", "No Bundle Loaded", "No Bundle Loaded")
                XCTAssertFalse(robot.app.staticTexts.matching(noBundle).firstMatch.exists,
                               "The Inspector says No Bundle Loaded for the cell map")
            }
            // The NAO-MGS block stands in for a viewer and has its own check below. Kraken2's query takes its root
            // or its Collections toggle, and either goes with the viewer.
            if let previous, previous.name != "NAO-MGS" {
                XCTAssertTrue(previous.viewer.waitForNonExistence(timeout: 5),
                              "The \(previous.name) viewer stays after the \(kind.name) bundle opened")
            }
            if kind.name != "NAO-MGS" {
                XCTAssertTrue(naoMgsBlock.waitForNonExistence(timeout: 5),
                              "The NAO-MGS Inspector block shows for the \(kind.name) bundle")
            }
            previous = kind
        }
    }

    /// View-state exit check X4 (lane VS-PROOF item 3). A person's place in a reference comes back after a switch, and
    /// after a quit and a relaunch on the same Mac (VS S1, the owner's request of 2026-11-23). The task opens chr1 of the
    /// reference in Focus, types a place into the ruler's position field and zooms in once, switches to the tree and back
    /// and reads the place, then zooms in once more and quits with no switch, so only the quit's capture keeps that last
    /// zoom. It launches the candidate again in the same isolated home and reads the last place. The place,
    /// `chr1:<start>-<end>` as the status bar's position and the ruler's field say it, holds the locus and the zoom, its
    /// span. The smoke launches the candidate in no UI-test mode and with an isolated home, so the candidate keeps its
    /// views in the default store under that home and never in a `LUNGFISH_UI_TEST_VIEW_STATE_PATH` folder (VS Q3). The
    /// task lists that store after the quit and names its folder in the run's log, which answers Q-Q2: whether the
    /// candidate's Application Support follows `CFFIXED_USER_HOME`.
    @MainActor
    func testReleaseCandidateReferenceKeepsItsPlaceThroughASwitchAndAQuitAndRelaunch() throws {
        let robot = try ReleaseAppSmokeRobot()
        let cli = robot.candidateURL.appendingPathComponent("Contents/MacOS/lungfish-cli")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: cli.path), "The candidate embeds lungfish-cli")
        setenv("LUNGFISH_TEST_CLI", cli.path, 1)
        let project = try ReleaseSmokeViewMemory.makeProject(named: "ReleaseViewMemory-\(UUID().uuidString)")
        defer { robot.app.terminate(); try? FileManager.default.removeItem(at: project.deletingLastPathComponent()) }
        let app = robot.app
        let browser = BundleBrowserRobot(app: app)
        try robot.launch()
        robot.openProject(project)
        browser.openBundle(named: "TestGenome.lungfishref")
        browser.selectBrowserRow(named: "chr1")
        browser.openSelectedSequence()
        guard let opened = ReleaseSmokeViewMemory.waitForPlace(in: app, otherThan: nil) else {
            robot.failShowingScreen("chr1 of the reference shows no place in Focus")
            return
        }
        guard ReleaseSmokeViewMemory.typePlace(ReleaseSmokeViewMemory.typedPlace, in: app),
              let typed = ReleaseSmokeViewMemory.waitForPlace(in: app, otherThan: opened) else {
            robot.failShowingScreen("The reference still shows \(opened) after \(ReleaseSmokeViewMemory.typedPlace) was typed")
            return
        }
        robot.menu("View", item: "Zoom In")
        guard let zoomed = ReleaseSmokeViewMemory.waitForPlace(in: app, otherThan: typed) else {
            robot.failShowingScreen("The reference still shows \(typed) after View > Zoom In")
            return
        }
        XCTAssertLessThan(ReleaseSmokeViewMemory.span(of: zoomed) ?? .max, ReleaseSmokeViewMemory.span(of: typed) ?? 0,
                          "View > Zoom In shows less of chr1: \(typed), then \(zoomed)")

        browser.openBundle(named: "MHC Tree.lungfishtree")
        guard browser.treeNodeTable.waitForExistence(timeout: 15) else {
            robot.failShowingScreen("The tree bundle shows no phylogenetic-tree-node-table")
            return
        }
        browser.openBundle(named: "TestGenome.lungfishref")
        XCTAssertTrue(ReleaseSmokeViewMemory.waitForPlace(in: app, equalTo: zoomed),
                      "Back from the tree the reference shows \(zoomed) as left, not \(ReleaseSmokeViewMemory.shownPlaces(in: app))")

        // The last zoom has no switch after it, so only the quit can keep it (VS S1).
        robot.menu("View", item: "Zoom In")
        guard let last = ReleaseSmokeViewMemory.waitForPlace(in: app, otherThan: zoomed) else {
            robot.failShowingScreen("The reference still shows \(zoomed) after the second View > Zoom In")
            return
        }
        app.typeKey("q", modifierFlags: .command)
        guard app.wait(for: .notRunning, timeout: 30) else {
            robot.failShowingScreen("Lungfish did not quit within 30 s of Command-Q")
            return
        }
        let store = ReleaseSmokeViewMemory.storeRecords(under: robot.launchHome)
        let words = "View memory under the isolated home \(robot.launchHome.path): "
            + "\(store.folders.isEmpty ? "no ViewMemory folder" : store.folders.joined(separator: ", ")) "
            + "holds \(store.records.count) records"
        let listing = XCTAttachment(string: store.records.joined(separator: "\n"))
        listing.name = words
        listing.lifetime = .keepAlways
        XCTContext.runActivity(named: words) { $0.add(listing) }
        print(words)
        XCTAssertFalse(store.records.isEmpty, "The candidate kept no view in the default store under its home (VS Q3, Q-Q2)")

        try robot.launch()
        if robot.window(project).waitForExistence(timeout: 5) {
            robot.closeSheetRecordingIt(on: robot.window(project))
        } else {
            robot.openProject(project)
        }
        browser.openBundle(named: "TestGenome.lungfishref")
        XCTAssertTrue(ReleaseSmokeViewMemory.waitForPlace(in: app, equalTo: last),
                      "After the relaunch the reference shows \(last) as left at the quit, not \(ReleaseSmokeViewMemory.shownPlaces(in: app))")
    }
}

extension ReleaseCandidateSmokeXCUITests {
    /// Issue 37 exit check X3 (lane H-SMOKE). A project's Operations list comes back after a quit and a relaunch, and a row
    /// a person cleared stays gone (`docs/formats/operations-history.md`). The rows are saved only where the app holds the
    /// project's writer lease, and the scale corpus clone has no store and opens Read Only (`ScaleCorpus.cloneProject`), so
    /// the task makes a project of its own with File > New Project, as `ExactBareWordsXCUITests` does. It runs the two
    /// demultiplex runs that `ExactBareWordsXCUITests` and `DemuxDualAnchorXCUITests` drive. Exact Bare Barcode with a
    /// custom list ends in seconds with "Done in", and the Fluidigm kit with its box unticked is refused in words before a
    /// tool starts. Neither calls a live service or needs a managed tool (`SCOPE-AND-DELIVERY.md:72`). The task clears the
    /// row that succeeded, quits with Command-Q, launches the candidate again in the same isolated home and reads the
    /// rows, which are the refused run alone. The kept row comes back by its `operations-detail-` id and its words.
    @MainActor
    func testReleaseCandidateOperationsHistorySurvivesAQuitAndRelaunch() throws {
        continueAfterFailure = false
        let robot = try ReleaseAppSmokeRobot()
        let project = try ReleaseAppSmokeRobot.newProjectURL(named: "ReleaseOperationsHistory")
        let app = robot.app
        // A teardown block and no `defer`, since a failed test ends by an Objective-C exception that skips the `defer`
        // of a Swift frame and would leave the copy running (`DemuxDualAnchorXCUITests`, lane TWINS-b).
        addTeardownBlock {
            MainActor.assumeIsolated { app.terminate() }
            try? FileManager.default.removeItem(at: project.deletingLastPathComponent())
        }
        let history = OperationsHistorySmoke(robot: robot)
        try robot.launch()
        try robot.openWritableProject(project) { try ExactBareFixture.add(to: $0) }
        guard history.selectInput() else { return }

        // The run that succeeds.
        guard history.openDemultiplexDialog(), history.click("Exact Bare Barcode"),
              history.use(definition: ExactBareFixture.definitionName), history.run() else { return }
        history.showOperations()
        guard history.waitForRow(containing: OperationsHistorySmoke.success, timeout: 60) != nil else {
            robot.failShowingScreen("No Operations row finished with \"\(OperationsHistorySmoke.success)\" within 60 s of the Exact Bare run, and the rows read \"\(history.rowWords())\"")
            return
        }
        // The run that fails. The Operations window lies over the dialog, so it closes first, and the input is selected again.
        guard history.closeOperationsWindow(), history.selectInput(), history.openDemultiplexDialog(),
              history.click("Cutadapt"), history.click("Both Ends"), history.choose(kit: ["Fluidigm Access Array"]),
              history.run() else { return }
        history.showOperations()
        guard history.waitForRow(containing: OperationsHistorySmoke.refusal, timeout: 90) != nil else {
            robot.failShowingScreen("No Operations row holds \"\(OperationsHistorySmoke.refusal)\" within 90 s of the Fluidigm run, and the rows read \"\(history.rowWords())\"")
            return
        }
        XCTAssertEqual(history.rows().count, 2, "The list holds the run that succeeded and the run that failed, and reads \"\(history.rowWords())\"")

        // Clear the row that succeeded, which always offers Clear. The record of the other stays on disk.
        guard history.clearRow(containing: OperationsHistorySmoke.success) else { return }
        let kept = history.rows()
        XCTAssertEqual(kept.count, 1, "One row is kept after the clear, and the rows read \"\(history.rowWords())\"")
        XCTAssertTrue(kept.allSatisfy { $0.words.contains(OperationsHistorySmoke.refusal) }, "The kept row is the refused run and reads \"\(history.rowWords())\"")
        let saved = NSPredicate { _, _ in OperationsHistorySmoke.savedRecords(in: project).count == 1 }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: saved, object: nil)], timeout: 10), .completed,
                       "The project holds one saved row after the clear, and holds \(OperationsHistorySmoke.savedRecords(in: project))")

        // Quit and launch again in the same isolated home (the pattern of the reference task above).
        app.typeKey("q", modifierFlags: .command)
        guard app.wait(for: .notRunning, timeout: 30) else {
            robot.failShowingScreen("Lungfish did not quit within 30 s of Command-Q")
            return
        }
        try robot.launch()
        if robot.window(project).waitForExistence(timeout: 5) {
            robot.closeSheetRecordingIt(on: robot.window(project))
        } else {
            robot.openProject(project)
        }
        history.showOperations()
        guard history.waitForRow(containing: OperationsHistorySmoke.refusal, timeout: 30) != nil else {
            robot.failShowingScreen("After the relaunch no Operations row holds \"\(OperationsHistorySmoke.refusal)\", and the rows read \"\(history.rowWords())\"")
            return
        }
        continueAfterFailure = true
        let after = history.rows()
        XCTAssertEqual(after.map(\.id).sorted(), kept.map(\.id).sorted(), "The kept row is back by its operations-detail id, and the rows read \"\(history.rowWords())\"")
        XCTAssertEqual(after.count, kept.count, "The relaunch brings back the kept row alone, and the rows read \"\(history.rowWords())\"")
        XCTAssertFalse(after.contains { $0.words.contains(OperationsHistorySmoke.success) },
                       "The cleared row stays gone after the relaunch, and the rows read \"\(history.rowWords())\"")
    }
}

/// What a person does in the demultiplex dialog and the Operations panel, by label, since the dialog carries no
/// accessibility identifier. It follows `DemuxDialogDriver` of `DemuxDualAnchorXCUITests`, which is private to that file.
@MainActor
private final class OperationsHistorySmoke {
    /// A finished row ends in "Done in" (`ExactBareWordsXCUITests.rowCompletion`). The Fluidigm refusal starts with these
    /// words (`DemuxDualAnchorXCUITests`, `DemuxWords.fluidigmRefusal`).
    static let success = "Done in"
    static let refusal = "Cutadapt searches each barcode of the kit"
    let robot: ReleaseAppSmokeRobot
    var app: XCUIApplication { robot.app }

    init(robot: ReleaseAppSmokeRobot) { self.robot = robot }

    /// The saved records of the project, one `<UUID>.json` file a row and no `.log.json` (`docs/formats/operations-history.md`).
    nonisolated static func savedRecords(in project: URL) -> [String] {
        let folder = project.appendingPathComponent(".lungfish/operations", isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasSuffix(".json") && !$0.hasSuffix(".log.json") }.sorted()
    }

    /// The input bundle, selected in the sidebar with its dataset view in front.
    func selectInput() -> Bool {
        ReleaseSmokeFixtures.openSidebarItem(containing: ExactBareFixture.bundleName, in: app)
        guard app.descendants(matching: .any)["fastq-dataset-view"].firstMatch.waitForExistence(timeout: 15) else {
            robot.failShowingScreen("The \(ExactBareFixture.bundleName) bundle shows no FASTQ dataset view")
            return false
        }
        return true
    }

    /// Closes the Operations window if it shows, since it covers the dialog's controls (`DemuxDialogDriver.closeOperationsWindow`).
    func closeOperationsWindow() -> Bool {
        let window = app.windows.matching(NSPredicate(format: "title BEGINSWITH %@", "Operations")).firstMatch
        guard window.exists else { return true }
        window.buttons[XCUIIdentifierCloseWindow].firstMatch.click()
        guard window.waitForNonExistence(timeout: 10) else {
            robot.failShowingScreen("The Operations window stays 10 s after its close button")
            return false
        }
        return true
    }

    /// Tools > Demultiplexing > Demultiplex Barcodes… on the bundle selected in the sidebar.
    func openDemultiplexDialog() -> Bool {
        let tools = app.menuBars.menuBarItems["Tools"]
        guard tools.waitForExistence(timeout: 5) else { robot.failShowingScreen("The menu bar has no Tools menu"); return false }
        tools.click()
        let category = app.menuItems["Demultiplexing"]
        guard category.waitForExistence(timeout: 5) else { robot.failShowingScreen("The Tools menu has no Demultiplexing submenu"); return false }
        category.click()
        let tool = app.menuItems["Demultiplex Barcodes\u{2026}"]
        guard tool.waitForExistence(timeout: 5), tool.isEnabled else {
            robot.failShowingScreen("The Demultiplexing submenu has no live Demultiplex Barcodes\u{2026} item")
            return false
        }
        tool.click()
        return true
    }

    /// A segmented pick. AppKit names a segment as a radio button or a button.
    func click(_ title: String) -> Bool {
        let candidates = [app.radioButtons[title].firstMatch, app.segmentedControls.buttons[title].firstMatch, app.buttons[title].firstMatch]
        guard let control = robot.firstOf(candidates, timeout: 10, hittable: true) else {
            robot.failShowingScreen("The dialog shows no \(title) control within 10 s")
            return false
        }
        control.click()
        return true
    }

    /// Custom Definition, then the file from the Project File pop-up (`ExactBareWordsXCUITests`).
    func use(definition name: String) -> Bool {
        guard click("Custom Definition") else { return false }
        let projectFile = app.popUpButtons.matching(NSPredicate(format: "value == %@ OR value CONTAINS %@", "Choose project file", ".csv")).firstMatch
        guard projectFile.waitForExistence(timeout: 10) else {
            robot.failShowingScreen("The dialog shows no Project File picker for the custom definition")
            return false
        }
        projectFile.click()
        let item = app.menuItems.matching(NSPredicate(format: "title CONTAINS %@", name)).firstMatch
        guard item.waitForExistence(timeout: 5) else { robot.failShowingScreen("The Project File picker lists no \(name)"); return false }
        item.click()
        return true
    }

    /// The Built-In Kit pop-up, found beside its label, then the item whose title holds every word of `words`.
    func choose(kit words: [String]) -> Bool {
        let label = app.staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@", "Built-In Kit", "Built-In Kit")).firstMatch
        guard label.waitForExistence(timeout: 10) else { robot.failShowingScreen("The dialog shows no Built-In Kit label"); return false }
        let anchor = label.frame
        let popUp = app.popUpButtons.allElementsBoundByIndex
            .filter { $0.exists && abs($0.frame.midY - anchor.midY) < max(anchor.height, 14) && $0.frame.minX >= anchor.maxX - 2 }
            .min { $0.frame.minX < $1.frame.minX }
        guard let popUp else { robot.failShowingScreen("The dialog shows no Built-In Kit pop-up"); return false }
        popUp.click()
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: words.map { NSPredicate(format: "title CONTAINS %@", $0) })
        let item = app.menuItems.matching(predicate).firstMatch
        guard item.waitForExistence(timeout: 5) else { robot.failShowingScreen("The Built-In Kit pop-up lists no kit with \(words)"); return false }
        item.click()
        return true
    }

    func run() -> Bool {
        guard let run = robot.firstOf([app.sheets.buttons["Run"].firstMatch, app.dialogs.buttons["Run"].firstMatch,
                                       app.windows.buttons["Run"].firstMatch], timeout: 10, hittable: true) else {
            robot.failShowingScreen("The dialog shows no Run button")
            return false
        }
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: run)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 10), .completed, "Run is live")
        run.click()
        return true
    }

    /// The Operations panel, shown when the run did not show it.
    func showOperations() {
        if !app.descendants(matching: .any)["operations-table"].firstMatch.waitForExistence(timeout: 3) {
            robot.menu("Operations", item: "Show Operations Panel")
        }
    }

    /// The `operations-detail-` text of a row whose label or value holds `clause`, once it shows.
    func waitForRow(containing clause: String, timeout: TimeInterval) -> XCUIElement? {
        let match = NSPredicate(format: "identifier BEGINSWITH %@ AND (label CONTAINS %@ OR value CONTAINS %@)", "operations-detail-", clause, clause)
        let row = app.staticTexts.matching(match).firstMatch
        return row.waitForExistence(timeout: timeout) ? row : nil
    }

    /// Every row's `operations-detail-` id with its words. The id comes from the row's title, so two runs of one title
    /// share it, and the words tell them apart.
    func rows() -> [(id: String, words: String)] {
        app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "operations-detail-")).allElementsBoundByIndex
            .map { ($0.identifier, "\($0.label) \(($0.value as? String) ?? "")") }
    }

    func rowWords() -> String {
        rows().map { "\($0.id): \($0.words)" }.joined(separator: " | ")
    }

    /// Clear from the context menu of the row whose words hold `clause`, then waits until that row is gone.
    func clearRow(containing clause: String) -> Bool {
        guard let row = waitForRow(containing: clause, timeout: 10) else {
            robot.failShowingScreen("No row holds \"\(clause)\" to clear, and the rows read \"\(rowWords())\"")
            return false
        }
        row.rightClick()
        guard let item = robot.firstOf([app.menuItems["operation-row-action-clear"].firstMatch, app.menuItems["Clear"].firstMatch],
                                       timeout: 5, hittable: true) else {
            robot.failShowingScreen("The row's menu shows no Clear item")
            return false
        }
        item.click()
        guard row.waitForNonExistence(timeout: 10) else {
            robot.failShowingScreen("The row \"\(clause)\" stays 10 s after Clear, and the rows read \"\(rowWords())\"")
            return false
        }
        return true
    }
}

/// The fixture, the reading and the store listing of the view memory relaunch task (VS-PROOF item 3).
@MainActor
enum ReleaseSmokeViewMemory {
    /// A place inside chr1 of the bundle browser project's reference, whose chr1 holds 200 bases. Each View > Zoom In
    /// halves its span about its middle (`ViewerViewController.zoomIn`).
    static let typedPlace = "chr1:41-160"

    /// The bundle browser project, whose reference `TestGenome` holds chr1, with the tree of the alignment and tree
    /// project beside it.
    static func makeProject(named name: String) throws -> URL {
        let project = try LungfishProjectFixtureBuilder.makeBundleBrowserProject(named: name)
        let trees = try LungfishProjectFixtureBuilder.makeAlignmentTreeBundleProject(named: "ViewMemoryTree")
        defer { try? FileManager.default.removeItem(at: trees.deletingLastPathComponent()) }
        try FileManager.default.copyItem(at: trees.appendingPathComponent("MHC Tree.lungfishtree", isDirectory: true),
                                         to: project.appendingPathComponent("MHC Tree.lungfishtree", isDirectory: true))
        return project
    }

    /// The status bar's position and the ruler's position field while they show a place on chr1.
    static func places(in app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier IN %@ AND value BEGINSWITH %@", ["position-label", "ruler-position-field"], "chr1:"))
    }

    /// The place once it differs from `old`, or any place when `old` is nil, or nil when none came within `timeout`.
    static func waitForPlace(in app: XCUIApplication, otherThan old: String?, timeout: TimeInterval = 15) -> String? {
        let query = old.map { places(in: app).matching(NSPredicate(format: "value != %@", $0)) } ?? places(in: app)
        let element = query.firstMatch
        guard element.waitForExistence(timeout: timeout) else { return nil }
        return element.value as? String
    }

    /// Whether the place `expected` shows within `timeout`.
    static func waitForPlace(in app: XCUIApplication, equalTo expected: String, timeout: TimeInterval = 15) -> Bool {
        places(in: app).matching(NSPredicate(format: "value == %@", expected)).firstMatch.waitForExistence(timeout: timeout)
    }

    /// Every place shown now, for a failure's words.
    static func shownPlaces(in app: XCUIApplication) -> String {
        let shown = places(in: app).allElementsBoundByIndex.compactMap { $0.value as? String }
        return shown.isEmpty ? "no place" : shown.joined(separator: " and ")
    }

    /// Types `place` into the ruler's position field and returns, as a person does.
    static func typePlace(_ place: String, in app: XCUIApplication) -> Bool {
        let field = app.descendants(matching: .any)["ruler-position-field"].firstMatch
        guard field.waitForExistence(timeout: 10) else { return false }
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText(place)
        field.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [])
        return true
    }

    /// The number of bases `chr1:<start>-<end>` shows, its zoom.
    nonisolated static func span(of place: String) -> Int? {
        guard let range = place.split(separator: ":").last else { return nil }
        let bounds = range.replacingOccurrences(of: ",", with: "").split(separator: "-").compactMap { Int($0) }
        return bounds.count == 2 ? bounds[1] - bounds[0] + 1 : nil
    }

    /// The `ViewMemory` folders under `home`'s Application Support and the records they hold, as full paths.
    nonisolated static func storeRecords(under home: URL) -> (folders: [String], records: [String]) {
        let support = home.appendingPathComponent("Library/Application Support", isDirectory: true)
        var folders: [String] = []
        var records: [String] = []
        for name in ((try? FileManager.default.contentsOfDirectory(atPath: support.path)) ?? []).sorted() {
            let folder = support.appendingPathComponent(name, isDirectory: true)
                .appendingPathComponent("ViewMemory", isDirectory: true)
            guard let paths = try? FileManager.default.subpathsOfDirectory(atPath: folder.path) else { continue }
            folders.append(folder.path)
            records += paths.filter { $0.hasSuffix(".json") && !URL(fileURLWithPath: $0).lastPathComponent.hasPrefix(".") }
                .sorted().map { folder.appendingPathComponent($0).path }
        }
        return (folders, records)
    }
}

@MainActor
enum ReleaseSmokeScreen {
    /// Visible frames in XCUI's coordinates, which start at the top left of the primary screen.
    static func visibleFrames() -> [CGRect] {
        guard let primary = NSScreen.screens.first else { return [] }
        return NSScreen.screens.map { screen in
            let visible = screen.visibleFrame
            return CGRect(x: visible.minX, y: primary.frame.height - visible.maxY, width: visible.width, height: visible.height)
        }
    }

    static func fits(_ frame: CGRect) -> Bool {
        visibleFrames().contains { $0.insetBy(dx: -2, dy: -2).contains(frame) }
    }
}

@MainActor
enum ReleaseSmokeFixtures {
    /// A project holding the Kraken2, EsViritu and TaxTriage results of `Tests/Fixtures/analyses` and a NAO-MGS result.
    static func makeClassifierResultsProject(named name: String) throws -> URL {
        let project = try LungfishProjectFixtureBuilder.makeBundleBrowserProject(named: name)
        let analyses = project.appendingPathComponent("Analyses", isDirectory: true)
        try FileManager.default.createDirectory(at: analyses, withIntermediateDirectories: true)
        let results = [("kraken2-2026-01-15T11-00-00", "kraken2"), ("esviritu-2026-01-15T10-00-00", "esviritu"),
                       ("taxtriage-2026-01-15T12-00-00", "taxtriage")]
        for (folder, tool) in results {
            let destination = analyses.appendingPathComponent(folder, isDirectory: true)
            try FileManager.default.copyItem(at: LungfishFixtureCatalog.analyses.appendingPathComponent(folder), to: destination)
            try writeAnalysisMetadata(tool: tool, in: destination)
        }
        try writeTaxTriageOrganismReport(in: analyses.appendingPathComponent("taxtriage-2026-01-15T12-00-00", isDirectory: true))
        try writeNaoMgsResult(in: analyses.appendingPathComponent("naomgs-2026-01-15T09-00-00", isDirectory: true))
        return project
    }

    /// The `report/testSample.odr.txt` that `build-db taxtriage` reads. The shared TaxTriage fixture holds only
    /// `sample_report.tsv`, which the command does not read, so the app's build on open stopped with exit 64, "No
    /// supported TaxTriage taxonomy report found", and the result showed "Build failed" with no viewer. The rows
    /// match the fixture's `sample_report.tsv`.
    static func writeTaxTriageOrganismReport(in result: URL) throws {
        let report = result.appendingPathComponent("report", isDirectory: true)
        try FileManager.default.createDirectory(at: report, withIntermediateDirectories: true)
        let rows = ["Detected Organism\tSpecimen ID\t% Reads\t# Reads Aligned\tTaxonomic ID #\tBreadth %\tTASS Score\tPasses Threshold\tTASS Threshold",
                    "SARS-CoV-2\ttestSample\t83.3\t500\t2697049\t95.0\t95\tTRUE\t75.0",
                    "Influenza A\ttestSample\t16.7\t100\t11320\t80.0\t80\tTRUE\t75.0"]
        try (rows.joined(separator: "\n") + "\n").write(to: report.appendingPathComponent("testSample.odr.txt"),
                                                       atomically: true, encoding: .utf8)
    }

    /// A NAO-MGS result holding its `manifest.json` with one cached taxon row. The app shows the cached row and the
    /// result's Inspector block from the manifest alone, then says in a sheet that `hits.sqlite` is missing. The
    /// database needs the app's own NAO-MGS code or an NCBI Taxonomy install to build, and the runner has neither.
    static func writeNaoMgsResult(in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let row: [String: Any] = ["sample": "S1", "taxId": 28875, "name": "Fixture virus alpha", "hitCount": 3,
                                  "uniqueReadCount": 3, "avgIdentity": 99.1, "avgBitScore": 226.0, "avgEditDistance": 1.0,
                                  "pcrDuplicateCount": 0, "accessionCount": 1, "topAccessions": ["KU048583.1"]]
        let manifest: [String: Any] = ["formatVersion": "1.0", "sampleName": "S1", "importDate": "2026-01-15T09:00:00Z",
                                       "sourceFilePath": "virus_hits_final.tsv.gz", "hitCount": 3, "taxonCount": 1,
                                       "topTaxon": "Fixture virus alpha", "topTaxonId": 28875,
                                       "fetchedAccessions": [String](), "cachedTaxonRows": [row]]
        try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
            .write(to: folder.appendingPathComponent("manifest.json"))
        try writeAnalysisMetadata(tool: "naomgs", in: folder)
    }

    /// Writes the `analysis-metadata.json` that files one result of `tool` under Analyses.
    static func writeAnalysisMetadata(tool: String, in folder: URL) throws {
        let metadata: [String: Any] = ["created": ISO8601DateFormatter().string(from: Date()), "isBatch": false, "tool": tool]
        try JSONSerialization.data(withJSONObject: metadata, options: [.prettyPrinted, .sortedKeys])
            .write(to: folder.appendingPathComponent("analysis-metadata.json"))
    }

    /// Closes the sheet that says the NAO-MGS result has no `hits.sqlite`, so the sidebar takes clicks again.
    static func closeMissingDatabaseSheet(in robot: ReleaseAppSmokeRobot) {
        let ok = robot.app.sheets.buttons["OK"].firstMatch
        if ok.waitForExistence(timeout: 10) { robot.clickAlertButton("OK") }
    }

    /// The accessibility label of the Kraken2 viewer's Collections toggle (`TaxonomyViewController`).
    static let kraken2CollectionsLabel = "Toggle Taxa Collections Drawer"

    /// The Kraken2 viewer, by its root's `kraken2-result-view` (`Kraken2Surface.viewIdentifier`, lane K2) or its
    /// Collections toggle. AppKit leaves a root that is a plain NSView out of the accessibility tree, identifier or
    /// not, so the toggle answers until the root is an element.
    static func kraken2Viewer(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ OR label == %@",
                                                             "kraken2-result-view", kraken2CollectionsLabel)).firstMatch
    }

    /// The Kraken2 viewer's Collections toggle. GUI run 1 found it as a CheckBox (title Collections), since the
    /// button is `.pushOnPushOff`, where the robot asked for a button.
    static func kraken2CollectionsToggle(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", kraken2CollectionsLabel)).firstMatch
    }

    /// Shows the Inspector's Summary (the `resultSummary` tab, `InspectorView.swift`) and says whether it shows.
    /// The Inspector toggle is pressed only when no Summary shows, so a visible Inspector is never hidden. One tab
    /// shows as a header and several as buttons, so the label is looked for on any element.
    static func showInspectorSummary(_ robot: ReleaseAppSmokeRobot) -> Bool {
        let summary = robot.app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Summary")).firstMatch
        if !summary.waitForExistence(timeout: 5) {
            robot.app.buttons["main-window-toggle-inspector"].firstMatch.click()
        }
        guard summary.waitForExistence(timeout: 10) else { return false }
        if summary.elementType == .button, summary.isHittable { summary.click() }
        return true
    }

    /// The classifier results project plus the multiple sequence alignment and tree bundles the candidate's own
    /// `lungfish-cli` builds (`LUNGFISH_TEST_CLI`), plus the fixtures written below, for the view switch of exit check 3.
    /// The FASTQ, MHC reference and genotype bundles and the FASTA and script files are written by hand, and
    /// `SmokeFixtureReadTests` (Tests/LungfishAppTests) writes the same bytes and reads them with the app's own loaders,
    /// so a change to one goes to the other. The RNA-seq result is written by hand too, and `RNASeqSmokeFixtureTests`
    /// (Tests/LungfishRNASeqUITests) does the same for it.
    static func makeViewSwitchProject(named name: String) throws -> URL {
        let project = try makeClassifierResultsProject(named: name)
        let trees = try LungfishProjectFixtureBuilder.makeAlignmentTreeBundleProject(named: "ViewSwitchBundles")
        defer { try? FileManager.default.removeItem(at: trees.deletingLastPathComponent()) }
        for bundle in ["MHC Alignment.lungfishmsa", "MHC Tree.lungfishtree"] {
            try FileManager.default.copyItem(at: trees.appendingPathComponent(bundle, isDirectory: true),
                                             to: project.appendingPathComponent(bundle, isDirectory: true))
        }
        try addAssemblyResult(to: project)
        try addGenotypeResult(to: project)
        try addScriptPreview(to: project)
        try addFASTACollection(to: project)
        try addFASTQBundle(to: project)
        try addMHCReferenceBundle(to: project)
        try addPDFPreview(to: project)
        try addImagePreview(to: project)
        try addRNASeqResult(to: project)
        try addCellMap(to: project)
        try LungfishProjectFixtureBuilder.addPangenome(to: project)
        return project
    }

    /// The PDF the PDF preview shows, a figure of one page as the matrix row "PDF figure" writes it. PDFKit draws it in
    /// the app, and the status bar says `figure.pdf (1 page)`.
    static let pdfFile = "figure.pdf"

    static func addPDFPreview(to project: URL) throws {
        let url = project.appendingPathComponent(pdfFile)
        var mediaBox = CGRect(x: 0, y: 0, width: 200, height: 200)
        guard let context = CGContext(url as CFURL, mediaBox: &mediaBox, nil) else {
            throw NSError(domain: "ReleaseSmokeFixtures", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "No PDF context for \(url.path)"])
        }
        context.beginPDFPage(nil)
        context.fill(CGRect(x: 40, y: 40, width: 120, height: 120))
        context.endPDFPage()
        context.closePDF()
    }

    /// The image the image preview shows, a 2 by 2 pixel PNG as the matrix row "PNG image" writes it. Quick Look draws it
    /// in the app, and the status bar says `Previewing: coverage.png`.
    static let imageFile = "coverage.png"

    static func addImagePreview(to project: URL) throws {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8,
                                            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                            bytesPerRow: 0, bitsPerPixel: 0),
              let png = bitmap.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "ReleaseSmokeFixtures", code: 2, userInfo: [NSLocalizedDescriptionKey: "No PNG for \(imageFile)"])
        }
        try png.write(to: project.appendingPathComponent(imageFile))
    }

    /// The name an MHC amplicon reference bundle shares as its folder and its manifest name, so the sidebar row reads it.
    static let mhcRow = "Smoke MHC Reference"

    /// An MHC amplicon reference bundle of two reference records and no haplotype definition. The unit matrix row "MHC
    /// amplicon reference bundle" copies the manual fixture under `docs/user-manual/fixtures`, which the smoke gate does not
    /// copy for the runner (`SMOKE_FIXTURES` in `app_smoke_gate.py`), so the files are written here. The manifest is JSON with
    /// the keys `MHCAmpliconReferenceBundleManifest` requires, in `mhc-reference.json`.
    static func addMHCReferenceBundle(to project: URL) throws {
        let bundle = project.appendingPathComponent("\(mhcRow).lungfishmhcref", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try ">Mamu-A1-001 smoke\nACGTACGTACGTACGTACGT\n>Mamu-A1-002 smoke\nACGTACGTACGAACGTACGT\n"
            .write(to: bundle.appendingPathComponent("reference.fa"), atomically: true, encoding: .utf8)
        let manifest: [String: Any] = ["schemaVersion": 1, "kind": "mhc-reference", "name": mhcRow,
                                       "referenceFastaPath": "reference.fa", "haplotypeDefinitionPaths": [String](),
                                       "metrics": ["referenceCount": 2, "haplotypeDefinitionCount": 0],
                                       "createdAt": "2026-11-04T00:00:00Z"]
        try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
            .write(to: bundle.appendingPathComponent("mhc-reference.json"))
    }

    /// The name the smoke cell map shares as its folder and its manifest name. The release gate writes it as
    /// `SMOKE_CELL_MAP_OUTPUT` in `app_smoke_gate.py`, the name the result-name check keeps for "Smoke cell map" (W10-7). The
    /// import names the manifest from the folder's stem, and the sidebar shows a bundle by that stem.
    static let cellMapRow = "Smoke_cell_map"

    /// The single-cell parent and the cell map of 12 cells, side by side as the writer leaves them, so the parent pointer
    /// holds. The release gate (`import_smoke_cell_map` in `scripts/release/app_smoke_gate.py`) replaces the committed cell
    /// map with one that the candidate's own `lungfish-cli rnaseq cell-map import` makes from the committed copy's kept
    /// table (QA OBJECT 1, reading (ii)), so a run through the gate opens what the build under test writes.
    static func addCellMap(to project: URL) throws {
        let committed = LungfishFixtureCatalog.fixturesRoot.appendingPathComponent("rnaseq/cell-map-smoke", isDirectory: true)
        for name in ["Smoke single-cell.lungfishrnaseq", "\(cellMapRow).lungfishrnaseq"] {
            try FileManager.default.copyItem(at: committed.appendingPathComponent(name, isDirectory: true),
                                             to: project.appendingPathComponent(name, isDirectory: true))
        }
    }

    /// Phase 5.5 (lane CM-SELECT-APP, walk row F3). A click on legend row 0 of the open cell map selects that label's
    /// cells, and the count under the plot (`rnaseq-cell-map-selection-count`) then names as many cells as the row's own
    /// count (`rnaseq-cell-map-legend-0-count`). The count comes from a run off the main actor, so the step waits for the
    /// words. The click lands on the row's swatch, the 12-point dot at the row's leading edge, since the row's name is a
    /// selectable text. The row's stack view carries `rnaseq-cell-map-legend-0`, but a plain view need not be an
    /// accessibility element, so when the query finds no such element the swatch is found 12 points left of the name.
    static func checkThatLegendRowZeroSelectsItsCells(in robot: ReleaseAppSmokeRobot) {
        let any = robot.app.descendants(matching: .any)
        let name = any["rnaseq-cell-map-legend-0-name"].firstMatch
        let rowCount = any["rnaseq-cell-map-legend-0-count"].firstMatch
        let shown = any["rnaseq-cell-map-selection-count"].firstMatch
        guard name.waitForExistence(timeout: 10), rowCount.exists, shown.exists else {
            robot.failShowingScreen("The cell map shows no legend row 0 or no selection count")
            return
        }
        let rowWords = (rowCount.value as? String) ?? rowCount.label
        guard let cells = Int(rowWords) else {
            XCTFail("Legend row 0 of the cell map gives its count as \"\(rowWords)\", not a number of cells")
            return
        }
        let row = any["rnaseq-cell-map-legend-0"].firstMatch
        if row.exists {
            row.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 6, dy: 0)).click()
        } else {
            name.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: -12, dy: 0)).click()
        }
        let expected = selectedCellsWords(cells)
        let counted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expected), object: shown)
        XCTAssertEqual(XCTWaiter.wait(for: [counted], timeout: 10), .completed,
                       "After a click on legend row 0 the selection count reads \"\((shown.value as? String) ?? shown.label)\", not \"\(expected)\"")
    }

    /// The count's words as `RNASeqEmbeddingSelectionWords.count` writes them: "1 cell selected", "12 cells selected",
    /// "1,204 cells selected".
    static func selectedCellsWords(_ cells: Int) -> String {
        guard cells != 1 else { return "1 cell selected" }
        let digits = String(cells.magnitude)
        var grouped = cells < 0 ? "-" : ""
        for (index, digit) in digits.enumerated() {
            if index > 0, (digits.count - index) % 3 == 0 { grouped += "," }
            grouped.append(digit)
        }
        return "\(grouped) cells selected"
    }

    /// The name an RNA-seq result shares as its folder and its manifest name, so the sidebar row reads it.
    static let rnaseqRow = "Smoke RNA-seq"

    /// A bulk RNA-seq result of two samples and two genes, laid out as `RNASeqResultWriter` publishes it
    /// (`docs/formats/rnaseq-bundle.md`): the manifest `rnaseq-result.json`, `samples.tsv`, `genes.tsv` and
    /// `counts/genes.counts.tsv`. `lungfish-cli import rnaseq` would write it from `Tests/Fixtures/rnaseq/salmon-c1`, which the
    /// smoke gate does not stage (`SMOKE_FIXTURES` in `app_smoke_gate.py`), so the files are written here. The manifest lists
    /// the sha256 of each table as the writer does. The root record the writer adds last is left out, since the viewer reads
    /// the manifest and the tables only. `RNASeqSmokeFixtureTests` writes the same bytes and reads them with the leaf's reader.
    static func addRNASeqResult(to project: URL) throws {
        let bundle = project.appendingPathComponent("\(rnaseqRow).lungfishrnaseq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle.appendingPathComponent("counts", isDirectory: true),
                                                withIntermediateDirectories: true)
        let tables = ["samples.tsv": "sample_id\tanimal\tspecies\torigin\tgroup\truns\tsource_folder\nS1\t\t\t\t\tS1\t\nS2\t\t\t\t\tS2\t\n",
                      "genes.tsv": "gene_id\tname\tbiotype\tcontig\tlength\tnot_host\tmask\tunreliable\nG1\t\t\t\t\t\t\t\nG2\t\t\t\t\t\t\t\n",
                      "counts/genes.counts.tsv": "feature_id\tS1\tS2\nG1\t10\t20\nG2\t0\t5\n"]
        var digests: [String: String] = [:]
        for (path, text) in tables {
            let data = Data(text.utf8)
            try data.write(to: bundle.appendingPathComponent(path))
            digests[path] = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        func entry(_ path: String) -> [String: Any] { ["path": path, "sha256": digests[path] ?? ""] }
        var counts = entry("counts/genes.counts.tsv")
        counts.merge(["rows": "gene", "unit": "reads", "column": "default"]) { _, new in new }
        let route: [String: Any] = ["id": "salmon-selective-alignment", "tool": "salmon", "toolVersion": "1.10.0",
                                    "settings": ["unit": "NumReads"]]
        let manifest: [String: Any] = ["schemaVersion": 1, "kind": "rnaseq-result", "modality": "bulk", "name": rnaseqRow,
                                       "createdAt": "2026-11-18T00:00:00Z",
                                       "origin": ["kind": "imported", "tool": "salmon", "toolVersion": "1.10.0"],
                                       "route": route, "referenceSet": NSNull(), "samples": entry("samples.tsv"),
                                       "genes": entry("genes.tsv"), "counts": [counts], "sourceFiles": [Any](),
                                       "notHost": [String]()]
        try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            .write(to: bundle.appendingPathComponent("rnaseq-result.json"))
    }

    /// The sidebar words of the FASTQ bundle, which its folder name carries.
    static let fastqRow = "Smoke FASTQ"

    /// A FASTQ bundle with cached statistics, so the dashboard opens with no seqkit (the unit matrix row "FASTQ bundle with
    /// cached statistics"). The reads are two records of 8 bases at quality 40. The sidecar `reads.fastq.lungfish-meta.json`
    /// (`FASTQMetadataStore.metadataURL`) holds their `FASTQDatasetStatistics` as the encoder writes them, with 12 of 16
    /// bases G or C. The length histogram has Int keys, so it is an object, and the quality histogram has UInt8 keys, so it
    /// is a list of key and count. The per-position quality list is empty, which the charts draw as no boxes.
    static func addFASTQBundle(to project: URL) throws {
        let bundle = project.appendingPathComponent("\(fastqRow).lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try "@read1\nACGTACGT\n+\nIIIIIIII\n@read2\nGGCCGGCC\n+\nIIIIIIII\n"
            .write(to: bundle.appendingPathComponent("reads.fastq"), atomically: true, encoding: .utf8)
        let statistics: [String: Any] = ["readCount": 2, "baseCount": 16, "meanReadLength": 8.0, "minReadLength": 8,
                                         "maxReadLength": 8, "medianReadLength": 8, "n50ReadLength": 8, "meanQuality": 40.0,
                                         "q20Percentage": 100.0, "q30Percentage": 100.0, "gcContent": 0.75,
                                         "readLengthHistogram": ["8": 2], "qualityScoreHistogram": [40, 16],
                                         "perPositionQuality": [Any]()]
        try JSONSerialization.data(withJSONObject: ["computedStatistics": statistics], options: [.prettyPrinted, .sortedKeys])
            .write(to: bundle.appendingPathComponent("reads.fastq.lungfish-meta.json"))
    }

    /// The sidebar words of the SPAdes result of `Tests/Fixtures/analyses`, whose folder starts `spades-`.
    static let assemblyRow = "spades"

    /// Copies the SPAdes result into Analyses as `makeAnalysesProject` does, then writes the sidecar over the copy. The
    /// committed sidecar is schema 1 and lacks the keys `AssemblyResult.load(from:)` needs, so the app logged "Failed to open
    /// spades-2026-01-15T13-00-00" and the Assembly row found no viewer. The new one is the schema 3 JSON that
    /// `AssemblyResult.save(to:)` writes, around the copy's own `contigs.fasta` (two contigs of 122 and 61 bases, 92 of 183
    /// bases G or C) with the statistics the app's calculator gives, which `SmokeFixtureReadTests` checks. The viewer reads
    /// the contigs itself, so the copy opens with no managed tool.
    static func addAssemblyResult(to project: URL) throws {
        let folder = "spades-2026-01-15T13-00-00"
        let destination = project.appendingPathComponent("Analyses/\(folder)", isDirectory: true)
        try FileManager.default.copyItem(at: LungfishFixtureCatalog.analyses.appendingPathComponent(folder), to: destination)
        try writeAnalysisMetadata(tool: "spades", in: destination)
        let statistics: [String: Any] = ["contigCount": 2, "totalLengthBP": 183, "largestContigBP": 122, "smallestContigBP": 61,
                                         "n50": 122, "l50": 1, "n90": 61, "gcFraction": 92.0 / 183.0, "meanLengthBP": 91.5]
        let sidecar: [String: Any] = ["schemaVersion": 3, "tool": "spades", "readType": "illuminaShortReads", "outcome": "completed",
                                      "contigsPath": "contigs.fasta", "logPath": "spades.log", "assemblerVersion": "3.15.5",
                                      "commandLine": "spades.py --isolate -1 HG002_R1.fastq.gz -2 HG002_R2.fastq.gz -o spades",
                                      "outputDirectory": destination.path, "statistics": statistics, "wallTimeSeconds": 123.4]
        try JSONSerialization.data(withJSONObject: sidecar, options: [.prettyPrinted, .sortedKeys])
            .write(to: destination.appendingPathComponent("assembly-result.json"))
    }

    /// The name a genotype result shares as its folder, its output name and its analysis name, so the sidebar row reads it.
    static let genotypeRow = "Smoke Genotype"

    /// A genotype result with one call, as `RoutingSafetyNetFixtures.genotypeResultBundle(withCalls: true)` writes it, with
    /// its manifest as JSON (`ONTGenotypeResultBundleManifest`, `genotype-result.json`). The native matrix reads the two CSV
    /// files and the stats, and the workbook is only named.
    static func addGenotypeResult(to project: URL) throws {
        let name = genotypeRow
        let bundle = project.appendingPathComponent("\(name).lungfishgenotype", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try Data("workbook".utf8).write(to: bundle.appendingPathComponent("\(name).xlsx"))
        let files = ["\(name).retained-demux-genotypes.csv": "sample,genotype,passed_alignments,passed_unique_reads\nDW472,01_Mafa_A1_063g,10,8\n",
                     "\(name).retained-demux-samples.csv": "sample,passed_alignments,passed_unique_reads\nDW472,10,8\n",
                     "\(name).retained-demux-stats.json": #"{"totalInputReads":10,"retainedUniqueReads":8}"#,
                     "retained-demux-genotyping-provenance.json": #"{"workflow":"safety-net"}"#]
        for (file, text) in files {
            try text.write(to: bundle.appendingPathComponent(file), atomically: true, encoding: .utf8)
        }
        let manifest: [String: Any] = ["schemaVersion": 1, "kind": "ont-barcode-genotype", "outputName": name, "analysisName": name,
                                       "primaryWorkbookPath": "\(name).xlsx",
                                       "longSummaryCSVPath": "\(name).retained-demux-genotypes.csv",
                                       "sampleSummaryCSVPath": "\(name).retained-demux-samples.csv",
                                       "statsJSONPath": "\(name).retained-demux-stats.json",
                                       "provenancePath": "retained-demux-genotyping-provenance.json"]
        try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
            .write(to: bundle.appendingPathComponent("genotype-result.json"))
    }

    /// The Nextflow script the Quick Look kind previews. macOS has no preview for it, so the viewer draws it as text
    /// itself, which is the matrix row "Nextflow script previews as text".
    static let previewFile = "main.nf"

    /// Writes the script at the project root, where the sidebar lists it as a file.
    static func addScriptPreview(to project: URL) throws {
        try "nextflow.enable.dsl = 2\n\nworkflow {\n    println 'HG002'\n}\n"
            .write(to: project.appendingPathComponent(previewFile), atomically: true, encoding: .utf8)
    }

    /// The FASTA file the FASTA collection kind shows, two records as the matrix row "FASTA file with several records"
    /// writes it. The viewer's table pane carries `fasta-collection-table-pane`.
    static let fastaFile = "clusters.fasta"

    /// The sidebar words of that file, which its row carries with or without the extension.
    static let fastaRow = "clusters"

    /// Writes the FASTA file at the project root, where the sidebar lists it as a file.
    static func addFASTACollection(to project: URL) throws {
        try ">cluster_1 first\nACGTACGTACGT\n>cluster_2 second\nGGCCGGCC\n"
            .write(to: project.appendingPathComponent(fastaFile), atomically: true, encoding: .utf8)
    }

    /// A ZIP holding one reference bundle named `name`, in a folder of its own.
    static func makeBundleArchive(named name: String) throws -> URL {
        let source = try LungfishProjectFixtureBuilder.makeBundleBrowserProject(named: "ZipSource")
        let folder = source.deletingLastPathComponent()
        let bundle = folder.appendingPathComponent("\(name).lungfishref", isDirectory: true)
        try FileManager.default.moveItem(at: source.appendingPathComponent("TestGenome.lungfishref"), to: bundle)
        try FileManager.default.removeItem(at: source)
        try run("/usr/bin/ditto", ["-c", "-k", "--keepParent", bundle.lastPathComponent, "\(name).zip"], in: folder)
        try FileManager.default.removeItem(at: bundle)
        return folder.appendingPathComponent("\(name).zip")
    }

    /// A ZIP whose only entry is a link to a file outside the archive.
    static func makeEscapingLinkArchive() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lungfish-xcui-zip-\(UUID().uuidString)", isDirectory: true)
        let inside = folder.appendingPathComponent("EscapingLink", isDirectory: true)
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: inside.appendingPathComponent("hosts").path, withDestinationPath: "/etc/hosts")
        try run("/usr/bin/zip", ["-q", "-r", "-y", "EscapingLink.zip", "EscapingLink"], in: folder)
        try FileManager.default.removeItem(at: inside)
        return folder.appendingPathComponent("EscapingLink.zip")
    }

    /// The folder of the Kraken2 result `makeKraken2ResultProject` writes, before the task renames it.
    static let kraken2Folder = "kraken2-2026-01-15T16-00-00"

    /// Copies the files of the bundle browser fixture project (its reference bundle) into `project`, all but the
    /// fixture's own `metadata.json`, so a project the app made shows rows in its sidebar.
    static func addBundleBrowserContents(to project: URL) throws {
        let fixture = try LungfishProjectFixtureBuilder.makeBundleBrowserProject(named: "WritableSource")
        defer { try? FileManager.default.removeItem(at: fixture.deletingLastPathComponent()) }
        try merge(fixture, into: project, skipping: ["metadata.json"])
    }

    /// Copies each item of `source` into `destination`, merging into a folder the app already made there.
    nonisolated static func merge(_ source: URL, into destination: URL, skipping: Set<String> = []) throws {
        for item in try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)
        where !skipping.contains(item.lastPathComponent) {
            let target = destination.appendingPathComponent(item.lastPathComponent)
            var isFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: target.path, isDirectory: &isFolder), isFolder.boolValue {
                try merge(item, into: target)
            } else {
                try FileManager.default.copyItem(at: item, to: target)
            }
        }
    }

    /// Adds the Kraken2 result of `Tests/Fixtures/kraken2-mini/SRR35517702` with its reads to `project`, its sidecar
    /// naming the result's folder by absolute path, as a real run writes it.
    static func addKraken2Result(to project: URL) throws {
        try addBundleBrowserContents(to: project)
        let result = project.appendingPathComponent("Analyses/\(kraken2Folder)", isDirectory: true)
        try FileManager.default.createDirectory(at: result.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: LungfishFixtureCatalog.kraken2Mini.appendingPathComponent("SRR35517702"), to: result)
        let sidecar = result.appendingPathComponent("classification-result.json")
        var stored = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: sidecar)) as? [String: Any])
        var config = try XCTUnwrap(stored["config"] as? [String: Any])
        config["outputDirectory"] = result.absoluteString
        stored["config"] = config
        try JSONSerialization.data(withJSONObject: stored, options: [.prettyPrinted, .sortedKeys]).write(to: sidecar)
        try writeAnalysisMetadata(tool: "kraken2", in: result)
    }

    /// The first matching sidebar row, opening Imports or Analyses when needed.
    static func sidebarRow(containing text: String, in app: XCUIApplication) -> XCUIElement {
        let outline = app.outlines["sidebar-outline"].firstMatch
        let matching = NSPredicate(format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@", text, text)
        let item = outline.staticTexts.matching(matching).firstMatch
        if !item.waitForExistence(timeout: 5) {
            let group = text == LungfishProjectFixtureBuilder.pangenomeRow
                ? outline.staticTexts.matching(NSPredicate(format: "value == %@", "Imports")).firstMatch
                : app.descendants(matching: .any)["sidebar-group-analyses"].firstMatch
            XCTAssertTrue(group.waitForExistence(timeout: 5))
            group.click()
            app.typeKey(.rightArrow, modifierFlags: [.option])
        }
        XCTAssertTrue(item.waitForExistence(timeout: 10), "The sidebar shows a row for \(text)")
        return item
    }

    /// Clicks the first sidebar row whose words contain `text`.
    static func openSidebarItem(containing text: String, in app: XCUIApplication) {
        sidebarRow(containing: text, in: app).click()
    }

    /// Renames the first sidebar row whose words contain `text` to `name` through its Rename… menu item.
    /// The context menu's item comes first, since an unscoped `menuItems` query may take a menu bar item of the
    /// same title, and the sheet's field is found by `sidebar-rename-field` (`SidebarViewController+MenuDelegate`).
    static func renameSidebarItem(containing text: String, to name: String, in robot: ReleaseAppSmokeRobot) {
        let app = robot.app
        let row = sidebarRow(containing: text, in: app)
        row.click()
        row.rightClick()
        let title = "Rename\u{2026}"
        guard let rename = robot.firstOf([app.outlines["sidebar-outline"].menuItems[title].firstMatch,
                                          app.menus.menuItems[title].firstMatch], timeout: 5, hittable: true) else {
            robot.failShowingScreen("The sidebar row's menu offers no \(title)")
            return
        }
        rename.click()
        guard let field = robot.firstOf([app.descendants(matching: .any)["sidebar-rename-field"].firstMatch,
                                         app.sheets.textFields.firstMatch, app.dialogs.textFields.firstMatch],
                                        timeout: 10) else {
            robot.failShowingScreen("The Rename sheet shows no name field")
            return
        }
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText(name)
        robot.clickAlertButton("Rename")
    }

    /// Shows `file` in a Finder window and drags it onto a point of `target` that no Finder window covers, then
    /// closes that window. GUI run 1 dragged onto the element, and XCUI fell back to a point outside the sidebar
    /// ({1749, 722} for an outline at {{327, 162}, {242, 422}}) or refused it as not hittable, so the drop point is
    /// worked out here from the frames and the drag runs between coordinates.
    ///
    /// Row XCUI-FINDER-DRAG-LEAVES-WINDOWS. The window closed only after a drag, so each failed run left one, and a
    /// Finder window low on the screen made the next one cascade over the target. The real-app smoke of the Stable
    /// 2026.11.27 package went red 15 of 17 on it. The window is found by its title, the folder of `file`, which has a
    /// fresh name in each run (`finderWindows(titled:)`). It closes on every path, in a `defer` for a return and in a teardown block of
    /// `testCase` for a failure that ends the test by an Objective-C exception, which skips the `defer`. It stays among
    /// the covers, since it lies in front of the app and a drop on a point under it lands in Finder, so a window that
    /// lies over the target is first moved beside it (`moveFinderWindow`).
    static func dragFromFinder(_ file: URL, onto target: XCUIElement, robot: ReleaseAppSmokeRobot, in testCase: XCTestCase) {
        let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
        let title = file.deletingLastPathComponent().lastPathComponent
        testCase.addTeardownBlock { MainActor.assumeIsolated { ReleaseSmokeFixtures.closeFinderWindows(titled: title) } }
        defer { closeFinderWindows(titled: title) }
        NSWorkspace.shared.activateFileViewerSelecting([file])
        let window = finderWindows(titled: title).firstMatch
        let names = [file.lastPathComponent, file.deletingPathExtension().lastPathComponent]
        let item = window.descendants(matching: .any).matching(NSPredicate(
            format: "label IN %@ OR value IN %@", names, names)).firstMatch
        guard item.waitForExistence(timeout: 15) else {
            let titles = finder.windows.allElementsBoundByIndex.map(\.title)
            robot.failShowingScreen("No Finder window titled \(title) shows \(file.lastPathComponent), and the Finder windows are titled \(titles)")
            return
        }
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        moveFinderWindow(window, clearOf: target)
        let covers = finder.windows.allElementsBoundByIndex.map(\.frame)
        guard let offset = uncoveredOffset(in: target.frame, avoiding: covers) else {
            robot.failShowingScreen("Finder windows \(covers) cover every point of the drop target \(target.frame), and this drag's own window \(title) lies at \(window.frame). Close the Finder windows over the LGE window and run the smoke again")
            return
        }
        item.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 1.0, thenDragTo: target.coordinate(withNormalizedOffset: offset),
                   withVelocity: .default, thenHoldForDuration: 0.5)
    }

    /// The Finder windows that show the folder named `title`. Finder titles a window with the folder's name, or with its
    /// whole path when its `_FXShowPosixPathInTitle` default is set, so both forms match. The folders of the drag
    /// fixtures hold a fresh UUID, so no other window matches.
    static func finderWindows(titled title: String) -> XCUIElementQuery {
        XCUIApplication(bundleIdentifier: "com.apple.finder").windows
            .matching(NSPredicate(format: "title == %@ OR title ENDSWITH %@", title, "/" + title))
    }

    /// Closes each Finder window titled `title`, which a drag of `dragFromFinder` opened, and waits for it to go, so the
    /// next window Finder opens does not cascade from it. A window that is gone already, or never opened, needs nothing.
    static func closeFinderWindows(titled title: String) {
        let windows = finderWindows(titled: title)
        for _ in 0..<5 {
            let window = windows.firstMatch
            guard window.exists else { return }
            window.buttons[XCUIIdentifierCloseWindow].firstMatch.click()
            _ = window.waitForNonExistence(timeout: 5)
        }
    }

    /// Drags the Finder window `window` by its title bar to a place beside `target` when it lies over the target. It
    /// tries the strip right of the zoom button, which a shown sidebar leaves empty, then the top middle of the toolbar,
    /// and stops at the first that moves the window. A window it cannot move stays where it was, and the check of the
    /// covers that follows names it.
    static func moveFinderWindow(_ window: XCUIElement, clearOf target: XCUIElement) {
        let frame = window.frame, goal = target.frame
        guard frame.insetBy(dx: -4, dy: -4).intersects(goal),
              let origin = clearOrigin(for: frame.size, beside: goal, within: ReleaseSmokeScreen.visibleFrames()) else { return }
        var handles = [CGVector(dx: frame.width / 2, dy: 10)]
        let zoom = window.buttons[XCUIIdentifierZoomWindow].firstMatch
        if zoom.exists {
            handles.insert(CGVector(dx: zoom.frame.maxX + 24 - frame.minX, dy: zoom.frame.midY - frame.minY), at: 0)
        }
        // The end point is measured from the target, which does not move, rather than from the window, which does.
        let anchor = target.coordinate(withNormalizedOffset: .zero)
        for handle in handles {
            window.coordinate(withNormalizedOffset: .zero).withOffset(handle)
                .press(forDuration: 0.1, thenDragTo: anchor.withOffset(CGVector(
                    dx: origin.x + handle.dx - goal.minX, dy: origin.y + handle.dy - goal.minY)))
            if window.frame.origin != frame.origin { return }
        }
    }

    /// The top left corner for a window of `size` that keeps it 20 points clear of `target` inside one of `screens`,
    /// right of the target first, then left of it, then below it, or nil when no place fits.
    nonisolated static func clearOrigin(for size: CGSize, beside target: CGRect, within screens: [CGRect]) -> CGPoint? {
        let gap: CGFloat = 20
        for screen in screens {
            let top = max(screen.minY, min(target.minY, screen.maxY - size.height))
            let left = max(screen.minX, min(target.minX, screen.maxX - size.width))
            let places = [CGPoint(x: target.maxX + gap, y: top), CGPoint(x: target.minX - gap - size.width, y: top),
                          CGPoint(x: left, y: target.maxY + gap)]
            if let place = places.first(where: { screen.contains(CGRect(origin: $0, size: size)) }) { return place }
        }
        return nil
    }

    /// The first normalized offset in `frame`, centre first, whose point lies outside every frame of `covers`.
    nonisolated static func uncoveredOffset(in frame: CGRect, avoiding covers: [CGRect]) -> CGVector? {
        let steps: [CGFloat] = [0.5, 0.3, 0.7, 0.15, 0.85, 0.05, 0.95]
        for dy in steps {
            for dx in steps {
                let point = CGPoint(x: frame.minX + dx * frame.width, y: frame.minY + dy * frame.height)
                if !covers.contains(where: { $0.insetBy(dx: -4, dy: -4).contains(point) }) { return CGVector(dx: dx, dy: dy) }
            }
        }
        return nil
    }

    /// Paths under `project` whose last component starts with `prefix`, skipping `.tmp` unless asked.
    nonisolated static func paths(in project: URL, named prefix: String, includeStaging: Bool = false) -> [URL] {
        guard let walk = FileManager.default.enumerator(at: project, includingPropertiesForKeys: nil) else { return [] }
        var found: [URL] = []
        for case let url as URL in walk {
            if url.lastPathComponent == ".tmp" && !includeStaging { walk.skipDescendants(); continue }
            if url.lastPathComponent.hasPrefix(prefix) { found.append(url) }
        }
        return found
    }

    /// Every path under `project`, relative and sorted.
    nonisolated static func listing(of project: URL) -> [String] {
        let root = project.standardizedFileURL.path
        let walk = FileManager.default.enumerator(at: project, includingPropertiesForKeys: nil)
        return (walk?.allObjects as? [URL] ?? []).map { String($0.standardizedFileURL.path.dropFirst(root.count)) }.sorted()
    }

    private static func run(_ executable: String, _ arguments: [String], in directory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "ReleaseSmokeFixtures", code: Int(process.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: "\(executable) \(arguments.joined(separator: " ")) failed"])
        }
    }
}

import Darwin

/// The real-size corpus that `scripts/golden/scale_corpus.py` builds in the golden cache (trust session lane SCALE-SMOKE).
/// `corpus.json` lists the items in the order the gate test opens them, each with the sidebar words of its row and the
/// accessibility identifier of the viewer that opening it must show.
struct ScaleCorpus {
    struct Item {
        let id: String
        let kind: String
        let row: String
        let viewer: String?
        let records: Int?
    }

    let root: URL
    let project: String
    let items: [Item]

    static let defaultPath = "/Users/Shared/lungfish-golden/cache/scale-corpus"

    /// The corpus at `LUNGFISH_SCALE_CORPUS` or in the golden cache. One that cannot be read fails the test with the
    /// command that builds it, since a smoke that skips covers nothing.
    static func locate() throws -> ScaleCorpus {
        let path = ProcessInfo.processInfo.environment["LUNGFISH_SCALE_CORPUS"] ?? defaultPath
        let root = URL(fileURLWithPath: path, isDirectory: true)
        guard let data = try? Data(contentsOf: root.appendingPathComponent("corpus.json")),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let project = json["project"] as? String, let rows = json["items"] as? [[String: Any]] else {
            throw NSError(domain: "ScaleCorpus", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "No scale corpus can be read at \(root.path). Build it with python3 scripts/golden/scale_corpus.py build, or name its folder in LUNGFISH_SCALE_CORPUS."])
        }
        let items = rows.compactMap { row -> Item? in
            guard let id = row["id"] as? String, let kind = row["kind"] as? String, let words = row["row"] as? String else { return nil }
            return Item(id: id, kind: kind, row: words, viewer: row["viewer"] as? String, records: row["records"] as? Int)
        }
        return ScaleCorpus(root: root, project: project, items: items)
    }

    /// A copy of the project in a new folder of the runner's temporary directory. APFS clones the files, so the
    /// BAM of about 1 GB costs neither time nor space, and the cache stays as it was built.
    func cloneProject(named name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lungfish-xcui-scale-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let clone = folder.appendingPathComponent("\(name).lungfish", isDirectory: true)
        try FileManager.default.copyItem(at: root.appendingPathComponent(project, isDirectory: true), to: clone)
        return clone
    }

    /// The sidebar row of `words`. Folders of the project (Imports, Reference Sequences) start closed, so the
    /// collapsed disclosure triangles are opened one at a time until the row shows. Each query and click is one ask of
    /// `watch`, so a sidebar that does not answer fails the step.
    @MainActor
    static func row(_ words: String, in app: XCUIApplication, watch: AppWatch) -> XCUIElement {
        let outline = app.outlines["sidebar-outline"].firstMatch
        let match = NSPredicate(format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@", words, words)
        let item = outline.staticTexts.matching(match).firstMatch
        var opened = 0
        while watch.failure == nil, !watch.ask("the query of the \(words) row", { item.exists }), opened < 12 {
            let closed = outline.disclosureTriangles.matching(NSPredicate(format: "value == 0")).firstMatch
            guard watch.ask("the query of a closed folder", { closed.exists }) else { break }
            watch.ask("a click on a closed folder") { closed.click() }
            opened += 1
        }
        return item
    }

    /// True once the viewer of `identifier` shows. Each ask is one `exists` query, which on a false answer takes no
    /// whole-app accessibility snapshot. A `waitForExistence` that times out does take one, and XCUI's finds with the
    /// 20,000-row table shown took 3.7 to 10.9 s, past the watch's bound for a healthy app (SCALE-SMOKE-QA should-fix 1).
    /// A pause of 0.25 s separates the asks, and the loop ends at `timeout` or at the watch's first failure.
    @MainActor
    static func waitForViewer(_ identifier: String, in app: XCUIApplication, watch: AppWatch, timeout: TimeInterval) -> Bool {
        let viewer = app.descendants(matching: .any)[identifier].firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        while watch.failure == nil, Date() < deadline {
            if watch.ask("the query of \(identifier)", { viewer.exists }) { return true }
            _ = XCTWaiter().wait(for: [XCTestExpectation(description: "poll the viewer")], timeout: 0.25)
        }
        return false
    }
}

/// Watches a running app from the sandboxed UI runner, which may make no Accessibility call of its own and may read no
/// other process's `proc_pid_rusage` (trust session lane SCALE-SMOKE, O171). Whether the app answers is timed on the
/// XCUI calls the test makes through `ask`: each needs the app's main thread, to answer a snapshot or to go idle after
/// an event, so a call past `answerLimit` and `xcuiAllowance` (XCUI's own finding, waiting and event work, under 1 s on
/// galah) means the app did not answer for 5 s. A timer reads the memory every 0.25 s as `phys_footprint` of
/// `task_info(TASK_VM_INFO)` on the app's task name port, which counts the compressed pages `ps` leaves out, and the
/// same timer ends the app by its process id while a call still waits past the limit, so a hang never waits on XCUI's
/// own timeouts. Neither read needs the app's help, so both run on old builds.
final class AppWatch: @unchecked Sendable {
    static let answerLimit: TimeInterval = 5
    static let xcuiAllowance: TimeInterval = 1
    static let footprintLimit: UInt64 = 8 << 30
    /// How long one call of the measuring test may wait before the watch ends the app.
    static let measureCeiling: TimeInterval = 240
    /// A test-only stand-in for a main thread held past the bound (O171). When the runner's environment names an item
    /// here, the gate test stops the app with SIGSTOP right after the click on that item's row, so no XCUI call is
    /// answered from then on. Only the runner does it, and no gate run sets the variable, so the packaged app never does.
    static let standInItem = ProcessInfo.processInfo.environment["LUNGFISH_SCALE_STAND_IN_HANG"]

    let pid: pid_t
    private let endsOnSilence: Bool
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?
    private var failureWords: String?
    private var peakFootprint: UInt64 = 0
    private var slowestAnswer: TimeInterval = 0
    private var slowestCall = "none"
    private var pending: (label: String, since: Date)?

    /// `endsOnSilence` false, for the measuring test, records a slow answer and ends the app only past `measureCeiling`
    /// or the memory bound.
    init(pid: pid_t, endsOnSilence: Bool = true) {
        self.pid = pid
        self.endsOnSilence = endsOnSilence
    }

    private var silenceLimit: TimeInterval { endsOnSilence ? Self.answerLimit + Self.xcuiAllowance : Self.measureCeiling }

    /// The physical footprint of `pid`, or nil when it cannot be read.
    static func footprint(of pid: pid_t) -> UInt64? {
        var name = mach_port_name_t(MACH_PORT_NULL)
        guard task_name_for_pid(mach_task_self_, pid, &name) == KERN_SUCCESS else { return nil }
        defer { mach_port_deallocate(mach_task_self_, name) }
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(name, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return status == KERN_SUCCESS ? info.phys_footprint : nil
    }

    /// Runs one XCUI call the app must answer and times it. A call inside another ask is timed as part of the outer one.
    @MainActor @discardableResult
    func ask<T>(_ label: String, _ call: () -> T) -> T {
        let began = Date()
        lock.lock()
        let outer = pending == nil
        if outer { pending = (label, began) }
        lock.unlock()
        let result = call()
        guard outer else { return result }
        let seconds = Date().timeIntervalSince(began)
        lock.lock()
        pending = nil
        if seconds > slowestAnswer { slowestAnswer = seconds; slowestCall = label }
        lock.unlock()
        if seconds > silenceLimit { endApp(silenceWords(label, seconds)) }
        return result
    }

    private func silenceWords(_ label: String, _ seconds: TimeInterval) -> String {
        String(format: "The app did not answer %@ for %.1f s, past the bound of %.0f s and XCUI's own %.0f s",
               label, seconds, silenceLimit - (endsOnSilence ? Self.xcuiAllowance : 0), endsOnSilence ? Self.xcuiAllowance : 0)
    }

    /// The stand-in of `standInItem`. True when the app stopped.
    func standIn() -> Bool { kill(pid, SIGSTOP) == 0 }

    /// The process id of the copy of the candidate that the robot launched, found as `ReleaseAppSmokeRobot.launch` finds it,
    /// since XCUIApplication has no process id on macOS.
    @MainActor
    static func processIdentifier(of robot: ReleaseAppSmokeRobot) throws -> pid_t {
        let identifier = try XCTUnwrap(Bundle(url: robot.candidateURL)?.bundleIdentifier, "The candidate has a bundle identifier")
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
            .filter { $0.bundleURL?.standardizedFileURL == robot.candidateURL }
        return try XCTUnwrap(running.first, "The candidate runs as one process").processIdentifier
    }

    func start() {
        let source = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "scale-watch"))
        source.schedule(deadline: .now(), repeating: .milliseconds(250))
        source.setEventHandler { [weak self] in self?.tick() }
        lock.lock(); timer = source; lock.unlock()
        source.resume()
    }

    func stop() {
        lock.lock(); timer?.cancel(); timer = nil; lock.unlock()
    }

    /// A footprint that cannot be read fails the test, since a bound the runner cannot read would pass every app.
    private func tick() {
        guard kill(pid, 0) == 0 else { return endApp("The app's process \(pid) ended", kills: false) }
        guard let footprint = Self.footprint(of: pid) else {
            return endApp("The runner cannot read the app's memory footprint, so the 8 GB bound cannot hold", kills: false)
        }
        lock.lock()
        peakFootprint = max(peakFootprint, footprint)
        let waiting = pending
        lock.unlock()
        if footprint > Self.footprintLimit { return endApp("The app's memory footprint passed 8 GB (\(footprint >> 20) MB)") }
        if let waiting, Date().timeIntervalSince(waiting.since) > silenceLimit {
            endApp(silenceWords(waiting.label, Date().timeIntervalSince(waiting.since)))
        }
    }

    /// Records the first failure and ends the app by its process id.
    func endApp(_ words: String, kills: Bool = true) {
        lock.lock()
        let first = failureWords == nil
        if first { failureWords = words }
        timer?.cancel()
        lock.unlock()
        guard first, kills else { return }
        if kill(pid, SIGKILL) != 0 { NSRunningApplication(processIdentifier: pid)?.forceTerminate() }
    }

    var failure: String? {
        lock.lock(); defer { lock.unlock() }
        return failureWords
    }

    /// The peak footprint in MB, the slowest answer in seconds and the call it timed, since the last lap.
    func lap() -> (megabytes: UInt64, slowest: TimeInterval, call: String) {
        lock.lock(); defer { lock.unlock() }
        let result = (peakFootprint >> 20, slowestAnswer, slowestCall)
        peakFootprint = 0
        slowestAnswer = 0
        slowestCall = "none"
        return result
    }

    /// True while the watch has found nothing. Otherwise fails the test with the watch's words.
    @MainActor
    func healthy(after step: String) -> Bool {
        guard let words = failure else { return true }
        XCTFail("\(words) after \(step). The watch ended the app by its process id \(pid).")
        return false
    }
}

extension ReleaseCandidateSmokeXCUITests {
    /// Trust session lane SCALE-SMOKE. Opens each item of the real-size corpus (`ScaleCorpus`) on the candidate in turn and
    /// fails, ending the app by its process id, when one XCUI call waits on the app past 5 s and XCUI's own 1 s, or its
    /// footprint passes 8 GB (`AppWatch`). The corpus is cloned into the runner's temporary folder as a project with no
    /// store, which opens Read Only as the other smoke projects do. W-34 froze a candidate on the 20,000-record FASTA, and
    /// the bounds are the ones a bench scientist would not wait for. `LUNGFISH_SCALE_STAND_IN_HANG` shows the bounds fire.
    @MainActor
    func testReleaseCandidateScaleCorpusOpensWithoutAHang() throws {
        let robot = try ReleaseAppSmokeRobot()
        let corpus = try ScaleCorpus.locate()
        let project = try corpus.cloneProject(named: "ReleaseScale-\(UUID().uuidString)")
        var lines: [String] = []
        defer {
            robot.app.terminate()
            try? FileManager.default.removeItem(at: project.deletingLastPathComponent())
            attachScaleLines(lines, named: "scale-steps")
        }
        try robot.launch()
        let watch = AppWatch(pid: try AppWatch.processIdentifier(of: robot))
        var stopped = false
        watch.start()
        // A stand-in app the watch did not end is still stopped, and only SIGKILL ends it.
        defer { watch.stop(); if stopped { _ = kill(watch.pid, SIGKILL) } }
        // The load at the start, so that a red can be read as a hang or as a busy Mac (SCALE-SMOKE-QA should-fix 1).
        var load = [Double](repeating: 0, count: 3)
        getloadavg(&load, 3)
        scaleLine("SCALE-APP pid=\(watch.pid) path=\(robot.candidateURL.path) load=\(load[0])", into: &lines)
        robot.openProject(project)
        guard watch.healthy(after: "opening the project") else { return }
        let title = watch.ask("the query of its first window") { robot.app.windows.firstMatch.title }
        scaleLine("SCALE-WINDOW \(title)", into: &lines)
        for item in corpus.items {
            let began = Date()
            let row = ScaleCorpus.row(item.row, in: robot.app, watch: watch)
            watch.ask("a click on the \(item.row) row") { row.click() }
            if item.id == AppWatch.standInItem {
                stopped = watch.standIn()
                scaleLine("SCALE-STAND-IN pid=\(watch.pid) stopped=\(stopped) after the click on \(item.row)", into: &lines)
            }
            let shown = item.viewer.map { ScaleCorpus.waitForViewer($0, in: robot.app, watch: watch, timeout: 120) } ?? true
            if watch.failure == nil {
                watch.ask("the query of its first window after \(item.id)") { _ = robot.app.windows.firstMatch.exists }
            }
            guard watch.healthy(after: "opening \(item.id) (\(item.kind))") else { return }
            let lap = watch.lap()
            scaleLine(String(format: "SCALE-STEP %@ kind=%@ seconds=%.1f peakFootprintMB=%llu slowestAnswerSeconds=%.2f slowestCall=%@",
                             item.id, item.kind, Date().timeIntervalSince(began), lap.megabytes, lap.slowest, lap.call), into: &lines)
            guard shown else {
                robot.failShowingScreen("The \(item.kind) item \(item.id) shows no \(item.viewer ?? "viewer") within 120 s")
                return
            }
        }
        XCTAssertNil(watch.failure)
    }

    /// Prints one measure line to the run's log and keeps it for the attachment.
    fileprivate func scaleLine(_ line: String, into lines: inout [String]) {
        print(line)
        lines.append(line)
    }

    /// Keeps the measure lines with the run.
    @MainActor
    fileprivate func attachScaleLines(_ lines: [String], named name: String) {
        let attachment = XCTAttachment(string: lines.joined(separator: "\n"))
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

extension ReleaseCandidateSmokeXCUITests {
    /// Not in the gate. Times the two large FASTA lists and the bundle of 3,000 contigs on the candidate (rows
    /// FASTA-LIST-RELEASE-UNMEASURED, FASTA-RESTORE-BUILDS-RECORDS-PER-CLICK and BUNDLE-MANY-CONTIGS-UNPROBED). A step is
    /// timed to the return of its call and to the app's next answer, which is when its main thread is free again, and the
    /// peak footprint of the step is read. The watch only records silence here, so a hold over 5 s shows as a number, and
    /// it still ends the app past 8 GB or when one call waits past 240 s.
    @MainActor
    func testScaleCorpusMeasuresLargeFASTALists() throws {
        let robot = try ReleaseAppSmokeRobot()
        let corpus = try ScaleCorpus.locate()
        let project = try corpus.cloneProject(named: "ReleaseScaleMeasure-\(UUID().uuidString)")
        var lines: [String] = []
        defer {
            robot.app.terminate()
            try? FileManager.default.removeItem(at: project.deletingLastPathComponent())
            attachScaleLines(lines, named: "scale-measures")
        }
        try robot.launch()
        let watch = AppWatch(pid: try AppWatch.processIdentifier(of: robot), endsOnSilence: false)
        watch.start()
        defer { watch.stop() }
        scaleLine("SCALE-APP pid=\(watch.pid) path=\(robot.candidateURL.path)", into: &lines)
        robot.openProject(project)
        // A step is the action's own ask, timed to its return, then one query of the window, timed to the app's answer.
        func step(_ label: String, _ action: () -> Void) {
            let began = Date()
            watch.ask(label, action)
            let returned = Date().timeIntervalSince(began)
            watch.ask("the query of its first window after \(label)") { _ = robot.app.windows.firstMatch.exists }
            let lap = watch.lap()
            scaleLine(String(format: "SCALE-MEASURE %@ returned=%.2fs answered=%.2fs peakFootprintMB=%llu slowestCall=%@",
                             label, returned, Date().timeIntervalSince(began), lap.megabytes, lap.call), into: &lines)
        }
        func open(_ item: ScaleCorpus.Item) {
            ScaleCorpus.row(item.row, in: robot.app, watch: watch).click()
            _ = item.viewer.map { robot.app.descendants(matching: .any)[$0].firstMatch.waitForExistence(timeout: 180) }
        }
        for id in ["fasta-small", "fasta-large"] {
            guard let item = corpus.items.first(where: { $0.id == id }) else { return XCTFail("The corpus has no \(id)") }
            step("\(id) open") { open(item) }
            let pane = robot.app.descendants(matching: .any)["fasta-collection-table-pane"].firstMatch
            let table = pane.tables.firstMatch
            guard table.waitForExistence(timeout: 60) else { return robot.failShowingScreen("The \(id) list shows no table") }
            step("\(id) click the first record") { table.tableRows.firstMatch.click() }
            step("\(id) select all") { robot.app.typeKey("a", modifierFlags: .command) }
            step("\(id) click among the picked records") { table.tableRows.element(boundBy: 2).click() }
            if id == "fasta-small", let records = item.records {
                // The generator names record n "contig_" and its number to six digits, and puts the 1.5 Mbp one at
                // records / 2 + 1, far below the rows the table shows, so the pane's filter brings it up.
                let name = String(format: "contig_%06d", records / 2 + 1)
                let filter = pane.searchFields.firstMatch
                step("\(id) filter to the 1.5 Mbp record") { filter.click(); filter.typeText(name) }
                step("\(id) click the 1.5 Mbp record") { table.tableRows.firstMatch.click() }
            }
            guard watch.healthy(after: id) else { return }
        }
        if let contigs = corpus.items.first(where: { $0.id == "contigs" }) {
            step("contigs open") { open(contigs) }
            let navigator = robot.app.tables.firstMatch
            if navigator.waitForExistence(timeout: 30) {
                step("contigs click a navigator row") { navigator.tableRows.element(boundBy: 2).click() }
                step("contigs click a later navigator row") { navigator.tableRows.element(boundBy: 12).click() }
            } else {
                scaleLine("SCALE-MEASURE contigs navigator shows no table, so no row was clicked", into: &lines)
            }
        }
        XCTAssertNil(watch.failure)
    }
}
