import LungfishKit
// AppDelegate+ImportExport.swift - App delegate import/export actions
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import SwiftUI
import LungfishCore
import LungfishIO
import LungfishOperations
import LungfishPhylogeneticsUI
import LungfishWorkflow
import SQLite3
import os

extension AppDelegate {
    // MARK: - Provenance Export

    @objc func exportProvenanceShell(_ sender: Any?) {
        exportProvenance(format: .shell)
    }

    @objc func exportProvenancePython(_ sender: Any?) {
        exportProvenance(format: .python)
    }

    @objc func exportProvenanceNextflow(_ sender: Any?) {
        exportProvenance(format: .nextflow)
    }

    @objc func exportProvenanceSnakemake(_ sender: Any?) {
        exportProvenance(format: .snakemake)
    }

    @objc func exportProvenanceMethods(_ sender: Any?) {
        exportProvenance(format: .methods)
    }

    @objc func exportProvenanceJSON(_ sender: Any?) {
        exportProvenance(format: .json)
    }

    private struct MenuExport {
        let id = UUID()
        let selection: AppProvenanceMenuSelection
    }

    private static var menuExportID: UUID?
    private static var menuExportWork: Task<AppProvenanceMenuExport?, Error>?

    private var provenanceMenuWindow: NSWindow? {
        activeMainWindowController()?.window ?? mainWindowController?.window ?? NSApp.keyWindow
    }

    private func exportProvenance(format: ProvenanceExportFormat) {
        guard let window = provenanceMenuWindow else { return }
        let action = MenuExport(selection: provenanceMenuSelection(in: window))
        Self.menuExportWork?.cancel()
        Self.menuExportID = action.id
        let work = Task.detached(priority: .userInitiated) {
            try await AppProvenanceMenuExport.prepare(selection: action.selection, format: format)
        }
        Self.menuExportWork = work
        Task { @MainActor [weak self, weak window] in
            let result = await work.result
            guard Self.menuExportID == action.id else { return }
            Self.menuExportWork = nil
            guard let self, let window, self.acceptsMenuExport(action, window: window) else { return }
            do {
                guard let prepared = try result.get() else {
                    self.showNoProvenanceAlert()
                    return
                }
                self.presentProvenanceExportSheet(prepared, action: action, window: window)
            } catch {
                Self.presentProvenanceExportSummary(Self.provenanceExportFailureSummary(error.localizedDescription), window: window)
            }
        }
    }

    private func acceptsMenuExport(_ action: MenuExport, window: NSWindow) -> Bool {
        guard Self.menuExportID == action.id, window === provenanceMenuWindow, window.isVisible else { return false }
        guard action.selection == provenanceMenuSelection(in: window) else {
            Self.presentProvenanceExportSummary(
                Self.provenanceExportFailureSummary("The selection changed. Select the file and try the export again."),
                window: window
            )
            return false
        }
        return true
    }

    /// What File > Export > Provenance would export now.
    ///
    /// The viewer's candidates are listed in the order the export prefers them. The sidebar
    /// selection decides unless a candidate is the selection or a bundle that contains it,
    /// which `AppProvenanceExportSourceResolver` explains. Internal so a test can ask without
    /// opening the save panel.
    func currentProvenanceExportResolution() -> AppProvenanceExportResolution {
        currentProvenanceExportReading().resolution
    }

    /// The export source with the shape the reader gave its record, from the finder's one walk
    /// (`ProvenanceRecorder.findProvenanceReading(for:)`), so the pin gate can refuse the Older
    /// record format (plan decision V6). The shape is nil when no record was found.
    func currentProvenanceExportReading() -> (
        resolution: AppProvenanceExportResolution, shape: ProvenanceEnvelopeReader.RecordShape?
    ) {
        provenanceMenuSelection().reading()
    }

    private func provenanceMenuSelection(in window: NSWindow? = nil) -> AppProvenanceMenuSelection {
        let controller = (window?.windowController as? MainWindowController) ?? mainWindowController
        let splitViewController = controller?.mainSplitViewController
        let viewerController = splitViewController?.viewerController
        let viewerCandidates: [URL?] = [
            viewerController?.currentFASTQDatasetURL,
            viewerController?.multipleSequenceAlignmentViewController?.bundleURL,
            viewerController?.phylogeneticTreeViewController?.bundleURL,
            viewerController?.referenceBundleViewportController?.currentInput?.mappingResultDirectoryURL,
            viewerController?.currentBundleURL,
            viewerController?.referenceBundleViewportController?.currentInput?.renderedBundleURL,
            viewerController?.currentDocument?.url,
        ]
        return AppProvenanceMenuSelection(
            project: controller?.projectSession.projectURL, viewerCandidates: viewerCandidates,
            sidebarSelection: splitViewController?.sidebarController?.selectedFileURL
        )
    }

