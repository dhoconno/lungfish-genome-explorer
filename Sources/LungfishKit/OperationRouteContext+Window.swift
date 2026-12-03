// OperationRouteContext+Window.swift - Find a project window's route context from any view
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit

/// A window controller that knows which project its window shows. LungfishApp's `MainWindowController` conforms,
/// so a view in any module reaches its project window's context with ``OperationRouteContext/forWindow(_:)``.
@MainActor
public protocol OperationRouteContextProviding: AnyObject {
    /// The project and window the controller's window shows, or nil when it shows none yet.
    var operationRouteContext: OperationRouteContext? { get }
}

extension OperationRouteContext {
    /// The context of the project window that holds `window`, to pass as `routeContext:` to
    /// ``OperationCenter/begin(title:detail:operationType:targetBundleURL:additionalLockedBundleURLs:startedAt:cliCommand:workflowRunID:routeContext:onCancel:)``,
    /// so the row lists in that project's Operations panel and no other.
    ///
    /// The lookup starts at `window` and climbs to the window a sheet hangs from, then to the window a child hangs
    /// from, until it reaches a window whose controller is an ``OperationRouteContextProviding``. A plain window,
    /// or no window, gives nil. Read it when the person acts, before the first `await` or completion handler, and
    /// pass the value on, because a view can leave its window while a save panel or a lookup runs.
    @MainActor
    public static func forWindow(_ window: NSWindow?) -> OperationRouteContext? {
        var current = window
        while let candidate = current {
            if let provider = candidate.windowController as? OperationRouteContextProviding {
                return provider.operationRouteContext
            }
            current = candidate.sheetParent ?? candidate.parent
        }
        return nil
    }
}
