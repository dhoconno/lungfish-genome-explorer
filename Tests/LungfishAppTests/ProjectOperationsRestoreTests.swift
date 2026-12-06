// ProjectOperationsRestoreTests.swift - A project's saved Operations rows at open, merged with its unfinished runs
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Issue 37, lane H-RESTORE (plan H6 to H8, R2-b, votes V1 and V2). Each launch of the app is a new center, recorder
// and restore over the same project folders, with a store whose writes land at a flush.

import XCTest
import LungfishCore
@testable import LungfishApp
@testable import LungfishIO
@testable import LungfishKit
import LungfishKitTestSupport
import LungfishTestSupport

/// One launch of the app and the project files it acts on, shared by the restore, quit and sidebar suites.
@MainActor
enum SavedOperationsFixture {
    /// A center, recorder and restore as one launch makes them. A held begin lands only at a flush.
    static func launch(lease: OperationHistoryLeaseSwitch) -> (OperationCenter, ProjectOperationsRestore) {
        let center = OperationCenter()
        center.failureReportStore = .temporaryForTesting()
        let store = OperationHistoryStore.temporaryForTesting(lease: lease)
        let recorder = OperationHistoryRecorder(center: center, store: store, captureDelay: 3_600)
        return (center, ProjectOperationsRestore(recorder: recorder))
    }

    static func route(_ project: URL, window: UUID? = nil) -> OperationRouteContext {
        OperationRouteContext(projectURL: project, windowStateScopeID: window)
    }

    /// An analysis folder of `project` whose run record names a gone process, as a quit or a crash leaves it.
    static func makeRun(in project: URL, named name: String = "kraken2-2026-12-06T10-00-00") throws -> URL {
        let directory = try AnalysesFolder.url(for: project).appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try AnalysesFolder.writeAnalysisMetadata(.init(tool: "kraken2", isBatch: false), to: directory)
        try AnalysisRunRecord.begin(
            AnalysisRunRecord(analysisName: "Kraken2", processIdentifier: 999_999, processStartTime: 1), in: directory)
        return directory
    }

    /// A cancellable row of `project` that runs `run`, tracked as a runner tracks it, then handed to the store as the
    /// recorder's capture delay hands it.
    static func beginTrackedRow(_ center: OperationCenter, _ restore: ProjectOperationsRestore, in project: URL,
                                run: URL?) -> UUID {
        let id = center.begin(title: "Classify reads", detail: "Running", operationType: .workflow,
                              cliCommand: "lungfish-cli classify x", routeContext: route(project), onCancel: {}).rowID
        if let run { center.trackAnalysisOutput(run, for: id) }
        restore.recorder.flushSynchronously()
        return id
    }

    /// One finished row of `project`, saved by a launch of its own.
    static func saveFinishedRow(in project: URL, title: String, lease: OperationHistoryLeaseSwitch) async {
        let (center, restore) = launch(lease: lease)
        await restore.restore(projectURL: project, routeContext: route(project))
        let id = center.begin(title: title, detail: "Starting", operationType: .download,
                              cliCommand: "lungfish-cli fetch x", routeContext: route(project)).rowID
        _ = center.complete(id: id, detail: "Done")
        restore.recorder.flushSynchronously()
    }

    /// A run of `project` that a quit cancelled after its row saved the folder: the row ends cancelled with the quit
    /// mark, and the folder stays with the outcome `cancelled`.
    static func saveRunCancelledByAQuit(in project: URL, lease: OperationHistoryLeaseSwitch) async throws -> URL {
        let (center, restore) = launch(lease: lease)
        await restore.restore(projectURL: project, routeContext: route(project))
        let run = try makeRun(in: project)
        let id = beginTrackedRow(center, restore, in: project, run: run)
        center.cancelAll()
        _ = center.acknowledgeCancellation(id: id)
        restore.recorder.flushSynchronously()
        return run
    }
}

@MainActor
final class ProjectOperationsRestoreTests: XCTestCase {
    private var scratch: URL!
    private var projectA: URL!
    private var projectB: URL!
    private var lease: OperationHistoryLeaseSwitch!

    override func setUp() async throws {
        try await super.setUp()
        scratch = try TestTempDirectory.make(prefix: "ProjectOperationsRestore")
        projectA = try OperationHistoryTestFiles.makeProject("A.lungfish", in: scratch)
        projectB = try OperationHistoryTestFiles.makeProject("B.lungfish", in: scratch)
        lease = OperationHistoryLeaseSwitch()
    }

    override func tearDown() async throws {
        if let scratch { TestTempDirectory.cleanup(scratch) }
        scratch = nil
        try await super.tearDown()
    }

