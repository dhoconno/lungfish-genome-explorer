// SPDX-License-Identifier: MIT
import AppKit
import LungfishIO
import LungfishKit
import LungfishWorkflow
import os

extension AppDelegate {
    func restoreProjectWindowsFromSavedState() -> Bool {
        do {
            let envelope = try projectWindowStateStore.load()
            return try restoreProjectWindows(from: envelope)
        } catch {
            appDelegateLogger.error("Failed to restore project windows: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    func pangenomeImportTarget(_ sender: Any?) -> MainSplitViewController? {
        guard let split = activeMainWindowController(sender: sender)?.mainSplitViewController,
              split.projectSession.projectURL != nil, !split.projectSession.isFilesystemUnavailable,
              !split.projectSession.isReadOnlyRecommended else { return nil }
        return split
    }

    @objc func openPangenomeExplorer(_ sender: Any?) {
        guard let split = pangenomeImportTarget(sender), let window = split.view.window,
              let root = split.projectSession.projectURL else { return }
        let panel = NSOpenPanel()
        panel.title = "Import Pangenome"
        panel.prompt = "Import"
        panel.message = "Choose a GBZ archive, GFA graph, binary Rtab, sorted multisample VCF (plain or BGZF) or a pangenome bundle. Lungfish copies the dataset into this project’s Imports folder."
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        panel.beginSheetModal(for: window) { [weak split] response in
            guard response == .OK, let source = panel.url, let split,
                  split.projectSession.projectURL == root else { return }
            Task { @MainActor in split.importPangenome(source) }
        }
    }
}

extension MainSplitViewController {
    nonisolated static func isPangenomeInput(_ url: URL) -> Bool {
        let filename = url.lastPathComponent.lowercased()
        return [".gbz", ".gfa", ".gfa.gz", ".gfa.bgz", ".rtab", ".msvcf", ".msvcf.gz", ".msvcf.bgz", ".lungfishpan"].contains { filename.hasSuffix($0) }
    }

    /// Project-to-project bundle drops keep their existing copy records and identities.
    /// Only raw graphs, matrices and legacy single-file snapshots use this importer.
    func importDroppedPangenomes(_ urls: [URL], requestID: String?) -> [URL] {
        urls.filter { url in
            guard Self.isPangenomeInput(url),
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return true }
            importPangenome(url) { [weak self] success, error in
                self?.postSidebarFileDropCompleted(requestID: requestID, sourceURL: url, success: success, error: error)
            }
            return false
        }
    }

    /// Register exactly the arguments that the native import runner will receive.
    static func beginPangenomeImport(
        source: URL, project: URL, routeContext: OperationRouteContext,
        reporter: any OperationReporting = OperationCenter.shared, onCancel: @escaping @Sendable () -> Void
    ) -> (id: UUID, arguments: [String])? {
        let arguments = Array(PangenomeImport.command(source: source, project: project).dropFirst())
        let operation = reporter.begin(
            title: "Import Pangenome", detail: "Importing \(source.lastPathComponent)…",
            operationType: .ingestion,
            cliCommand: OperationCenter.buildCLICommand(subcommand: "import", args: Array(arguments.dropFirst())),
            routeContext: routeContext, onCancel: onCancel)
        guard case .started(let id) = operation else { return nil }
        return (id, arguments)
    }

    func importPangenome(_ source: URL, completion: @escaping (Bool, String?) -> Void = { _, _ in }) {
        guard let root = projectSession.projectURL, !projectSession.isFilesystemUnavailable,
              canWriteProjectOutputs(workflowName: "Import Pangenome"), let window = view.window else {
            completion(false, "Open a writable project first.")
            return
        }
        let runner = CLINativeBundleImportRunner()
        guard let (id, arguments) = Self.beginPangenomeImport(
            source: source, project: root, routeContext: operationRouteContext, onCancel: { runner.cancel() }
        ) else {
            completion(false, "The project is busy.")
            return
        }
        let prior = sidebarController.selectedFileURL
        Task { @MainActor [weak self, weak window] in
            do {
                let result = try await runner.run(arguments: arguments, operationID: id)
                let url = result.bundleURL
                guard PangenomeBundle.contains(url, in: root) else {
                    throw PanError("The import did not return a valid bundle in this project.")
                }
                let detail = "Imported \(url.lastPathComponent)"
                if result.warningCount > 0 {
                    OperationCenter.shared.completeWithWarning(id: id, detail: detail, bundleURLs: [url])
                } else {
                    OperationCenter.shared.completeCommitted(id: id, detail: detail, outputURLs: [url])
                }
                completion(true, nil)
                guard let self, self.projectSession.projectURL == root, let window, self.view.window === window,
                      let sidebar = self.sidebarController else { return }
                for _ in 0..<4 {
                    await sidebar.reloadFromFilesystemAsync(notifyUnchangedSelectionRefresh: false)?.value
                    guard self.projectSession.projectURL == root, sidebar.selectedFileURL == prior else { return }
                    if sidebar.selectItem(forURL: url, explicit: true) { return }
                }
            } catch is CancellationError {
                completion(false, "Import cancelled.")
            } catch {
                OperationCenter.shared.fail(id: id, detail: error.localizedDescription)
                completion(false, error.localizedDescription)
                guard let window, self?.projectSession.projectURL == root else { return }
                let failure = NSAlert()
                failure.messageText = "Couldn’t import the pangenome"
                failure.informativeText = error.localizedDescription
                failure.beginSheetModal(for: window, completionHandler: nil)
            }
        }
    }
}
