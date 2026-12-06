// OperationsPanelScope.swift - The project an Operations panel lists, and one panel per project window (GH37)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishKit
import os

/// The project an Operations panel lists, or none for the panel of every row.
///
/// A panel with a project lists a row that names that project or names no project, such as a plugin or database
/// install. This is the rule of the window-close warning (``OperationCenter/activeItems(forProjectURL:)``): a row
/// with no route context belongs to every window, so a missing context never hides a row.
struct OperationsPanelScope: Equatable {
    /// The project's URL with its symlinks resolved, or nil for the panel of every row.
    let projectURL: URL?

    /// The panel shown when no project window is open. It lists every row.
    static let allProjects = OperationsPanelScope(projectURL: nil)

    init(projectURL: URL?) {
        self.projectURL = projectURL.map { Self.resolvedURL(of: $0) }
    }

    /// Whether the panel lists `item`. Resolved paths are compared, so neither a trailing slash nor a symlink, such as
    /// one a re-attached search was recorded through, splits one project in two.
    func shows(_ item: OperationCenter.Item) -> Bool {
        guard let projectURL, let itemProjectURL = item.routeContext?.projectURL else { return true }
        return Self.resolvedURL(of: itemProjectURL).path == projectURL.path
    }

    /// `url` standardized with its symlinks resolved, remembered by its standardized path. A panel filters every row
    /// on every row change, so each project folder is resolved once, not once per row per change.
    static func resolvedURL(of url: URL) -> URL {
        let key = url.standardizedFileURL.path
        if let known = resolvedURLs.withLock({ $0[key] }) { return known }
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
        resolvedURLs.withLock { $0[key] = resolved }
        return resolved
    }

    private static let resolvedURLs = OSAllocatedUnfairLock(initialState: [String: URL]())

    /// The rows of `items` the panel lists, in the center's order.
    func items(in items: [OperationCenter.Item]) -> [OperationCenter.Item] {
        projectURL == nil ? items : items.filter(shows)
    }

    /// Whether `change` can move a row of a panel that listed `previous` and now lists `latest`. A change to another
    /// project's row moves none, so the panel neither edits its table nor reloads it.
    func listsChange(
        _ change: OperationCenter.Change, previous: [OperationCenter.Item], latest: [OperationCenter.Item]
    ) -> Bool {
        guard projectURL != nil, previous.map(\.id) == latest.map(\.id) else { return true }
        switch change {
        case .inserted(let id, _), .updated(let id, _): return latest.contains { $0.id == id }
        case .removed(let ids): return previous.contains { ids.contains($0.id) }
        case .reloaded: return true
        }
    }

    /// Whether the panel lists a finished row, one Clear Completed would clear.
    @MainActor
    func hasFinishedRow(in center: OperationCenter = .shared) -> Bool {
        center.items.contains(where: clearsOnClearCompleted)
    }

    /// Clears the finished rows the panel lists, finished rows of no project among them, and no other project's row.
    /// The panel of every row clears only rows of no project, so it changes no project's saved list (SWIFT O4). Each
    /// row goes through `clearItem`, which forgets a saved row (vote V2), and an Interrupted row whose partial output
    /// is still on disk stays (vote V1).
    @MainActor
    func clearCompleted(in center: OperationCenter = .shared) {
        for item in center.items where clearsOnClearCompleted(item) { center.clearItem(id: item.id) }
    }

    /// Whether Clear Completed in this panel clears `item`.
    @MainActor
    func clearsOnClearCompleted(_ item: OperationCenter.Item) -> Bool {
        guard item.state.hasEnded, !InterruptedAnalysisRunDiscovery.keepsPartialOutput(item) else { return false }
        return projectURL == nil ? item.routeContext?.projectURL == nil : shows(item)
    }
}

