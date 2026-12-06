// OperationCenter+TrimPolicy.swift - Which finished rows the Operations list keeps (issue 37, plan H10)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

extension OperationCenter {
    /// The rows a trim keeps, in the order it writes them: every row that has not ended, in the list's order, then
    /// every finished row of a project and the `limit` newest finished rows of no project, newest first. A project's
    /// rows are saved and stay until a person clears them, so the trim never drops one. Rows of no project, such as an
    /// install, are never saved, so their cap keeps the list from growing. A restored row carries the opening session's
    /// `routeContext`, so it counts as its project's row.
    static func trimmedItems(_ items: [Item], finishedRowsOfNoProject limit: Int = 20) -> [Item] {
        var keptOfNoProject = 0
        let finished = items
            .filter { $0.state.hasEnded }
            .sorted { ($0.finishedAt ?? .distantPast) > ($1.finishedAt ?? .distantPast) }
            .filter { item in
                guard item.routeContext?.projectURL == nil else { return true }
                keptOfNoProject += 1
                return keptOfNoProject <= limit
            }
        return items.filter { !$0.state.hasEnded } + finished
    }
}
