// AppDelegate+FASTQBatchExportNames.swift - The names and the question of a FASTQ export of several datasets to one folder
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// BIO ruling 2026-12-14, Fault 1 (S1). A batch export named each file from its own bundle only and passed `--force`
// for any name that existed, so two datasets with one name (the amplicon child of two samples, `barcode01` of two
// demultiplex runs) wrote one file, and a file already in the folder was replaced with no question.

import Foundation
import LungfishIO
import LungfishKit
import LungfishWorkflow

extension AppDelegate {
    /// One dataset of a batch export, as the sidebar selection gives it.
    struct FASTQBatchExportSource: Sendable, Equatable {
        let bundleURL: URL
        let isDerived: Bool
        /// The sidebar item's title, which the summary alert names.
        let title: String
    }

    /// The user's answer to the question about files already in the folder.
    enum FASTQBatchExportAnswer: Sendable, Equatable {
        case replace
        case keepBoth
        case cancel
    }

    /// The one question asked before the first export, when a file of a target name is already in the folder.
    struct FASTQBatchExportQuestion: Sendable, Equatable {
        /// How many existing names the text lists before it says how many more there are.
        static let namesShown = 5

        /// The target names that already exist in the folder.
        let existingNames: [String]
        let folderName: String

        var title: String { "Replace Existing Files?" }
        var buttonTitles: [String] { ["Replace", "Keep Both", "Cancel"] }

        var message: String {
            let shown = existingNames.prefix(Self.namesShown).joined(separator: ", ")
            if existingNames.count == 1 {
                return "1 of the files to export already exists in \u{201C}\(folderName)\u{201D}: \(shown). "
                    + "Replace overwrites it. Keep Both saves the new file with a number added to the name."
            }
            let more = existingNames.count > Self.namesShown ? " and \(existingNames.count - Self.namesShown) more" : ""
            return "\(existingNames.count) of the files to export already exist in \u{201C}\(folderName)\u{201D}: \(shown)\(more). "
                + "Replace overwrites them. Keep Both saves the new files with a number added to the name."
        }
    }

    /// The file name of each dataset of a batch, in selection order.
    nonisolated static func fastqBatchExportFilenames(for sources: [FASTQBatchExportSource]) -> [String] {
        sources.map { fastqExportSuggestedFilename(bundleURL: $0.bundleURL, isDerived: $0.isDerived) }
    }

    /// Exports the datasets of a batch into `folderURL`, one after another. Returns nil when the user cancelled.
    @MainActor
    static func runFASTQBatchExport(
        sources: [FASTQBatchExportSource],
        folderURL: URL,
        ask: @MainActor (FASTQBatchExportQuestion) async -> FASTQBatchExportAnswer,
        runner makeRunner: @MainActor () -> CLIViewerExportRunner = { CLIViewerExportRunner() },
        routeContext: OperationRouteContext? = nil,
        reporter: any OperationReporting = OperationCenter.shared,
        environmentAdditions: [String: String] = [:]
    ) async -> [FASTQBundleExportResult]? {
        let names = fastqBatchExportFilenames(for: sources)
        let exports = zip(sources, names).map { source, name in
            FASTQBundleExport(
                bundleURL: source.bundleURL, outputURL: folderURL.appendingPathComponent(name),
                isDerived: source.isDerived, title: source.title
            )
        }
        return await runFASTQBundleExports(
            exports, runner: makeRunner, routeContext: routeContext, reporter: reporter,
            environmentAdditions: environmentAdditions
        )
    }
}
