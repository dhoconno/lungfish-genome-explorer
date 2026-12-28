// ProjectOperationsRestoreTests.swift - A project's saved Operations rows at open, merged with its unfinished runs
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Issue 37, lane H-RESTORE (plan H6 to H8, R2-b, votes V1 and V2). Each launch of the app is a new center, recorder
// and restore over the same project folders, with a store whose writes land at a flush.

import Dispatch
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
        RestoredRowFacts.shared.reset() // a restore tells the row actions which rows came back (H-ROWS W1)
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

    func testUnloadingDuringARestorePreventsLateRows() async throws {
        try await exerciseOverlappingRestore(reopen: false)
    }

    func testReopeningDuringARestoreReadsTheFinalSnapshotAndKeepsRecording() async throws {
        try await exerciseOverlappingRestore(reopen: true)
    }

    func testOldDiscoveryCannotListAnInterruptedRunForAReopenedProject() async throws {
        try await exerciseOverlappingRestore(reopen: true, discover: true)
    }

    private func exerciseOverlappingRestore(reopen: Bool, discover: Bool = false) async throws {
        let a = try XCTUnwrap(projectA)
        let b = try XCTUnwrap(projectB)
        let interrupted: URL?
        if discover { interrupted = try SavedOperationsFixture.makeRun(in: a) }
        else { interrupted = nil }
        let writerLease = try XCTUnwrap(lease)
        await SavedOperationsFixture.saveFinishedRow(in: a, title: "Earlier", lease: writerLease)
        await SavedOperationsFixture.saveFinishedRow(in: b, title: "Other", lease: writerLease)
        let untouched = OperationHistoryTestFiles.digest(b)
        let seed = OperationHistoryTestFiles.names(a)
        XCTAssertEqual(seed.count, 2)
        let firstRoute = route(a, window: UUID())
        let newRoute = route(a, window: UUID())

        // readRecords checks the lease on its serial writer after the recorder attaches A.
        // Only the first check waits. Closing must release this queue BEFORE joining it.
        let entered = OperationHistoryLeaseSwitch(held: false)
        let proceed = DispatchSemaphore(value: 0)
        let store = OperationHistoryStore(debounce: 3_600, gate: .init { _ in
            if !entered.isHeld {
                entered.isHeld = true
                if Thread.isMainThread || proceed.wait(timeout: .now() + WaitBudget.standard.seconds) != .success {
                    writerLease.isHeld = false
                }
            }
            return writerLease.isHeld
        }, operations: nil)
        let center = OperationCenter()
        center.failureReportStore = .temporaryForTesting()
        let recorder = OperationHistoryRecorder(center: center, store: store, captureDelay: 3_600)
        let restore = ProjectOperationsRestore(recorder: recorder)
        let first = Task { @MainActor in
            if discover {
                let stale = await restore.restoreThenDiscover(projectURL: a, routeContext: firstRoute)
                XCTAssertTrue(stale.isEmpty, "The retired request must not list a run")
            } else {
                await restore.restore(projectURL: a, routeContext: firstRoute)
            }
        }
        guard await waitUntil(budget: .standard, { entered.isHeld }) else {
            proceed.signal()
            first.cancel()
            return XCTFail("The first restore did not reach its disk read")
        }

        // Same main-actor turn through unload. The reader can finish on the writer, but its
        // continuation cannot publish here. Its snapshot predates the queued terminal write.
        proceed.signal()
        let pending = center.begin(title: "During", detail: "Start", operationType: .download,
                                   cliCommand: nil, routeContext: firstRoute).rowID
        XCTAssertTrue(center.complete(id: pending, detail: "Done"))
        restore.flushBeforeClose(projectRoot: a)
        XCTAssertTrue(writerLease.isHeld, "Invalid fixture if the writer timed out or ran on main")
        let atClose = seed + [PersistedOperationRecord.fileName(for: pending),
                              PersistedOperationRecord.logFileName(for: pending)]
        XCTAssertEqual(OperationHistoryTestFiles.names(a), atClose.sorted(), "The terminal write must land")
        restore.unloadAfterClose(projectRoot: a)
        XCTAssertTrue(center.items.isEmpty)

        if reopen {
            // Enter directly on this actor while the preceding restore is outstanding.
            await restore.restore(projectURL: a, routeContext: newRoute)
        }
        await first.value
        XCTAssertEqual(OperationHistoryTestFiles.digest(b), untouched)
        XCTAssertEqual(OperationHistoryTestFiles.names(a), atClose.sorted())
        guard reopen else {
            XCTAssertTrue(center.items.isEmpty, "An old read must not publish after unload")
            return
        }

        XCTAssertEqual(center.items.map(\.title).sorted(), ["During", "Earlier"])
        XCTAssertTrue(center.items.allSatisfy { $0.routeContext == newRoute && $0.state == .completed })
        if let interrupted {
            // The successor used restore alone. Only this fresh discovery may list the partial run.
            let current = await restore.restoreThenDiscover(projectURL: a, routeContext: newRoute)
            XCTAssertEqual(current.count, 1)
            let runID = try XCTUnwrap(current.first)
            let item = try XCTUnwrap(center.items.first { $0.id == runID })
            XCTAssertEqual(item.state, .interrupted)
            XCTAssertEqual(item.interruptedRunDirectory?.standardizedFileURL.path, interrupted.standardizedFileURL.path)
            let duplicate = await restore.restoreThenDiscover(projectURL: a, routeContext: newRoute)
            XCTAssertTrue(duplicate.isEmpty)
            XCTAssertEqual(center.items.filter { $0.interruptedRunDirectory != nil }.count, 1)
        }
        let after = center.begin(title: "After", detail: "Start", operationType: .download,
                                 cliCommand: nil, routeContext: newRoute).rowID
        center.log(id: after, level: .info, message: "Reopened marker")
        XCTAssertTrue(center.complete(id: after, detail: "Done"))
        recorder.flushSynchronously()
        let expected = atClose + [PersistedOperationRecord.fileName(for: after),
                                  PersistedOperationRecord.logFileName(for: after)]
        XCTAssertEqual(OperationHistoryTestFiles.names(a), expected.sorted(), "The reopened root must record")
        XCTAssertEqual(OperationHistoryTestFiles.digest(b), untouched)

        let (fresh, reader) = SavedOperationsFixture.launch(lease: writerLease)
        await reader.restore(projectURL: a, routeContext: route(a))
        XCTAssertEqual(fresh.items.map(\.title).sorted(), ["After", "During", "Earlier"])
        let restored = try XCTUnwrap(fresh.items.first { $0.title == "After" })
        XCTAssertEqual(restored.state, .completed)
        let loaded = await reader.recorder.loadSavedLog(id: restored.id)
        XCTAssertTrue(loaded)
        XCTAssertTrue(fresh.items.first { $0.id == restored.id }?.logEntries.contains {
            $0.message == "Reopened marker"
        } == true)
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

        let kept = try XCTUnwrap(center.items.first)
        XCTAssertFalse(OperationRowAction.clear.isAvailable(for: kept), "The row's Clear is hidden for it (H-ROWS, V1)")
        XCTAssertFalse(OperationsPanelScope(projectURL: projectA).hasFinishedRow(in: center),
                       "and Clear Completed, footer and menu, has nothing to clear (H-ROWS W3)")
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

    func testCancellationWhileClosedCannotReplaceTheCloseRecordOnReopen() async throws {
        try await exerciseLateCancellation(acknowledgeWhileClosed: true)
    }

    func testAcknowledgingALiveCancellationAfterReopenKeepsOneConsistentRow() async throws {
        try await exerciseLateCancellation(acknowledgeWhileClosed: false)
    }

    func testImmediateReopenAfterClosedCancellationShowsTheSavedCloseRecord() async throws {
        try await exerciseLateCancellation(acknowledgeWhileClosed: true, reopenImmediately: true)
    }

    private func exerciseLateCancellation(acknowledgeWhileClosed: Bool, reopenImmediately: Bool = false) async throws {
        let a = try XCTUnwrap(projectA)
        let scope = OperationsPanelScope(projectURL: a)
        let (center, restore) = SavedOperationsFixture.launch(lease: lease)
        center.cancelGracePeriod = 3_600
        await restore.restore(projectURL: a, routeContext: route(a))
        let id = SavedOperationsFixture.beginTrackedRow(center, restore, in: a, run: nil)
        center.cancel(id: id)
        XCTAssertEqual(center.items.map(\.state), [.cancelling])
        let closedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let endedAt = closedAt.addingTimeInterval(1)
        restore.flushBeforeClose(projectRoot: a, at: closedAt)
        lease.isHeld = false
        restore.unloadAfterClose(projectRoot: a)

        let name = PersistedOperationRecord.fileName(for: id)
        let file = OperationHistoryTestFiles.folder(a).appendingPathComponent(name)
        let saved = try Data(contentsOf: file)
        let close = try PersistedOperationRecord.decode(saved)
        XCTAssertEqual(close.recordID, id)
        XCTAssertEqual(close.state, .cancelling)
        XCTAssertEqual(close.stopMark, .projectClose)
        XCTAssertEqual(close.finishedAt, closedAt)
        XCTAssertEqual(OperationHistoryTestFiles.names(a), [name])

        if acknowledgeWhileClosed {
            XCTAssertTrue(center.acknowledgeCancellation(id: id, finishedAt: endedAt))
            if !reopenImmediately {
                await restore.lateUnload?.value
                XCTAssertTrue(center.items.isEmpty)
            }
        }
        // Keep the same recorder. Its long debounce leaves any queued end pending across the lease change.
        lease.isHeld = true
        await restore.restore(projectURL: a, routeContext: route(a))
        XCTAssertEqual(try Data(contentsOf: file), saved)
        let reopened = scope.items(in: center.items)
        XCTAssertEqual(reopened.count, 1)
        let item = try XCTUnwrap(reopened.first)
        if acknowledgeWhileClosed {
            XCTAssertEqual(item.state, .interrupted)
            XCTAssertEqual(item.detail, PersistedOperationRecord.stoppedByProjectCloseWords)
            XCTAssertEqual(item.finishedAt, closedAt)
        } else {
            XCTAssertEqual(item.id, id)
            XCTAssertEqual(item.state, .cancelling)
            XCTAssertTrue(center.acknowledgeCancellation(id: id, finishedAt: endedAt))
        }

        restore.recorder.flushSynchronously()
        let visible = scope.items(in: center.items).map(\.state)
        XCTAssertEqual(visible, [acknowledgeWhileClosed ? .interrupted : .cancelled])
        let bytes = try Data(contentsOf: file)
        let finalRecord = try PersistedOperationRecord.decode(bytes)
        XCTAssertEqual(finalRecord.recordID, id)
        XCTAssertEqual([finalRecord.restoredStateAndDetail.state], visible, "The panel and saved row must agree")
        if acknowledgeWhileClosed {
            XCTAssertEqual(bytes, saved, "An end received while closed cannot borrow the next lease")
            XCTAssertEqual(OperationHistoryTestFiles.names(a), [name], "No late log")
        } else {
            XCTAssertEqual(finalRecord.state, .cancelled)
            XCTAssertNil(finalRecord.stopMark)
            XCTAssertEqual(finalRecord.finishedAt, endedAt)
            XCTAssertTrue(finalRecord.hasSavedLog)
            let log = PersistedOperationRecord.logFileName(for: id)
            XCTAssertEqual(OperationHistoryTestFiles.names(a), [name, log].sorted())
        }

        let (next, reader) = SavedOperationsFixture.launch(lease: OperationHistoryLeaseSwitch(held: false))
        await reader.restore(projectURL: a, routeContext: route(a))
        XCTAssertEqual(scope.items(in: next.items).map(\.state), visible, "A fresh reader must see the same state")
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

    /// R-UX-CLEAR item 4(b): a Failed or Cancelled row that holds its run folder offers no Clear and Clear Completed keeps
    /// it, so the next open shows the same row in its own state and no discovery row. Remove Partial Output then deletes the
    /// folder and the row is gone for good.
    func testAFailedOrCancelledRowWhoseFolderRemainsKeepsItsStateThroughClearAndReopen() async throws {
        let run = try SavedOperationsFixture.makeRun(in: projectA)
        do {
            let (center, restore) = SavedOperationsFixture.launch(lease: lease)
            await restore.restore(projectURL: projectA, routeContext: route(projectA))
            let id = SavedOperationsFixture.beginTrackedRow(center, restore, in: projectA, run: run)
            center.cancel(id: id) // a person's Stop, not a quit
            _ = center.acknowledgeCancellation(id: id)
            restore.recorder.flushSynchronously()
        }
        let (center, restore) = SavedOperationsFixture.launch(lease: lease)
        _ = await restore.restoreThenDiscover(projectURL: projectA, routeContext: route(projectA))
        let item = try XCTUnwrap(center.items.first)
        XCTAssertEqual(item.state, .cancelled)
        XCTAssertFalse(OperationRowAction.clear.isAvailable(for: item), "a Cancelled row that holds its folder has no Clear")
        let scope = OperationsPanelScope(projectURL: projectA)
        XCTAssertFalse(scope.hasFinishedRow(in: center), "Clear Completed has nothing to clear")
        scope.clearCompleted(in: center)
        XCTAssertEqual(center.items.map(\.state), [.cancelled], "Clear Completed keeps the row")
        restore.recorder.flushSynchronously()

        let (reopened, again) = SavedOperationsFixture.launch(lease: lease)
        let listed = await again.restoreThenDiscover(projectURL: projectA, routeContext: route(projectA))
        XCTAssertEqual(listed, [], "no discovery row beside the restored row")
        XCTAssertEqual(reopened.items.map(\.state), [.cancelled], "the row comes back in its own state")

        try InterruptedAnalysisRunDiscovery.removePartialOutput(itemID: try XCTUnwrap(reopened.items.first).id, center: reopened)
        XCTAssertFalse(FileManager.default.fileExists(atPath: run.path), "Remove Partial Output deleted the folder")
        XCTAssertEqual(reopened.items.count, 0, "and cleared the row")
        again.recorder.flushSynchronously()
        XCTAssertEqual(OperationHistoryTestFiles.names(projectA), [], "nothing is saved for it")
        let (last, final) = SavedOperationsFixture.launch(lease: lease)
        _ = await final.restoreThenDiscover(projectURL: projectA, routeContext: route(projectA))
        XCTAssertEqual(last.items.count, 0, "gone at the next launch")
    }

    /// R-UX-CLEAR item 6 on a restored row: the folder is deleted in the Finder, then Remove Partial Output runs. The row
    /// clears with no alert, its saved record goes, and the next open lists nothing (H-WORDS review SF3).
    func testRemovePartialOutputOnARestoredRowWhoseFolderWasDeletedInTheFinderForgetsTheSavedRow() async throws {
        let run = try SavedOperationsFixture.makeRun(in: projectA)
        do {
            let (center, restore) = SavedOperationsFixture.launch(lease: lease)
            await restore.restore(projectURL: projectA, routeContext: route(projectA))
            let id = SavedOperationsFixture.beginTrackedRow(center, restore, in: projectA, run: run)
            center.cancel(id: id) // a person's Stop, not a quit
            _ = center.acknowledgeCancellation(id: id)
            restore.recorder.flushSynchronously()
        }
        let (center, restore) = SavedOperationsFixture.launch(lease: lease)
        _ = await restore.restoreThenDiscover(projectURL: projectA, routeContext: route(projectA))
        let item = try XCTUnwrap(center.items.first)
        XCTAssertEqual(item.interruptedRunDirectory?.standardizedFileURL.path, run.standardizedFileURL.path)
        try FileManager.default.removeItem(at: run)
        XCTAssertNoThrow(try InterruptedAnalysisRunDiscovery.removePartialOutput(itemID: item.id, center: center), "no alert")
        XCTAssertEqual(center.items.count, 0, "the row is gone")
        restore.recorder.flushSynchronously()
        XCTAssertEqual(OperationHistoryTestFiles.names(projectA), [], "nothing is saved for it")
        let (last, final) = SavedOperationsFixture.launch(lease: lease)
        _ = await final.restoreThenDiscover(projectURL: projectA, routeContext: route(projectA))
        XCTAssertEqual(last.items.count, 0, "gone at the next launch")
    }

    // MARK: - Review fixes and the wiring to H-ROWS (fix H-RESTORE-INT)

    /// A viewer's BLAST run of `project` whose search is saved in its folder, as `BlastInFlightMonitor` knows it.
    private func beginSavedSearch(_ center: OperationCenter, in project: URL) throws -> (id: UUID, folder: URL) {
        let folder = project.appendingPathComponent("contig_1 BLAST", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: folder.appendingPathComponent(BlastSearchFile.fileName))
        let id = center.begin(title: "BLAST: contig_1", detail: "Sent", operationType: .blastVerification,
                              cliCommand: "lungfish-cli blast resume", routeContext: route(project), onCancel: {}).rowID
        BlastInFlightMonitor.shared.viewerRunBegan(output: folder, row: id)
        return (id, folder)
    }

    func testASavedBlastSearchRunningAtACloseOrAQuitIsNotSavedAsStopped() async throws {
        // The close list and the quit list leave a saved search out, since it goes on at NCBI (BlastInFlightMonitor
        // closeList, quitList), and the monitor makes its row again at the next open. So must the stamp (review B1).
        var folders: [URL] = []
        defer { for folder in folders { BlastInFlightMonitor.shared.viewerRunEnded(output: folder) } }
        do {
            let (center, restore) = SavedOperationsFixture.launch(lease: lease)
            await restore.restore(projectURL: projectA, routeContext: route(projectA))
            let search = try beginSavedSearch(center, in: projectA)
            folders.append(search.folder)
            restore.recorder.flushSynchronously()
            XCTAssertEqual(OperationHistoryTestFiles.names(projectA), [PersistedOperationRecord.fileName(for: search.id)],
                           "The search's begin is saved while it runs")
            restore.flushBeforeClose(projectRoot: projectA) // the close leaves the search at work
            XCTAssertEqual(OperationHistoryTestFiles.names(projectA), [], "A close keeps no record of a search that goes on")
            lease.isHeld = false
            restore.unloadAfterClose(projectRoot: projectA)
            lease.isHeld = true
        }
        do {
            let (center, restore) = SavedOperationsFixture.launch(lease: lease)
            await restore.restore(projectURL: projectB, routeContext: route(projectB))
            let search = try beginSavedSearch(center, in: projectB)
            folders.append(search.folder)
            restore.recorder.flushSynchronously()
            center.cancelAll() // the quit's backstop cancel, which may end the row before the save
            _ = center.acknowledgeCancellation(id: search.id)
            restore.flushForQuit()
            XCTAssertEqual(OperationHistoryTestFiles.names(projectB), [], "A quit keeps no record of a search that goes on")
        }
        let (center, restore) = SavedOperationsFixture.launch(lease: lease)
        await restore.restoreThenDiscover(projectURL: projectA, routeContext: route(projectA))
        await restore.restoreThenDiscover(projectURL: projectB, routeContext: route(projectB))
        XCTAssertEqual(center.items.map(\.detail), [], "No row reads Stopped beside the row the BLAST monitor makes again")
    }

    func testTwoCrashedRowsThatCouldOwnARunLeaveItToDiscovery() async throws {
        do {
            let (center, restore) = SavedOperationsFixture.launch(lease: lease)
            await restore.restore(projectURL: projectA, routeContext: route(projectA))
            let first = SavedOperationsFixture.beginTrackedRow(center, restore, in: projectA, run: nil)
            _ = SavedOperationsFixture.beginTrackedRow(center, restore, in: projectA, run: nil)
            // Two runs began within a second. The first made and tracked its folder late, then Lungfish was killed.
            center.trackAnalysisOutput(try SavedOperationsFixture.makeRun(in: projectA), for: first)
        }
        let (center, restore) = SavedOperationsFixture.launch(lease: lease)
        let listed = await restore.restoreThenDiscover(projectURL: projectA, routeContext: route(projectA))

        XCTAssertEqual(listed.count, 1, "Either crash row could own the run, so discovery lists it as its own row (review SF1)")
        XCTAssertEqual(center.items.count, 3)
        XCTAssertEqual(center.items.filter { $0.interruptedRunDirectory != nil }.count, 1,
                       "Remove Partial Output is offered once, on the discovery row")
        XCTAssertTrue(center.items.filter { $0.detail == PersistedOperationRecord.stoppedByCrashWords }
            .allSatisfy { $0.interruptedRunDirectory == nil }, "Neither crash row takes another run's folder")
    }

    func testARestoreTellsTheRowActionsWhichRowsCameBack() async throws {
        do {
            let (center, restore) = SavedOperationsFixture.launch(lease: lease)
            await restore.restore(projectURL: projectA, routeContext: route(projectA))
            let id = center.begin(title: "Trim reads", detail: "Starting", operationType: .workflow,
                                  cliCommand: "lungfish-cli fastq trim x", routeContext: route(projectA)).rowID
            _ = center.fail(id: id, detail: "Trim failed", errorMessage: "bad quality encoding", errorDetail: "stderr")
            restore.recorder.flushSynchronously()
        }
        let (center, restore) = SavedOperationsFixture.launch(lease: lease)
        await restore.restoreThenDiscover(projectURL: projectA, routeContext: route(projectA))
        let item = try XCTUnwrap(center.items.first)

        XCTAssertTrue(RestoredRowFacts.shared.recorder === restore.recorder, "The row actions ask the recorder that restored the rows")
        XCTAssertEqual(RestoredRowFacts.shared.restoredIDs, [item.id], "and know which rows came back (H-ROWS W1)")
        XCTAssertTrue(OperationRowAction.viewLog.isAvailable(for: item), "The row's saved log can be opened before it is read")
        let report = try XCTUnwrap(item.failureReportURL)
        try? FileManager.default.removeItem(at: report) // the Logs folder keeps 50 reports, and this one was pruned
        RestoredRowFacts.shared.refresh(items: center.items) // as the panel does at a reload
        await RestoredRowFacts.shared.waitForChecks()
        XCTAssertFalse(OperationRowAction.revealFailureReport.isAvailable(for: item), "so Reveal Failure Report is not offered")
    }

    func testRemovePartialOutputOnARestoredFailedOrCancelledRowRemovesItsFolder() async throws {
        let endings: [(URL, (OperationCenter, UUID) -> Void)] = [
            (projectA, { center, id in center.cancel(id: id); _ = center.acknowledgeCancellation(id: id) }),
            (projectB, { center, id in _ = center.fail(id: id, detail: "Classify failed", errorMessage: "exit 1", errorDetail: "stderr") }),
        ]
        for (project, end) in endings {
            let run = try SavedOperationsFixture.makeRun(in: project)
            do {
                let (center, restore) = SavedOperationsFixture.launch(lease: lease)
                await restore.restore(projectURL: project, routeContext: route(project))
                end(center, SavedOperationsFixture.beginTrackedRow(center, restore, in: project, run: run))
                restore.recorder.flushSynchronously()
            }
            let (center, restore) = SavedOperationsFixture.launch(lease: lease)
            await restore.restoreThenDiscover(projectURL: project, routeContext: route(project))
            XCTAssertEqual(center.items.count, 1, "One row for one run")
            let item = try XCTUnwrap(center.items.first)
            XCTAssertTrue(OperationRowAction.removePartialOutput.isAvailable(for: item), "A restored \(item.state) row offers it (H-ROWS)")

            try InterruptedAnalysisRunDiscovery.removePartialOutput(itemID: item.id, center: center) // H-ROWS W2
            restore.recorder.flushSynchronously()
            XCTAssertFalse(FileManager.default.fileExists(atPath: run.path), "The \(item.state) row's partial output is removed")
            XCTAssertEqual(center.items.count, 0, "and its row is cleared")
            XCTAssertEqual(OperationHistoryTestFiles.names(project), [], "and forgotten")
        }
    }

    // MARK: - Nothing written (UX review SF-2)

    func testRestoreAndDiscoveryChangeNoByteOfTheProject() async throws {
        await SavedOperationsFixture.saveFinishedRow(in: projectA, title: "Fetch SRR1", lease: lease)
        _ = try await SavedOperationsFixture.saveRunCancelledByAQuit(in: projectA, lease: lease)
        let before = OperationHistoryTestFiles.digest(projectA)

        let (center, restore) = SavedOperationsFixture.launch(lease: lease)
        await restore.restoreThenDiscover(projectURL: projectA, routeContext: route(projectA))
        restore.recorder.flushSynchronously()

        XCTAssertEqual(center.items.count, 2, "Both rows came back")
        XCTAssertEqual(OperationHistoryTestFiles.digest(projectA), before, "An open changes no byte of the project")
    }

    func testAProjectWhoseLeaseIsNotHeldWritesNothingAcrossRunQuitAndClose() async throws {
        lease.isHeld = false // a read-only open, or another process holds the project
        let before = OperationHistoryTestFiles.digest(projectA)
        let (center, restore) = SavedOperationsFixture.launch(lease: lease)
        await restore.restoreThenDiscover(projectURL: projectA, routeContext: route(projectA))
        let done = center.begin(title: "Fetch SRR1", detail: "Starting", operationType: .download,
                                cliCommand: "lungfish-cli fetch x", routeContext: route(projectA)).rowID
        _ = center.complete(id: done, detail: "Done")
        OperationsPanelScope(projectURL: projectA).clearCompleted(in: center)
        _ = SavedOperationsFixture.beginTrackedRow(center, restore, in: projectA, run: nil)
        restore.flushForQuit()
        restore.flushBeforeClose(projectRoot: projectA)
        restore.unloadAfterClose(projectRoot: projectA)
        restore.recorder.flushSynchronously()

        XCTAssertEqual(OperationHistoryTestFiles.digest(projectA), before, "No byte changes and no file appears")
        XCTAssertFalse(FileManager.default.fileExists(atPath: projectA.appendingPathComponent(".lungfish").path),
                       "No .lungfish folder is made")
    }
}
