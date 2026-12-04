// MainSplitViewController+SidebarSelection.swift - Sidebar selection handling
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishKit
import LungfishCore
import LungfishEsVirituUI
import LungfishGenotypeUI
import LungfishIO
import LungfishNaoMgsUI
import LungfishWorkflow
import os.log

// MARK: - SidebarSelectionDelegate

extension MainSplitViewController: SidebarSelectionDelegate {
    public func sidebarShouldDeferSelectionTransition(
        _ transition: SidebarSelectionTransition,
        commit: @escaping @MainActor () -> Void
    ) -> Bool {
        guard let genotypeController =
                viewerController.genotypeResultViewController else {
            return false
        }
        let draftTransition:
            GenotypeManualHaplotypeDraftCoordinator.Transition =
                transition == .refresh ? .reload : .bundleSwitch
        return genotypeController.deferManualHaplotypeTransition(
            draftTransition,
            mutation: commit
        )
    }

    func recordUITestEvent(_ event: String) {
        AppUITestConfiguration.current.appendEvent(event)
    }

    func invalidatePendingSelectionDebounce(reason: String) {
        guard selectionDebounceWorkItem != nil else { return }
        mainSplitLogger.info("invalidatePendingSelectionDebounce: cancelling pending selection work (\(reason, privacy: .public))")
        selectionDebounceWorkItem?.cancel()
        selectionDebounceWorkItem = nil
        selectionGeneration &+= 1
    }

    func cancelMultiDocumentLoadIfNeeded(hideProgress: Bool, reason: String) {
        if multiDocumentLoadTask != nil {
            mainSplitLogger.info("cancelMultiDocumentLoadIfNeeded: cancelling multi-document load (\(reason, privacy: .public))")
            multiDocumentLoadTask?.cancel()
            multiDocumentLoadTask = nil
        }
        if hideProgress {
            viewerController.hideProgress()
        }
    }

    /// Cancels any in-flight FASTQ dashboard load and optionally clears progress UI.
    func cancelFASTQLoadIfNeeded(hideProgress: Bool, reason: String) {
        if fastqLoadTask != nil {
            mainSplitLogger.info("cancelFASTQLoadIfNeeded: cancelling FASTQ load (\(reason, privacy: .public))")
            fastqLoadTask?.cancel()
            fastqLoadTask = nil
        }
        fastqLoadGeneration &+= 1
        activeFASTQLoadURL = nil
        activeFASTQSourceURL = nil
        if hideProgress {
            viewerController.hideProgress()
        }
    }

    /// Whether the currently displayed content's backing file no longer exists.
    ///
    /// Used to distinguish a real deletion (blank the viewport, and drop any
    /// overlay belonging to that item) from transient selection churn during a
    /// filesystem refresh.
    var displayedContentWasRemovedFromDisk: Bool {
        guard let path = activeContentSelectionIdentity?.standardizedURLPath else { return false }
        if activeContentSelectionIdentity?.kind == "projectSequence",
           projectSession.documents.contains(where: { $0.projectSequenceID != nil && $0.url.standardizedFileURL.path == path }) { return false }
        return !FileManager.default.fileExists(atPath: path)
    }

    func contentSelectionIdentity(for item: SidebarItem) -> ContentSelectionIdentity {
        ContentSelectionIdentity(
            url: item.url,
            kind: item.type.description,
            resultID: item.title,
            windowID: windowStateScope.id
        )
    }

    func contentSelectionIdentity(
        url: URL,
        kind: String,
        resultID: String? = nil
    ) -> ContentSelectionIdentity {
        ContentSelectionIdentity(
            url: url,
            kind: kind,
            resultID: resultID,
            windowID: windowStateScope.id
        )
    }

    /// The default `projectPreparation`: prepares the project at `url` and reads its kept views, off the main actor,
    /// so the project open awaits both before the window's first content show and a restore reads only memory
    /// (VS S1). The store's read changes nothing in the project.
    nonisolated static func prepareProjectAndViewMemory(at url: URL) -> Result<ProjectSession.PreparedProject, Error> {
        ViewMemoryStore.shared.loadProject(at: url)
        return Result { try ProjectSession.prepareProject(at: url, deferCleanup: true) }
    }

