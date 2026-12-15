// ProjectDeletionConfirmationText.swift - The words of the Move to Trash confirmation
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// The block of the confirmation that lists the results stored inside the selected bundles.
///
/// The first `previewLimit` results show, each on a line of its sidebar title, and "and <k> more." counts the rest.
package struct ProjectDeletionNestedResultsPresentation: Equatable, Sendable {
    package let nestedResults: [ProjectDeletionNestedResult]
    package let previewLimit: Int

    package init(nestedResults: [ProjectDeletionNestedResult], previewLimit: Int = 10) {
        self.nestedResults = nestedResults
        self.previewLimit = max(0, previewLimit)
    }

    package var count: Int {
        nestedResults.count
    }

    package var isTruncated: Bool {
        nestedResults.count > previewLimit
    }

    package var overflowLine: String? {
        guard isTruncated else { return nil }
        return "and \(nestedResults.count - previewLimit) more."
    }

    /// The block as text, or nil when no result is nested. A heading names the selected bundle before its first
    /// line, so a selection of several bundles says which one holds which results.
    package var blockText: String? {
        guard !nestedResults.isEmpty else { return nil }
        let totals = Dictionary(grouping: nestedResults, by: \.containerURL).mapValues(\.count)
        var lines: [String] = []
        var headingContainer: URL?
        for result in nestedResults.prefix(previewLimit) {
            if headingContainer != result.containerURL {
                let name = result.containerName
                lines.append(
                    totals[result.containerURL] == 1
                        ? "This result is stored inside “\(name)” and goes to the Trash with it:"
                        : "These results are stored inside “\(name)” and go to the Trash with it:"
                )
                headingContainer = result.containerURL
            }
            lines.append(result.title)
        }
        if let overflowLine {
            lines.append(overflowLine)
        }
        return lines.joined(separator: "\n")
    }
}

/// The title and text of the Move to Trash confirmation, built apart from the alert so that a test reads the words.
package struct ProjectDeletionConfirmationText: Equatable, Sendable {
    /// "Move to Trash", or "Move Items With Dependencies to Trash?" when something outside the selection depends on it.
    package let messageText: String
    package let informativeText: String
    /// The dependents block, nil when nothing outside the selection depends on it.
    package let dependents: ProjectDeletionDependencyListPresentation?

    package init(
        selectedTitles: [String],
        impact: ProjectDeletionImpact?,
        projectURL: URL?,
        nestedPreviewLimit: Int = 10
    ) {
        let itemCount = selectedTitles.count
        var text: String
        if let impact, impact.hasDependents {
            let presentation = ProjectDeletionDependencyListPresentation(
                dependentURLs: impact.dependentURLs,
                projectURL: projectURL
            )
            let dependentCount = presentation.count
            let selectedText = itemCount == 1 ? "\"\(selectedTitles[0])\"" : "\(itemCount) selected items"
            let preview = presentation.previewLines.joined(separator: "\n")
            let overflow = presentation.overflowLine.map { "\n\($0)" } ?? ""

            messageText = "Move Items With Dependencies to Trash?"
            text = """
            Moving \(selectedText) to the Trash will break provenance for \(dependentCount) dependent project item\(dependentCount == 1 ? "" : "s").

            Dependent items:
            \(preview)\(overflow)
            """
            dependents = presentation
        } else {
            messageText = "Move to Trash"
            text = itemCount == 1
                ? "Are you sure you want to move \"\(selectedTitles[0])\" to the Trash?"
                : "Are you sure you want to move \(itemCount) items to the Trash?"
            dependents = nil
        }

        let nested = ProjectDeletionNestedResultsPresentation(
            nestedResults: impact?.nestedResults ?? [],
            previewLimit: nestedPreviewLimit
        )
        if let block = nested.blockText {
            text += "\n\n" + block
        }
        informativeText = text
    }
}
