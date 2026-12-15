// FASTQOperationDialogState+NestedResult.swift - The words that say where a one-sample result appears
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

extension FASTQOperationDialogState {
    /// The words that stand in place of the Output Strategy choice when the run's one result nests under its sample
    /// (``FASTQOperationPlanner/nestedResultParent(for:)``), or nil when the choice shows. A run of several inputs keeps
    /// the choice, and so does a FASTA input, as the planner keeps its launch's folder.
    var nestedResultNote: String? {
        guard selectedToolID.nestsSingleInputResult, !isFASTAInputMode, selectedInputURLs.count == 1,
              let input = selectedInputURLs.first, FASTQBundle.isBundleURL(input) else { return nil }
        return "The result appears under \(Self.sidebarName(of: input)) in the sidebar."
    }

    /// The name the sidebar gives `bundle`: a result in a `derivatives/` folder shows its operation, as
    /// `SidebarProjectScanner` titles it, and any other bundle its folder name without the extension.
    static func sidebarName(of bundle: URL) -> String {
        if bundle.deletingLastPathComponent().lastPathComponent == FASTQBundle.derivativesDirectoryName,
           let manifest = FASTQBundle.loadDerivedManifest(in: bundle) {
            return manifest.operation.displaySummary
        }
        return bundle.deletingPathExtension().lastPathComponent
    }
}
