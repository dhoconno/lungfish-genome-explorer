// AppDelegate+OperationsHistory.swift - The saved Operations list: attached at launch, saved at quit and at close
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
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
    func saveOperations(beforeClosing closing: [MainWindowController], sessionsOf sessions: (URL) -> [ProjectSession]) {
        guard let restore = ProjectOperationsRestore.shared else { return }
        for projectURL in Set(closing.compactMap { $0.projectSession.projectURL }) {
            let others = sessions(projectURL).filter { session in !closing.contains { $0.projectSession === session } }
            if others.isEmpty { restore.flushBeforeClose(projectRoot: projectURL) }
        }
    }

    /// After the project's last window closed and its lease is released: its rows leave memory, unforgotten.
    func unloadOperations(afterClosing projectURL: URL) {
        ProjectOperationsRestore.shared?.unloadAfterClose(projectRoot: projectURL)
    }
}