    private func presentProvenanceExportSheet(
        _ prepared: AppProvenanceMenuExport, action: MenuExport, window: NSWindow
    ) {
        let request = prepared.request
        ProvenanceExportPinGatePresenter.present(gate: prepared.gate, window: window) { allowUnpinned in
            guard self.acceptsMenuExport(action, window: window) else { return }
            self.presentProvenanceSavePanel(request, allowUnpinned: allowUnpinned, window: window, prepared: prepared, action: action)
        }
    }

    private func presentProvenanceSavePanel(
        _ request: ProvenanceExportRequest, allowUnpinned: Bool, window: NSWindow,
        prepared: AppProvenanceMenuExport, action: MenuExport
    ) {
        let savePanel = AppFilePanelFactory.provenanceExportPanel(
            defaultDirectoryName: defaultProvenanceExportDirectoryName(for: request.format, sourceURL: request.selectedURL),
            sourceURL: request.selectedURL
        )
        savePanel.beginSheetModal(for: window) { [weak self, weak window] response in
            guard response == .OK, let outputDirectory = savePanel.url else { return }
            let check = Task.detached(priority: .userInitiated) {
                var directory: ObjCBool = false
                if FileManager.default.fileExists(atPath: outputDirectory.path, isDirectory: &directory), !directory.boolValue {
                    throw ProvenanceError.exportFailed("The selected path exists and is not a folder: \(outputDirectory.path)")
                }
                try prepared.checkCurrent()
            }
            Task { @MainActor [weak self, weak window] in
                let result = await check.result
                guard let self, let window, self.acceptsMenuExport(action, window: window) else { return }
                do {
                    try result.get()
                    AppDelegate.runProvenanceExport(
                        request: request, allowUnpinned: allowUnpinned, outputDirectory: outputDirectory, window: window
                    )
                } catch {
                    AppDelegate.presentProvenanceExportSummary(
                        AppDelegate.provenanceExportFailureSummary(error.localizedDescription), window: window
                    )
                }
            }
        }
    }

    private func defaultProvenanceExportDirectoryName(for format: ProvenanceExportFormat, sourceURL: URL) -> String {
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let safeBaseName = baseName.isEmpty ? "provenance" : baseName
        return "\(safeBaseName)-provenance-\(format.cliToken)"
    }

    private func showNoProvenanceAlert() {
        let alert = NSAlert()
        alert.messageText = "No Provenance Available"
        alert.informativeText = "No provenance record was found for the selected file or bundle. Provenance is recorded when files are created through tool operations (assembly, import, conversion, etc.)."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        if let window = mainWindowController?.window ?? NSApp.keyWindow {
            alert.beginSheetModal(for: window)
        }
    }

    // MARK: - Import ONT Run

