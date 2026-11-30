// AppDelegate+ImportCenterSequenceExport.swift - The Import Center's sequence export, moved out of AppDelegate+ImportCenter.swift
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishCore
import LungfishIO
import LungfishKit
import LungfishWorkflow

/// The Import Center's sequence export lives here, moved out of
/// AppDelegate+ImportCenter.swift, which is at its size baseline. It holds the
/// single and batch export and the recorded `convert` commands. Every export
/// runs `lungfish-cli convert`, on the files ``SequenceExportStaging`` writes
/// for a captured document snapshot or a file `convert` does not read.
extension AppDelegate {

    /// Stages the selection off the main actor, then registers the export row with the `convert` command the
    /// run executes, and runs it (Phase 2.12 lane 12.13, A49-GAP). A staging failure shows an alert and
    /// starts no row.
    func startSequenceExport(
        sources: [SequenceExportSourceResolver.Source],
        outputURL: URL,
        format: SequenceExportFormat,
        compression: SequenceExportCompression,
        window: NSWindow,
        routeContext: OperationRouteContext?
    ) {
        Task.detached { [weak self] in
            let staged: SequenceExportStaging.Staged
            do {
                staged = try SequenceExportStaging.stage(sources, format: format, outputURL: outputURL)
            } catch {
                let report = AppFailureReports.stageSequenceExport(error)
                await MainActor.run { FailurePresenter.present(report, in: window) }
                return
            }
            guard let self else { return staged.discard() }
            await self.beginStagedSequenceExport(
                staged, outputURL: outputURL, format: format, compression: compression,
                window: window, routeContext: routeContext
            )
        }
    }

