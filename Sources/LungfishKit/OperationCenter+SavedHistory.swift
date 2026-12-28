// OperationCenter+SavedHistory.swift - The recorder that saves each project's Operations rows and brings them back
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore

extension Notification.Name {
    /// Posted by ``OperationCenter/clearItem(id:)`` once a person cleared a row, so a recorder forgets it. A trim, Clear
    /// Completed and a project close never post it (vote V2).
    static let operationItemCleared = Notification.Name("operationItemCleared")
}

extension OperationCenter {
    /// `clearItem`'s one removal change, which also tells a recorder that the person cleared the row (vote V2). With
    /// no recorder attached nothing hears it, so nothing is written.
    func sendClearedItemRemoval(id: UUID) {
        changes.send(.removed(ids: [id]))
        NotificationCenter.default.post(name: .operationItemCleared, object: self, userInfo: ["operationID": id])
    }
}

/// Saves the Operations rows of each open project through an ``OperationHistoryStore`` and brings them back at the
/// next open (docs/formats/operations-history.md). The app holds one, and a test makes its own. With none attached,
/// nothing is written.
///
/// It observes `.operationStateChanged` of its center. A row enters its map only when it begins running with the
/// route of a project the recorder opened, so a discovery row, a refused row and a row of no project are never
/// written (plan R2-c, H10). The map is keyed by the canonical project root and the row's live id, and gives the row's
/// record id (H6). The recorder copies a row's `Sendable` fields and hands them to the store, whose queue sanitizes
/// and writes them, so nothing is sanitized or encoded on the main actor.
@MainActor
public final class OperationHistoryRecorder: NSObject {
    /// The key of the map (H6): the canonical root, as `ProjectSessionRegistry.canonicalProjectURL` gives it, and the
    /// row's live id.
    struct RowKey: Hashable {
        let root: String
        let liveID: UUID
    }

    /// What the recorder keeps of a mapped row beside its record id.
    struct Row {
        let root: String
        /// The project root as the session opened it, which the files are written under.
        let projectRoot: URL
        /// The analysis folder the run tracks, taken while the row runs, since its end settles the tracking first.
        var trackedFolder: URL?
        /// A restored row's `@/` folder text, which a run found on disk is matched against (H7).
        var restoredFolderText: String?
        /// A restored row whose log is saved and not yet read.
        var logPending: Bool
    }

    public let center: OperationCenter
    public let store: OperationHistoryStore
    /// How long a begun row waits before its record is handed to the store, so the analysis folder its run tracks
    /// right after it begins is in the record a crash leaves.
    let captureDelay: TimeInterval
    private(set) var recordIDs: [RowKey: UUID] = [:]
    private var rows: [UUID: Row] = [:]
    /// The roots whose rows are written: opened by ``restoreSavedRows(for:routeContext:)`` and not unloaded.
    private var attachments: [String: UUID] = [:]
    private var heldBegins: Set<UUID> = []
    private var heldBeginsTask: Task<Void, Never>?

