// AppDelegate+OperationsHistory.swift - The saved Operations list: attached at launch, saved at quit and at close
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishCore
import LungfishKit

extension AppDelegate {
    /// At launch: one recorder over the shared center and the real store, so the rows of each project opened from now
    /// on are saved in it (docs/formats/operations-history.md). Before this, a project open reads and writes nothing.
    func attachOperationsHistory() {
        guard ProjectOperationsRestore.shared == nil else { return }
        ProjectOperationsRestore.shared = ProjectOperationsRestore(
            recorder: OperationHistoryRecorder(center: .shared, store: OperationHistoryStore()))
    }

    /// The quit's backstop cancel, then the save of every project's rows while each lease is still held (plan H8). A
    /// row still running or cancelling takes "Stopped when Lungfish quit" and the quit time as its finish time. The
    /// saved BLAST searches are named before the cancel can end their viewer runs, and their records are forgotten.
    func cancelAllAndSaveOperationsForQuit() {
        let searches = ProjectOperationsRestore.shared?.savedSearches()
        OperationCenter.shared.cancelAll()
        ProjectOperationsRestore.shared?.flushForQuit(leaving: searches)
    }

    /// Before the closing windows' leases are released: saves the rows of each project that no other window keeps
    /// open. A row still running takes "Stopped when the project closed" and the close time (R2-b).
    func saveOperations(beforeClosing closing: [MainWindowController], windows: [MainWindowController],
                        sessionsOf sessions: (URL) -> [ProjectSession]) {
        guard let restore = ProjectOperationsRestore.shared, !closing.isEmpty else { return }
        let remaining = windows.filter { window in !closing.contains { $0 === window } }
        for projectURL in Set(closing.compactMap { $0.projectSession.projectURL }) {
            let others = sessions(projectURL).filter { session in !closing.contains { $0.projectSession === session } }
            // A filesystem fallback can still show this project without a registry entry.
            let root = ProjectSessionRegistry.canonicalProjectURL(projectURL)
            let peers = remaining.filter { $0.projectSession.projectURL.map(OperationHistoryStore.canonicalKey) == root.path }
            if others.isEmpty && peers.isEmpty {
                restore.flushBeforeClose(projectRoot: projectURL)
            } else if others.allSatisfy({ session in peers.contains { $0.projectSession === session } }) {
                let writer = closing.compactMap { $0.projectSession.project }.first {
                    $0.accessMode == .writable && OperationHistoryStore.canonicalKey($0.url) == root.path
                }
                drainEndsForRemainingReaders(writer, at: root, windows: peers)
            }
        }
    }

    /// A reader keeps the list live, but cannot publish an end after the last writer leaves.
    func drainEndsForRemainingReaders(_ departing: ProjectFile?, at root: URL?, windows: [MainWindowController]) {
        guard let departing, departing.accessMode == .writable, let root,
              let store = ProjectOperationsRestore.shared?.recorder.store,
              OperationHistoryStore.canonicalKey(departing.url) == root.path else { return }
        // Include read-only filesystem windows that have no registry entry.
        let peers = windows.map(\.projectSession).filter {
            $0.projectURL.map(OperationHistoryStore.canonicalKey) == root.path
        }
        guard !peers.isEmpty, peers.allSatisfy({
            // A disconnected window remembers the root but released its handle. Only the
            // departing writer can save completed work, still subject to the store's lease check.
            if $0.isFilesystemUnavailable { return $0.project == nil }
            return $0.isReadOnlyFilesystemFallback || $0.project?.accessMode == .readOnly
        }) else { return }
        store.flushPendingEnds(for: root)
    }

    /// After the project's last window closed and its lease is released: its rows leave memory, unforgotten.
    func unloadOperations(afterClosing projectURL: URL) {
        ProjectOperationsRestore.shared?.unloadAfterClose(projectRoot: projectURL)
    }
}