/// One Operations panel for each project window, keyed by the window's ``WindowStateScope`` id. A panel closes and is
/// dropped when its project window closes. Opening the project again gives a new panel that lists its rows again,
/// since rows match by project URL.
@MainActor
final class OperationsPanelRegistry {
    static let shared = OperationsPanelRegistry()

    private(set) var panels: [UUID: OperationsPanelController] = [:]
    private var closeObservers: [UUID: NSObjectProtocol] = [:]

    /// The panel of the project window `windowScopeID`, made the first time it is asked for.
    func panel(
        forWindowScopeID windowScopeID: UUID, scope: OperationsPanelScope, projectWindow: NSWindow
    ) -> OperationsPanelController {
        if let panel = panels[windowScopeID] {
            if panel.scope.projectURL?.path == scope.projectURL?.path { return panel }
            dropPanel(forWindowScopeID: windowScopeID)
        }
        let panel = OperationsPanelController(scope: scope)
        panels[windowScopeID] = panel
        closeObservers[windowScopeID] = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: projectWindow, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.dropPanel(forWindowScopeID: windowScopeID) }
        }
        return panel
    }

    /// Closes and drops the panel of a project window that closes.
    func dropPanel(forWindowScopeID windowScopeID: UUID) {
        if let observer = closeObservers.removeValue(forKey: windowScopeID) {
            NotificationCenter.default.removeObserver(observer)
        }
        panels.removeValue(forKey: windowScopeID)?.close()
    }
}

extension AppDelegate {
    /// The panel Operations > Show Operations Panel shows. With an Operations panel in front, that panel. Otherwise
    /// the panel of `target`, the project window in front, made once. With no project window open, or a window with
    /// no project, the one panel of every row (``operationsPanelController``).
    func operationsPanel(for target: MainWindowController?, keyWindow: NSWindow?) -> OperationsPanelController {
        if let shown = keyWindow?.windowController as? OperationsPanelController { return shown }
        if let target, let projectWindow = target.window,
           let projectURL = currentOperationRouteContext(for: target)?.projectURL {
            return OperationsPanelRegistry.shared.panel(
                forWindowScopeID: target.projectSession.windowStateScope.id,
                scope: OperationsPanelScope(projectURL: projectURL), projectWindow: projectWindow)
        }
        let panel = operationsPanelController ?? OperationsPanelController()
        operationsPanelController = panel
        return panel
    }

    /// After `controller` opens another project in place. The window keeps its scope id, so its panel still lists the
    /// old project: drop it, and show the new project's panel when the old one was shown.
    func replaceOperationsPanelAfterProjectSwitch(in controller: MainWindowController) {
        let scopeID = controller.projectSession.windowStateScope.id
        guard let panel = OperationsPanelRegistry.shared.panels[scopeID] else { return }
        let scope = OperationsPanelScope(projectURL: currentOperationRouteContext(for: controller)?.projectURL)
        guard panel.scope.projectURL?.path != scope.projectURL?.path else { return }
        let wasShown = panel.window?.isVisible == true
        let frame = panel.window?.frame
        OperationsPanelRegistry.shared.dropPanel(forWindowScopeID: scopeID)
        guard wasShown else { return }
        // The new project's panel takes the old one's place and size, and the project window keeps the keyboard.
        let replacement = operationsPanel(for: controller, keyWindow: nil)
        if let frame { replacement.window?.setFrame(frame, display: false) }
        replacement.window?.orderFront(nil)
    }

    /// The rows Operations > Clear Completed Operations acts on: those of the Operations panel in front, else those
    /// of the project window in front, else every row. The UI-test seed keeps its clear of every row.
    func operationsMenuScope() -> OperationsPanelScope {
        if let panel = NSApp?.keyWindow?.windowController as? OperationsPanelController { return panel.scope }
        guard let target = targetMainWindowController(routeContext: nil) else { return .allProjects }
        return OperationsPanelScope(projectURL: currentOperationRouteContext(for: target)?.projectURL)
    }
}
