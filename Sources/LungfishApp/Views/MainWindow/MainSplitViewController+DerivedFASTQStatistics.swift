// MainSplitViewController+DerivedFASTQStatistics.swift - Shows a derived bundle's statistics, measuring uncounted ones
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishIO
import LungfishOperations

extension MainSplitViewController {

    /// Shows a derived bundle's stored statistics, which reflect every read and not the preview's subset. Statistics
    /// that were not counted (`FASTQStatisticsDisplayRules.storedStatisticsToShow`) are measured from the bundle's
    /// reads, materialized into a temporary folder outside the project, and the result is kept in memory for the
    /// session, because a view writes nothing into the project.
    ///
    /// Whether the reads carry placeholder scores is asked off the main actor, as `loadFASTQDatasetInBackground` asks
    /// it for a plain bundle (lane X10-8R): the bundle's reads are read and a `.fastq.gz` payload starts a gzip child,
    /// which trapped the debug app on selection (lane L10, `DerivedFASTQGzipSelectionMainThreadTests`). Stored
    /// figures show at once with the quality cards reading "Checking…", and the answer sets them in place. Measured
    /// figures show with the answer, which the measuring task asks. A manifest that carries the mark needs no read.
    /// - Returns: the background task the selection started, if any, so a test can wait for its answer.
    @discardableResult
    func displayDerivedFASTQDataset(
        _ manifest: FASTQDerivedBundleManifest,
        sourceURL: URL,
        fastqURL: URL?,
        viewerController: ViewerViewController,
        isCurrentRequest: @escaping @MainActor () -> Bool
    ) -> Task<Void, Never>? {
        let ingestion = manifest.pairingMode.map {
            IngestionMetadata(
                isClumpified: true, isCompressed: true, pairingMode: $0, qualityBinning: nil,
                originalFilenames: [], ingestionDate: manifest.createdAt, originalSizeBytes: nil
            )
        }
        let markedByManifest = FASTQQualityScoreOrigin.carryPlaceholderScores(manifest)
        let askReads = Self.fastqPlaceholderScoreCheck
        let show: @MainActor (FASTQDatasetStatistics, Bool, Bool) -> Bool = { [weak self] statistics, placeholders, checking in
            let opened = viewerController.displayFASTQDataset(
                statistics: placeholders ? statistics.withoutQualities : statistics,
                records: [], fastqURL: fastqURL, sraRunInfo: nil, enaReadRecord: nil,
                ingestionMetadata: ingestion, fastqSourceURL: sourceURL, fastqDerivativeManifest: manifest,
                fastqQualityCheckPending: checking
            )
            if !opened { self?.inspectorController.clearSelection() }
            return opened
        }
        if let stored = FASTQStatisticsDisplayRules.storedStatisticsToShow(manifest.cachedStatistics) {
            // The cards hold no quality figure until the answer arrives, and an answer for an earlier selection is dropped.
            guard show(stored, true, !markedByManifest), !markedByManifest else { return nil }
            let dashboard = viewerController.fastqDatasetController
            dashboard?.showQualityCheckPending()
            let showAnswer: @MainActor (Bool) -> Void = { [weak dashboard] placeholders in
                guard isCurrentRequest(), let dashboard,
                      viewerController.fastqDatasetController === dashboard else { return }
                dashboard.updateQualityCards(with: placeholders ? stored.withoutQualities : stored)
            }
            fastqQualityCheckTask = Task.detached(priority: .userInitiated) {
                let placeholders = askReads(sourceURL)
                await showAnswer(placeholders)
            }
            return fastqQualityCheckTask
        }

        // The previous read set's dashboard, viewer and Inspector sections are cleared before the spinner shows. The
        // spinner sits below every content view, and the previous numbers stay live under a new selection otherwise.
        inspectorController.clearSelection()
        viewerController.showFASTQLoadProgress(FASTQStatisticsDisplayRules.measuringWords(for: manifest.name))
        fastqLoadTask = Task.detached(priority: .userInitiated) { [weak self] in
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("lungfish-derived-statistics-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let statistics = try await DerivedFASTQStatisticsStore.statistics(for: manifest, in: sourceURL) { bundle in
                    let reads = try await FASTQDerivativeService.shared.materializeDatasetFASTQ(
                        fromBundle: bundle, tempDirectory: folder, progress: nil
                    )
                    return try await DerivedFASTQStatisticsStore.measureReads(at: reads, progress: { count in
                        guard !Task.isCancelled else { return }
                        Task { @MainActor in
                            guard isCurrentRequest() else { return }
                            viewerController.showProgress(
                                FASTQStatisticsDisplayRules.measuringProgressWords(
                                    for: manifest.name, readsCounted: count
                                )
                            )
                        }
                    })
                }
                try Task.checkCancellation()
                let placeholders = markedByManifest || askReads(sourceURL)
                await MainActor.run {
                    guard let self, isCurrentRequest() else { return }
                    self.fastqLoadTask = nil
                    viewerController.hideProgress()
                    _ = show(statistics, placeholders, false)
                }
            } catch is CancellationError {
                mainSplitLogger.debug("displayDerivedFASTQDataset: measuring cancelled")
            } catch {
                let reason = error.localizedDescription
                await MainActor.run {
                    guard let self, isCurrentRequest() else { return }
                    self.fastqLoadTask = nil
                    viewerController.hideProgress()
                    mainSplitLogger.error("displayDerivedFASTQDataset: measuring failed - \(reason, privacy: .public)")
                    let alert = NSAlert()
                    let words = FASTQStatisticsDisplayRules.measuringFailureWords(for: manifest.name, reason: reason)
                    alert.messageText = words.title
                    alert.informativeText = words.detail
                    alert.alertStyle = .warning
                    alert.addButton(withTitle: "OK")
                    alert.applyLungfishBranding()
                    if let window = self.view.window ?? NSApp.keyWindow {
                        alert.beginSheetModal(for: window)
                    }
                }
            }
        }
        return fastqLoadTask
    }

    /// Clears the viewer and the Inspector and says why, when a read set holds no FASTQ file to open.
    func showMissingFASTQPayload(_ sourceURL: URL, viewerController: ViewerViewController) {
        mainSplitLogger.error("loadFASTQDatasetInBackground: No FASTQ payload or derivative manifest for '\(sourceURL.path, privacy: .public)'")
        inspectorController.clearSelection()
        let name = sourceURL.deletingPathExtension().lastPathComponent
        viewerController.clearViewport(
            statusMessage: "No FASTQ file in \(name). Wait for its import to finish, or import the reads again."
        )
    }
}
