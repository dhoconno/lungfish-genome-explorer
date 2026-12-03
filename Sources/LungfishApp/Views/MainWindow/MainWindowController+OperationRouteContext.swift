// MainWindowController+OperationRouteContext.swift - The project window names its project for the Operations panel
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import LungfishKit

/// A project window gives `OperationRouteContext.forWindow(_:)` the context of its split controller, the same one
/// the sidebar, viewer and inspector pass to `OperationCenter.begin`, so a view in any module can route its rows.
extension MainWindowController: OperationRouteContextProviding {
    public var operationRouteContext: OperationRouteContext? {
        mainSplitViewController?.operationRouteContext
    }
}
