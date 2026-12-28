// SidebarViewController+FileTransfer.swift - Route recorded standalone files before the payload moves
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishKit

enum SidebarFileTransferError: LocalizedError, Equatable {
    case occupied, signed, ambiguous, changed
    case recovery(URL)

    var reason: String {
        switch self {
        case .occupied: "Another file or saved record already uses this name."
        case .signed: "Changing this file could invalidate its signature or signing history."
        case .ambiguous: "Lungfish cannot safely separate this file from its saved records."
        case .changed: "The file and its saved record could not be verified together."
        case .recovery: "Another change prevented Lungfish from restoring all the original files."
        }
    }

    var nextStep: String {
        switch self {
        case .occupied: "Choose a different name or an empty destination folder."
        case .signed: "Keep the original and its signature together. Export a new file to a fresh folder."
        case .ambiguous, .changed: "Keep the original files together. Check the source result and export again to a fresh folder."
        case .recovery(let folder): "Keep both locations intact. Check the recovery files in \(folder.path) before trying again."
        }
    }

    var errorDescription: String? { "\(reason) \(nextStep)" }
}

struct SidebarRecordedTransfers {
    let action: SidebarFileTransfer.Action
    private(set) var requests: [SidebarFileTransfer] = []

    init(_ action: SidebarFileTransfer.Action) { self.action = action }

    /// A true result defers the whole operation. A false result keeps the existing folder
    /// or plain unrecorded file path, after the loose-file checks have ruled out collisions.
    mutating func enqueueIfRecorded(from source: URL, to destination: URL) throws -> Bool {
        guard let item = try SidebarFileTransfer(action, from: source, to: destination), item.hasRecord else { return false }
        requests.append(item)
        return true
    }
}

extension SidebarViewController {
    /// Hash and stage one file at a time off the main actor. Check the project and its write
    /// permission again after each suspension before touching a public file name.
    func submitRecordedTransfers(_ batch: SidebarRecordedTransfers) {
        guard !batch.requests.isEmpty else { return }
        let project = projectURL
        Task { @MainActor [weak self] in
            var failures: [(name: String, error: any Error)] = []
            for request in batch.requests {
                guard self != nil, self?.projectURL == project else { return }
                do {
                    let prepared = try await Task.detached(priority: .userInitiated) {
                        try request.prepare()
                    }.value
                    defer { prepared.discard() }
                    guard let self, self.projectURL == project, !Task.isCancelled,
                          self.canWriteSidebarProjectOutputs(workflowName: "Sidebar file changes", targetURL: request.destination)
                    else { return }
                    try prepared.publish()
                    if request.action != .copy {
                        self.rewriteAnalysisManifestReferencesIfNeeded(from: request.source, to: request.destination)
                    }
                    self.requestReloadFromFilesystem()
                } catch {
                    failures.append((request.source.lastPathComponent, error))
                }
            }
            guard let self, self.projectURL == project, !failures.isEmpty else { return }
            let step = switch batch.action {
            case .rename: "Rename the selected file"
            case .move: "Move the selected files"
            case .copy: "Copy the selected files"
            }
            FailurePresenter.present(SidebarFailureReports.fileTransfers(failures, step: step), in: self.view.window)
        }
    }
}