    private func route(_ project: URL, window: UUID? = nil) -> OperationRouteContext {
        SavedOperationsFixture.route(project, window: window)
    }

    // MARK: - Restore, adopt, then discover

    func testASavedCancelledRunWithItsFolderOnDiskGivesOneRow() async throws {
        let run = try await SavedOperationsFixture.saveRunCancelledByAQuit(in: projectA, lease: lease)
        XCTAssertEqual(AnalysisRunRecord.load(from: run)?.outcome, .cancelled, "The folder stays with its outcome")

        let (center, restore) = SavedOperationsFixture.launch(lease: lease)
        let listed = await restore.restoreThenDiscover(projectURL: projectA, routeContext: route(projectA))

        XCTAssertEqual(listed, [], "Discovery adds no row for a run a restored row stands for")
        XCTAssertEqual(center.items.count, 1, "One row for one run")
        let item = try XCTUnwrap(center.items.first)
        XCTAssertEqual(item.state, .interrupted)
        XCTAssertEqual(item.detail, PersistedOperationRecord.stoppedByQuitWords)
        XCTAssertEqual(item.interruptedRunDirectory?.standardizedFileURL.path, run.standardizedFileURL.path,
                       "The restored row takes its delete target from the run found on disk")
    }

    func testTwoWindowsOfOneProjectRestoreItsRowsOnce() async throws {
        let run = try await SavedOperationsFixture.saveRunCancelledByAQuit(in: projectA, lease: lease)
        await SavedOperationsFixture.saveFinishedRow(in: projectA, title: "Fetch SRR1", lease: lease)

        let (center, restore) = SavedOperationsFixture.launch(lease: lease)
        let first = Task { await restore.restoreThenDiscover(projectURL: projectA, routeContext: route(projectA, window: UUID())) }
        let second = Task { await restore.restoreThenDiscover(projectURL: projectA, routeContext: route(projectA, window: UUID())) }
        let listed = await first.value + second.value

        XCTAssertEqual(listed, [], "The second window's discovery waits for the first window's restore")
        XCTAssertEqual(center.items.count, 2, "Each saved row once: the finished row and the quit's row")
        XCTAssertEqual(center.items.filter { $0.interruptedRunDirectory?.standardizedFileURL.path == run.standardizedFileURL.path }.count, 1)
    }

    func testACopyOpenBesideItsOriginalListsTheRowInBothAndClearInOneLeavesTheOther() async throws {
        await SavedOperationsFixture.saveFinishedRow(in: projectA, title: "Fetch SRR1", lease: lease)
        let copy = scratch.appendingPathComponent("A copy.lungfish", isDirectory: true)
        try FileManager.default.copyItem(at: projectA, to: copy)

        let (center, restore) = SavedOperationsFixture.launch(lease: lease)
        await restore.restoreThenDiscover(projectURL: projectA, routeContext: route(projectA))
        await restore.restoreThenDiscover(projectURL: copy, routeContext: route(copy))
        XCTAssertEqual(center.items.map(\.title), ["Fetch SRR1", "Fetch SRR1"], "The row is listed in both")

        OperationsPanelScope(projectURL: copy).clearCompleted(in: center)
        restore.recorder.flushSynchronously()

        XCTAssertEqual(center.items.count, 1)
        XCTAssertEqual(center.items.first.flatMap { $0.routeContext?.projectURL }?.path, projectA.standardizedFileURL.path)
        XCTAssertEqual(OperationHistoryTestFiles.names(copy), [], "Clear in the copy forgets the copy's row")
        XCTAssertEqual(OperationHistoryTestFiles.names(projectA).filter { !$0.hasSuffix(".log.json") }.count, 1,
                       "The original keeps its row")
    }

    // MARK: - Clear Completed's scope

    func testClearCompletedInProjectAChangesNoFileOfProjectB() async throws {
        await SavedOperationsFixture.saveFinishedRow(in: projectA, title: "Fetch A", lease: lease)
        await SavedOperationsFixture.saveFinishedRow(in: projectB, title: "Fetch B", lease: lease)
        let (center, restore) = SavedOperationsFixture.launch(lease: lease)
        await restore.restoreThenDiscover(projectURL: projectA, routeContext: route(projectA))
        await restore.restoreThenDiscover(projectURL: projectB, routeContext: route(projectB))
        let before = OperationHistoryTestFiles.digest(projectB)

        OperationsPanelScope(projectURL: projectA).clearCompleted(in: center)
        restore.recorder.flushSynchronously()

        XCTAssertEqual(OperationHistoryTestFiles.digest(projectB), before, "No byte of B changes (sha256)")
        XCTAssertEqual(OperationHistoryTestFiles.names(projectA), [], "A's cleared row is forgotten")
        XCTAssertEqual(center.items.map(\.title), ["Fetch B"])
    }

