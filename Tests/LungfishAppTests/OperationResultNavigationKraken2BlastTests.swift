// OperationResultNavigationKraken2BlastTests.swift - Results of a BLAST row saved inside a Kraken 2 result (Phase 4, ROW12)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Walk row 12 of Preview 2026.11.6. A BLAST search started from a Kraken 2 result is saved inside that result, and its
// Operations row is begun with no route context, as every BLAST row is (`beginKraken2BlastVerificationOperation`). The
// Results button then asked the sidebar for the search folder alone, which the sidebar does not list, and ended in
// "Unable to show results". The ancestor tests of OPS-RESULTS-BLAST-ANCESTOR gave the walk a project themselves and stood a
// closure in for the sidebar. This test runs the chain a click runs, with no stand-in: the producer's row, the
// navigation's selection step, and the rows the sidebar scanner built from the project's files.
//
// GitHub issue 39 (lane GH39): Results of such a row also picks the searched taxon in the Kraken 2 view and opens the
// drawer on BLAST Results with that search, even when the view that began it is gone or a newer search began since.

import AppKit
import LungfishCore
import LungfishTestSupport
import XCTest
@testable import LungfishApp
@testable import LungfishIO
@testable import LungfishKit
@testable import LungfishTaxonomyUI
@testable import LungfishWorkflow

@MainActor
final class OperationResultNavigationKraken2BlastTests: XCTestCase {
    private var root: URL!
    private var kraken2: URL!
    private var controller: MainSplitViewController!
    private var window: NSWindow!
    private var rows: [UUID] = []