    public init(center: OperationCenter, store: OperationHistoryStore, captureDelay: TimeInterval = 1) {
        self.center = center
        self.store = store
        self.captureDelay = captureDelay
        super.init()
        let notifications = NotificationCenter.default
        notifications.addObserver(self, selector: #selector(stateChanged(_:)), name: .operationStateChanged, object: center)
        notifications.addObserver(self, selector: #selector(itemCleared(_:)), name: .operationItemCleared, object: center)
    }

    // MARK: - Open and close

    /// Brings back the saved rows of the project at `projectRoot`, once a root a process until it is unloaded, and
    /// writes the root's new rows from now on. Each row gets a fresh live id and `routeContext`, the opening session's,
    /// since the trim groups rows by it. A record whose id is already live and a waiting BLAST row, which the BLAST
    /// monitor makes again, are skipped. It reads the disk off the main actor.
    /// - Returns: The live ids of the rows it added.
    @discardableResult
    public func restoreSavedRows(for projectRoot: URL, routeContext: OperationRouteContext?) async -> [UUID] {
        let root = OperationHistoryStore.canonicalKey(projectRoot)
        guard attachments[root] == nil else { return [] }
        let stamp = UUID()
        attachments[root] = stamp
        // A reopen can beat the app's deferred unload. Retire only mapped rows that ended while detached
        // before the first suspension, so a live worker ending during the read keeps its row.
        removeEndedRows(for: root, mappedOnly: true)
        let records = await store.load(projectRoot: projectRoot)
        // An unload may have detached this read or a new opening may already own the same root.
        guard attachments[root] == stamp else { return [] }
        let live = Set(recordIDs.filter { $0.key.root == root }.values)
        let context = PortablePath.Context(projectURL: projectRoot.standardizedFileURL)
        let route = routeContext ?? OperationRouteContext(projectURL: projectRoot, windowStateScopeID: nil)
        var restored: [OperationCenter.Item] = []
        for record in records where record.state != .waiting && !live.contains(record.recordID) {
            var item = record.makeItem(projectContext: context,
                                       reportsDirectory: center.failureReportStore.reportsDirectory)
            item.routeContext = route
            recordIDs[RowKey(root: root, liveID: item.id)] = record.recordID
            rows[item.id] = Row(root: root, projectRoot: projectRoot, trackedFolder: nil,
                                restoredFolderText: record.trackedAnalysisFolder, logPending: record.hasSavedLog)
            restored.append(item)
        }
        guard !restored.isEmpty else { return [] }
        center.items = OperationCenter.trimmedItems(center.items + restored)
        center.changes.send(.reloaded)
        return restored.map(\.id)
    }

    /// Takes the ended rows of a closed project out of memory without forgetting them, and stops writing the root's
    /// new rows, so the next open brings them back. A running row keeps its mapping if the project reopens before
    /// the row ends. An end received while detached leaves the saved close record intact (R2-b).
    public func unloadSavedRows(for projectRoot: URL) {
        let root = OperationHistoryStore.canonicalKey(projectRoot)
        attachments[root] = nil
        removeEndedRows(for: root, mappedOnly: false)
    }

    private func removeEndedRows(for root: String, mappedOnly: Bool) {
        let ended = center.items.filter { item in
            guard item.state.hasEnded, let url = item.routeContext?.projectURL else { return false }
            if mappedOnly, recordIDs[RowKey(root: root, liveID: item.id)] == nil { return false }
            return OperationHistoryStore.canonicalKey(url) == root
        }.map(\.id)
        guard !ended.isEmpty else { return }
        let removed = Set(ended)
        center.items.removeAll { removed.contains($0.id) }
        for id in ended {
            rows[id] = nil
            recordIDs[RowKey(root: root, liveID: id)] = nil
        }
        center.changes.send(.removed(ids: ended))
    }

    /// Stamps each running or cancelling row of `projectRoot`, or of every project at a quit, with `date` as its
    /// finish time and `reason` as its mark, and queues its record (H8, R2-b). The caller then calls
    /// ``flushSynchronously()`` while it still holds the lease.
    ///
    /// A row of `goesOn`, such as a saved BLAST search that NCBI still holds, is not stamped. Its record and any write
    /// of it still pending are forgotten, and the recorder stops writing it, whether it still runs or a quit's cancel
    /// already ended it. Its monitor makes the row again at the next open, so no row reads "Stopped" beside it.
    public func stampFlush(reason: PersistedOperationRecord.StopMark, projectRoot: URL? = nil, at date: Date = Date(),
                           leaving goesOn: Set<UUID> = []) {
        let only = projectRoot.map(OperationHistoryStore.canonicalKey)
        var left: [RowKey] = []
        for (key, recordID) in recordIDs where only == nil || key.root == only {
            guard let row = rows[key.liveID] else { continue }
            if goesOn.contains(key.liveID) {
                heldBegins.remove(key.liveID)
                store.forget(recordIDs: [recordID], projectRoot: row.projectRoot)
                left.append(key)
                continue
            }
            guard let item = center.items.first(where: { $0.id == key.liveID }), item.state.isActive else { continue }
            heldBegins.remove(key.liveID)
            let folder = center.trackedAnalysisDirectories(for: key.liveID).first ?? row.trackedFolder
            var fields = PersistedOperationRecord.Fields(item: item, recordID: recordID, trackedAnalysisDirectory: folder)
            fields.stampStop(reason, at: date)
            store.recordBegan(fields, projectRoot: row.projectRoot)
        }
        for key in left {
            rows[key.liveID] = nil
            recordIDs[key] = nil
        }
    }

    /// Hands every held begin to the store and joins its queue. It encodes and sanitizes nothing on the main actor.
    public func flushSynchronously() {
        handOffHeldBegins()
        store.flushSynchronously()
    }

    // MARK: - Restored rows

    /// Reads a restored row's saved log, when a person opens it, and gives the row its lines and report texts.
    /// - Returns: Whether the row took a saved log.
    @discardableResult
    public func loadSavedLog(id: UUID) async -> Bool {
        guard let row = rows[id], row.logPending,
              let recordID = recordIDs[RowKey(root: row.root, liveID: id)] else { return false }
        rows[id]?.logPending = false
        guard let log = await store.loadLog(recordID: recordID, projectRoot: row.projectRoot),
              let index = center.items.firstIndex(where: { $0.id == id }) else { return false }
        log.apply(to: &center.items[index])
        center.changes.send(.updated(id: id, index: index))
        return true
    }

    /// Whether the row is a restored row whose saved log has not been read yet.
    public func hasUnreadSavedLog(id: UUID) -> Bool {
        rows[id]?.logPending ?? false
    }

    /// The adopt call of H7: when `run`'s standardized folder, written as `@/` text under a restored Interrupted,
    /// Failed or Cancelled row's root, equals that row's saved folder, the row takes the run's folder and scratch
    /// folders, which Remove Partial Output acts on (H-STORE F2). Failing that, a run whose producer crashed takes the
    /// restored crash row that saved no folder (``crashRowIndex(for:)``, F1). The caller then skips
    /// `registerInterruptedAnalysisRun`.
    /// - Returns: Whether a restored row took the run.
    @discardableResult
    public func adoptInterruptedRun(_ run: OperationCenter.InterruptedAnalysisRun) -> Bool {
        let path = run.directory.standardizedFileURL.path
        for (id, row) in rows {
            guard let saved = row.restoredFolderText, let index = adoptableIndex(of: id) else { continue }
            let context = PortablePath.Context(projectURL: row.projectRoot.standardizedFileURL)
            guard PortablePath.sanitize(path: path, context: context) == saved else { continue }
            return adopt(run, into: id, at: index)
        }
        guard let (id, index) = crashRowIndex(for: run) else { return false }
        return adopt(run, into: id, at: index)
    }

    /// The index of a restored row that may take a run: Interrupted, Failed or Cancelled, and holding none yet.
    private func adoptableIndex(of id: UUID) -> Int? {
        guard let index = center.items.firstIndex(where: { $0.id == id }),
              [.interrupted, .failed, .cancelled].contains(center.items[index].state),
              center.items[index].interruptedRunDirectory == nil else { return nil }
        return index
    }

    /// F1: a run that tracked its folder after its begin was saved, and then crashed, left a record with no folder.
    /// Such a run (no outcome, another process, in the row's project) takes the one restored row reading "Stopped when
    /// Lungfish quit unexpectedly", with no folder text, that began within 15 minutes before the run's record. When no
    /// row or more than one row could own the run, discovery lists it as its own row, so no row takes another run's
    /// folder (H-RESTORE review SF1).
    private func crashRowIndex(for run: OperationCenter.InterruptedAnalysisRun) -> (UUID, Int)? {
        guard let record = run.record, record.outcome == nil, record.processIdentifier != getpid(),
              let projectURL = run.projectURL else { return nil }
        let root = OperationHistoryStore.canonicalKey(projectURL)
        // `AnalysisRunRecord` saves whole seconds, so the run began in [record.startedAt, +1 s). Its row began before
        // that and within 15 minutes of it.
        let window = record.startedAt.addingTimeInterval(-900)..<record.startedAt.addingTimeInterval(1)
        var found: [(id: UUID, index: Int)] = []
        for (id, row) in rows where row.root == root && row.restoredFolderText == nil {
            guard let index = adoptableIndex(of: id), center.items[index].state == .interrupted,
                  center.items[index].detail == PersistedOperationRecord.stoppedByCrashWords,
                  window.contains(center.items[index].startedAt) else { continue }
            found.append((id, index))
        }
        return found.count == 1 ? (found[0].id, found[0].index) : nil
    }

    private func adopt(_ run: OperationCenter.InterruptedAnalysisRun, into id: UUID, at index: Int) -> Bool {
        center.items[index].interruptedRunDirectory = run.directory
        center.items[index].interruptedRunScratchDirectories = run.scratchDirectories
        rows[id]?.restoredFolderText = nil
        center.changes.send(.updated(id: id, index: index))
        return true
    }

    /// The project's save state, for the panel.
    public func saveState(for projectRoot: URL) -> OperationHistorySaveState {
        store.saveState(projectRoot: projectRoot)
    }

    // MARK: - Observing the center

    @objc private func stateChanged(_ notification: Notification) {
        guard let id = notification.userInfo?["operationID"] as? UUID,
              let raw = notification.userInfo?["operationState"] as? String,
              let state = OperationCenter.Item.State(rawValue: raw) else { return }
        switch state {
        case .running:
            if rows[id] == nil { mapBegunRow(id) } else { holdBegin(id) }
        case .waiting:
            guard let row = rows[id], let recordID = recordIDs[RowKey(root: row.root, liveID: id)],
                  let item = center.items.first(where: { $0.id == id }) else { return }
            heldBegins.remove(id)
            store.recordBegan(.init(item: item, recordID: recordID, trackedAnalysisDirectory: row.trackedFolder),
                              projectRoot: row.projectRoot)
        case .completed, .failed, .cancelled:
            guard let row = rows[id], let recordID = recordIDs[RowKey(root: row.root, liveID: id)],
                  let item = center.items.first(where: { $0.id == id }) else { return }
            heldBegins.remove(id)
            // A delayed write could otherwise see a new lease after the project reopens.
            guard attachments[row.root] != nil else { return }
            store.recordEnded(.init(item: item, recordID: recordID, trackedAnalysisDirectory: row.trackedFolder),
                              projectRoot: row.projectRoot)
        case .cancelling, .interrupted:
            return
        }
    }

    @objc private func itemCleared(_ notification: Notification) {
        guard let id = notification.userInfo?["operationID"] as? UUID, let row = rows.removeValue(forKey: id),
              let recordID = recordIDs.removeValue(forKey: RowKey(root: row.root, liveID: id)) else { return }
        heldBegins.remove(id)
        store.forget(recordIDs: [recordID], projectRoot: row.projectRoot)
    }

    /// Maps a row that began running with the route of an attached project. A new row's record id is its live id.
    private func mapBegunRow(_ id: UUID) {
        guard let url = center.items.first(where: { $0.id == id })?.routeContext?.projectURL else { return }
        let root = OperationHistoryStore.canonicalKey(url)
        guard attachments[root] != nil else { return }
        recordIDs[RowKey(root: root, liveID: id)] = id
        rows[id] = Row(root: root, projectRoot: url, trackedFolder: nil, restoredFolderText: nil, logPending: false)
        holdBegin(id)
    }

    private func holdBegin(_ id: UUID) {
        heldBegins.insert(id)
        guard heldBeginsTask == nil else { return }
        let delay = captureDelay
        heldBeginsTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.handOffHeldBegins()
        }
    }

    /// Hands each held begin of a row still running or waiting to the store, with the folder its run tracks now.
    private func handOffHeldBegins() {
        heldBeginsTask?.cancel()
        heldBeginsTask = nil
        let held = heldBegins
        heldBegins.removeAll()
        for id in held {
            guard let row = rows[id], let recordID = recordIDs[RowKey(root: row.root, liveID: id)],
                  let item = center.items.first(where: { $0.id == id }),
                  item.state.isActive || item.state == .waiting else { continue }
            let folder = center.trackedAnalysisDirectories(for: id).first ?? row.trackedFolder
            rows[id]?.trackedFolder = folder
            store.recordBegan(.init(item: item, recordID: recordID, trackedAnalysisDirectory: folder),
                              projectRoot: row.projectRoot)
        }
    }
}