    func testClearCompletedWithNoProjectClearsOnlyRowsOfNoProject() async throws {
        await SavedOperationsFixture.saveFinishedRow(in: projectA, title: "Fetch A", lease: lease)
        let (center, restore) = SavedOperationsFixture.launch(lease: lease)
        await restore.restoreThenDiscover(projectURL: projectA, routeContext: route(projectA))
        let install = center.begin(title: "Install a database", detail: "", operationType: .download, cliCommand: nil).rowID
        _ = center.complete(id: install, detail: "Done")

        XCTAssertTrue(OperationsPanelScope.allProjects.hasFinishedRow(in: center))
        OperationsPanelScope.allProjects.clearCompleted(in: center)

        XCTAssertEqual(center.items.map(\.title), ["Fetch A"], "A project's row stays, the row of no project goes")
        XCTAssertFalse(OperationsPanelScope.allProjects.hasFinishedRow(in: center), "Nothing left for it to clear")
    }

    func testAllProjectsClearAndTheUITestSeedWriteNoProjectFile() async throws {
        await SavedOperationsFixture.saveFinishedRow(in: projectA, title: "Fetch A", lease: lease)
        await SavedOperationsFixture.saveFinishedRow(in: projectB, title: "Fetch B", lease: lease)
        let (center, restore) = SavedOperationsFixture.launch(lease: lease)
        await restore.restoreThenDiscover(projectURL: projectA, routeContext: route(projectA))
        await restore.restoreThenDiscover(projectURL: projectB, routeContext: route(projectB))
        let before = [OperationHistoryTestFiles.digest(projectA), OperationHistoryTestFiles.digest(projectB)]

        OperationsPanelScope.allProjects.clearCompleted(in: center)
        center.clearCompleted() // the UI-test seed's clear (AppDelegate+MenuActions.swift)
        restore.recorder.flushSynchronously()

        XCTAssertEqual([OperationHistoryTestFiles.digest(projectA), OperationHistoryTestFiles.digest(projectB)], before)
    }

    func testClearCompletedKeepsAnInterruptedRowWhosePartialOutputIsOnDisk() async throws {
        let run = try await SavedOperationsFixture.saveRunCancelledByAQuit(in: projectA, lease: lease)
        let (center, restore) = SavedOperationsFixture.launch(lease: lease)
        await restore.restoreThenDiscover(projectURL: projectA, routeContext: route(projectA))
        let before = OperationHistoryTestFiles.digest(projectA)

        OperationsPanelScope(projectURL: projectA).clearCompleted(in: center)
        restore.recorder.flushSynchronously()
        XCTAssertEqual(center.items.count, 1, "The row stays while its partial output is on disk (vote V1)")
        XCTAssertEqual(OperationHistoryTestFiles.digest(projectA), before)

        try FileManager.default.removeItem(at: run)
        OperationsPanelScope(projectURL: projectA).clearCompleted(in: center)
        restore.recorder.flushSynchronously()
        XCTAssertEqual(center.items.count, 0, "Once the folder is gone it clears")
        XCTAssertEqual(OperationHistoryTestFiles.names(projectA), [], "and stays gone")
    }

    // MARK: - Waiting BLAST rows, close and crash

    func testASavedWaitingBlastRowAndTheMonitorGiveOneWaitingRow() async throws {
        do {
            let (center, restore) = SavedOperationsFixture.launch(lease: lease)
            await restore.restore(projectURL: projectA, routeContext: route(projectA))
            let id = center.begin(title: "BLAST: contig_1", detail: "Sent", operationType: .blastVerification,
                                  cliCommand: "lungfish-cli blast resume", routeContext: route(projectA)).rowID
            _ = center.park(id: id, detail: "Waiting for NCBI")
            restore.recorder.flushSynchronously()
            XCTAssertEqual(OperationHistoryTestFiles.names(projectA).count, 1, "The waiting row is saved")
        }
        let (center, restore) = SavedOperationsFixture.launch(lease: lease)
        await restore.restoreThenDiscover(projectURL: projectA, routeContext: route(projectA))
        XCTAssertEqual(center.items.count, 0, "A waiting record is not restored as Interrupted")
        // The BLAST monitor makes the row again (BlastInFlightMonitor.swift:302-318).
        let again = center.begin(title: "BLAST: contig_1", detail: "Sent", operationType: .blastVerification,
                                 cliCommand: "lungfish-cli blast resume", routeContext: route(projectA)).rowID
        _ = center.park(id: again, detail: "Waiting for NCBI")
        XCTAssertEqual(center.items.map(\.state), [.waiting], "One waiting row")
    }

