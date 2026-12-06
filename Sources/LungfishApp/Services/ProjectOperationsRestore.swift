// ProjectOperationsRestore.swift - A project's saved Operations rows at open, merged with its unfinished runs
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Darwin
import Foundation
import LungfishCore
import LungfishKit

/// Brings a project's saved Operations rows back when it opens, then lists the runs that never finished, so a run
/// that a restored row stands for gives one row (plan H6 to H8, R2-b). It also saves the rows at a quit and at a
/// project close, and takes a closed project's rows out of memory.
///
/// The app makes one at launch (`AppDelegate+OperationsHistory.swift`). With none, a project open runs discovery
/// alone and nothing is read or written, which is what a test that opens a project gets.
@MainActor
final class ProjectOperationsRestore: NSObject {
    /// The app's, set at launch. Nil in tests unless a test sets one.
    static var shared: ProjectOperationsRestore?

    let recorder: OperationHistoryRecorder
    var center: OperationCenter { recorder.center }

    /// Restores still reading the disk, by canonical root, so a second window of the project waits for the first.
    private var restoresInFlight: [String: Task<Void, Never>] = [:]
    /// The canonical roots closed and not opened again.
    private var closedRoots: Set<String> = []
    /// Rows still running when their project closed, with the root. Each leaves memory once it ends (R2-b).
    private var rowsOfClosedProjects: [UUID: URL] = [:]
    /// The unload of a closed project's row that ended, which a test awaits.
    private(set) var lateUnload: Task<Void, Never>?

