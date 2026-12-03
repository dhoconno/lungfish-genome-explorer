// OperationResultNavigation.swift - Route completed operation results to their project viewer
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishCore
import LungfishIO
import LungfishKit

/// Selects a completed operation's persisted result in the originating project window.
///
/// Operation targets and loose exported files are deliberately excluded. `bundleURLs`
/// is the OperationCenter contract for final results. Some older producers publish a
/// native result package through `outputURLs`, so those URLs qualify only when the
/// sidebar's shared package classifier recognizes them. `targetBundleURL` may only
/// identify the source being locked during an in-place operation.
@MainActor
enum OperationResultNavigation {
    static func resultURL(
        for item: OperationCenter.Item,
        fileManager: FileManager = .default
    ) -> URL? {
        guard item.state == .completed else { return nil }
        let nativeOutputBundles = item.outputURLs.filter { url in
            SidebarProjectScanner.isNativePackage(url) || isBlastResultFolder(url, fileManager: fileManager)
        }
        return (item.bundleURLs + nativeOutputBundles).lazy
            .map(\.standardizedFileURL)
            .first { url in
                guard fileManager.fileExists(atPath: url.path) else { return false }
                guard let projectURL = item.routeContext?.projectURL else { return true }
                return isURL(url, inside: projectURL)
            }
    }

    static func canNavigate(to item: OperationCenter.Item) -> Bool {
        resultURL(for: item) != nil
    }

    /// Resolves the exact originating window first. If that window has since
    /// closed, an explicit Results click may use another open window for the
    /// same project. A projectless stale route never falls back globally. A row
    /// begun with no route, as every BLAST row is, goes to the window of the
    /// project that holds its result.
    static func targetController(
        for item: OperationCenter.Item,
        appDelegate: AppDelegate? = .shared
    ) -> MainWindowController? {
        guard let appDelegate else { return nil }
        // A row begun with no route (every BLAST row) goes to the window of the project that holds its result,
        // never to whichever window is key (ROW12).
        if item.routeContext == nil, let project = resultURL(for: item).flatMap(ProjectTempDirectory.findProjectRoot) {
            return appDelegate.controller(forProjectURL: project)
        }
        if let exact = appDelegate.targetMainWindowController(routeContext: item.routeContext) {
            return exact
        }
        guard let projectURL = item.routeContext?.projectURL else { return nil }
        let projectRoute = OperationRouteContext(projectURL: projectURL, windowStateScopeID: nil)
        return appDelegate.targetMainWindowController(routeContext: projectRoute)
    }

