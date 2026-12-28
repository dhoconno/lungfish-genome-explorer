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

    /// Peers share one opening. Its stamp survives the read and expires at the last close, even on immediate reopen.
    private var openings: [String: (stamp: UUID, reader: Task<Void, Never>?)] = [:]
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
        guard !Task.isCancelled else { return }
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
        guard !Task.isCancelled else { return [] }
        let (root, stamp) = await attach(projectURL: projectURL, routeContext: routeContext)
        guard !Task.isCancelled, openings[root]?.stamp == stamp else { return [] }
        return await InterruptedAnalysisRunDiscovery.registerInterruptedRuns(
            in: projectURL, center: center, merge: { runs in
                // The detached scan can finish after a close and a new open of the same path.
                guard !Task.isCancelled, self.openings[root]?.stamp == stamp else { return [] }
                return self.runsLeftToList(runs, projectURL: projectURL)
            })
    }

    /// Restores the project's saved rows. A second window's open waits for a restore still reading, so its
    /// discovery never runs ahead of the rows (ARCH R6). The recorder restores a root once until it is unloaded.
    func restore(projectURL: URL, routeContext: OperationRouteContext?) async {
        guard !Task.isCancelled else { return }
        _ = await attach(projectURL: projectURL, routeContext: routeContext)
    }

    private func attach(projectURL: URL, routeContext: OperationRouteContext?) async -> (String, UUID) {
        let root = OperationHistoryStore.canonicalKey(projectURL)
        if let opening = openings[root] {
            await opening.reader?.value
            return (root, opening.stamp)
        }
        closedRoots.remove(root)
        rowsOfClosedProjects = rowsOfClosedProjects.filter { OperationHistoryStore.canonicalKey($0.value) != root }
        let stamp = UUID()
        let recorder = self.recorder
        // The root owns the reader. Cancelling one waiter must not cancel a peer's restore.
        let task = Task { @MainActor [weak self] in
            guard !Task.isCancelled, self?.openings[root]?.stamp == stamp else { return }
            let ids = await recorder.restoreSavedRows(for: projectURL, routeContext: routeContext)
            guard !Task.isCancelled, self?.openings[root]?.stamp == stamp else { return }
            // The row actions learn the recorder that holds the saved logs and which rows came back, and check
            // what each still has on disk (H-ROWS W1).
            RestoredRowFacts.shared.recorder = recorder
            RestoredRowFacts.shared.noteRestored(ids, items: recorder.center.items)
        }
        openings[root] = (stamp, task)
        await task.value
        if openings[root]?.stamp == stamp { openings[root]?.reader = nil }
        return (root, stamp)
    }

    /// The runs of `runs` that no restored row stands for. Each goes to the adopt call (H7): a restored Interrupted,
    /// Failed or Cancelled row whose saved folder matches takes it, and so does the restored crash row of a run that
    /// tracked its folder after its begin was saved (H-STORE F1, walk row W4).
    func runsLeftToList(
        _ runs: [OperationCenter.InterruptedAnalysisRun], projectURL: URL
    ) -> [OperationCenter.InterruptedAnalysisRun] {
        runs.filter { !recorder.adoptInterruptedRun($0) }
    }

    // MARK: - Quit and close

    /// The rows that are saved BLAST searches. Each goes on at NCBI after a close or a quit, so the close list and the
    /// quit list leave it out (`BlastInFlightMonitor` `closeList`, `quitList`), and the save forgets its record.
    func savedSearches() -> Set<UUID> {
        Set(center.items.map(\.id).filter { BlastInFlightMonitor.shared.isSavedSearch(row: $0) })
    }

    /// The quit's save, before any project's lease is released: each running or cancelling row takes the quit
    /// mark and `date` as its finish time, and the writer queue is joined (H8). `searches` are the saved BLAST
    /// searches named before the quit's cancel, or nil to name them now.
    func flushForQuit(at date: Date = Date(), leaving searches: Set<UUID>? = nil) {
        recorder.stampFlush(reason: .quit, at: date, leaving: searches ?? savedSearches())
        recorder.flushSynchronously()
    }

    /// A project close's save, before its lease is released (R2-b). Each running or cancelling row of the project
    /// takes "Stopped when the project closed" and `date` as its finish time. A saved BLAST search is left out.
    func flushBeforeClose(projectRoot: URL, at date: Date = Date()) {
        recorder.stampFlush(reason: .projectClose, projectRoot: projectRoot, at: date, leaving: savedSearches())
        recorder.flushSynchronously()
    }

    /// After the lease is released: the project's ended rows leave memory without being forgotten, so the next open
    /// restores them. A row still running leaves once it ends, and its end writes nothing, since the store's gate
    /// finds no lease (R2-b). This is never `clearItem` (vote V2).
    func unloadAfterClose(projectRoot: URL) {
        let root = OperationHistoryStore.canonicalKey(projectRoot)
        openings.removeValue(forKey: root)?.reader?.cancel()
        recorder.unloadSavedRows(for: projectRoot)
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