    func testAProjectCloseWithARunningRowLoadsStoppedWhenTheProjectClosed() async throws {
        let closedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let run = try SavedOperationsFixture.makeRun(in: projectA)
        do {
            let (center, restore) = SavedOperationsFixture.launch(lease: lease)
            await restore.restore(projectURL: projectA, routeContext: route(projectA))
            let id = SavedOperationsFixture.beginTrackedRow(center, restore, in: projectA, run: run)
            center.cancel(id: id) // Cancel Operations and Close
            restore.flushBeforeClose(projectRoot: projectA, at: closedAt)
            lease.isHeld = false // the close releases the lease
            restore.unloadAfterClose(projectRoot: projectA)
            let saved = OperationHistoryTestFiles.digest(projectA)

            _ = center.acknowledgeCancellation(id: id) // the end arrives after the close
            await restore.lateUnload?.value
            restore.recorder.flushSynchronously()
            XCTAssertFalse(center.items.contains { $0.id == id }, "The row leaves memory with its project")
            XCTAssertEqual(OperationHistoryTestFiles.digest(projectA).filter { $0.key.hasPrefix(".lungfish") },
                           saved.filter { $0.key.hasPrefix(".lungfish") }, "The late end writes nothing")
        }
        lease.isHeld = true
        let (center, restore) = SavedOperationsFixture.launch(lease: lease)
        await restore.restoreThenDiscover(projectURL: projectA, routeContext: route(projectA))
        XCTAssertEqual(center.items.count, 1)
        let item = try XCTUnwrap(center.items.first)
        XCTAssertEqual(item.state, .interrupted)
        XCTAssertEqual(item.detail, PersistedOperationRecord.stoppedByProjectCloseWords)
        XCTAssertEqual(item.finishedAt, closedAt, "The close time is the finish time")
        XCTAssertEqual(item.interruptedRunDirectory?.standardizedFileURL.path, run.standardizedFileURL.path)
    }

    func testACrashedRowThatTrackedItsFolderLateGivesOneRow() async throws {
        do {
            let (center, restore) = SavedOperationsFixture.launch(lease: lease)
            await restore.restore(projectURL: projectA, routeContext: route(projectA))
            let id = SavedOperationsFixture.beginTrackedRow(center, restore, in: projectA, run: nil)
            // The run makes and tracks its folder after the begin was saved, then Lungfish is killed.
            center.trackAnalysisOutput(try SavedOperationsFixture.makeRun(in: projectA), for: id)
        }
        let run = try XCTUnwrap(AnalysesFolder.incompleteAnalysisRuns(in: projectA).first?.directory)
        let (center, restore) = SavedOperationsFixture.launch(lease: lease)
        let listed = await restore.restoreThenDiscover(projectURL: projectA, routeContext: route(projectA))

        XCTAssertEqual(listed, [], "No second row from discovery (walk row W4)")
        XCTAssertEqual(center.items.map(\.detail), [PersistedOperationRecord.stoppedByCrashWords])
        XCTAssertEqual(center.items.first?.interruptedRunDirectory?.standardizedFileURL.path, run.standardizedFileURL.path,
                       "The crash row takes the run by its start time, so Remove Partial Output acts on it")
    }

    func testAFailedOrCancelledRunWhoseFolderRemainsShowsOnceAfterARelaunch() async throws {
        let run = try SavedOperationsFixture.makeRun(in: projectA)
        do {
            let (center, restore) = SavedOperationsFixture.launch(lease: lease)
            await restore.restore(projectURL: projectA, routeContext: route(projectA))
            let id = SavedOperationsFixture.beginTrackedRow(center, restore, in: projectA, run: run)
            center.cancel(id: id) // a person's Stop, not a quit
            _ = center.acknowledgeCancellation(id: id)
            restore.recorder.flushSynchronously()
        }
        XCTAssertEqual(AnalysisRunRecord.load(from: run)?.outcome, .cancelled)
        let (center, restore) = SavedOperationsFixture.launch(lease: lease)
        let listed = await restore.restoreThenDiscover(projectURL: projectA, routeContext: route(projectA))

        XCTAssertEqual(listed, [], "No \"Cancelled run\" row beside the restored row (H-STORE F2)")
        XCTAssertEqual(center.items.map(\.state), [.cancelled], "One run gives one row")
        XCTAssertEqual(center.items.first?.interruptedRunDirectory?.standardizedFileURL.path, run.standardizedFileURL.path)
        XCTAssertTrue(InterruptedAnalysisRunDiscovery.keepsPartialOutput(try XCTUnwrap(center.items.first)),
                      "Clear Completed keeps it while its partial output is on disk (vote V1)")
    }
}