    /// Reloads the existing project sidebar, selects the result, and raises that window.
    /// No import or document-open path is used, so this cannot create duplicate project data.
    @discardableResult
    static func navigate(to item: OperationCenter.Item) async -> Bool {
        guard let controller = targetController(for: item),
              let sidebar = controller.mainSplitViewController?.sidebarController,
              await selectResult(of: item, in: sidebar) else {
            return false
        }
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    /// Reloads `sidebar` and selects the item's result, or the nearest folder above it that the sidebar lists. The walk
    /// stops at the route's project, or, for a row with no route, at the `.lungfish` folder that holds the result (ROW12).
    /// A test calls this with a real sidebar, since `navigate(to:)` reaches its window only through `AppDelegate.shared`.
    static func selectResult(of item: OperationCenter.Item, in sidebar: SidebarViewController) async -> Bool {
        guard let resultURL = resultURL(for: item) else { return false }
        await sidebar.reloadFromFilesystemAsync(notifyUnchangedSelectionRefresh: true)?.value
        // The search's record is read here, off the main actor (SWIFT 2), so the pick and the handoff below run in one
        // main-actor turn and the sidebar's selection pause cannot show the result between them.
        var search: SavedBlastSearch?
        if isBlastResultFolder(resultURL, fileManager: .default) {
            search = await savedBlastSearchOffMain(in: resultURL)
        }
        let projectURL = item.routeContext?.projectURL ?? ProjectTempDirectory.findProjectRoot(resultURL)
        guard selectNearestListedCandidate(from: resultURL, upTo: projectURL, select: {
            sidebar.selectItem(forURL: $0, explicit: true)
        }) else { return false }
        if let search {
            showBlastSearch(search, in: resultURL, selectedIn: sidebar)
        }
        return true
    }

    /// What the Kraken 2 view needs from a saved search's record.
    typealias SavedBlastSearch = (taxId: Int, sample: String?, result: BlastVerificationResult)

    /// The record of the search in `folder`, read off the main actor, or nil when it does not read.
    @concurrent nonisolated private static func savedBlastSearchOffMain(in folder: URL) async -> SavedBlastSearch? {
        let url = folder.appendingPathComponent(BlastSubmissionRecord.recordFileName)
        guard let record = try? BlastSubmissionRecord.load(url) else { return nil }
        return (record.lineage.taxId ?? record.result.taxId, record.lineage.sample, record.result)
    }

    /// A BLAST search saved inside a Kraken 2 result climbs to that result, whose view then picks the searched taxon and
    /// shows this search in the BLAST Results tab (GH39). A view of that result already shown takes it. Otherwise the
    /// sidebar shows its new pick now, as it shows an unchanged pick on a rescan, rather than after its pause.
    private static func showBlastSearch(
        _ search: SavedBlastSearch, in folder: URL, selectedIn sidebar: SidebarViewController
    ) {
        guard let split = sidebar.selectionDelegate as? MainSplitViewController,
              let picked = sidebar.selectedItems().first?.url,
              ClassifierDatabaseRouter.route(for: picked)?.analysisID == .kraken2 else { return }
        if split.viewerController.taxonomyViewController?.showSavedBlastSearch(
            search.result, taxId: search.taxId, sample: search.sample, in: folder
        ) == true { return }
        split.sidebarDidRefreshSelectedItems(sidebar.selectedItems())
        split.viewerController.taxonomyViewController?.showSavedBlastSearch(
            search.result, taxId: search.taxId, sample: search.sample, in: folder
        )
    }

    /// Asks `select` for the result's own row, then for each folder above it below the project, and stops at the
    /// first the sidebar lists (OPS-RESULTS-BLAST-ANCESTOR). The closure stands for the sidebar in tests.
    static func selectNearestListedCandidate(
        from resultURL: URL,
        upTo projectURL: URL?,
        select: (URL) -> Bool
    ) -> Bool {
        selectionCandidates(from: resultURL, upTo: projectURL).contains(where: select)
    }

    /// The result's own URL, then each parent folder below the project, nearest first. A route with no project, or a
    /// result outside the project, yields the result alone, so the walk never climbs into another project's folders.
    static func selectionCandidates(from resultURL: URL, upTo projectURL: URL?) -> [URL] {
        let result = resultURL.standardizedFileURL
        guard let projectURL else { return [result] }
        let insideProject = projectURL.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        var candidates = [result]
        var current = result
        while true {
            let parent = current.deletingLastPathComponent().standardizedFileURL
            guard parent.resolvingSymlinksInPath().path.hasPrefix(insideProject) else { break }
            candidates.append(parent)
            current = parent
        }
        return candidates
    }

    /// The folder of a BLAST search that collected its record (`blast submit` writes `blast-result.json` last). A BLAST
    /// row completes with this folder, the result the viewer's own BLAST Results button reads (OPS-RESULTS-BUTTON).
    private static func isBlastResultFolder(_ url: URL, fileManager: FileManager) -> Bool {
        fileManager.fileExists(atPath: url.appendingPathComponent(BlastSubmissionRecord.recordFileName).path)
    }

    private static func isURL(_ url: URL, inside directory: URL) -> Bool {
        let child = url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let parent = directory.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        return child.count >= parent.count && child.starts(with: parent)
    }
}
