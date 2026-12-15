// SidebarViewController+IndependentCopy.swift - Save Independent Copy and Materialize in Place from the sidebar
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishIO
import LungfishKit
import LungfishOperations
import os.log

// MARK: - Which rows offer the two commands

extension SidebarViewController {

    /// The storage commands the context menu adds for `items`, in menu order.
    ///
    /// Both need a single derived FASTQ bundle. "Save Independent Copy…" is offered on any derived bundle that has
    /// reads of its own to copy, and "Materialize in Place" on a virtual one only. A group of barcodes holds no
    /// reads, and a bundle of reads of several types is not copied yet. The rule reads the bundle's manifest, as the
    /// two commands that read a manifest already do, and the menu bar and the row actions do not offer it.
    static func independentCopyActions(
        for items: [SidebarItem],
        readManifest: (URL) -> FASTQDerivedBundleManifest? = { FASTQBundle.loadDerivedManifest(in: $0) }
    ) -> [SidebarItemAction] {
        guard items.count == 1, let item = items.first, item.type == .fastqBundle, let url = item.url,
              let manifest = readManifest(url) else { return [] }
        var actions: [SidebarItemAction] = []
        switch manifest.payload {
        case .demuxGroup, .fullMixed:
            break
        default:
            actions.append(.saveIndependentCopy)
        }
        if FASTQIndependentCopyService.isVirtual(manifest.payload), !manifest.isMaterialized {
            actions.append(.materializeInPlace)
        }
        return actions
    }

    /// The sections the context menu lists for `items`: those of ``availableSidebarItemActions(for:includingManifestChecks:)``,
    /// with the storage commands in a section of their own before Move to Trash. They read the bundle's manifest and join
    /// the context menu only.
    func contextMenuSections(for items: [SidebarItem]) -> [[SidebarItemAction]] {
        var sections = availableSidebarItemActions(for: items)
        let storage = Self.independentCopyActions(for: items)
        if !storage.isEmpty {
            let trash = sections.firstIndex { $0.contains(.moveToTrash) } ?? sections.endIndex
            sections.insert(storage, at: trash)
        }
        return sections
    }
}

// MARK: - The two launches

/// Holds the task of a launch, so the Operations row's Cancel can stop it. The lock makes it Sendable with no escape hatch.
private final class StorageOperationTask: Sendable {
    private let held = OSAllocatedUnfairLock<Task<Void, Never>?>(initialState: nil)

    func set(_ task: Task<Void, Never>) {
        held.withLock { $0 = task }
    }

    func cancel() {
        held.withLock { $0 }?.cancel()
    }
}

extension SidebarViewController {