    /// The Kraken 2 result view may save its column layout to `UserDefaults.standard` under the result's path.
    private var hostDefaults: HostDefaultsRestorer?
    /// The drawer's open state and height go to this suite, never the standard defaults.
    private var drawerDefaults: TestDefaultsSuite?

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "results-kraken2-blast")
        hostDefaults = HostDefaultsRestorer(keysContaining: root.lastPathComponent)
        let suite = TestDefaultsSuite(prefix: "OperationResultNavigationKraken2BlastTests")
        drawerDefaults = suite
        TaxaCollectionsDrawerSeams.defaults = suite.defaults

        let project = root.appendingPathComponent("Row12.lungfish", isDirectory: true)
        let analyses = project.appendingPathComponent(AnalysesFolder.directoryName, isDirectory: true)
        try FileManager.default.createDirectory(at: analyses, withIntermediateDirectories: true)
        kraken2 = try makeKraken2Result(named: "kraken2-2026-10-21T18-05-55", in: analyses)

        let split = MainSplitViewController()
        let host = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
            styleMask: [.titled, .resizable, .closable],
            backing: .buffered,
            defer: false
        )
        host.isReleasedWhenClosed = false
        host.contentViewController = split
        host.layoutIfNeeded()
        split.view.layoutSubtreeIfNeeded()
        controller = split
        window = host
        split.sidebarController.openProject(at: project)
        // Only the test starts a rescan, so no watcher event lands at a time the test did not choose.
        split.sidebarController.detachFilesystemWatcherForTesting()
    }

    override func tearDown() async throws {
        for row in rows { OperationCenter.shared.clearItem(id: row) }
        rows = []
        controller?.sidebarController.closeProject()
        window?.contentViewController = nil
        window = nil
        controller = nil
        TaxaCollectionsDrawerSeams.defaults = .standard
        drawerDefaults = nil
        hostDefaults?.restore()
        TestTempDirectory.cleanup(root)
        try await super.tearDown()
    }

    // MARK: - ROW12

    /// A BLAST search saved inside a Kraken 2 result, its row begun with no route as the producer begins it and completed
    /// with the search folder as its output. Results selects the Kraken 2 result that holds the search, in the sidebar the
    /// scanner built, and reports that it found a row.
    func testResultsOfAKraken2BlastRowSelectsTheKraken2ResultInTheRealSidebar() async throws {
        let search = kraken2.appendingPathComponent(
            "blast-verifications/Riboviria-2026-11-11T21-02-28-34e0b879", isDirectory: true
        )
        try FileManager.default.createDirectory(at: search, withIntermediateDirectories: true)
        let record = search.appendingPathComponent(BlastSubmissionRecord.recordFileName)
        try Data("{}".utf8).write(to: record)

        // The producer begins the row with no route (ViewerViewController+Taxonomy.swift) and completes it with the
        // search folder (ViewerViewController+BlastSubmit.swift), the record's folder with its trailing slash.
        let started = ViewerViewController.beginKraken2BlastVerificationOperation(
            taxonName: "Riboviria", cliCommand: nil
        ) { _ in }
        let id = started.rowID
        rows.append(id)
        XCTAssertTrue(OperationCenter.shared.complete(
            id: id,
            detail: "0 supporting, 20 contradicting of 20 reads",
            outputURLs: [record.deletingLastPathComponent()]
        ))
        let item = try XCTUnwrap(OperationCenter.shared.items.first { $0.id == id })
        XCTAssertNil(item.routeContext, "the row is begun as the producer begins it, with no route")

        let selected = await OperationResultNavigation.selectResult(of: item, in: controller.sidebarController)
        XCTAssertTrue(selected, "Results found no row for a search saved inside a Kraken 2 result")
        XCTAssertEqual(
            controller.sidebarController.selectedItems().compactMap { $0.url?.standardizedFileURL.path },
            [kraken2.standardizedFileURL.path],
            "the Kraken 2 result that holds the search is selected"
        )
    }

    // MARK: - GH39

    /// GitHub issue 39, row GH39-RESULTS-OPENS-SEARCH. Results of a finished Kraken 2 BLAST row opens the Kraken 2 result
    /// with the searched taxon of the searched sample picked, the drawer open on BLAST Results, and this search's record
    /// in the tab. The taxon has a newer search, so the tab must show the row's own and not the newest of the taxon.
    func testResultsOfAKraken2BlastRowPicksItsTaxonAndShowsItsSearch() async throws {
        let searched = try saveSearch(in: kraken2, rid: "OLDER", taxId: 9606, age: 600)
        try saveSearch(in: kraken2, rid: "NEWER", taxId: 9606, age: 0)
        let item = try completedRow(taxonName: "Homo sapiens", record: searched)

        let selected = await OperationResultNavigation.selectResult(of: item, in: controller.sidebarController)
        XCTAssertTrue(selected, "Results found no row for a search saved inside a Kraken 2 result")
        await assertShowsSearch(searched, taxId: 9606)

        // This one-sample fixture stores 9606 as the tree root. Results can pick it even without an outline row.
        let view = try XCTUnwrap(controller.viewerController.taxonomyViewController)
        let taxon = try XCTUnwrap(view.testTableView.tree?.root)
        XCTAssertEqual(view.sampleEntries.count, 1)
        XCTAssertEqual(taxon.taxId, 9606)
        XCTAssertEqual(taxon.depth, 0)
        XCTAssertTrue(view.selectedTaxonNode === taxon)

        let bar = view.testActionBar
        guard bar.extractButton.isEnabled else { return XCTFail("Extract disabled for the picked taxon") }
        let prior = view.onExtractionRequested
        var requests: [ClassifierExtractionRequest] = []
        view.onExtractionRequested = { requests.append($0) }
        defer { view.onExtractionRequested = prior }
        let extract = try XCTUnwrap(bar.onExtractFASTQ)
        extract()

        XCTAssertEqual(requests.count, 1)
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.tool, .kraken2)
        XCTAssertEqual(request.resultPath.standardizedFileURL.path, kraken2.standardizedFileURL.path)
        XCTAssertEqual(request.selectors, [ClassifierRowSelector(sampleId: nil, taxIds: [9606])])
    }

    /// Row GH39-LANDS-AFTER-VIEW-GONE (pin). The view that began the search is gone before the run ends, since the person
    /// picked another result while NCBI worked. The drawer's callback holds the view weakly, as `beginKraken2BlastSubmit`
    /// makes it, so it shows nothing, and the row still completes with the search folder, which Results then shows.
    func testASearchWhoseViewIsGoneCompletesAndResultsShowsIt() async throws {
        let other = try makeKraken2Result(named: "kraken2-2026-10-22T09-00-00", in: kraken2.deletingLastPathComponent())
        await controller.sidebarController.reloadFromFilesystemAsync(notifyUnchangedSelectionRefresh: false)?.value
        weak let launching = try await showResult(kraken2)
        let node = try XCTUnwrap(launching.flatMap { taxonNode(9606, in: $0) })
        let started = ViewerViewController.beginKraken2BlastVerificationOperation(taxonName: node.name, cliCommand: nil) { _ in }
        rows.append(started.rowID)
        let runID = launching?.beginBlastVerification(for: node)
        launching?.currentBlastOperationID = started.rowID
        let results: (BlastVerificationResult, URL) -> Void = { [weak launching] in
            launching?.showBlastResults($0, recordURL: $1, runID: runID)
        }

        _ = try await showResult(other)
        let released = await LungfishTestSupport.waitUntil(budget: .lookup) { launching == nil }
        XCTAssertTrue(released, "the view that began the search is gone before the run ends")

        let record = try saveSearch(in: kraken2, rid: "GONE", taxId: 9606, age: 0)
        let folder = record.deletingLastPathComponent()
        XCTAssertTrue(OperationCenter.shared.complete(id: started.rowID, detail: "0 supporting", outputURLs: [folder]))
        results(try BlastSubmissionRecord.load(record).result, record)
        let item = try XCTUnwrap(OperationCenter.shared.items.first { $0.id == started.rowID })
        XCTAssertEqual(item.state, .completed)
        XCTAssertEqual(item.outputURLs.map(\.standardizedFileURL.path), [folder.standardizedFileURL.path])

        let selected = await OperationResultNavigation.selectResult(of: item, in: controller.sidebarController)
        XCTAssertTrue(selected)
        await assertShowsSearch(record, taxId: 9606)
    }

    /// Row GH39-OLDER-SEARCH-STAYS-REACHABLE (pin). Two searches on two taxa of one result, the second begun before the
    /// first completes. The pane drops the first, since its run is no longer current, and each row's Results still opens
    /// its own search.
    func testTwoSearchesOnTwoTaxaEachOpenTheirOwnFromResults() async throws {
        let virus = 2_697_049
        let result = try makeKraken2Result(
            named: "kraken2-2026-10-23T10-00-00", in: kraken2.deletingLastPathComponent(),
            taxa: [(9606, "Homo sapiens"), (virus, "Severe acute respiratory syndrome coronavirus 2")]
        )
        await controller.sidebarController.reloadFromFilesystemAsync(notifyUnchangedSelectionRefresh: false)?.value
        let view = try await showResult(result)
        let human = try XCTUnwrap(taxonNode(9606, in: view))
        let other = try XCTUnwrap(taxonNode(virus, in: view))

        let first = ViewerViewController.beginKraken2BlastVerificationOperation(taxonName: human.name, cliCommand: nil) { _ in }
        rows.append(first.rowID)
        let firstRun = view.beginBlastVerification(for: human)
        let second = ViewerViewController.beginKraken2BlastVerificationOperation(taxonName: other.name, cliCommand: nil) { _ in }
        rows.append(second.rowID)
        let secondRun = view.beginBlastVerification(for: other)

        let firstRecord = try saveSearch(in: result, rid: "FIRST", taxId: 9606, age: 60)
        XCTAssertTrue(OperationCenter.shared.complete(id: first.rowID, detail: "", outputURLs: [firstRecord.deletingLastPathComponent()]))
        view.showBlastResults(try BlastSubmissionRecord.load(firstRecord).result, recordURL: firstRecord, runID: firstRun)
        XCTAssertNil(view.testBlastResultsTab?.currentRecordURL, "the pane drops the first search, whose run is no longer current")
        let secondRecord = try saveSearch(in: result, rid: "SECOND", taxId: virus, age: 0)
        XCTAssertTrue(OperationCenter.shared.complete(id: second.rowID, detail: "", outputURLs: [secondRecord.deletingLastPathComponent()]))
        view.showBlastResults(try BlastSubmissionRecord.load(secondRecord).result, recordURL: secondRecord, runID: secondRun)

        for (id, record, taxId) in [(first.rowID, firstRecord, 9606), (second.rowID, secondRecord, virus)] {
            let item = try XCTUnwrap(OperationCenter.shared.items.first { $0.id == id })
            let selected = await OperationResultNavigation.selectResult(of: item, in: controller.sidebarController)
            XCTAssertTrue(selected)
            await assertShowsSearch(record, taxId: taxId)
        }
    }

    /// GH39 review SF1. A database-backed batch shows every sample merged, so taxid 9606 is listed once under each
    /// sample. A search saved for sample B must pick the taxon under B, label it with B and open B's folder, not A's.
    func testResultsOfABatchSearchPicksTheTaxonUnderItsOwnSample() async throws {
        let batch = try makeKraken2Batch(
            named: "kraken2-2026-10-24T11-00-00", in: kraken2.deletingLastPathComponent(), samples: ["SAMPLE-A", "SAMPLE-B"]
        )
        let record = try saveSearch(
            in: batch.appendingPathComponent("SAMPLE-B", isDirectory: true), rid: "B", taxId: 9606, age: 0, sample: "SAMPLE-B"
        )
        let item = try completedRow(taxonName: "Homo sapiens", record: record)

        let selected = await OperationResultNavigation.selectResult(of: item, in: controller.sidebarController)
        XCTAssertTrue(selected, "Results found no row for a search saved inside a Kraken 2 batch")
        await assertShowsSearch(record, taxId: 9606, sample: "SAMPLE-B")
    }

    // MARK: - BLAST-RESULTS-HANDOFF-FALSE-NO-WORDS

    /// The person unticked the record's sample in the Kraken 2 view, so the view holds no row of the searched taxon in that
    /// sample and takes the search neither before nor after the sidebar shows its pick. Results still selects the result,
    /// and the row says why no taxon is picked and what to do. At the base the row held no words.
    func testResultsOfASearchWhoseSampleIsUntickedSaysWhatToDoOnTheRow() async throws {
        let batch = try makeKraken2Batch(
            named: "kraken2-2026-10-25T12-00-00", in: kraken2.deletingLastPathComponent(), samples: ["SAMPLE-A", "SAMPLE-B"]
        )
        await controller.sidebarController.reloadFromFilesystemAsync(notifyUnchangedSelectionRefresh: false)?.value
        let view = try await showResult(batch)
        view.samplePickerState.selectedSamples = ["SAMPLE-A"]
        view.applyBatchSampleFilter()
        XCTAssertEqual(view.currentBatchSampleId, "SAMPLE-A")
        let record = try saveSearch(
            in: batch.appendingPathComponent("SAMPLE-B", isDirectory: true), rid: "UNTICKED", taxId: 9606, age: 0,
            sample: "SAMPLE-B"
        )
        let item = try completedRow(taxonName: "Homo sapiens", record: record)

        let selected = await OperationResultNavigation.selectResult(of: item, in: controller.sidebarController)
        XCTAssertTrue(selected, "Results still selects the result that holds the search")
        let visible = try XCTUnwrap(controller.viewerController.taxonomyViewController)
        XCTAssertTrue(visible === view, "Results must keep the already displayed batch when its sample is unticked")
        XCTAssertEqual(visible.samplePickerState.selectedSamples, ["SAMPLE-A"])
        XCTAssertEqual(warnings(onRow: item.id), [
            "Results could not pick taxon 9606: sample SAMPLE-B is not ticked in the Kraken 2 view. "
                + "Tick sample SAMPLE-B in the Kraken 2 view, then choose Results again.",
        ])
    }

    /// A search folder whose record does not read: Results selects the Kraken 2 result, picks no taxon, and the row names
    /// the search and the step. At the base the row held no words.
    func testResultsOfASearchWhoseRecordDoesNotReadSaysWhatToDoOnTheRow() async throws {
        let search = kraken2.appendingPathComponent("blast-verifications/search-BROKEN", isDirectory: true)
        try FileManager.default.createDirectory(at: search, withIntermediateDirectories: true)
        let record = search.appendingPathComponent(BlastSubmissionRecord.recordFileName)
        try Data("{}".utf8).write(to: record)
        let item = try completedRow(taxonName: "Homo sapiens", record: record)

        let selected = await OperationResultNavigation.selectResult(of: item, in: controller.sidebarController)
        XCTAssertTrue(selected, "Results still selects the result that holds the search")
        XCTAssertEqual(warnings(onRow: item.id), [
            "Results could not pick a taxon: the record of search search-BROKEN could not be read. "
                + "Run the BLAST search again from the Kraken 2 view.",
        ])
    }

    /// Pin: a search the Kraken 2 view takes leaves no warning on its row.
    func testResultsThatShowsItsSearchLeavesNoWarningOnTheRow() async throws {
        let record = try saveSearch(in: kraken2, rid: "SHOWN", taxId: 9606, age: 0)
        let item = try completedRow(taxonName: "Homo sapiens", record: record)

        let selected = await OperationResultNavigation.selectResult(of: item, in: controller.sidebarController)
        XCTAssertTrue(selected)
        await assertShowsSearch(record, taxId: 9606)
        XCTAssertEqual(warnings(onRow: item.id), [])
    }

    private func warnings(onRow id: UUID) -> [String] {
        OperationCenter.shared.items.first { $0.id == id }?.logEntries.filter { $0.level == .warning }.map(\.message) ?? []
    }

    // MARK: - GH39 helpers

    private let sample = "SRR12486983"

    /// Waits until the shown taxonomy view has the record's taxon of `sample` picked, its drawer open on BLAST Results
    /// and `record` in the tab, then says which part is missing.
    private func assertShowsSearch(
        _ record: URL, taxId: Int, sample expectedSample: String? = nil, file: StaticString = #filePath, line: UInt = #line
    ) async {
        let expectedSample = expectedSample ?? sample
        let expected = record.standardizedFileURL.path
        let shown = await LungfishTestSupport.waitUntil(budget: .lookup) {
            guard let view = self.controller.viewerController.taxonomyViewController,
                  let node = view.selectedTaxonNode else { return false }
            return node.taxId == taxId && view.owningSampleId(for: node) == expectedSample
                && view.isTaxaCollectionsDrawerOpen && view.taxaCollectionsDrawerView?.selectedTab == .blastResults
                && view.testBlastResultsTab?.currentRecordURL?.standardizedFileURL.path == expected
        }
        let view = controller.viewerController.taxonomyViewController
        XCTAssertTrue(shown, "Results never showed the search", file: file, line: line)
        XCTAssertNotNil(view, "the Kraken 2 result is shown", file: file, line: line)
        XCTAssertEqual(view?.selectedTaxonNode?.taxId, taxId, "the searched taxon is picked", file: file, line: line)
        XCTAssertEqual(view?.selectedTaxonNode.flatMap { view?.owningSampleId(for: $0) }, expectedSample, file: file, line: line)
        XCTAssertEqual(view?.isTaxaCollectionsDrawerOpen, true, "the drawer is open", file: file, line: line)
        XCTAssertEqual(view?.taxaCollectionsDrawerView?.selectedTab, .blastResults, file: file, line: line)
        XCTAssertEqual(view?.testBlastResultsTab?.currentRecordURL?.standardizedFileURL.path, expected,
                       "the tab shows this search's record", file: file, line: line)
    }

    /// A completed BLAST row begun as the producer begins it, with no route, and completed with the search folder.
    private func completedRow(taxonName: String, record: URL) throws -> OperationCenter.Item {
        let started = ViewerViewController.beginKraken2BlastVerificationOperation(taxonName: taxonName, cliCommand: nil) { _ in }
        rows.append(started.rowID)
        XCTAssertTrue(OperationCenter.shared.complete(
            id: started.rowID, detail: "0 supporting", outputURLs: [record.deletingLastPathComponent()]
        ))
        return try XCTUnwrap(OperationCenter.shared.items.first { $0.id == started.rowID })
    }

    /// Selects `result` in the sidebar and returns its taxonomy view once it shows.
    private func showResult(_ result: URL) async throws -> TaxonomyViewController {
        XCTAssertTrue(controller.sidebarController.selectItem(forURL: result, explicit: true))
        let shown = await LungfishTestSupport.waitUntil(budget: .lookup) {
            self.controller.viewerController.taxonomyViewController?.batchURL?.standardizedFileURL.path
                == result.standardizedFileURL.path
        }
        XCTAssertTrue(shown, "\(result.lastPathComponent) never showed")
        return try XCTUnwrap(controller.viewerController.taxonomyViewController)
    }

    private func taxonNode(_ taxId: Int, in view: TaxonomyViewController) -> TaxonNode? {
        guard let root = view.tree?.root else { return nil }
        var pending = [root]
        while let node = pending.popLast() {
            if node.taxId == taxId { return node }
            pending.append(contentsOf: node.children)
        }
        return nil
    }

    /// Saves a `blast submit` record of `taxId` in `sample` under `<result>/blast-verifications/search-<rid>/`, as the
    /// leaf writes it. `age` is how many seconds before a fixed date it completed, so a smaller age is newer.
    @discardableResult
    private func saveSearch(
        in result: URL, rid: String, taxId: Int, age: TimeInterval, sample searchSample: String? = nil
    ) throws -> URL {
        let completedAt = Date(timeIntervalSince1970: 1_800_000_000 - age)
        let verdicts = BlastVerificationResult(
            taxonName: "Example", taxId: taxId, totalReads: 0, verifiedCount: 0, ambiguousCount: 0,
            unverifiedCount: 0, errorCount: 0, readResults: [], submittedAt: completedAt.addingTimeInterval(-60),
            completedAt: completedAt, rid: rid, blastProgram: "blastn", database: "core_nt"
        )
        let record = BlastSubmissionRecord(
            savedAt: completedAt,
            query: .init(fileName: BlastSubmissionRecord.queryFileName, sha256: "0", sequenceCount: 0),
            lineage: .init(sourceResult: "@/Analyses/\(result.lastPathComponent)", sample: searchSample ?? sample, taxId: taxId, contig: nil),
            search: .init(BlastVerificationRequest(
                taxonName: "Example", taxId: taxId, sequences: [(id: "read", sequence: "ACGT")], database: "core_nt"
            )),
            result: verdicts
        )
        let folder = result.appendingPathComponent("blast-verifications/search-\(rid)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(BlastSubmissionRecord.recordFileName)
        try BlastSubmissionRecord.encoder.encode(record).write(to: url)
        return url
    }

    // MARK: - Fixtures

    /// A database-backed Kraken 2 batch of `samples`: the database, in which each sample holds a root row and taxid 9606 under it
    /// (as a report nests them, which the merged tree of a batch needs), one folder a sample with its classification sidecar,
    /// and the batch manifest that names those folders (as the BLAST callback resolves them).
    private func makeKraken2Batch(named name: String, in analyses: URL, samples: [String]) throws -> URL {
        let result = try RoutingSafetyNetFixtures.kraken2Result(
            named: name, in: analyses, samples: samples, sampleSubdirectories: true
        )
        let database = result.appendingPathComponent("kraken2.sqlite")
        try FileManager.default.removeItem(at: database)
        _ = try Kraken2Database.create(
            at: database,
            rows: samples.flatMap { name in
                [
                    Kraken2ClassificationRow(
                        sample: name, taxonName: "root", taxId: 1, rank: "R", rankDisplayName: "Root",
                        readsDirect: 0, readsClade: 200, percentage: 100.0, parentTaxId: nil, depth: 0, fractionDirect: 0.0
                    ),
                    Kraken2ClassificationRow(
                        sample: name, taxonName: "Homo sapiens", taxId: 9606, rank: "S", rankDisplayName: "Species",
                        readsDirect: 100, readsClade: 100, percentage: 50.0, parentTaxId: 1, depth: 1, fractionDirect: 1.0
                    ),
                ]
            },
            metadata: ["tool": "kraken2"]
        )
        try AnalysesFolder.writeAnalysisMetadata(
            AnalysesFolder.AnalysisMetadata(tool: "kraken2", isBatch: true, created: Date()), to: result
        )
        for name in samples {
            let sidecar = """
            {"config":{"databaseName":"Viral","databaseVersion":"2026-01","goal":"profile","confidence":0.2,\
            "minimumHitGroups":2,"threads":1,"sampleDisplayName":"\(name)"},\
            "toolVersion":"2.1.3","runtime":42,"savedAt":"2026-10-01T00:00:00Z"}
            """
            try sidecar.write(
                to: result.appendingPathComponent(name, isDirectory: true)
                    .appendingPathComponent(ClassificationResult.sidecarFilename),
                atomically: true, encoding: .utf8
            )
        }
        try MetagenomicsBatchResultStore.saveClassification(
            ClassificationBatchResultManifest(
                header: MetagenomicsBatchManifestHeader(schemaVersion: 2, createdAt: Date(), sampleCount: samples.count),
                goal: "profile", databaseName: "Viral", databaseVersion: "2026-01", summaryTSV: "summary.tsv",
                samples: samples.map {
                    MetagenomicsBatchSampleRecord(sampleId: $0, resultDirectory: $0, inputFiles: [], isPairedEnd: false)
                }
            ),
            to: result
        )
        return result
    }

    /// The routing fixture's Kraken 2 database, the analysis metadata and the classification sidecar, the files of a
    /// Kraken 2 result folder in `Analyses/`. `taxa` gives the database those taxa of the one sample, each under a root
    /// row as a report nests them, in place of the fixture's.
    private func makeKraken2Result(named name: String, in analyses: URL, taxa: [(Int, String)]? = nil) throws -> URL {
        let result = try RoutingSafetyNetFixtures.kraken2Result(named: name, in: analyses, samples: ["SRR12486983"])
        if let taxa {
            let database = result.appendingPathComponent("kraken2.sqlite")
            try FileManager.default.removeItem(at: database)
            _ = try Kraken2Database.create(
                at: database,
                rows: [Kraken2ClassificationRow(
                    sample: "SRR12486983", taxonName: "root", taxId: 1, rank: "R", rankDisplayName: "Root",
                    readsDirect: 0, readsClade: 200, percentage: 100.0, parentTaxId: nil, depth: 0, fractionDirect: 0.0
                )] + taxa.map { taxon in
                    Kraken2ClassificationRow(
                        sample: "SRR12486983", taxonName: taxon.1, taxId: taxon.0, rank: "S",
                        rankDisplayName: "Species", readsDirect: 100, readsClade: 100, percentage: 50.0,
                        parentTaxId: 1, depth: 1, fractionDirect: 1.0
                    )
                },
                metadata: ["tool": "kraken2"]
            )
        }
        try AnalysesFolder.writeAnalysisMetadata(
            AnalysesFolder.AnalysisMetadata(tool: "kraken2", isBatch: false, created: Date()),
            to: result
        )
        let sidecar = """
        {"config":{"databaseName":"Viral","databaseVersion":"2026-01","goal":"profile","confidence":0.2,\
        "minimumHitGroups":2,"threads":1,"sampleDisplayName":"SRR12486983"},\
        "toolVersion":"2.1.3","runtime":42,"savedAt":"2026-10-01T00:00:00Z"}
        """
        try sidecar.write(
            to: result.appendingPathComponent(ClassificationResult.sidecarFilename), atomically: true, encoding: .utf8
        )
        return result
    }
}