    @objc func importONTRun(_ sender: Any?) {
        guard let projectURL = workingDirectoryURL else {
            let alert = NSAlert()
            alert.messageText = "No Project Open"
            alert.informativeText = "Please open or create a project before importing an ONT run."
            alert.alertStyle = .warning
            alert.addButton(withTitle: "OK")
            if let window = mainWindowController?.window ?? NSApp.keyWindow {
                alert.beginSheetModal(for: window)
            }
            return
        }

        guard let window = mainWindowController?.window else { return }

        let panel = AppFilePanelFactory.ontRunImportPanel()

        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.mainWindowController?.mainSplitViewController?.importONTDirectoryInBackground(
                sourceURL: url,
                projectURL: projectURL
            )
        }
    }

    // MARK: - Export FASTQ

    @objc func exportFASTQ(_ sender: Any?) {
        let controller = activeMainWindowController(sender: sender)
        guard let sidebarController = controller?.mainSplitViewController?.sidebarController else {
            showExportError(message: "No sidebar available.")
            return
        }

        let rawSelection = sidebarController.selectedItems()
        let exportSelection = SidebarExportSelection(rawSelection, format: .fastq)
        let items = exportSelection.exportable
        guard !items.isEmpty else {
            showExportError(message: "No FASTQ datasets selected. Select one or more FASTQ bundles in the sidebar.")
            return
        }

        guard let window = controller?.window else { return }

        // A mixed selection with SOME exportable items: proceed with the
        // exportable subset, but tell the user exactly what got skipped
        // instead of silently narrowing scope (AS15 / task E4).
        if !exportSelection.skipped.isEmpty {
            let skippedNames = exportSelection.skippedDescriptions.joined(separator: ", ")
            let alert = NSAlert()
            alert.messageText = "Some Selected Items Will Be Skipped"
            alert.informativeText = "\(exportSelection.skipped.count) of \(rawSelection.count) selected item(s) are not FASTQ datasets and will be skipped: \(skippedNames)."
            alert.alertStyle = .informational
            alert.addButton(withTitle: "Continue")
            alert.addButton(withTitle: "Cancel")
            alert.beginSheetModal(for: window) { [weak self] response in
                guard response == .alertFirstButtonReturn else { return }
                self?.continueExportFASTQ(items: items, window: window)
            }
            return
        }

        continueExportFASTQ(items: items, window: window)
    }

    /// Continuation of `exportFASTQ(_:)` after the skipped-items
    /// confirmation (if any) has been accepted.
    private func continueExportFASTQ(items: [SidebarItem], window: NSWindow) {
        if items.count == 1 {
            // Single selection: use save panel
            let item = items[0]
            let bundleURL = item.url!
            let isDerived = FASTQBundle.isDerivedBundle(bundleURL)
            let suggestedName = Self.fastqExportSuggestedFilename(bundleURL: bundleURL, isDerived: isDerived)

            let savePanel = AppFilePanelFactory.fastqSingleExportPanel(suggestedName: suggestedName)
            savePanel.beginSheetModal(for: window) { [weak self] response in
                guard response == .OK, let outputURL = savePanel.url else { return }
                // The save panel asks before it returns a file that exists, so a file that exists here is one the user
                // chose to replace.
                let export = FASTQBundleExport(
                    bundleURL: bundleURL, outputURL: outputURL, isDerived: isDerived, title: item.title,
                    replacesExisting: FileManager.default.fileExists(atPath: outputURL.path)
                )
                self?.performFASTQExports([export], window: window)
            }
        } else {
            // Multi-selection: use open panel (folder picker). The names of the whole batch are worked out first and
            // one question asks about the files already in the folder (AppDelegate+FASTQBatchExportNames.swift).
            let openPanel = AppFilePanelFactory.fastqBatchExportFolderPanel(itemCount: items.count)
            openPanel.beginSheetModal(for: window) { [weak self] response in
                guard response == .OK, let folderURL = openPanel.url else { return }
                let sources = items.map { item in
                    FASTQBatchExportSource(
                        bundleURL: item.url!, isDerived: FASTQBundle.isDerivedBundle(item.url!), title: item.title
                    )
                }
                self?.performFASTQBatchExport(sources: sources, folderURL: folderURL, window: window)
            }
        }
    }

    /// Exports FASTQ bundles whose files the user chose one by one. Each bundle begins an Operations row and runs
    /// `lungfish-cli fastq export reads` on the shared viewer export runner, one after another in the order of the
    /// selection (Phase 2.12 lane 12.38, ARCH ruling 1.5). The alert after the export keeps the words the in-app
    /// writer showed, and a cancel shows none (UX 4).
    private func performFASTQExports(_ exports: [FASTQBundleExport], window: NSWindow) {
        Task { @MainActor in
            let results = await AppDelegate.runFASTQBundleExports(exports, routeContext: OperationRouteContext.forWindow(window))
            AppDelegate.presentFASTQExportSummary(for: results, window: window)
        }
    }

    nonisolated static func fastqExportSuggestedFilename(bundleURL: URL, isDerived: Bool) -> String {
        let baseName = FASTQBundle.deriveBaseName(from: bundleURL)
        if isDerived {
            return baseName + ".fastq.gz"
        }
        if let allFASTQURLs = FASTQBundle.resolveAllFASTQURLs(for: bundleURL), allFASTQURLs.count > 1 {
            let suffix = allFASTQURLs.allSatisfy(\.isGzipCompressed) ? ".fastq.gz" : ".fastq"
            return baseName + suffix
        }
        if let primaryURL = FASTQBundle.resolvePrimaryFASTQURL(for: bundleURL) {
            return primaryURL.lastPathComponent
        }
        return baseName + ".fastq"
    }

    // MARK: - Project-Level Metadata Export/Import

    @objc func exportProjectSampleMetadata(_ sender: Any?) {
        let controller = activeMainWindowController(sender: sender)
        switch ProjectSampleMetadataModalRouter.exportRoute(
            projectURL: projectFolderURLForMetadata(controller: controller)
        ) {
        case .missingProject(let title, let message):
            showAlert(
                title: title,
                message: message,
                presentingWindow: controller?.window
            )
            return
        case .exportSheet(let request):
            let sheet = ProjectSampleMetadataModalRouter.makeExportSheet(for: request)
            guard let window = controller?.window ?? NSApp.keyWindow else { return }
            window.contentViewController?.presentAsSheet(sheet)
        case .importSheet:
            return
        }
    }

    @objc func importProjectSampleMetadata(_ sender: Any?) {
        let controller = activeMainWindowController(sender: sender)
        switch ProjectSampleMetadataModalRouter.importRoute(
            projectURL: projectFolderURLForMetadata(controller: controller),
            windowStateScope: controller?.projectSession.windowStateScope
        ) {
        case .missingProject(let title, let message):
            showAlert(
                title: title,
                message: message,
                presentingWindow: controller?.window
            )
            return
        case .importSheet(let request):
            let sheet = ProjectSampleMetadataModalRouter.makeImportSheet(for: request)
            guard let window = controller?.window ?? NSApp.keyWindow else { return }
            window.contentViewController?.presentAsSheet(sheet)
        case .exportSheet:
            return
        }
    }

    /// Returns the current project folder URL from the sidebar, if available.
    private func projectFolderURLForMetadata(controller: MainWindowController? = nil) -> URL? {
        let controller = controller ?? activeMainWindowController()
        return controller?.mainSplitViewController?.sidebarController?.projectFolderURL
            ?? controller?.projectSession.projectURL
    }
}