    @discardableResult
    func beginDisplayRequest(
        identity: ContentSelectionIdentity
    ) -> AsyncRequestToken<ContentSelectionIdentity> {
        // Any change of displayed content invalidates transient overlays that
        // belonged to the previously displayed result.
        if activeContentSelectionIdentity != identity {
            clearTransientViewportState()
            // The overlay belongs to the item before this one, a classifier's line, an import or that item's load.
            // The new item's own load shows the overlay it needs after this (GitHub issue 38).
            viewerController?.hideProgress()
        }
        projectOpenTask?.cancel()
        projectOpenTask = nil
        externalDocumentLoadTask?.cancel()
        externalDocumentLoadTask = nil
        genotypeResultLoadTask?.cancel()
        genotypeResultLoadTask = nil
        activeContentSelectionIdentity = identity
        return displayRequestGate.begin(identity: identity)
    }

    func invalidateDisplayRequest() {
        clearTransientViewportState()
        viewerController?.hideProgress()
        projectOpenTask?.cancel()
        projectOpenTask = nil
        externalDocumentLoadTask?.cancel()
        externalDocumentLoadTask = nil
        genotypeResultLoadTask?.cancel()
        genotypeResultLoadTask = nil
        activeContentSelectionIdentity = nil
        displayRequestGate.invalidate()
    }

    func canCommitDisplayRequest(
        _ token: AsyncRequestToken<ContentSelectionIdentity>,
        identity: ContentSelectionIdentity
    ) -> Bool {
        activeContentSelectionIdentity == identity
            && displayRequestGate.isCurrent(token, expectedIdentity: identity)
    }

    /// Returns true when a non-genomics child controller currently owns the viewport.
    var hasActiveSidebarChildViewport: Bool {
        viewerController.taxTriageViewController != nil
            || viewerController.esVirituViewController != nil
            || viewerController.taxonomyViewController != nil
            || viewerController.fastqDatasetController != nil
            || viewerController.assemblyResultController != nil
            || viewerController.activeMappingViewportController != nil
            || viewerController.installedSurface is NaoMgsSurface
            || viewerController.phylogeneticTreeViewController != nil
    }

    /// Heuristic for whether the current sidebar selection callback was user-initiated.
    ///
    /// Filesystem refreshes and other programmatic updates can also trigger selection
    /// churn. We only want "selection cleared" to blank the viewport when the user
    /// actually interacted with the sidebar.
    func isLikelyUserDrivenSidebarSelectionChange() -> Bool {
        let firstResponder = view.window?.firstResponder
        guard sidebarController.outlineViewIsFirstResponder(firstResponder) else { return false }
        guard let event = NSApp.currentEvent, event.window === view.window else { return false }
        switch event.type {
        case .leftMouseDown, .leftMouseUp,
             .rightMouseDown, .rightMouseUp,
             .otherMouseDown, .otherMouseUp,
             .keyDown:
            return true
        default:
            return false
        }
    }

    /// The focus rule. While a metagenomics, FASTQ, assembly or mapping child viewer is shown, a single selection or a
    /// clear is taken only when a person asked for it: the outline has the focus (a click or a key in the sidebar), or
    /// the selection is explicit. Selection churn nobody asked for (a focus shift, a refresh) is refused, and the
    /// sidebar then goes back to the committed rows, so it never names one result over another's rows.
    public func sidebarShouldAcceptSelection(_ items: [SidebarItem], explicit: Bool) -> Bool {
        guard !explicit, items.count <= 1, hasActiveSidebarChildViewport else { return true }
        guard sidebarController.outlineViewIsFirstResponder(view.window?.firstResponder) else {
            mainSplitLogger.debug("sidebarShouldAcceptSelection: Refused, sidebar not focused while a child viewer is shown")
            return false
        }
        return true
    }

