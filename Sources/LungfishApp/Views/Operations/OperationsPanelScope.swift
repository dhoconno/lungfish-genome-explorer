// OperationsPanelScope.swift - The project an Operations panel lists, and one panel per project window (GH37)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishKit

/// The project an Operations panel lists, or none for the panel of every row.
///
/// A panel with a project lists a row that names that project or names no project, such as a plugin or database
/// install. This is the rule of the window-close warning (``OperationCenter/activeItems(forProjectURL:)``): a row
/// with no route context belongs to every window, so a missing context never hides a row.
struct OperationsPanelScope: Equatable {
    /// The project's standardized URL, or nil for the panel of every row.
    let projectURL: URL?

    /// The panel shown when no project window is open. It lists every row.
    static let allProjects = OperationsPanelScope(projectURL: nil)

    init(projectURL: URL?) {
        self.projectURL = projectURL?.standardizedFileURL
    }

    /// Whether the panel lists `item`. Paths are compared, so a trailing slash does not split one project in two.
    func shows(_ item: OperationCenter.Item) -> Bool {
        guard let projectURL, let itemProjectURL = item.routeContext?.projectURL else { return true }
        return itemProjectURL.standardizedFileURL.path == projectURL.path
    }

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
        if let panel = panels[windowScopeID] { return panel }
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
}