    /// Registers the export row for the staged inputs and runs the export once the row started. A refused row
    /// and a failed or cancelled run discard the staging, since no record names it then.
    private func beginStagedSequenceExport(
        _ staged: SequenceExportStaging.Staged,
        outputURL: URL,
        format: SequenceExportFormat,
        compression: SequenceExportCompression,
        window: NSWindow,
        routeContext: OperationRouteContext?
    ) {
        let result = Self.beginSequenceExportOperation(
            outputURL: outputURL,
            inputURLs: staged.inputs,
            format: format,
            compression: compression,
            routeContext: routeContext
        ) { opID in
            let task = Task.detached { [weak self] in
                do {
                    await appPerformOnMainRunLoop {
                        OperationCenter.shared.log(id: opID, level: .info, message: "Writing \(format.displayName) export to \(outputURL.path)")
                    }
                    let outcome = try await staged.run { inputs in
                        try await self?.performSequenceExportNamingLeftOutTracks(
                            inputs: inputs,
                            outputURL: outputURL,
                            format: format,
                            compression: compression
                        ) ?? SequenceExportRoute.Outcome(count: 0, leftOutTracks: [])
                    }
                    let words = AppDelegate.sequenceExportCompletionWords(
                        count: outcome.count, fileName: outputURL.lastPathComponent, leftOut: outcome.leftOutTracks
                    )

                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            guard OperationCenter.shared.complete(id: opID, detail: words) else { return }
                            let alert = NSAlert()
                            alert.messageText = "Export Complete"
                            alert.informativeText = outcome.leftOutTracks.isEmpty ? words + "." : words
                            alert.alertStyle = .informational
                            alert.addButton(withTitle: "OK")
                            alert.addButton(withTitle: "Show in Finder")
                            alert.beginSheetModal(for: window) { response in
                                if response == .alertSecondButtonReturn {
                                    NSWorkspace.shared.activateFileViewerSelecting([outputURL])
                                }
                            }
                        }
                    }
                } catch {
                    debugLog("exportSequences: Failed - \(error)")
                    let detail = error.localizedDescription
                    let report = AppFailureReports.exportSequences(error)
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            guard OperationCenter.shared.fail(
                                id: opID,
                                detail: detail,
                                errorMessage: "Sequence export failed",
                                errorDetail: detail
                            ) else { return }
                            FailurePresenter.present(report, in: window)
                        }
                    }
                }
            }
            OperationCenter.shared.setCancelCallback(for: opID) {
                task.cancel()
            }
        }
        if case .refused = result { staged.discard() }
    }

    /// Runs `lungfish-cli convert` on `inputs`, the files of the selection after staging, and returns the count
    /// of sequences written with the annotation tracks the command left out (ANNOT-EXPORT-MISSING-TRACK, row 2). The
    /// command is the one the row records (``SequenceExportRoute``), and it compresses.
    nonisolated func performSequenceExportNamingLeftOutTracks(
        inputs: [URL],
        outputURL: URL,
        format: SequenceExportFormat,
        compression: SequenceExportCompression
    ) async throws -> SequenceExportRoute.Outcome {
        try FileManager.default.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        return try await SequenceExportRoute.runNamingLeftOutTracks(
            arguments: SequenceExportRoute.arguments(
                inputs: inputs,
                outputURL: outputURL,
                format: format,
                compression: compression
            ),
            outputURL: outputURL
        )
    }

    /// The words the export ends on: the count and the file, then the annotation tracks the command left out.
    nonisolated static func sequenceExportCompletionWords(
        count: Int,
        fileName: String,
        leftOut: [AnnotationDatabase.LeftOutTrack]
    ) -> String {
        AnnotationDatabase.LeftOutWords.message("Exported \(count) sequence(s) to \(fileName)", leftOut: leftOut, notIn: "file")
    }

    /// The words the batch export ends on, for the row's detail and for the alert: the count of files and sequences,
    /// then each annotation track a file lacks, with its file. A healthy batch keeps the words it always had
    /// (ANNOT-EXPORT-MISSING-TRACK, BIO and UX review of ANNOT-EXPORT, B1).
    nonisolated static func batchSequenceExportCompletionWords(
        fileCount: Int,
        sequenceCount: Int,
        folderName: String,
        leftOut: [(file: String, tracks: [AnnotationDatabase.LeftOutTrack])]
    ) -> (detail: String, alert: String) {
        let counts = "Exported \(fileCount) file(s) with \(sequenceCount) sequence(s)"
        let words = batchSequenceExportLeftOutWords(leftOut)
        return (counts + (words.map { ". " + $0 } ?? ""), counts + " to \(folderName)." + (words.map { " " + $0 } ?? ""))
    }

    /// The sentence that names each annotation track the batch left out, with the file it is missing from, or nil when
    /// no file lacks one. Several bundles can share a track name, so the tracks of each file are named together and
    /// followed by the file once, "a, b (one.fa); a, b (two.fa)".
    nonisolated static func batchSequenceExportLeftOutWords(
        _ left: [(file: String, tracks: [AnnotationDatabase.LeftOutTrack])]
    ) -> String? {
        let lost = left.filter { !$0.tracks.isEmpty }
        guard !lost.isEmpty else { return nil }
        // A database that a newer version of Lungfish made needs an update and the rest need an import, so each kind is
        // its own sentence with its own remedy, the rest first, as the shared words of one file order them.
        let parts = [false, true].compactMap { newer -> String? in
            let files = lost.compactMap { entry -> (file: String, tracks: [AnnotationDatabase.LeftOutTrack])? in
                let tracks = entry.tracks.filter { ($0.madeByNewerVersion == true) == newer }
                if tracks.isEmpty { return nil }
                return (file: entry.file, tracks: tracks)
            }
            let count = files.reduce(0) { $0 + $1.tracks.count }
            guard count > 0 else { return nil }
            let one = count == 1
            let matter = AnnotationDatabase.LeftOutWords.matter(newer, one)
            let lead = one
                ? "1 annotation track is not in its file, because its annotation database \(matter)"
                : "\(count) annotation tracks are not in their files, because their annotation databases \(matter)"
            let named = files.map { "\(AnnotationDatabase.LeftOutWords.names($0.tracks)) (\($0.file))" }
            return "\(lead): \(named.joined(separator: "; ")). \(AnnotationDatabase.LeftOutWords.fix(newer))"
        }
        return parts.joined(separator: " ") + " " + AnnotationDatabase.LeftOutWords.again(notIn: "file")
    }

    /// Runs `export` for each bundle in order and keeps each file's left-out tracks with its file name. A bundle with
    /// no target is skipped. `written` hears each file's name and left-out tracks as soon as the file is written, so a
    /// batch that fails part way still has the result of the files before the failure
    /// (BATCH-EXPORT-FAILURE-LOSES-LEFTOUT-WORDS).
    nonisolated static func exportBatchNamingLeftOutTracks(
        bundleURLs: [URL], targets: [URL: URL],
        beforeEach: (Int, URL, URL) async -> Void,
        export: (URL, URL) async throws -> SequenceExportRoute.Outcome,
        written: (String, [AnnotationDatabase.LeftOutTrack]) -> Void = { _, _ in }
    ) async throws -> (count: Int, leftOut: [(file: String, tracks: [AnnotationDatabase.LeftOutTrack])]) {
        var count = 0
        var leftOut: [(file: String, tracks: [AnnotationDatabase.LeftOutTrack])] = []
        for (index, bundleURL) in bundleURLs.enumerated() {
            try Task.checkCancellation()
            guard let outputURL = targets[bundleURL] else { continue }
            await beforeEach(index, bundleURL, outputURL)
            let outcome = try await export(bundleURL, outputURL)
            count += outcome.count
            leftOut.append((outputURL.lastPathComponent, outcome.leftOutTracks))
            written(outputURL.lastPathComponent, outcome.leftOutTracks)
        }
        return (count, leftOut)
    }

    /// The words a batch that fails part way shows, for the row's detail and error detail and for the alert. The files
    /// already written stay on disk, so when any of them leaves a track out, the sentence that names those tracks, each
    /// with its file, follows the failure's own words. A failure with nothing to add keeps the words it had.
    nonisolated static func batchSequenceExportFailureWords(
        _ error: any Error,
        written: [(file: String, tracks: [AnnotationDatabase.LeftOutTrack])]
    ) -> (detail: String, report: FailureReport) {
        let report = AppFailureReports.exportSequences(error)
        let lost = written.filter { !$0.tracks.isEmpty }
        guard !lost.isEmpty else { return (error.localizedDescription, report) }
        let named = lost.map { "\(AnnotationDatabase.LeftOutWords.names($0.tracks)) (\($0.file))" }
        let sentence = "The files already written leave out these tracks: \(named.joined(separator: "; "))."
        func followed(_ words: String) -> String { (words.hasSuffix(".") ? words : words + ".") + " " + sentence }
        return (
            followed(error.localizedDescription),
            FailureReport(
                failedStep: report.failedStep, whatHappened: followed(report.whatHappened), nextStep: report.nextStep,
                underlying: error
            )
        )
    }

    nonisolated static func batchSequenceExportTargets(
        for bundleURLs: [URL],
        outputFolder: URL,
        format: SequenceExportFormat,
        compression: SequenceExportCompression
    ) -> [URL: URL] {
        var usedNames = Set<String>()
        var targets: [URL: URL] = [:]

        for bundleURL in bundleURLs {
            let rawBase = bundleURL.deletingPathExtension().lastPathComponent
            let base = rawBase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "reference" : rawBase
            var filename = "\(base).\(format.fileExtension)"
            if let compressionExtension = compression.fileExtension {
                filename += ".\(compressionExtension)"
            }

            if usedNames.contains(filename) {
                var counter = 2
                repeat {
                    filename = "\(base)-\(counter).\(format.fileExtension)"
                    if let compressionExtension = compression.fileExtension {
                        filename += ".\(compressionExtension)"
                    }
                    counter += 1
                } while usedNames.contains(filename)
            }

            usedNames.insert(filename)
            targets[bundleURL] = outputFolder.appendingPathComponent(filename)
        }

        return targets
    }

    /// The `convert` command of each bundle, in order, which the batch runs one after another.
    nonisolated static func batchSequenceExportCLICommands(
        for bundleURLs: [URL],
        outputFolder: URL,
        format: SequenceExportFormat,
        compression: SequenceExportCompression
    ) -> [String] {
        let targets = batchSequenceExportTargets(
            for: bundleURLs,
            outputFolder: outputFolder,
            format: format,
            compression: compression
        )
        return bundleURLs.compactMap { bundleURL in
            guard let outputURL = targets[bundleURL] else { return nil }
            return sequenceExportCLICommand(
                inputURLs: [bundleURL],
                outputURL: outputURL,
                format: format,
                compression: compression
            )
        }
    }

    /// The `lungfish-cli convert` command the export runs, which the row records. It is nil for an empty list
    /// or a file `convert` cannot read, which ``SequenceExportStaging`` never hands it, since it stages such a
    /// file and every captured document snapshot first.
    nonisolated static func sequenceExportCLICommand(
        inputURLs: [URL],
        outputURL: URL,
        format: SequenceExportFormat,
        compression: SequenceExportCompression
    ) -> String? {
        guard !inputURLs.isEmpty, inputURLs.allSatisfy(SequenceExportRoute.convertReads) else { return nil }
        let arguments = SequenceExportRoute.arguments(
            inputs: inputURLs,
            outputURL: outputURL,
            format: format,
            compression: compression
        )
        return OperationCenter.buildCLICommand(subcommand: "convert", args: Array(arguments.dropFirst()))
    }

    /// The bundle's annotations through the loader `bundle export-gff3` shares (Phase 2.12 lane 12.39).
    nonisolated func loadBundleAnnotations(bundleURL: URL, manifest: BundleManifest) throws -> [SequenceAnnotation] {
        try AnnotationGFF3Export.loadBundleAnnotations(bundleURL: bundleURL, manifest: manifest).annotations
    }
}