    /// Asks where to save, then writes the copy. The panel offers the bundle's name, and the service never replaces
    /// an entry that is there, so a name that exists is refused in words.
    @objc func saveSelectedSidebarItemAsIndependentCopy(_ sender: Any?) {
        guard let item = selectedItems().first, item.type == .fastqBundle, let source = item.url else { return }
        let name = FASTQIndependentCopyService.displayName(of: source)
        let panel = NSSavePanel()
        panel.title = "Save Independent Copy"
        panel.message = "Save a copy of “\(name)” that holds its own reads and needs no other bundle."
        panel.prompt = "Save Copy"
        panel.nameFieldStringValue = name
        panel.canCreateDirectories = true
        panel.directoryURL = projectURL ?? source.deletingLastPathComponent()
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, response == .OK, let chosen = panel.url else { return }
            let destination = chosen.pathExtension == "lungfishfastq" ? chosen : chosen.appendingPathExtension("lungfishfastq")
            // A copy saved in the project writes into it, so it asks the project write gate. One saved elsewhere does not.
            if DownloadImportRouting.shouldPreserveInPlace(downloadedURL: destination, projectURL: projectURL, workingDirectoryURL: nil),
               !canWriteSidebarProjectOutputs(workflowName: "Save Independent Copy", targetURL: destination) {
                return
            }
            beginIndependentCopy(of: source, to: destination)
        }
        // A sheet on the sidebar's window, or a panel of its own when the sidebar has none. Neither blocks the main thread.
        if let window = view.window {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            panel.begin(completionHandler: finish)
        }
    }

    /// Gives the selected virtual bundle its own reads, in place.
    @objc func materializeSelectedSidebarItemInPlace(_ sender: Any?) {
        guard let item = selectedItems().first, item.type == .fastqBundle, let bundle = item.url else { return }
        // It writes the reads and the manifest into the bundle, so it asks the project write gate first.
        guard canWriteSidebarProjectOutputs(workflowName: "Materialize in Place", targetURL: bundle) else { return }
        beginMaterializeInPlace(of: bundle)
    }

    /// The Operations row of a copy, with a working Cancel.
    ///
    /// cli-parity-exempt: not-scientific-data. A copy is a copy, which `docs/contracts/CLI-EQUIVALENCE.md` gives no
    /// command, and the reads are the ones `fastq materialize` already writes.
    func beginIndependentCopy(of source: URL, to destination: URL) {
        beginStorageOperation(
            title: "Save Independent Copy", detail: "Writing \(destination.lastPathComponent)",
            operationType: .export, lockedBundle: nil, doneDetail: "Saved \(destination.lastPathComponent)"
        ) { report in
            try await FASTQIndependentCopyService().saveIndependentCopy(of: source, to: destination, progress: report)
        }
    }

    /// The Operations row of an in-place materialization, which locks the bundle while the reads are written.
    ///
    /// cli-parity-exempt: not-scientific-data. The reads are the same bytes `fastq materialize` writes with `-o`, and
    /// only where they are stored changes, so no `lungfish-cli` option stands behind this row.
    func beginMaterializeInPlace(of bundle: URL) {
        let name = FASTQIndependentCopyService.displayName(of: bundle)
        beginStorageOperation(
            title: "Materialize in Place", detail: "Writing the reads of \(name)",
            operationType: .fastqOperation, lockedBundle: bundle, doneDetail: "Materialized \(name)"
        ) { report in
            try await FASTQIndependentCopyService().materializeInPlace(bundle, progress: report)
        }
    }

    /// The one place the two launches begin their Operations row.
    ///
    /// cli-parity-exempt: not-scientific-data. Neither launch has a `lungfish-cli` command. A copy is a copy
    /// (`docs/contracts/CLI-EQUIVALENCE.md`), and an in-place materialization writes the reads `fastq materialize`
    /// already writes, so only where they are stored changes.
    ///
    /// Not private, so `FASTQStorageLaunchTests` can launch a probe through the same begin site and cancel it from its row.
    func beginStorageOperation(
        title: String, detail: String, operationType: OperationType, lockedBundle: URL?, doneDetail: String,
        work: @escaping @Sendable (@escaping @Sendable (String) -> Void) async throws -> URL
    ) {
        let handle = StorageOperationTask()
        let start = OperationCenter.shared.begin(
            title: title, detail: detail, operationType: operationType, targetBundleURL: lockedBundle,
            cliCommand: nil, routeContext: OperationRouteContext.forWindow(view.window), onCancel: { handle.cancel() }
        )
        guard case .started(let id) = start else {
            Self.storageFailurePresenter(
                title, "Another operation is using this bundle. Wait for it to finish, then try again."
            )
            return
        }
        let projectRoot = projectURL
        handle.set(Task.detached(priority: .userInitiated) {
            do {
                let report: @Sendable (String) -> Void = { message in
                    Task { @MainActor in
                        _ = OperationCenter.shared.update(id: id, progress: 0, detail: message)
                        OperationCenter.shared.log(id: id, level: .info, message: message)
                    }
                }
                let bundle = try await work(report)
                // A bundle handed on as ready goes to the importer of finished downloads, which keeps one in the
                // project in place and selects it, and moves any other into the project. A copy saved elsewhere stays
                // where the person chose, so it is only an output the row can reveal.
                let keepInProject = DownloadImportRouting.shouldPreserveInPlace(
                    downloadedURL: bundle, projectURL: projectRoot, workingDirectoryURL: nil
                )
                await MainActor.run {
                    if keepInProject {
                        _ = OperationCenter.shared.complete(id: id, detail: doneDetail, bundleURLs: [bundle])
                    } else {
                        _ = OperationCenter.shared.completeCommitted(id: id, detail: doneDetail, outputURLs: [bundle])
                    }
                }
            } catch is CancellationError {
                await MainActor.run { _ = OperationCenter.shared.acknowledgeCancellation(id: id) }
            } catch {
                let words = error.localizedDescription
                await MainActor.run {
                    // After the person's Cancel the row settles as Cancelled and `fail` says so, so no alert follows.
                    if OperationCenter.shared.fail(id: id, detail: words, errorMessage: words) {
                        Self.storageFailurePresenter(title, words)
                    }
                }
            }
        })
    }

    /// Shows a launch's failure, given the operation's title and the sentence. Tests swap it, so no alert blocks a run.
    @MainActor static var storageFailurePresenter: (String, String) -> Void = { title, words in
        presentStorageFailure(title: title, words: words)
    }

    @MainActor
    private static func presentStorageFailure(title: String, words: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "\(title) Did Not Finish"
        alert.informativeText = words
        alert.addButton(withTitle: "OK")
        // The shared presentation path: a sheet on the key window, so the App has no `runModal` of its own (X1-9F).
        FailurePresenter.show(alert, in: nil, completion: nil)
    }
}
