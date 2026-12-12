// WorkflowOperationDialogState+Display.swift - Display text of the selected reads, folders, output and tool in the Workflow Operations dialog
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Moved out of WorkflowOperationDialogState.swift with no change to a line (lane FILESPLIT), so that file falls
// back under its row in scripts/ratchets/file-size.baseline.

import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow
import LungfishWorkflowTwelveS
import Observation

extension WorkflowOperationDialogState {

    var datasetLabel: String {
        if let label = rnaSeqDatasetLabel { return label }
        guard !selectedReadURLs.isEmpty else { return "No read bundles selected" }
        if selectedReadURLs.count == 1 {
            return selectedReadURLs[0].lastPathComponent
        }
        return "\(selectedReadURLs.count) read bundles selected"
    }

    var selectedReferenceDisplay: String {
        guard let selectedReferenceURL else { return "No reference selected" }
        return Self.displayPath(for: selectedReferenceURL, relativeTo: projectURL)
    }

    var selectedGuideDisplay: String {
        guard let selectedGuideURL else { return "No guide selected" }
        return Self.displayPath(for: selectedGuideURL, relativeTo: projectURL)
    }

    /// Whether the standardized combine-locked multi-bundle picker should
    /// render for the selected tool (MB-4). Imported workflow packages are
    /// excluded: they reject N>1 bundles outright (see
    /// validation above) rather than pooling them, so "combine" would
    /// misrepresent that tool's actual behavior.
    var showsMultiBundleRunModePicker: Bool {
        if case .workflowPackage = selectedTool?.kind { return false }
        return true
    }

    var selectedReadsDisplay: String {
        if let sidebarInputSelection {
            return sidebarInputSelection.summaryText(includeSubfolders: includeSubfolderBundles)
        }
        guard !selectedReadURLs.isEmpty else { return "No read bundles selected" }
        return selectedReadURLs
            .map { Self.displayPath(for: $0, relativeTo: projectURL) }
            .joined(separator: ", ")
    }

    var folderSubfolderNoticeText: String? {
        sidebarInputSelection?.subfolderSummaryText
    }

    var folderDuplicateNoticeText: String? {
        sidebarInputSelection?.duplicateSummaryText(includeSubfolders: includeSubfolderBundles)
    }

    var folderEmptyNoticeText: String? {
        sidebarInputSelection?.emptyFolderSummaryText
    }

    var resolvedReadDetailRows: [WorkflowSidebarInputSelection.DetailRow] {
        if let sidebarInputSelection {
            return sidebarInputSelection.detailRows(includeSubfolders: includeSubfolderBundles)
        }
        return selectedReadURLs.map {
            WorkflowSidebarInputSelection.DetailRow(
                url: $0,
                displayPath: Self.displayPath(for: $0, relativeTo: projectURL)
            )
        }
    }

    var outputDirectoryDisplay: String {
        guard let outputDirectoryURL else { return "No output directory selected" }
        return Self.displayPath(for: outputDirectoryURL, relativeTo: projectURL)
    }

    var twelveSSampleMetadataDisplay: String {
        guard let twelveSSampleMetadataURL else { return "No analysis metadata selected" }
        return Self.displayPath(for: twelveSSampleMetadataURL, relativeTo: projectURL)
    }

    func referenceURLForSelectedTool() -> URL? {
        selectedReferenceURL
    }

    var selectedToolSummary: String {
        selectedTool?.subtitle ?? "Select a workflow to configure."
    }

}
