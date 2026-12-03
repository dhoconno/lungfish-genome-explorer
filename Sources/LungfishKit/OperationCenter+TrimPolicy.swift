// OperationCenter+TrimPolicy.swift - Which finished rows the Operations list keeps (GH37-TRIM-PER-PROJECT)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

extension OperationCenter {
    /// The rows a trim keeps, in the order it writes them: every row that has not ended, in the list's order, then
    /// each project's `limit` newest finished rows, newest first. The cap counts finished rows only, and counts each
    /// project apart, with the rows of no project as one group, so running work never empties the list of finished
    /// rows and one project's runs never push another project's rows out of its panel.
    static func trimmedItems(_ items: [Item], finishedRowsPerProject limit: Int = 20) -> [Item] {
        var keptPerProject: [String?: Int] = [:]
        let finished = items
            .filter { $0.state.hasEnded }
            .sorted { ($0.finishedAt ?? .distantPast) > ($1.finishedAt ?? .distantPast) }
            .filter { item in
                let project = item.routeContext?.projectURL?.standardizedFileURL.path
                keptPerProject[project, default: 0] += 1
                return keptPerProject[project, default: 0] <= limit
            }
        return items.filter { !$0.state.hasEnded } + finished
    }
}
