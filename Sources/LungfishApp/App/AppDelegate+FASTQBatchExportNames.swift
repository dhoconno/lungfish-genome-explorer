// AppDelegate+FASTQBatchExportNames.swift - The names and the question of a FASTQ export of several datasets to one folder
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// BIO ruling 2026-12-14, Fault 1 (S1). A batch export named each file from its own bundle only and passed `--force`
// for any name that existed, so two datasets with one name (the amplicon child of two samples, `barcode01` of two
// demultiplex runs) wrote one file, and a file already in the folder was replaced with no question.
//
// The rule now. The names of the whole batch are worked out before any export starts, by pure functions.
// - A derived bundle inside another bundle, under its `derivatives/` or `demux/` folder, is named
//   `<containing sample or run>-<own base name>.fastq.gz`, through every level of nesting. So the amplicon child of
//   sample S1 is `S1-amplicon-cap-n1000.fastq.gz` and barcode01 of run RunA is `RunA-barcode01.fastq.gz`.
// - A name still repeated in the batch gets `-2`, `-3` before the extension, in selection order.
// - Before the first export, one question asks about the target names that already exist in the folder. `--force` is
//   passed only for a file the user chose to replace.
// A single export goes through the save panel and keeps its own name.

import AppKit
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

        /// The title of the sheet's button for this answer.
        var buttonTitle: String {
            switch self {
            case .replace: return "Replace"
            case .keepBoth: return "Keep Both"
            case .cancel: return "Cancel"
            }
        }
    }

    /// The one question asked before the first export, when a file of a target name is already in the folder.
    struct FASTQBatchExportQuestion: Sendable, Equatable {
        /// How many existing names the text lists before it says how many more there are.
        static let namesShown = 5

        /// The answers in the order the sheet adds its buttons. NSAlert makes the first button the Return button and
        /// the button titled Cancel the Escape button, so Keep Both is first and a stray Return never replaces a file.
        /// Replace is last, which puts it on the far left of the sheet and apart from the Return button.
        static let answersInButtonOrder: [FASTQBatchExportAnswer] = [.keepBoth, .cancel, .replace]

        /// The answer for the button at `index`, counting from the first button added. Any other index is Cancel.
        static func answer(forButtonIndex index: Int) -> FASTQBatchExportAnswer {
            answersInButtonOrder.indices.contains(index) ? answersInButtonOrder[index] : .cancel
        }

        /// The target names that already exist in the folder.
        let existingNames: [String]
        let folderName: String

        var title: String { "Replace Existing Files?" }
        var buttonTitles: [String] { Self.answersInButtonOrder.map(\.buttonTitle) }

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

    // MARK: - Names

    /// The bundle that holds `bundleURL` under its `derivatives/` or `demux/` (`demux-2/`, ...) folder, or nil.
    private nonisolated static func containingFASTQBundle(of bundleURL: URL) -> URL? {
        let folder = bundleURL.deletingLastPathComponent()
        let name = folder.lastPathComponent
        guard name == FASTQBundle.derivativesDirectoryName || FASTQBundle.demultiplexOutputOrdinal(of: name) != nil else {
            return nil
        }
        let container = folder.deletingLastPathComponent()
        return container.pathExtension == FASTQBundle.directoryExtension ? container : nil
    }

    /// `<containing sample or run>-<own base name>`, through every level of nesting, so a result made from an
    /// amplicon child is named from its sample too. A bundle that holds no other bundle's name is its own base name.
    nonisolated static func fastqBatchExportStem(of bundleURL: URL) -> String {
        var parts = [FASTQBundle.deriveBaseName(from: bundleURL)]
        var current = bundleURL
        for _ in 0..<8 {
            guard let container = containingFASTQBundle(of: current) else { break }
            parts.insert(FASTQBundle.deriveBaseName(from: container), at: 0)
            current = container
        }
        return parts.joined(separator: "-")
    }

    /// The name one dataset would take in a batch, before the batch's repeats are numbered. A bundle that does not
    /// sit inside another keeps the name a single export suggests.
    nonisolated static func fastqBatchExportBaseFilename(bundleURL: URL, isDerived: Bool) -> String {
        if isDerived, containingFASTQBundle(of: bundleURL) != nil {
            return fastqBatchExportStem(of: bundleURL) + ".fastq.gz"
        }
        return fastqExportSuggestedFilename(bundleURL: bundleURL, isDerived: isDerived)
    }

    /// A file name split before its FASTQ extension, such as `S1-amplicon` and `.fastq.gz`.
    private nonisolated static func splitFASTQFilename(_ name: String) -> (stem: String, ext: String) {
        let stem = FASTQBundle.deriveBaseName(from: URL(fileURLWithPath: name))
        return (stem, String(name.dropFirst(stem.count)))
    }

    /// `name` with `-2`, `-3` added before its extension, the first one `isTaken` does not refuse.
    private nonisolated static func numberedFilename(_ name: String, isTaken: (String) -> Bool) -> String {
        let (stem, ext) = splitFASTQFilename(name)
        var ordinal = 2
        var candidate = "\(stem)-\(ordinal)\(ext)"
        while isTaken(candidate) {
            ordinal += 1
            candidate = "\(stem)-\(ordinal)\(ext)"
        }
        return candidate
    }

    /// The file name of each dataset of a batch, in selection order. No two names are alike, with case ignored since
    /// a project folder is often on a volume that ignores it. The first dataset keeps a name and a repeat gets
    /// `-2`, `-3` before the extension.
    nonisolated static func fastqBatchExportFilenames(for sources: [FASTQBatchExportSource]) -> [String] {
        let natural = sources.map { fastqBatchExportBaseFilename(bundleURL: $0.bundleURL, isDerived: $0.isDerived) }
        var reserved = Set(natural.map { $0.lowercased() })
        var seen = Set<String>()
        return natural.map { name in
            if seen.insert(name.lowercased()).inserted { return name }
            let numbered = numberedFilename(name) { reserved.contains($0.lowercased()) }
            reserved.insert(numbered.lowercased())
            return numbered
        }
    }

    /// The names after a Keep Both answer. A name that exists gets `-2`, `-3` until it is free in the folder and
    /// unused by the rest of the batch. A name that does not exist stays.
    nonisolated static func fastqBatchExportKeepBothNames(_ names: [String], exists: (String) -> Bool) -> [String] {
        var taken = Set(names.map { $0.lowercased() })
        return names.map { name in
            guard exists(name) else { return name }
            let numbered = numberedFilename(name) { exists($0) || taken.contains($0.lowercased()) }
            taken.insert(numbered.lowercased())
            return numbered
        }
    }

    // MARK: - The batch

    /// Exports the datasets of a batch into `folderURL`, one after another. The names are worked out first. When a
    /// file of a target name is already in the folder, `ask` is called once, and `--force` is passed only for a file
    /// the answer Replace chose. Returns nil when the user cancelled, with no row begun.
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
        var names = fastqBatchExportFilenames(for: sources)
        let fileManager = FileManager.default
        let exists: (String) -> Bool = { fileManager.fileExists(atPath: folderURL.appendingPathComponent($0).path) }
        let existing = names.filter(exists)
        var replaced = Set<String>()
        if !existing.isEmpty {
            let question = FASTQBatchExportQuestion(existingNames: existing, folderName: folderURL.lastPathComponent)
            switch await ask(question) {
            case .cancel: return nil
            case .replace: replaced = Set(existing)
            case .keepBoth: names = fastqBatchExportKeepBothNames(names, exists: exists)
            }
        }
        let exports = zip(sources, names).map { source, name in
            FASTQBundleExport(
                bundleURL: source.bundleURL, outputURL: folderURL.appendingPathComponent(name),
                isDerived: source.isDerived, title: source.title, replacesExisting: replaced.contains(name)
            )
        }
        return await runFASTQBundleExports(
            exports, runner: makeRunner, routeContext: routeContext, reporter: reporter,
            environmentAdditions: environmentAdditions
        )
    }

    // MARK: - Sheets

    /// Asks the replace question as a sheet on `window`. Keep Both is the Return button, Escape answers Cancel, and
    /// Replace is marked as the destructive choice.
    @MainActor
    static func askFASTQBatchReplaceQuestion(
        _ question: FASTQBatchExportQuestion,
        window: NSWindow
    ) async -> FASTQBatchExportAnswer {
        await withCheckedContinuation { continuation in
            let alert = NSAlert()
            alert.messageText = question.title
            alert.informativeText = question.message
            alert.alertStyle = .warning
            for title in question.buttonTitles {
                alert.addButton(withTitle: title)
            }
            alert.buttons.first(where: { $0.title == FASTQBatchExportAnswer.replace.buttonTitle })?.hasDestructiveAction = true
            alert.beginSheetModal(for: window) { response in
                // Buttons answer from alertFirstButtonReturn on, in the order they were added.
                let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
                continuation.resume(returning: FASTQBatchExportQuestion.answer(forButtonIndex: index))
            }
        }
    }

    /// Exports the selection into the folder the user picked, after the one question about files already there.
    @MainActor
    func performFASTQBatchExport(sources: [FASTQBatchExportSource], folderURL: URL, window: NSWindow) {
        Task { @MainActor in
            guard let results = await AppDelegate.runFASTQBatchExport(
                sources: sources,
                folderURL: folderURL,
                ask: { await AppDelegate.askFASTQBatchReplaceQuestion($0, window: window) },
                routeContext: OperationRouteContext.forWindow(window)
            ) else { return }
            AppDelegate.presentFASTQExportSummary(for: results, window: window)
        }
    }

    /// The alert after a batch or a single export. A cancel shows none.
    @MainActor
    static func presentFASTQExportSummary(for results: [FASTQBundleExportResult], window: NSWindow) {
        guard let summary = fastqExportSummary(for: results) else { return }
        let alert = NSAlert()
        alert.messageText = summary.title
        alert.informativeText = summary.message
        switch summary.style {
        case .informational: alert.alertStyle = .informational
        case .warning: alert.alertStyle = .warning
        case .critical: alert.alertStyle = .critical
        }
        alert.addButton(withTitle: "OK")
        if summary.revealURL != nil {
            alert.addButton(withTitle: "Show in Finder")
        }
        alert.beginSheetModal(for: window) { response in
            if response == .alertSecondButtonReturn, let revealURL = summary.revealURL {
                NSWorkspace.shared.activateFileViewerSelecting([revealURL])
            }
        }
    }
}
