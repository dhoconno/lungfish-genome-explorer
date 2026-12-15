// AppDelegate+MenuActions.swift - Extracted from AppDelegate.swift (pure mechanical split, no behavior change)
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import SwiftUI
import LungfishCore
import LungfishIO
import LungfishOperations
import LungfishWorkflow
import LungfishKit
import SQLite3
import os

extension AppDelegate {
    // MARK: - Menu Actions

    @IBAction func newDocument(_ sender: Any?) {
        Task {
            let savePanel = AppFilePanelFactory.newProjectPanel()

            let response: NSApplication.ModalResponse
            if let window = NSApp.keyWindow {
                response = await savePanel.beginSheetModal(for: window)
            } else {
                response = await savePanel.begin()
            }

            guard response == .OK, let url = savePanel.url else { return }

            let projectURL = url.deletingPathExtension().appendingPathExtension("lungfish")
            do {
                let session = ProjectSession()
                let project = try self.projectOpenCoordinator.createProject(at: projectURL, using: session)
                let controller = self.createAndShowMainWindow(projectSession: session)
                NSApp.activate()
                self.welcomeWindowController?.close()
                self.welcomeWindowController = nil
                self.workingDirectoryURL = project.url
                DocumentManager.shared.mirrorProjectSession(session)
                controller.mainSplitViewController?.applyProjectSessionState()
                self.updateProjectWindowTitle(controller)
                self.saveApplicationState()
            } catch {
                if let window = NSApp.keyWindow {
                    await FailurePresenter.alert(for: WelcomeFailureReports.createProject(error)).beginSheetModal(for: window)
                }
            }
        }
    }

    @IBAction func openDocument(_ sender: Any?) {
        let panel = AppFilePanelFactory.documentOpenPanel()

        panel.begin { response in
            if response == .OK {
                for url in panel.urls {
                    _ = self.openDocument(at: url)
                }
            }
        }
    }