    public func sidebarDidSelectItem(_ item: SidebarItem?) {
        // Cancel any pending debounced selection
        selectionDebounceWorkItem?.cancel()
        selectionDebounceWorkItem = nil

        // Increment generation counter to invalidate any in-flight background loads
        selectionGeneration &+= 1

        // The focus rule ran before the sidebar committed this selection (`sidebarShouldAcceptSelection`).
        let userInitiatedInSidebar = isLikelyUserDrivenSidebarSelectionChange()
        // An accepted new intent supersedes pending reads before debounce ends. A clear that the debounce ignores below
        // keeps the display request of the child viewer still shown, so the lines of a run on that item still show.
        if item != nil || !(hasActiveSidebarChildViewport && !userInitiatedInSidebar && !displayedContentWasRemovedFromDisk) {
            invalidateDisplayRequest()
        }

        // Debounce ALL selection changes (including nil/clear) to avoid
        // flickering when NSOutlineView fires deselect + reselect in quick
        // succession.
        let generation = selectionGeneration
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self = self else { return }
                guard self.selectionGeneration == generation else {
                    return
                }

                if let item {
                    self.displayContent(for: item)
                } else {
                    // A programmatic clear caused by the displayed item being
                    // deleted must still blank the viewport; only transient
                    // selection churn is ignored.
                    if self.hasActiveSidebarChildViewport
                        && !userInitiatedInSidebar
                        && !self.displayedContentWasRemovedFromDisk {
                        mainSplitLogger.debug("sidebarDidSelectItem: Ignoring non-user selection clear while active child VC is displayed")
                        return
                    }
                    mainSplitLogger.info("sidebarDidSelectItem: Selection cleared, clearing viewer and inspector")
                    self.invalidateDisplayRequest()
                    self.cancelFASTQLoadIfNeeded(hideProgress: true, reason: "selection cleared")
                    self.viewerController.clearViewport(statusMessage: "No sequence selected")
                    self.inspectorController.beginViewMemoryVisit(for: nil) // nothing shows, so no item keeps a pick
                    self.inspectorController.clearSelection()
                }
            }
        }
        selectionDebounceWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: workItem)
    }

    public func sidebarDidSelectItems(_ items: [SidebarItem]) {
        // Cancel any pending debounced selection
        selectionDebounceWorkItem?.cancel()
        selectionDebounceWorkItem = nil

        // Increment generation counter
        selectionGeneration &+= 1

        invalidateDisplayRequest()
        // Filter to displayable items
        let displayableItems = items.filter { item in
            item.type != .folder && item.type != .project && item.type != .group
        }

        // Debounce all paths (including empty) to match sidebarDidSelectItem behavior
        let generation = selectionGeneration
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self = self, self.selectionGeneration == generation else { return }

                guard !displayableItems.isEmpty else {
                    self.invalidateDisplayRequest()
                    self.cancelFASTQLoadIfNeeded(hideProgress: true, reason: "multi-select containers only")
                    self.viewerController.clearViewport(statusMessage: "No sequence selected")
                    self.inspectorController.beginViewMemoryVisit(for: nil) // nothing shows, so no item keeps a pick
                    self.inspectorController.clearSelection()
                    return
                }

                if displayableItems.count == 1 {
                    self.displayContent(for: displayableItems[0])
                } else {
                    self.handleMultipleItemsSelected(displayableItems)
                }
            }
        }
        selectionDebounceWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: workItem)
    }

    public func sidebarDidRefreshSelectedItems(_ items: [SidebarItem]) {
        selectionDebounceWorkItem?.cancel()
        selectionDebounceWorkItem = nil
        selectionGeneration &+= 1

        let displayableItems = items.filter { item in
            item.type != .folder && item.type != .project && item.type != .group
        }
        guard !displayableItems.isEmpty else { return }

        if displayableItems.count == 1 {
            displayContent(for: displayableItems[0])
        } else {
            handleMultipleItemsSelected(displayableItems)
        }
    }

    /// Unified content dispatch - synchronous for reliability.
    ///
    /// This method handles all content display decisions synchronously,
    /// avoiding Swift Task issues that occur when called from notification handlers.
}