    init(recorder: OperationHistoryRecorder) {
        self.recorder = recorder
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(stateChanged(_:)), name: .operationStateChanged, object: recorder.center)
    }

    // MARK: - Open

    /// The sidebar's project open: the saved rows first, then discovery. With no restore attached, discovery alone.
    static func restoreThenDiscover(projectURL: URL, routeContext: OperationRouteContext?) async {
        guard let shared else {
            await InterruptedAnalysisRunDiscovery.registerInterruptedRuns(in: projectURL)
            return
        }
        await shared.restoreThenDiscover(projectURL: projectURL, routeContext: routeContext)
    }

    /// Awaits the restore of the project's saved rows, once a root a process, then lists its unfinished runs. Each
    /// run goes first to the adopt call (H7), so a run a restored row stands for is never listed a second time.
    /// - Returns: The ids of the rows discovery added.
    @discardableResult
    func restoreThenDiscover(projectURL: URL, routeContext: OperationRouteContext?) async -> [UUID] {
        await restore(projectURL: projectURL, routeContext: routeContext)
        return await InterruptedAnalysisRunDiscovery.registerInterruptedRuns(
            in: projectURL, center: center, merge: { runs in self.runsLeftToList(runs, projectURL: projectURL) })
    }

    /// Restores the project's saved rows. A second window's open waits for a restore still reading, so its
    /// discovery never runs ahead of the rows (ARCH R6). The recorder restores a root once until it is unloaded.
    func restore(projectURL: URL, routeContext: OperationRouteContext?) async {
        let root = OperationHistoryStore.canonicalKey(projectURL)
        closedRoots.remove(root)
        rowsOfClosedProjects = rowsOfClosedProjects.filter { OperationHistoryStore.canonicalKey($0.value) != root }
        if let running = restoresInFlight[root] {
            await running.value
            return
        }
        let recorder = self.recorder
        let task = Task { @MainActor in
            _ = await recorder.restoreSavedRows(for: projectURL, routeContext: routeContext)
        }
        restoresInFlight[root] = task
        await task.value
        restoresInFlight[root] = nil
    }

    /// The runs of `runs` that no restored row stands for. A run whose folder a restored Interrupted row saved is
    /// adopted by that row. Then a run whose producer crashed before its row saved the folder, which happens when
    /// the run tracks its folder more than about a second after it begins, is matched to a restored row that a
    /// crash left (``crashStandIns(for:projectURL:)``).
    func runsLeftToList(
        _ runs: [OperationCenter.InterruptedAnalysisRun], projectURL: URL
    ) -> [OperationCenter.InterruptedAnalysisRun] {
        let left = runs.filter { !recorder.adoptInterruptedRun($0) }
        let taken = crashStandIns(for: left, projectURL: projectURL)
        return left.filter { !taken.contains($0.directory.standardizedFileURL.path) }
    }

    /// The folders of `runs` that a restored row left by a crash stands for. Such a row reads "Stopped when Lungfish
    /// quit unexpectedly" and holds no run folder, and only a restored row is Interrupted with no folder. A run
    /// pairs with it when the run has no outcome (a crash records none), another process recorded it, and it began
    /// after the row did. Each run takes the row that began last before it, and each row stands for one run.
    func crashStandIns(for runs: [OperationCenter.InterruptedAnalysisRun], projectURL: URL) -> Set<String> {
        let root = OperationHistoryStore.canonicalKey(projectURL)
        var rows = center.items.filter { item in
            guard item.state == .interrupted, item.interruptedRunDirectory == nil,
                  item.detail == PersistedOperationRecord.stoppedByCrashWords,
                  let url = item.routeContext?.projectURL else { return false }
            return OperationHistoryStore.canonicalKey(url) == root
        }
        let ownPID = getpid()
        let orphans = runs.compactMap { run -> (path: String, startedAt: Date)? in
            guard let record = run.record, record.outcome == nil, record.processIdentifier != ownPID else { return nil }
            return (run.directory.standardizedFileURL.path, record.startedAt)
        }.sorted { $0.startedAt < $1.startedAt }
        var taken: Set<String> = []
        for orphan in orphans {
            // A row's saved start is rounded to the millisecond, so allow one second either way.
            let candidates = rows.enumerated().filter { $0.element.startedAt <= orphan.startedAt.addingTimeInterval(1) }
            guard let pick = candidates.max(by: { $0.element.startedAt < $1.element.startedAt }) else { continue }
            rows.remove(at: pick.offset)
            taken.insert(orphan.path)
        }
        return taken
    }

    // MARK: - Quit and close

    /// The quit's save, before any project's lease is released: each running or cancelling row takes the quit
    /// mark and `date` as its finish time, and the writer queue is joined (H8).
    func flushForQuit(at date: Date = Date()) {
        recorder.stampFlush(reason: .quit, at: date)
        recorder.flushSynchronously()
    }

    /// A project close's save, before its lease is released (R2-b). Each running or cancelling row of the project
    /// takes "Stopped when the project closed" and `date` as its finish time.
    func flushBeforeClose(projectRoot: URL, at date: Date = Date()) {
        recorder.stampFlush(reason: .projectClose, projectRoot: projectRoot, at: date)
        recorder.flushSynchronously()
    }

    /// After the lease is released: the project's ended rows leave memory without being forgotten, so the next open
    /// restores them. A row still running leaves once it ends, and its end writes nothing, since the store's gate
    /// finds no lease (R2-b). This is never `clearItem` (vote V2).
    func unloadAfterClose(projectRoot: URL) {
        recorder.unloadSavedRows(for: projectRoot)
        let root = OperationHistoryStore.canonicalKey(projectRoot)
        closedRoots.insert(root)
        for item in center.items where !item.state.hasEnded {
            guard let url = item.routeContext?.projectURL, OperationHistoryStore.canonicalKey(url) == root else { continue }
            rowsOfClosedProjects[item.id] = projectRoot
        }
    }

    @objc private func stateChanged(_ notification: Notification) {
        guard let id = notification.userInfo?["operationID"] as? UUID, let projectRoot = rowsOfClosedProjects[id],
              center.items.first(where: { $0.id == id })?.state.hasEnded ?? true else { return }
        rowsOfClosedProjects[id] = nil
        // After the center and every other observer have seen the end, never inside its notification. A project
        // opened again in the meantime keeps its rows.
        lateUnload = Task { @MainActor [weak self] in
            guard let self, self.closedRoots.contains(OperationHistoryStore.canonicalKey(projectRoot)) else { return }
            self.recorder.unloadSavedRows(for: projectRoot)
        }
    }
}