    @IBAction func openProjectFolder(_ sender: Any?) {
        let panel = AppFilePanelFactory.projectFolderOpenPanel()

        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            guard let self = self else { return }

            // Focus an already-open project instead of creating a
            // second window for it.
            if let existing = self.controller(forProjectURL: url) {
                NSApp.activate()
                existing.showWindow(nil)
                existing.window?.makeKeyAndOrderFront(nil)
                return
            }

            let controller = self.createAndShowMainWindow()
            NSApp.activate()
            self.openProject(url, in: controller)
        }
    }

    @IBAction func openRecentProjectFromMenu(_ sender: Any?) {
        guard let item = sender as? NSMenuItem,
              let url = item.representedObject as? URL else {
            return
        }

        // Focus an already-open project instead of creating a
        // second window for it.
        if let existing = controller(forProjectURL: url) {
            NSApp.activate()
            existing.showWindow(nil)
            existing.window?.makeKeyAndOrderFront(nil)
            return
        }

        let controller = createAndShowMainWindow()
        NSApp.activate()
        openProject(url, in: controller)
    }

    @IBAction func clearRecentProjectsFromMenu(_ sender: Any?) {
        RecentProjectsManager.shared.clearRecentProjects()
    }

    @IBAction func showAboutPanel(_ sender: Any?) {
        if aboutWindowController == nil {
            aboutWindowController = AboutWindowController()
        }
        aboutWindowController?.showWindow(sender)
    }

    @IBAction func checkForUpdates(_ sender: Any?) {
        checkForUpdatesHandler?(sender)
    }

    @IBAction func showPreferences(_ sender: Any?) {
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController()
        }
        settingsWindowController?.show()
    }

    // MARK: - FileMenuActions

    @objc func importFiles(_ sender: Any?) {
        debugLog("importFiles: Menu action triggered")

        guard let controller = activeMainWindowController(sender: sender),
              let window = controller.window else {
            debugLog("importFiles: No main window available")
            return
        }

        debugLog("importFiles: Showing import dialog")

        let panel = AppFilePanelFactory.projectFileImportPanel()

        // Use beginSheetModal with completion handler
        panel.beginSheetModal(for: window) { [weak self] response in
            debugLog("importFiles: Panel response: \(response.rawValue)")

            guard response == .OK else {
                debugLog("importFiles: User cancelled")
                return
            }

            let selectedURLs = panel.urls
            guard !selectedURLs.isEmpty else {
                debugLog("importFiles: No files selected")
                return
            }

            self?.importProjectFilesFromURLs(selectedURLs, in: controller)
        }
    }

    func importProjectFilesFromURLs(_ selectedURLs: [URL], in targetController: MainWindowController? = nil) {
        let controller = targetController ?? activeMainWindowController()
        guard let splitViewController = controller?.mainSplitViewController,
              controller?.projectSession.projectURL != nil
                || splitViewController.sidebarController.currentProjectURL != nil
                || workingDirectoryURL != nil else {
            let alert = NSAlert()
            alert.messageText = "No Project Open"
            alert.informativeText = "Please open or create a project before importing files."
            alert.alertStyle = .warning
            alert.addButton(withTitle: "OK")
            alert.applyLungfishBranding()
            if let window = controller?.window ?? NSApp.keyWindow {
                alert.beginSheetModal(for: window)
            }
            return
        }

        guard !selectedURLs.isEmpty else { return }
        debugLog("importProjectFilesFromURLs: Selected \(selectedURLs.count) file(s)")
        // Both presenters are read here, since the run-loop hop below does not carry a task-local binding.
        let outcomePresenter = ImportFilesOutcomeSeam.presenter
        let refusalPresenter = LGEZipImportFailureSeam.presenter

        scheduleOnMainRunLoop {
            debugLog("importProjectFilesFromURLs: Starting import pipeline dispatch")

            let activityIndicator = splitViewController.activityIndicator
            let projectURL = controller?.projectSession.projectURL
                ?? splitViewController.sidebarController.currentProjectURL
                ?? self.workingDirectoryURL

            // The ZIP resolution unzips on ToolProcess and blocks until the tool ends,
            // so it runs off the main actor and the rest of the import follows it.
            Task { @MainActor in
                let zipImportBatch: LGEZipImportBatch
                do {
                    zipImportBatch = try await LGEZipImportResolver().resolveOffMainActor(urls: selectedURLs, projectURL: projectURL)
                } catch {
                    activityIndicator?.hide()
                    LGEZipImportResolver.presentRefusal(of: LGEZipImportFailure.failures(ofThrown: error, sources: selectedURLs), on: controller?.window ?? NSApp.keyWindow, using: refusalPresenter)
                    return
                }

                let importPlan = splitViewController.makeSidebarImportPlan(for: zipImportBatch.sourceURLs)
                let trackedURLs = importPlan.sourceURLs + zipImportBatch.failures.map(\.sourceURL)

                guard !trackedURLs.isEmpty else {
                    debugLog("importProjectFilesFromURLs: No importable sources found after expansion")
                    zipImportBatch.cleanup()
                    return
                }

                let fileCount = trackedURLs.count
                let requestID = UUID().uuidString
                let tracker = SidebarImportRequestTracker(requestID: requestID, trackedURLs: trackedURLs)
                let cancelTally = ImportFilesCancelTally()
                activityIndicator?.show(
                    message: "Importing \(fileCount) file\(fileCount == 1 ? "" : "s")...",
                    style: .indeterminate
                )

                tracker.observerToken = NotificationCenter.default.addObserver(
                    forName: .sidebarFileDropCompleted,
                    object: nil,
                    queue: .main
                ) { completion in
                    let completionRequestID = completion.userInfo?["requestID"] as? String
                    let completedURL = completion.userInfo?["url"] as? URL
                    let wasSuccessful = (completion.userInfo?["success"] as? Bool) == true
                    let wasCancelled = (completion.userInfo?["cancelled"] as? Bool) == true

                    scheduleOnMainRunLoop {
                        guard let update = tracker.registerCompletion(
                            requestID: completionRequestID,
                            completedURL: completedURL,
                            wasSuccessful: wasSuccessful
                        ) else {
                            return
                        }
                        cancelTally.add(wasCancelled)

                        if update.isFinished {
                            if let observerToken = tracker.observerToken {
                                NotificationCenter.default.removeObserver(observerToken)
                                tracker.observerToken = nil
                            }
                            zipImportBatch.cleanup()
                            activityIndicator?.hide()
                            debugLog(
                                "importProjectFilesFromURLs: Completed request \(requestID). success=\(update.succeeded), failed=\(update.failed)"
                            )

                            outcomePresenter.present(
                                ImportFilesOutcome(update: update, cancelled: cancelTally.count),
                                on: controller?.window ?? NSApp.keyWindow
                            )
                        }
                    }
                }

                if let firstURL = trackedURLs.first {
                    activityIndicator?.updateMessage("Importing \(firstURL.lastPathComponent) (1/\(fileCount))...")
                }

                for failure in zipImportBatch.failures {
                    splitViewController.postSidebarFileDropCompleted(requestID: requestID, sourceURL: failure.sourceURL, success: false, error: failure.message)
                }

                if !importPlan.sourceURLs.isEmpty {
                    NotificationCenter.default.post(
                        name: .sidebarFileDropped,
                        object: splitViewController.sidebarController,
                        userInfo: [
                            "urls": importPlan.sourceURLs,
                            "destination": NSNull(),
                            "requestID": requestID,
                            NotificationUserInfoKey.windowStateScope: splitViewController.projectSession.windowStateScope
                        ]
                    )
                }

                // One sheet for every refused archive, after the post so that a sheet with no window cannot hold back the other files.
                LGEZipImportResolver.presentRefusal(of: zipImportBatch.failures, on: controller?.window ?? NSApp.keyWindow, using: refusalPresenter)

                debugLog("importProjectFilesFromURLs: Dispatched batch of \(trackedURLs.count) file(s) to sidebar import pipeline")
            }
        }
    }

    /// Imports `vcfURL` into `bundleURL`, first asking what to do when the
    /// bundle already has a variant track with the file's id. The default,
    /// and the only behaviour without a confirmation, is to add a new track
    /// under a unique id (`calls-2`); replacing is offered by name and runs
    /// as `lungfish-cli import vcf --replace <track-id>` would.
    private func importVCFIntoBundleConfirmingReplacement(
        vcfURL: URL, bundleURL: URL, routeContext: OperationRouteContext?, window: NSWindow
    ) {
        let existingTrack: VariantTrackInfo?
        do {
            let manifest = try BundleManifest.load(from: bundleURL)
            existingTrack = VCFBundleVariantImport.existingTrack(forVCFURL: vcfURL, in: manifest)
        } catch {
            showFailure(AppFailureReports.readBundleForVCFImport(error), presentingWindow: window)
            return
        }
        guard let existingTrack else {
            performVCFImport(vcfURL: vcfURL, bundleURL: bundleURL, routeContext: routeContext)
            return
        }

        let alert = NSAlert()
        alert.messageText = "A variant track named \u{201C}\(existingTrack.name)\u{201D} already exists"
        alert.informativeText = "\(bundleURL.lastPathComponent) already has a variant track with id "
            + "\u{201C}\(existingTrack.id)\u{201D} (\(existingTrack.variantCount) variants). "
            + "Add \(vcfURL.lastPathComponent) as a new track, or replace \u{201C}\(existingTrack.name)\u{201D} "
            + "with it? Replacing discards that track's database and provenance."
        alert.addButton(withTitle: "Add as New Track")
        alert.addButton(withTitle: "Replace \u{201C}\(existingTrack.name)\u{201D}")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            switch response {
            case .alertFirstButtonReturn:
                self?.performVCFImport(vcfURL: vcfURL, bundleURL: bundleURL, routeContext: routeContext)
            case .alertSecondButtonReturn:
                self?.performVCFImport(
                    vcfURL: vcfURL, bundleURL: bundleURL, routeContext: routeContext,
                    replaceTrackID: existingTrack.id)
            default:
                debugLog("importVCFToBundle: User cancelled the same-named track prompt")
            }
        }
    }

    @objc func importVCFToBundle(_ sender: Any?) {
        debugLog("importVCFToBundle: Menu action triggered")

        guard let originController = activeMainWindowController(sender: sender),
              let originSplit = originController.mainSplitViewController else {
            debugLog("importVCFToBundle: No main window available")
            return
        }
        // Either display route, a mapping result's reference copy, or the sidebar's
        // selected bundle; `currentBundleURL` alone is nil for all but `.sequence` mode.
        let bundleURL = currentReferenceBundleURL(in: originController)

        guard let window = originController.window else {
            debugLog("importVCFToBundle: No main window available")
            return
        }
        let routeContext = currentOperationRouteContext(for: originController)
        if let bundleURL {
            let projectURL = ProjectTempDirectory.findProjectRoot(bundleURL)
            guard canWriteProjectOutputs(
                projectURL: projectURL,
                windowStateScope: originController.projectSession.windowStateScope,
                workflowName: "VCF import",
                presentingWindow: window
            ) else { return }
        }

        let panel = AppFilePanelFactory.vcfImportPanel(targetsCurrentBundle: bundleURL != nil)

        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK else {
                debugLog("importVCFToBundle: User cancelled")
                return
            }
            let selectedURLs = panel.urls
            guard !selectedURLs.isEmpty else { return }
            debugLog("importVCFToBundle: Selected \(selectedURLs.count) file(s)")

            if let bundleURL {
                // Existing bundle loaded — import into it (use first file for backward compat)
                if let firstURL = selectedURLs.first {
                    self?.importVCFIntoBundleConfirmingReplacement(
                        vcfURL: firstURL, bundleURL: bundleURL, routeContext: routeContext, window: window)
                }
            } else {
                // No bundle loaded — auto-ingest into a new naked bundle
                originSplit.loadVCFFilesInBackground(urls: selectedURLs)
            }
        }
    }

    @objc func importBAMToBundle(_ sender: Any?) {
        debugLog("importBAMToBundle: Menu action triggered")

        // Require a displayed or selected reference bundle
        guard let originController = activeMainWindowController(sender: sender),
              let bundleURL = currentReferenceBundleURL(in: originController) else {
            showAlert(title: "No Bundle Loaded", message: "Please open a reference genome bundle before importing alignments.")
            return
        }

        guard let window = originController.window else {
            debugLog("importBAMToBundle: No main window available")
            return
        }
        let routeContext = currentOperationRouteContext(for: originController)
        let projectURL = ProjectTempDirectory.findProjectRoot(bundleURL)
        guard canWriteProjectOutputs(
            projectURL: projectURL,
            windowStateScope: originController.projectSession.windowStateScope,
            workflowName: "BAM import",
            presentingWindow: window
        ) else { return }

        let panel = AppFilePanelFactory.bamImportPanel()

        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let bamURL = panel.url else {
                debugLog("importBAMToBundle: User cancelled")
                return
            }
            debugLog("importBAMToBundle: Selected \(bamURL.lastPathComponent)")
            self?.performBAMImport(bamURL: bamURL, bundleURL: bundleURL, routeContext: routeContext)
        }
    }

    // MARK: - ViewMenuActions

    @objc func toggleSidebar(_ sender: Any?) {
        activeMainWindowController(sender: sender)?.mainSplitViewController?.toggleSidebar()
    }

    @objc func toggleAnnotationDrawer(_ sender: Any?) {
        activeMainWindowController(sender: sender)?.toggleAnnotationDrawer(sender)
    }

    @objc func makeDrawerTaller(_ sender: Any?) {
        activeMainWindowController(sender: sender)?.makeDrawerTaller(sender)
    }

    @objc func makeDrawerShorter(_ sender: Any?) {
        activeMainWindowController(sender: sender)?.makeDrawerShorter(sender)
    }

    @objc func toggleInspector(_ sender: Any?) {
        let senderType = sender.map { String(describing: type(of: $0)) } ?? "nil"
        debugLog("toggleInspector[AppDelegate]: sender=\(senderType)")
        activeMainWindowController(sender: sender)?.mainSplitViewController?.toggleInspector(source: "AppDelegate.toggleInspector")
    }

    @objc func focusViewer(_ sender: Any?) {
        activeMainWindowController(sender: sender)?.mainSplitViewController?.focusViewer()
    }

    @objc func restoreSidePanes(_ sender: Any?) {
        activeMainWindowController(sender: sender)?.mainSplitViewController?.restoreSidePanes()
    }

    @objc func zoomIn(_ sender: Any?) {
        activeMainWindowController(sender: sender)?.mainSplitViewController?.activeFullSequenceViewerController?.zoomIn()
    }

    @objc func zoomOut(_ sender: Any?) {
        activeMainWindowController(sender: sender)?.mainSplitViewController?.activeFullSequenceViewerController?.zoomOut()
    }

    @objc func zoomToFit(_ sender: Any?) {
        activeMainWindowController(sender: sender)?.mainSplitViewController?.activeFullSequenceViewerController?.zoomToFit()
    }

    @objc func zoomReset(_ sender: Any?) {
        activeMainWindowController(sender: sender)?.mainSplitViewController?.activeFullSequenceViewerController?.zoomReset()
    }

    @objc func increaseContentTextSize(_ sender: Any?) {
        applyContentTextSizePreference(
            AppSettings.shared.contentTextSizePreference.larger
        )
    }

    @objc func decreaseContentTextSize(_ sender: Any?) {
        applyContentTextSizePreference(
            AppSettings.shared.contentTextSizePreference.smaller
        )
    }

    @objc func resetContentTextSize(_ sender: Any?) {
        applyContentTextSizePreference(.system)
    }

    func canPerformContentTextSizeAction(_ action: Selector?) -> Bool {
        let preference = AppSettings.shared.contentTextSizePreference.normalized
        switch action {
        case #selector(increaseContentTextSize(_:)):
            return preference.larger != preference
        case #selector(decreaseContentTextSize(_:)):
            return preference.smaller != preference
        case #selector(resetContentTextSize(_:)):
            return preference != .system
        default:
            return false
        }
    }

    private func applyContentTextSizePreference(
        _ requestedPreference: ContentTextSizePreference
    ) {
        let preference = requestedPreference.normalized
        guard AppSettings.shared.contentTextSizePreference.normalized != preference else {
            return
        }
        AppSettings.shared.contentTextSizePreference = preference
        AppSettings.shared.save()

        let announcement: String
        switch preference {
        case .system:
            announcement = "Content text size System"
        case .custom(let percentage):
            announcement = "Content text size \(percentage) percent"
        }
        contentTextSizeAnnouncementPoster.post(announcement, priority: .medium)
    }

    @objc func toggleNucleotideMode(_ sender: Any?) {
        guard let viewerController = activeMainWindowController(sender: sender)?.mainSplitViewController?.viewerController else {
            return
        }

        // Toggle the RNA mode
        viewerController.isRNAMode.toggle()

        // Trigger redraw
        viewerController.viewerView.needsDisplay = true

        // Persist to bundle view state
        viewerController.scheduleViewStateSave()
    }

    @objc func resetViewSettingsToDefaults(_ sender: Any?) {
        guard let splitVC = activeMainWindowController(sender: sender)?.mainSplitViewController else { return }

        // View > Reset View resets the view on show only, and the app-wide look is the Appearance Reset's (VS U3)
        splitVC.inspectorController.resetOpenView()
    }

    @objc func showDocumentInspector(_ sender: Any?) {
        guard let splitViewController = activeMainWindowController(sender: sender)?.mainSplitViewController else { return }
        splitViewController.setInspectorVisible(true, animated: false, source: "AppDelegate.showDocumentInspector")
        NotificationCenter.default.post(
            name: .showInspectorRequested,
            object: self,
            userInfo: [
                NotificationUserInfoKey.inspectorTab: "document",
                NotificationUserInfoKey.windowStateScope: splitViewController.projectSession.windowStateScope
            ]
        )
    }

    /// Shows the Inspector on its Provenance tab for the current selection.
    @objc func showProvenanceInspector(_ sender: Any?) {
        guard let splitViewController = activeMainWindowController(sender: sender)?.mainSplitViewController else { return }
        splitViewController.setInspectorVisible(true, animated: false, source: "AppDelegate.showProvenanceInspector")
        NotificationCenter.default.post(
            name: .showInspectorRequested,
            object: self,
            userInfo: [
                NotificationUserInfoKey.inspectorTab: InspectorTab.provenance.rawValue,
                NotificationUserInfoKey.windowStateScope: splitViewController.projectSession.windowStateScope
            ]
        )
    }

    @objc func showAIAssistant(_ sender: Any?) {
        showOrToggleAIAssistant()
    }

    @objc internal func handleShowAIAssistant(_ notification: Notification) {
        showOrToggleAIAssistant()
    }

    /// Shows the AI assistant in the Inspector panel (AI tab).
    private func showOrToggleAIAssistant() {
        guard AppSettings.shared.aiSearchEnabled else {
            let alert = NSAlert()
            alert.messageText = "AI Assistant Disabled"
            alert.informativeText = "Enable AI-powered search in Settings > AI Services to use the assistant."
            alert.alertStyle = .informational
            alert.addButton(withTitle: "OK")
            if let window = mainWindowController?.window ?? NSApp.keyWindow {
                alert.beginSheetModal(for: window)
            }
            return
        }

        guard let splitViewController = mainWindowController?.mainSplitViewController else {
            return
        }

        let service = ensureAIAssistantService()
        splitViewController.inspectorController.setAIAssistantService(service)
        splitViewController.setInspectorVisible(true, animated: false, source: "AppDelegate.showAIAssistant")

        NotificationCenter.default.post(
            name: .showInspectorRequested,
            object: self,
            userInfo: [NotificationUserInfoKey.inspectorTab: "ai", NotificationUserInfoKey.windowStateScope: splitViewController.windowStateScope]
        )
    }

    /// Lazily creates and wires AI tool/service objects.
    private func ensureAIAssistantService() -> AIAssistantService {
        if let existing = aiAssistantService {
            return existing
        }

        let toolRegistry: AIToolRegistry
        if let existingRegistry = aiToolRegistry {
            toolRegistry = existingRegistry
        } else {
            toolRegistry = AIToolRegistry()
            aiToolRegistry = toolRegistry
            connectToolRegistryToViewer(toolRegistry)
        }

        let service = AIAssistantService(toolRegistry: toolRegistry)
        aiAssistantService = service
        return service
    }

    /// Updates the AI tool registry's search index when a new bundle loads.
    @objc internal func handleBundleDidLoadForAI(_ notification: Notification) {
        guard let toolRegistry = aiToolRegistry else { return }
        if let searchIndex = mainWindowController?.mainSplitViewController?.viewerController?.annotationSearchIndex {
            toolRegistry.setSearchIndex(searchIndex)
        }
    }

    /// Connects the AI tool registry to the current viewer state and search index.
    private func connectToolRegistryToViewer(_ toolRegistry: AIToolRegistry) {
        let viewerController = mainWindowController?.mainSplitViewController?.viewerController

        // Connect search index (for gene/variant search)
        if let searchIndex = viewerController?.annotationSearchIndex {
            toolRegistry.setSearchIndex(searchIndex)
        }

        // Connect navigation callback
        toolRegistry.navigateToRegion = { [weak self] chromosome, start, end in
            guard let viewerController = self?.mainWindowController?.mainSplitViewController?.viewerController,
                  let provider = viewerController.currentBundleDataProvider else { return }

            // Look up chromosome length from the manifest
            if let chromInfo = provider.chromosomeInfo(named: chromosome) {
                viewerController.navigateToChromosomeAndPosition(
                    chromosome: chromosome,
                    chromosomeLength: Int(chromInfo.length),
                    start: start,
                    end: end
                )
            }
        }

        toolRegistry.getVariantTableContext = { [weak self] selectionScope, limit in
            guard let viewerController = self?.mainWindowController?.mainSplitViewController?.viewerController else {
                return "No active viewer is available."
            }
            guard let drawer = viewerController.annotationDrawerView else {
                return "Variant table is unavailable because the bottom drawer is not open."
            }

            let isVariantTabActive = drawer.activeTab == .variants
            let isCallsSubtabActive = drawer.activeVariantSubtab == .calls
            let selectedRows = drawer.aiVariantRows(
                limit: limit,
                selectedOnly: true,
                fallbackToVisibleIfSelectionEmpty: false
            )
            let visibleRows = drawer.aiVariantRows(
                limit: limit,
                selectedOnly: false,
                fallbackToVisibleIfSelectionEmpty: false
            )

            let rows: [AnnotationSearchIndex.SearchResult]
            switch selectionScope {
            case "selected":
                rows = selectedRows
            case "visible":
                rows = visibleRows
            default:
                rows = selectedRows.isEmpty ? visibleRows : selectedRows
            }

            var lines: [String] = []
            lines.append("Variant table state:")
            lines.append("  Variant tab active: \(isVariantTabActive ? "yes" : "no")")
            lines.append("  Calls subtab active: \(isCallsSubtabActive ? "yes" : "no")")
            lines.append("  Selected rows: \(selectedRows.count)")
            lines.append("  Visible rows: \(visibleRows.count)")

            if rows.isEmpty {
                lines.append("No rows available for selection_scope='\(selectionScope)'.")
                return lines.joined(separator: "\n")
            }

            lines.append("Rows returned (\(rows.count), scope=\(selectionScope)):")
            for row in rows {
                let qualityString = row.quality.map { String(format: "%.1f", $0) } ?? "."
                var infoParts: [String] = []
                if let info = row.infoDict {
                    for key in ["CSQ_SYMBOL", "SYMBOL", "CSQ_IMPACT", "IMPACT", "CSQ_Consequence", "Consequence", "AF"] {
                        if let value = info[key], !value.isEmpty {
                            infoParts.append("\(key)=\(value)")
                        }
                    }
                    if infoParts.isEmpty {
                        let keys = info.keys.sorted().prefix(4)
                        for key in keys {
                            if let value = info[key], !value.isEmpty {
                                infoParts.append("\(key)=\(value)")
                            }
                        }
                    }
                }

                let infoSummary = infoParts.isEmpty ? "" : " info{\(infoParts.joined(separator: "; "))}"
                let rowId = row.variantRowId.map(String.init) ?? "nil"
                lines.append(
                    "- id=\(row.name) chrom=\(row.chromosome) pos1=\(row.start + 1) ref=\(row.ref ?? ".") alt=\(row.alt ?? ".") type=\(row.type) qual=\(qualityString) filter=\(row.filter ?? ".") samples=\(row.sampleCount ?? 0) track=\(row.trackId) row_id=\(rowId)\(infoSummary)"
                )
            }

            return lines.joined(separator: "\n")
        }

        toolRegistry.getSampleTableContext = { [weak self] selectionScope, limit, visibleOnly in
            guard let viewerController = self?.mainWindowController?.mainSplitViewController?.viewerController else {
                return "No active viewer is available."
            }
            guard let drawer = viewerController.annotationDrawerView else {
                return "Sample table is unavailable because the bottom drawer is not open."
            }

            let isSampleTabActive = drawer.activeTab == .samples
            let selectedRows = drawer.aiSampleRows(
                limit: limit,
                selectedOnly: true,
                visibleOnly: visibleOnly,
                fallbackToVisibleIfSelectionEmpty: false
            )
            let visibleRows = drawer.aiSampleRows(
                limit: limit,
                selectedOnly: false,
                visibleOnly: visibleOnly,
                fallbackToVisibleIfSelectionEmpty: false
            )

            let rows: [AnnotationTableDrawerView.SampleDisplayRow]
            switch selectionScope {
            case "selected":
                rows = selectedRows
            case "visible":
                rows = visibleRows
            default:
                rows = selectedRows.isEmpty ? visibleRows : selectedRows
            }

            var lines: [String] = []
            lines.append("Sample table state:")
            lines.append("  Samples tab active: \(isSampleTabActive ? "yes" : "no")")
            lines.append("  Selected rows: \(selectedRows.count)")
            lines.append("  Visible rows: \(visibleRows.count)")
            lines.append("  visible_only: \(visibleOnly ? "true" : "false")")

            if rows.isEmpty {
                lines.append("No rows available for selection_scope='\(selectionScope)'.")
                return lines.joined(separator: "\n")
            }

            lines.append("Rows returned (\(rows.count), scope=\(selectionScope)):")
            for row in rows {
                let metadataPairs = row.metadata
                    .sorted { $0.key < $1.key }
                    .filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    .prefix(6)
                    .map { "\($0.key)=\($0.value)" }
                let metadataSummary = metadataPairs.isEmpty ? "" : " metadata{\(metadataPairs.joined(separator: "; "))}"
                lines.append("- sample=\(row.name) visible=\(row.isVisible ? "true" : "false") source=\(row.sourceFile)\(metadataSummary)")
            }

            return lines.joined(separator: "\n")
        }

        // Connect current view state callback
        toolRegistry.getCurrentViewState = { [weak self] in
            guard let viewerController = self?.mainWindowController?.mainSplitViewController?.viewerController else {
                return AIToolRegistry.ViewerState()
            }

            let provider = viewerController.currentBundleDataProvider
            let frame = viewerController.referenceFrame

            // Count variant tracks
            let variantHandles = viewerController.annotationSearchIndex?.variantDatabaseHandles ?? []
            let variantTrackCount = variantHandles.count
            let totalVariantCount = variantHandles.reduce(0) { $0 + $1.db.totalCount() }

            var sampleCount = 0
            var allSampleNames: [String] = []
            var sampleNameExamples: [String] = []
            for handle in variantHandles {
                let count = handle.db.sampleCount()
                if count > sampleCount {
                    sampleCount = count
                    allSampleNames = handle.db.sampleNames()
                    sampleNameExamples = Array(allSampleNames.prefix(4))
                }
            }

            // Visible sample subset from current sample display state (visualizer-driven).
            let hiddenSamples = viewerController.viewerView.sampleDisplayState.hiddenSamples
            let visibleSampleNames = allSampleNames.filter { !hiddenSamples.contains($0) }
            let visibleSampleCount = visibleSampleNames.count
            let visibleSampleExamples = Array(visibleSampleNames.prefix(6))

            // Table-visible rows from the annotation drawer (when initialized/opened).
            let drawer = viewerController.annotationDrawerView
            let displayedVariantRows = (drawer?.activeTab == .variants)
                ? (drawer?.displayedAnnotations ?? [])
                : []
            let variantTableExamples = displayedVariantRows.prefix(6).map { row in
                "\(row.name) \(row.chromosome):\(row.start + 1)-\(row.end) [\(row.type)]"
            }

            let displayedSampleRows = drawer?.displayedSamples ?? []
            let sampleTableRows = displayedSampleRows.isEmpty
                ? allSampleNames.map { name in !hiddenSamples.contains(name) ? name : nil }.compactMap { $0 }
                : displayedSampleRows.filter(\.isVisible).map(\.name)
            let sampleTableExamples = Array(sampleTableRows.prefix(6))

            return AIToolRegistry.ViewerState(
                chromosome: frame?.chromosome,
                start: frame.map { Int($0.start) },
                end: frame.map { Int($0.end) },
                organism: provider?.organism,
                assembly: provider?.assembly,
                bundleName: provider?.name,
                chromosomeNames: provider?.chromosomes.map(\.name) ?? [],
                annotationTrackCount: provider?.annotationTrackIds.count ?? 0,
                variantTrackCount: variantTrackCount,
                totalVariantCount: totalVariantCount,
                sampleCount: sampleCount,
                sampleNameExamples: sampleNameExamples,
                visibleSampleCount: visibleSampleCount,
                visibleSampleExamples: visibleSampleExamples,
                variantTableRowCount: displayedVariantRows.count,
                variantTableExamples: variantTableExamples,
                sampleTableRowCount: sampleTableRows.count,
                sampleTableExamples: sampleTableExamples
            )
        }
    }

    // MARK: - OperationsMenuActions

    @objc func showOperationsPanel(_ sender: Any?) {
        operationsPanel(for: targetMainWindowController(routeContext: nil), keyWindow: NSApp?.keyWindow).showWindow(nil)
    }

    /// How many of `items` Operations > Cancel All Operations cancels: the running rows with a Cancel. A waiting row, such
    /// as a BLAST search parked at NCBI, is left by ``OperationCenter/cancelAll()``, so it is not counted.
    static func cancelAllOperationsCount(in items: [OperationCenter.Item]) -> Int {
        items.filter { $0.state == .running && $0.isCancellable }.count
    }

    /// The sheet Cancel All Operations shows, built and not shown. "Cancel Operations" is destructive and lets go of
    /// Return, which "Keep Running" takes, as in the Operations panel's Cancel All Pending sheet.
    static func cancelAllOperationsAlert(count: Int) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Cancel All Operations?"
        alert.informativeText = "This will cancel \(count) running operation\(count == 1 ? "" : "s")."
        alert.alertStyle = .warning
        let cancelButton = alert.addButton(withTitle: "Cancel Operations")
        cancelButton.hasDestructiveAction = true
        cancelButton.keyEquivalent = ""
        alert.addButton(withTitle: "Keep Running").keyEquivalent = "\r"
        return alert
    }

    @objc func cancelAllOperations(_ sender: Any?) {
        let cancellableRunningCount = Self.cancelAllOperationsCount(in: OperationCenter.shared.items)
        guard cancellableRunningCount > 0 else { return }

        let alert = Self.cancelAllOperationsAlert(count: cancellableRunningCount)

        guard let window = mainWindowController?.window ?? NSApp.keyWindow else { return }
        Task {
            let response = await alert.beginSheetModal(for: window)
            if response == .alertFirstButtonReturn {
                OperationCenter.shared.cancelAll()
            }
        }
    }

    @objc func clearCompletedOperations(_ sender: Any?) {
        operationsMenuScope().clearCompleted()
    }

    @objc func cancelRunningOperationFromMenu(_ sender: Any?) {
        guard let menuItem = sender as? NSMenuItem,
              let operationID = menuItem.representedObject as? UUID else { return }

        guard let item = OperationCenter.shared.items.first(where: { $0.id == operationID }),
              item.isCancellable else { return }

        let alert = NSAlert()
        alert.messageText = "Cancel \"\(item.title)\"?"
        alert.informativeText = "\(item.displayProgressLabel)\n\(item.detail)"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Cancel Operation")
        alert.addButton(withTitle: "Keep Running")

        guard let window = mainWindowController?.window ?? NSApp.keyWindow else { return }
        Task {
            let response = await alert.beginSheetModal(for: window)
            if response == .alertFirstButtonReturn {
                OperationCenter.shared.cancel(id: operationID)
            }
        }
    }

    // MARK: - HelpMenuActions

    private func showHelpTopic(_ topicID: String) {
        // Prefer macOS Help Book integration for indexed, searchable docs.
        if HelpBookIntegration.openTopic(topicID) {
            return
        }

        // Fallback to the in-app help browser if Help Book resources are unavailable.
        if helpWindowController == nil {
            helpWindowController = HelpWindowController()
        }
        helpWindowController?.showTopic(topicID)
    }

    @objc func showLungfishHelp(_ sender: Any?) {
        showHelpTopic("index")
    }

    @objc func showGettingStarted(_ sender: Any?) {
        showHelpTopic("getting-started")
    }

    @objc func showDemoProjects(_ sender: Any?) {
        DemoProjectsSheetController.present(
            openProject: { [weak self] url in self?.openDemoProject(at: url) },
            isProjectOpen: { [weak self] url in self?.controller(forProjectURL: url) != nil }
        )
    }

    /// Opens an installed demo project through the normal project-open path,
    /// focusing its window instead when it is already open.
    func openDemoProject(at url: URL) {
        if let existing = controller(forProjectURL: url) {
            NSApp.activate()
            existing.showWindow(nil)
            existing.window?.makeKeyAndOrderFront(nil)
            return
        }
        let controller = createAndShowMainWindow()
        NSApp.activate()
        openProject(url, in: controller)
    }

    @objc func showVCFGuide(_ sender: Any?) {
        showHelpTopic("vcf-variants")
    }

    @objc func showAIGuide(_ sender: Any?) {
        showHelpTopic("ai-assistant")
    }

    @objc func openOnlineDocumentation(_ sender: Any?) {
        if let url = LungfishAppIdentity.current.documentationURL {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func openReleaseNotes(_ sender: Any?) {
        if let url = LungfishAppIdentity.current.releaseHistoryURL {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func reportIssue(_ sender: Any?) {
        if let url = OperationFailureIssueReporter.generalIssueURL(context: issueReportContext(sender: sender)) {
            GitHubIssueOpener.open(url)
        }
    }

    private func issueReportContext(sender: Any?) -> OperationFailureIssueContext {
        let controller = activeMainWindowController(sender: sender)
        let projectURL = controller?.projectSession.projectURL
            ?? controller?.mainSplitViewController?.sidebarController?.currentProjectURL
        let warningState = controller?.projectSession.openWarningState
        let lockSummary: String?
        if let warningState {
            lockSummary = ProjectLockWarningPresentation(state: warningState)?.detail
                ?? warningState.warningMessage
        } else {
            lockSummary = nil
        }

        return OperationFailureIssueContext(
            environment: .current,
            projectPath: projectURL?.standardizedFileURL.path,
            isReadOnlyRecommended: controller?.projectSession.isReadOnlyRecommended ?? false,
            lockSummary: lockSummary,
            windowTitle: controller?.window?.title ?? NSApp.keyWindow?.title
        )
    }

    internal func seedOperationsPanelFailureForUITest() {
        OperationCenter.shared.clearCompleted()
        Self.seedOperationsPanelFailure()
    }
}
