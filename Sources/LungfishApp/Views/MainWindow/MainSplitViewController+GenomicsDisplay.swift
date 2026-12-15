// MainSplitViewController+GenomicsDisplay.swift - Genomics viewport display routing
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishKit
import LungfishCore
import LungfishIO
import LungfishOperations
import LungfishWorkflow
import os.log

extension MainSplitViewController {
    /// Display genomics file - cache-first, then load via DocumentManager.
    func displayGenomicsFile(url: URL) {
        // FASTQ bundles use the streaming statistics dashboard
        if FASTQBundle.isBundleURL(url) {
            loadFASTQDatasetInBackground(sourceURL: url)
            return
        }

        // Naked FASTQ files in the project: auto-bundle in place, then display the bundle
        if FASTQBundle.isFASTQFileURL(url),
           !FASTQBundle.isBundleURL(url.deletingLastPathComponent()) {
            guard canWriteProjectOutputs(workflowName: "FASTQ import") else {
                loadFASTQDatasetInBackground(sourceURL: url)
                return
            }
            let parentDir = url.deletingLastPathComponent()
            let baseName = FASTQBundle.deriveBaseName(from: url)
            let bundleURL = parentDir.appendingPathComponent("\(baseName).\(FASTQBundle.directoryExtension)")

            // If bundle already exists (e.g. from a previous partial import), just display it
            if FASTQBundle.isBundleURL(bundleURL) {
                loadFASTQDatasetInBackground(sourceURL: bundleURL)
                return
            }

            do {
                _ = try FASTQAutoBundleWorkflow.wrapNakedFASTQ(sourceURL: url, bundleURL: bundleURL)
                mainSplitLogger.info("displayGenomicsFile: Auto-bundled naked FASTQ \(url.lastPathComponent) → \(bundleURL.lastPathComponent)")
                sidebarController.requestReloadFromFilesystem()
                loadFASTQDatasetInBackground(sourceURL: bundleURL)
            } catch {
                mainSplitLogger.error("displayGenomicsFile: Failed to auto-bundle FASTQ: \(error)")
                // Fall back to displaying naked file
                loadFASTQDatasetInBackground(sourceURL: url)
            }
            return
        }

        // FASTQ file inside a bundle — just display it
        if FASTQBundle.resolvePrimaryFASTQURL(for: url) != nil {
            loadFASTQDatasetInBackground(sourceURL: url)
            return
        }

        cancelFASTQLoadIfNeeded(hideProgress: true, reason: "displaying non-FASTQ file \(url.lastPathComponent)")

        if url.pathExtension.lowercased() == "bam",
           let viewerBundleURL = Self.ontGenotypingViewerBundleURL(forRawBAM: url),
           FileManager.default.fileExists(atPath: viewerBundleURL.path) {
            displayReferenceBundleViewportFromSidebar(at: viewerBundleURL)
            return
        }

        // Standalone VCF files use the auto-ingestion pipeline
        if Self.isVCFFile(url) {
            loadVCFFilesInBackground(urls: [url])
            return
        }

        // A cached document clears the Inspector and points Provenance at it, as the load route does (W-10).
        if let existingDocument = DocumentManager.shared.documents.first(where: { $0.url == url }),
           !existingDocument.sequences.isEmpty || !existingDocument.annotations.isEmpty {
            mainSplitLogger.info("displayGenomicsFile: Document cached, displaying directly")
            clearInspectorKeepingRowIdentity()
            viewerController.displayDocument(existingDocument)
            inspectorController.updateProvenanceTarget(
                url: url, sidebarType: SidebarProjectScanner.detectFileType(url: url).0, displayName: existingDocument.name)
            projectSession.setActiveDocument(existingDocument)
            DocumentManager.shared.setActiveDocument(existingDocument)
            return
        }
        // Not cached - load via DocumentManager using GCD wrapper
        loadGenomicsFileInBackground(url: url)
    }

    static func ontGenotypingViewerBundleURL(forRawBAM url: URL) -> URL? {
        let filename = url.lastPathComponent
        let directory = url.deletingLastPathComponent()

        if filename.hasSuffix(".md.sorted.bam") {
            let stem = String(filename.dropLast(".md.sorted.bam".count))
            return directory.appendingPathComponent("\(stem).mapped.lungfishref", isDirectory: true)
        }

        if filename.hasSuffix(".retained.demuxed.bam") {
            let stem = String(filename.dropLast(".retained.demuxed.bam".count))
            return directory.appendingPathComponent("\(stem).retained-demux.lungfishref", isDirectory: true)
        }

        return nil
    }

    static func genotypeResultWorkbookURL(forBundle url: URL) -> URL? {
        guard ONTGenotypeResultBundle.isBundleURL(url),
              let workbookURL = try? ONTGenotypeResultBundle.currentWorkbookURL(for: url),
              FileManager.default.fileExists(atPath: workbookURL.path) else {
            return nil
        }
        return workbookURL
    }

    /// Returns true if the URL points to a FASTQ file (by extension).
    func isFASTQFile(_ url: URL) -> Bool {
        FASTQBundle.isBundleURL(url) || FASTQBundle.resolvePrimaryFASTQURL(for: url) != nil
    }

    /// Returns true if the URL points to a VCF file (by extension).
    static func isVCFFile(_ url: URL) -> Bool {
        var checkURL = url
        if checkURL.pathExtension.lowercased() == "gz" {
            checkURL = checkURL.deletingPathExtension()
        }
        return checkURL.pathExtension.lowercased() == "vcf"
    }

    /// Loads one or more standalone VCF files into a single auto-ingested bundle.
    func loadVCFFilesInBackground(urls: [URL]) {
        guard !urls.isEmpty else { return }
        guard canWriteProjectOutputs(workflowName: "VCF import") else { return }
        let fileCount = urls.count
        mainSplitLogger.info("loadVCFFilesInBackground: Auto-ingesting \(fileCount) VCF file(s)")

        guard let viewerController = self.viewerController else {
            mainSplitLogger.warning("loadVCFFilesInBackground: Viewer controller not available")
            return
        }
        // What the viewport shows as the import starts. Its lines and its end reach the overlay only while it still does,
        // and every line goes to the log.
        let shownAtStart = AppDelegate.displayedIdentity(of: viewerController)

        guard let projectURL = sidebarController.currentProjectURL ?? DocumentManager.shared.activeProject?.url else {
            mainSplitLogger.error("loadVCFFilesInBackground: No active project; refusing non-project bundle import")
            let alert = NSAlert()
            alert.messageText = "No Project Open"
            alert.informativeText = "Open or create a project first. VCF imports are saved as .lungfishref bundles inside the active project."
            alert.alertStyle = .warning
            alert.addButton(withTitle: "OK")
            if let window = self.view.window ?? NSApp.keyWindow {
                alert.beginSheetModal(for: window)
            }
            return
        }
        try? FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)

        let defaultBundleName: String = {
            let base = urls.first?.deletingPathExtension().deletingPathExtension().lastPathComponent ?? "VCF Variants"
            let normalized = base.trimmingCharacters(in: .whitespacesAndNewlines)
            return normalized.isEmpty ? "VCF Variants" : normalized
        }()
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard let bundleSelection = await self.promptForVCFBundleName(
                defaultName: defaultBundleName,
                projectDirectory: projectURL
            ) else {
                mainSplitLogger.info("loadVCFFilesInBackground: User cancelled VCF import bundle naming")
                return
            }

            let label = fileCount == 1
                ? "Importing VCF file\u{2026}"
                : "Importing \(fileCount) VCF files\u{2026}"
            AppDelegate.updateRunOverlay(label, on: viewerController, shownAtLaunch: shownAtStart)

            Task.detached(priority: .userInitiated) { [weak self] in
                do {
                    let result = try await VCFAutoIngestor.ingest(
                        vcfURLs: urls,
                        outputDirectory: projectURL,
                        preferredBundleName: bundleSelection.bundleName,
                        replaceExistingBundle: bundleSelection.replaceExisting,
                        progressHandler: { progress, message in
                            DispatchQueue.main.async { [weak viewerController] in
                                MainActor.assumeIsolated {
                                    mainSplitLogger.info("loadVCFFilesInBackground: \(message, privacy: .public)")
                                    AppDelegate.updateRunOverlay(message, on: viewerController, shownAtLaunch: shownAtStart)
                                }
                            }
                        }
                    )

                    mainSplitLogger.info("loadVCFFilesInBackground: Bundle created at \(result.bundleURL.lastPathComponent, privacy: .public) with \(result.variantCount) variants from \(fileCount) file(s)")

                    let bundleURL = result.bundleURL
                    DispatchQueue.main.async { [weak self, weak viewerController] in
                        MainActor.assumeIsolated {
                            AppDelegate.updateRunOverlay(nil, on: viewerController, shownAtLaunch: shownAtStart)
                            self?.showImportedVCFBundle(at: bundleURL)
                        }
                    }

                    if !result.ncbiAccessions.isEmpty || result.inferredReference.accession != nil {
                        let assemblyName = result.inferredReference.assembly ?? "reference"
                        mainSplitLogger.info("loadVCFFilesInBackground: Starting background reference download for \(assemblyName, privacy: .public)")
                        DispatchQueue.main.async { [weak self] in
                            MainActor.assumeIsolated {
                                self?.downloadReferenceForNakedBundle(
                                    inferredRef: result.inferredReference,
                                    ncbiAccessions: result.ncbiAccessions,
                                    bundleURL: result.bundleURL
                                )
                            }
                        }
                    }

                } catch {
                    let errorMessage = "\(error)"
                    let report = MainWindowFailureReports.importVCFFiles(error)
                    DispatchQueue.main.async { [weak viewerController] in
                        MainActor.assumeIsolated {
                            AppDelegate.updateRunOverlay(nil, on: viewerController, shownAtLaunch: shownAtStart)
                            mainSplitLogger.error("loadVCFFilesInBackground: Failed - \(errorMessage)")

                            if let window = viewerController?.view.window ?? NSApp.keyWindow {
                                FailurePresenter.present(report, in: window)
                            }
                        }
                    }
                }
            }
        }
    }

    private struct VCFBundleSelection {
        let bundleName: String
        let replaceExisting: Bool
    }

    private func promptForVCFBundleName(defaultName: String, projectDirectory: URL) async -> VCFBundleSelection? {
        let alert = NSAlert()
        alert.messageText = "Name Imported Variant Bundle"
        alert.informativeText = "This bundle will be saved inside the active project:\n\(projectDirectory.path)"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")

        let textField = NSTextField(string: defaultName)
        textField.placeholderString = "Bundle Name"
        textField.frame = NSRect(x: 0, y: 0, width: 320, height: 24)
        alert.accessoryView = textField

        guard let window = self.view.window ?? NSApp.keyWindow else { return nil }
        let response = await alert.beginSheetModal(for: window)
        guard response == .alertFirstButtonReturn else { return nil }
        let trimmed = textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let bundleName = trimmed.isEmpty ? defaultName : trimmed
        let targetURL = projectDirectory.appendingPathComponent("\(bundleName).lungfishref", isDirectory: true)
        return VCFBundleSelection(
            bundleName: bundleName,
            replaceExisting: FileManager.default.fileExists(atPath: targetURL.path)
        )
    }

    /// Statistics computed when a dataset was viewed, for up to 32 datasets. They stay in memory for the session,
    /// because every recorded directory digest covers `<reads>.lungfish-meta.json` and a view must not rewrite it
    /// (Phase 2.6, lane B3). An entry holds while the payload file, or the target of its link, is unchanged.
    private static var sessionFASTQStatistics: [String: (stamp: String, statistics: FASTQDatasetStatistics)] = [:]

    /// Whether the reads at a dataset's source carry placeholder scores (`FASTQQualityScoreOrigin`). It reads the first
    /// records of every file of a bundle, and each `.fastq.gz` file starts a gzip child, so a test replaces it to see
    /// which actor asks it (FLUIDIGM-UNLINKED-MULTIFILE-PRIMARY, lane X10-8R). Plain and derived bundles both ask it
    /// off the main actor (`displayDerivedFASTQDataset`, lane L10).
    static var fastqPlaceholderScoreCheck: @Sendable (URL) -> Bool = {
        FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: $0)
    }

    /// Shows the FASTQ dashboard for `sourceURL` from cached statistics, or computes them in one pass and keeps them in memory.
    /// - Returns: the background task the selection started, if any, so a test can wait for its answer.
    @discardableResult
    func loadFASTQDatasetInBackground(sourceURL: URL) -> Task<Void, Never>? {
        let standardizedSourceURL = sourceURL.standardizedFileURL
        let fastqURL = FASTQBundle.resolvePrimaryFASTQURL(for: standardizedSourceURL)?.standardizedFileURL
        let resolvedFASTQURLs: [URL]? = FASTQBundle.isBundleURL(standardizedSourceURL)
            ? FASTQBundle.resolveAllFASTQURLs(for: standardizedSourceURL)?.map(\.standardizedFileURL)
            : fastqURL.map { [$0] }
        let statisticsCacheURL: URL? = FASTQBundle.isBundleURL(standardizedSourceURL)
            && (FASTQBundle.isMultiFileBundle(standardizedSourceURL) || (resolvedFASTQURLs?.count ?? 0) > 1)
            ? standardizedSourceURL
            : fastqURL
        let derivedManifest = FASTQBundle.isBundleURL(standardizedSourceURL)
            ? FASTQBundle.loadDerivedManifest(in: standardizedSourceURL)
            : nil
        mainSplitLogger.info("loadFASTQDatasetInBackground: Loading source '\(standardizedSourceURL.lastPathComponent, privacy: .public)'")

        guard let viewerController = self.viewerController else {
            mainSplitLogger.warning("loadFASTQDatasetInBackground: Viewer controller not available")
            return nil
        }

        // Cancel any previous FASTQ work before starting a new request, and take down the spinner of a count it cancels.
        cancelFASTQLoadIfNeeded(hideProgress: true, reason: "a new FASTQ request")
        let generation = fastqLoadGeneration
        activeFASTQLoadURL = statisticsCacheURL ?? fastqURL
        activeFASTQSourceURL = standardizedSourceURL

        let isCurrentRequest: @MainActor () -> Bool = { [weak self] in
            guard let self = self else { return false }
            return self.fastqLoadGeneration == generation &&
                self.activeFASTQSourceURL?.standardizedFileURL == standardizedSourceURL
        }

        // Derived bundles show their manifest's statistics, measuring the reads when those were not counted.
        if let derivedManifest {
            return displayDerivedFASTQDataset(
                derivedManifest,
                sourceURL: standardizedSourceURL,
                fastqURL: fastqURL,
                viewerController: viewerController,
                isCurrentRequest: isCurrentRequest
            )
        }

        guard let fastqURL, let resolvedFASTQURLs, !resolvedFASTQURLs.isEmpty else {
            showMissingFASTQPayload(standardizedSourceURL, viewerController: viewerController)
            return nil
        }

        // Check for cached metadata. ONT imports also have a demux manifest
        // beside their barcode bundles, so use it as an immediate display
        // fallback when the dedicated metadata sidecar is absent.
        let demuxSummaryMeta = FASTQBundle.isBundleURL(standardizedSourceURL)
            ? DemultiplexManifest.cachedFASTQMetadata(forBundle: standardizedSourceURL)
            : nil
        let bundleDisplayMeta = FASTQBundle.isBundleURL(standardizedSourceURL)
            ? FASTQMetadataStore.load(for: standardizedSourceURL)
            : nil
        let cachedStatisticsMeta = statisticsCacheURL.flatMap {
            FASTQMetadataStore.load(for: $0)
        } ?? bundleDisplayMeta ?? demuxSummaryMeta
        let displayMeta = cachedStatisticsMeta
            ?? FASTQMetadataStore.load(for: fastqURL)
            ?? bundleDisplayMeta
            ?? demuxSummaryMeta
        let payloadStamp = resolvedFASTQURLs.map { url -> String in
            var info = stat() // follows links, and inode and ctime catch a same-size copy
            return stat(url.path, &info) == 0 ? "\(url.path)|\(info.st_dev)|\(info.st_ino)|\(info.st_size)|\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)|\(info.st_ctimespec.tv_sec).\(info.st_ctimespec.tv_nsec)" : url.path
        }.joined(separator: "\n")
        let sessionStatistics = statisticsCacheURL.flatMap { Self.sessionFASTQStatistics[$0.path] }
            .flatMap { $0.stamp == payloadStamp ? $0.statistics : nil }
        // The reads are asked whether they carry placeholder scores off the main actor, since every file of a bundle is
        // read and each `.fastq.gz` starts a gzip child (lane X10-8R). `show` puts up the cards for an answer.
        let askReads = Self.fastqPlaceholderScoreCheck
        let show: @MainActor (FASTQDatasetStatistics, Bool, Bool) -> Bool = { statistics, placeholders, checking in
            viewerController.displayFASTQDataset(
                statistics: placeholders ? statistics.withoutQualities : statistics,
                records: [],
                fastqURL: fastqURL,
                sraRunInfo: displayMeta?.sraRunInfo,
                enaReadRecord: displayMeta?.enaReadRecord,
                ingestionMetadata: displayMeta?.ingestion,
                fastqSourceURL: standardizedSourceURL,
                fastqDerivativeManifest: derivedManifest,
                fastqQualityCheckPending: checking
            )
        }
        if let cachedStats = cachedStatisticsMeta?.computedStatistics.flatMap({ $0.isMeasured ? $0 : nil }) ?? sessionStatistics {
            mainSplitLogger.info("loadFASTQDatasetInBackground: Using cached statistics (\(cachedStats.readCount) reads)")
            // The cards hold no quality figure until the answer arrives, and an answer for an earlier selection is dropped.
            guard show(cachedStats, true, true) else {
                inspectorController.clearSelection()
                return nil
            }
            // The quality cards read "Checking…", and the answer updates the open dashboard's cards in place, so a
            // drawer the person opened stays open.
            let dashboard = viewerController.fastqDatasetController
            dashboard?.showQualityCheckPending()
            let showAnswer: @MainActor (Bool) -> Void = { [weak dashboard] placeholders in
                guard isCurrentRequest(), let dashboard,
                      viewerController.fastqDatasetController === dashboard else { return }
                dashboard.updateQualityCards(with: placeholders ? cachedStats.withoutQualities : cachedStats)
            }
            fastqQualityCheckTask = Task.detached(priority: .userInitiated) {
                let placeholders = askReads(standardizedSourceURL)
                await showAnswer(placeholders)
            }
            return fastqQualityCheckTask
        }

        inspectorController.clearSelection()
        viewerController.showFASTQLoadProgress("Computing FASTQ statistics...")

        fastqLoadTask = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let statsResult = try await FASTQStatisticsService.compute(
                    for: resolvedFASTQURLs,
                    progress: { count in
                        guard !Task.isCancelled else { return }
                        DispatchQueue.main.async {
                            MainActor.assumeIsolated {
                                guard isCurrentRequest(), !Task.isCancelled else { return }
                                viewerController.showProgress(
                                    "Computing FASTQ statistics... \(count) reads processed"
                                )
                            }
                        }
                    }
                )
                let statistics = statsResult.statistics
                try Task.checkCancellation()
                let placeholders = askReads(standardizedSourceURL)

                // A view writes nothing into the project. The statistics are kept in memory below.
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated {
                        if let key = statisticsCacheURL?.path {
                            Self.sessionFASTQStatistics[key] = (payloadStamp, statistics)
                            if Self.sessionFASTQStatistics.count > 32, let old = Self.sessionFASTQStatistics.keys.first(where: { $0 != key }) { Self.sessionFASTQStatistics[old] = nil }
                        }
                        guard let self = self, isCurrentRequest() else { return }
                        self.fastqLoadTask = nil
                        viewerController.hideProgress()
                        _ = show(statistics, placeholders, false)
                        mainSplitLogger.info("loadFASTQDatasetInBackground: Dashboard displayed with \(statistics.readCount) total reads")
                    }
                }
            } catch is CancellationError {
                mainSplitLogger.debug("loadFASTQDatasetInBackground: Statistics computation cancelled (gen=\(generation))")
            } catch {
                let errorMessage = "\(error)"
                let report = MainWindowFailureReports.readFASTQFile(error)
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self = self, isCurrentRequest() else { return }
                        self.fastqLoadTask = nil
                        viewerController.hideProgress()
                        mainSplitLogger.error("loadFASTQDatasetInBackground: Failed - \(errorMessage)")

                        if let window = self.view.window ?? NSApp.keyWindow {
                            FailurePresenter.present(report, in: window)
                        }
                    }
                }
            }
        }
        return fastqLoadTask
    }

    func runFASTQOperationLaunchRequest(
        _ request: FASTQOperationLaunchRequest,
        preferredOutputDirectory: URL? = nil
    ) {
        if case .assemble(let assemblyRequest, _) = request {
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let warning = await AssemblyRuntimePreflight.warningMessage(for: assemblyRequest) {
                    AssemblyRuntimePreflight.presentWarning(
                        message: warning,
                        for: assemblyRequest.tool,
                        on: self.view.window ?? NSApp.keyWindow
                    )
                    return
                }
                self.runFASTQOperationLaunchRequestValidated(
                    request,
                    preferredOutputDirectory: preferredOutputDirectory
                )
            }
            return
        }

        runFASTQOperationLaunchRequestValidated(request, preferredOutputDirectory: preferredOutputDirectory)
    }

    /// - Returns: the `OperationCenter` operation ID this call registered
    ///   for the SINGLE request it actually dispatched, or `nil` when this
    ///   call only fanned out into further recursive calls (`.savont`/
    ///   `.assemble` batch splits) or returned early before registering any
    ///   operation (a write-guard rejection or destination-directory
    ///   creation failure). `@discardableResult` because every pre-existing
    ///   call site (the two in `runFASTQOperationLaunchRequest`, and the
    ///   `.savont` fan-out's own recursive call, which stays intentionally
    ///   unserialized -- see the `.assemble` fan-out's comment below for why)
    ///   ignores it; only the new sequential `.assemble` fan-out driver reads
    ///   it, to poll the just-started child's terminal state before
    ///   dispatching the next one.
    ///
    /// - Parameter precomputedAssemblyBatchSampleDirectory: BG4
    ///   (batch-results-grouping spec §3). When non-nil, this call is one
    ///   child of an `.assemble` batch fan-out and this URL is its own
    ///   already-created sample directory under one shared
    ///   `Analyses/<tool>-batch-<timestamp>/` root (precomputed by
    ///   `independentAssembleLaunchRequests`, in original-bundle-list order,
    ///   BEFORE any child was dispatched). A non-nil value here WINS over
    ///   the per-child `createAnalysisDirectory` fallback used for single
    ///   runs -- see the `.assemble` branch below. Deliberately a SEPARATE
    ///   parameter from `preferredOutputDirectory` (which single, non-batch
    ///   `.assemble` runs already receive non-nil, pointing at the parent
    ///   `Analyses/` folder rather than a final per-run directory): reusing
    ///   that parameter for this purpose would have made every
    ///   dialog-launched single assembly run skip `createAnalysisDirectory`
    ///   too and write straight into `Analyses/`, which is NOT this
    ///   change's intent.
    @discardableResult
    func runFASTQOperationLaunchRequestValidated(
        _ request: FASTQOperationLaunchRequest,
        preferredOutputDirectory: URL? = nil,
        precomputedAssemblyBatchSampleDirectory: URL? = nil
    ) -> UUID? {
        let currentProjectURL = sidebarController.currentProjectURL?.standardizedFileURL
        let destinationRoot = FASTQOperationPlanner.nestedResultFolder(for: request) ?? preferredOutputDirectory?.standardizedFileURL
            ?? currentProjectURL?.appendingPathComponent("Analyses", isDirectory: true)
            ?? request.primaryInputURL?.deletingLastPathComponent().standardizedFileURL
            ?? FileManager.default.temporaryDirectory

        if outputDirectoryWritesIntoCurrentProject(destinationRoot) {
            guard canWriteProjectOutputs(workflowName: request.operationDisplayTitle) else { return nil }
        }

        do {
            try FileManager.default.createDirectory(at: destinationRoot, withIntermediateDirectories: true)
        } catch {
            mainSplitLogger.error("runFASTQOperationLaunchRequest: Failed to create destination root: \(error.localizedDescription, privacy: .public)")
            return nil
        }

        if case .savont(let batchRequest) = request,
           batchRequest.inputURLs.count > 1 {
            // BG5 (spec §4): precomputes ONE shared batch directory plus one
            // sample FILE name per input, in `batchRequest.inputURLs` order,
            // BEFORE any child below is dispatched -- see
            // `independentSavontLaunchRequests`'s doc comment. `nil` when
            // there is no current project (falls back to the pre-BG5 flat
            // `destinationRoot` output, exactly as before this change).
            let independentRequests = request.independentSavontLaunchRequests(
                outputDirectory: destinationRoot,
                projectURL: currentProjectURL
            )
            guard independentRequests.count == batchRequest.inputURLs.count else {
                mainSplitLogger.error(
                    "runFASTQOperationLaunchRequest: Failed to prepare independent Savont operations"
                )
                return nil
            }
            // Every child's precomputed flat-file output directory (if
            // batching) is its own `FASTQSavontClusteringRequest
            // .outputDirectoryURL`, set by `independentSavontLaunchRequests`
            // above -- all children share the SAME batch directory (unlike
            // assembly's per-child sample directories), so reading it once
            // off the first child is sufficient. `nil` when there was no
            // project to root a batch directory in, matching the pre-BG5
            // behavior of dispatching straight into `destinationRoot` with
            // no batch grouping or cleanup.
            let batchDirectory: URL? = {
                guard case .savont(let firstChildRequest) = independentRequests.first else { return nil }
                let candidate = firstChildRequest.outputDirectoryURL.standardizedFileURL
                guard candidate != destinationRoot else { return nil }
                return candidate
            }()
            // Intentionally CONCURRENT (unlike the .assemble fan-out below):
            // Savont clustering is a lightweight per-sample operation with a
            // modest, fixed resource footprint, so N simultaneous Savont
            // clusterings is an accepted resource profile -- unlike N
            // simultaneous SPAdes/MEGAHIT assemblers, each of which can be
            // configured with wizard-level threads/memoryGB approaching the
            // whole machine's budget on its own. Each child still gets its
            // own opID/Task.detached via the same unserialized recursive
            // call as before BG5 -- only the completion BARRIER (below) and
            // the empty-batch cleanup it gates are new.
            let childOpIDs: [UUID] = independentRequests.compactMap { independentRequest in
                runFASTQOperationLaunchRequestValidated(
                    independentRequest,
                    preferredOutputDirectory: batchDirectory ?? destinationRoot
                )
            }

            // Completion barrier (spec §6): only after EVERY child operation
            // has reached a terminal state does empty-batch cleanup run.
            // Deliberately captures only VALUES (`batchDirectory`,
            // `childOpIDs`) and calls the `static`, `self`-free
            // `pollUntilOperationTerminal` static helper -- the INSTANCE
            // method of (almost) the same name that the `.assemble`
            // fan-out's sequential loop uses is intentionally NOT called
            // here -- so the barrier and the cleanup it gates still run
            // correctly even if this controller deallocates while children
            // are still in flight (mirroring BG3/BG4's "cleanup must
            // survive `self` going away" shape, but here achieved by never
            // capturing `self` in the first place, since the concurrent
            // dispatch above -- unlike the `.assemble` fan-out's sequential
            // loop -- has already finished firing every child before this
            // `Task` is even created).
            if let batchDirectory {
                Task {
                    await withTaskGroup(of: Void.self) { group in
                        for opID in childOpIDs {
                            group.addTask {
                                await Self.pollUntilOperationTerminal(id: opID)
                            }
                        }
                    }
                    AnalysesFolder.removeBatchDirectoryIfEffectivelyEmpty(batchDirectory)
                }
            }
            return nil
        }

        // Per-bundle short-read assembly (MB-2): a pooled `.assemble`
        // request selected via the wizard's `.perBundle` picker mode
        // (outputMode == .perInput) with N>1 bundle URLs is split into N
        // independent requests here. Each recursive call below still gets
        // its OWN analysis directory, its OWN OperationCenter operation, and
        // its OWN Task.detached (unchanged from review round 1, point 4:
        // one bundle's failure still never aborts or discards another
        // bundle's completed work). `.combined` mode has no picker option
        // this round (see AssemblyWizardSheet.multiBundleRunPolicy) and
        // stays a single pooled request that falls through to the unsplit
        // path below.
        //
        // UNLIKE the `.savont` fan-out immediately above, this dispatch is
        // SEQUENTIAL (review round 2, Important finding): a full de novo
        // assembler run is a heavyweight, long-running, resource-hungry
        // operation whose thread/memory budget is set at the WHOLE-request
        // level by the wizard (potentially most of the machine's cores/RAM
        // for a single run) -- N of those running simultaneously is a much
        // worse resource profile than N lightweight Savont clusterings, and
        // was exactly the concurrency problem the C2/MB-1 mapping fix (F5)
        // rejected for the analogous N-simultaneous-mappers case. Each
        // child is still dispatched through the SAME single-op path below
        // (own opID, own analysis directory, own Task.detached, so its
        // success/failure/progress is independently tracked and one
        // bundle's failure cannot abort or discard another's completed
        // work) -- only the DISPATCH of child k+1 is gated on child k's
        // operation reaching a terminal state, via `awaitOperationTerminal`
        // polling `OperationCenter.shared.items`.
        if case .assemble(let batchAssemblyRequest, let assembleOutputMode) = request,
           assembleOutputMode == .perInput,
           batchAssemblyRequest.inputURLs.count > 1 {
            // BG4 (spec §3): precomputes ONE shared batch directory plus one
            // sample directory per bundle, in `batchAssemblyRequest
            // .inputURLs` order, BEFORE any child below is dispatched --
            // each returned request's own `AssemblyRunRequest
            // .outputDirectory` already carries its sample directory
            // (`nil` `currentProjectURL` or directory-creation failure falls
            // back to leaving it unset, exactly the pre-BG4 behavior).
            let independentRequests = request.independentAssembleLaunchRequests(
                outputDirectory: destinationRoot,
                projectURL: currentProjectURL
            )
            guard independentRequests.count == batchAssemblyRequest.inputURLs.count else {
                mainSplitLogger.error(
                    "runFASTQOperationLaunchRequest: Failed to prepare independent Assembly operations"
                )
                return nil
            }
            // Every child's precomputed sample directory (if any) is its own
            // `AssemblyRunRequest.outputDirectory`, set by
            // `independentAssembleLaunchRequests` above. Read up front
            // (rather than only inside the loop) so the shared batch
            // directory -- each sample directory's parent -- is known for
            // the empty-batch cleanup after the loop, regardless of how far
            // the loop gets before a cancellation.
            let precomputedSampleDirectories: [URL?] = independentRequests.map { independentRequest in
                guard case .assemble(let childAssemblyRequest, _) = independentRequest else { return nil }
                return childAssemblyRequest.outputDirectory
            }
            let batchDirectory = precomputedSampleDirectories.first.flatMap { $0 }?.deletingLastPathComponent()
            // The children run one after another, so the batch root stays
            // hidden between them. The hold ends once the last child tracks
            // the root, so the root completes with that child and its
            // completion can select the result (not only after this loop).
            let batchOutputHold = SequentialAnalysisBatchHold(
                directory: batchDirectory,
                childCount: independentRequests.count
            )
            Task { @MainActor [weak self] in
                for (independentRequest, precomputedSampleDirectory) in zip(independentRequests, precomputedSampleDirectories) {
                    // `break`, NOT `return` (BG4 review fix): `return` here
                    // would exit this whole `Task` closure, jumping PAST the
                    // post-loop empty-batch cleanup below -- if the
                    // controller deallocates mid-batch, the batch directory
                    // and its still-empty precomputed sample directories
                    // would be orphaned on disk forever. `break` falls
                    // through to cleanup instead, matching BG3's mapping
                    // fan-out driver (`AppDelegate+ToolsMenu.swift`'s
                    // `runManagedMapping`) exactly. The cleanup call below
                    // does not need `self` -- it only touches the captured
                    // `batchDirectory` value and the static
                    // `AnalysesFolder` helper -- so it still runs correctly
                    // even after `self` is gone.
                    guard let self else { break }
                    // Threaded through as a DEDICATED parameter, never as
                    // `preferredOutputDirectory` (see that parameter's doc
                    // comment above for why conflating the two would break
                    // single-run behavior).
                    if let opID = self.runFASTQOperationLaunchRequestValidated(
                        independentRequest,
                        preferredOutputDirectory: destinationRoot,
                        precomputedAssemblyBatchSampleDirectory: precomputedSampleDirectory
                    ) {
                        // The child tracks its sample directory, and so the batch root.
                        batchOutputHold.didLaunchChild()
                        await self.awaitOperationTerminal(id: opID)
                    } else {
                        // Could not start: it still counts toward the last child.
                        batchOutputHold.didLaunchChild()
                    }
                }

                // Empty-batch cleanup (spec §6): only after every child has
                // reached a terminal state (the sequential loop above has
                // just finished, whether by completion, cancellation, or the
                // controller deallocating mid-batch). Deliberately does NOT
                // reference `self` -- only the captured `batchDirectory`
                // value and the static `AnalysesFolder` helper -- so cleanup
                // still runs even when the loop above exited via `break`
                // because `self` was already nil.
                // `removeBatchDirectoryIfEffectivelyEmpty` is itself a pure
                // disk-content check -- a no-op when any child left real
                // output behind -- so it is safe to call unconditionally
                // here rather than tracking child success/failure. `nil`
                // when `independentAssembleLaunchRequests` had no project to
                // root a batch directory in (or failed to create one): there
                // is then no shared batch directory to clean up, exactly the
                // pre-BG4 behavior.
                batchOutputHold.finish(succeeded: false)
                if let batchDirectory {
                    AnalysesFolder.removeBatchDirectoryIfEffectivelyEmpty(batchDirectory)
                }
            }
            return nil
        }

        let workingDirectory: URL
        // The Analyses/ folder this run owns (created here or precomputed for
        // a batch child). A failed or cancelled run removes it again so it
        // never stays in the sidebar looking like a result.
        var ownedAnalysisDirectory: URL?
        if case .assemble = request,
           let precomputedAssemblyBatchSampleDirectory {
            // BG4 (spec §3): a non-nil precomputed batch sample directory
            // WINS over the `createAnalysisDirectory` fallback below -- it
            // was already created by `independentAssembleLaunchRequests`
            // under one shared `Analyses/<tool>-batch-<timestamp>/` root, so
            // reusing it verbatim is what groups all of a batch's children
            // together instead of each child creating its own sibling
            // single-run directory. The pattern match (without binding --
            // the directory is already fully resolved) stays so this branch
            // only ever fires for `.assemble` requests, matching the
            // fallback branch immediately below.
            workingDirectory = precomputedAssemblyBatchSampleDirectory
            ownedAnalysisDirectory = precomputedAssemblyBatchSampleDirectory
        } else if case .assemble(let assemblyRequest, _) = request,
           let currentProjectURL {
            do {
                workingDirectory = try AnalysesFolder.createAnalysisDirectory(
                    tool: assemblyRequest.tool.rawValue,
                    in: currentProjectURL
                )
                ownedAnalysisDirectory = workingDirectory
            } catch {
                mainSplitLogger.error("runFASTQOperationLaunchRequest: Failed to create analysis directory: \(error.localizedDescription, privacy: .public)")
                return nil
            }
        } else if request.outputMode == .groupedResult || request.isDemultiplexRequest {
            workingDirectory = uniqueFASTQOperationOutputDirectory(
                in: destinationRoot,
                request: request
            )
        } else if case .pbaa = request, let currentProjectURL {
            // pbAA previously fell into the generic `else` branch
            // below, which left `workingDirectory` at `destinationRoot`
            // (`Analyses/`) and let the planner nest its real output inside
            // a `cli-output-pbaa-<uuid>` staging folder there -- a name the
            // sidebar scanner treats as internal scratch and hides
            // unconditionally (see `SidebarProjectScanner`'s
            // `cli-output-` prefix check), so a completed pbAA run was
            // invisible in the sidebar and unreachable after restart. Every
            // sibling clustering/mapping tool gets a real, visible
            // `Analyses/<tool>-<timestamp>/` directory with an
            // `analysis-metadata.json` sidecar via this same helper; pbAA
            // now does too.
            do {
                workingDirectory = try AnalysesFolder.createAnalysisDirectory(
                    tool: "pbaa",
                    in: currentProjectURL
                )
                ownedAnalysisDirectory = workingDirectory
            } catch {
                mainSplitLogger.error("runFASTQOperationLaunchRequest: Failed to create analysis directory: \(error.localizedDescription, privacy: .public)")
                return nil
            }
        } else {
            workingDirectory = destinationRoot
        }

        let failedRunDirectory = ownedAnalysisDirectory
        let executionService = FASTQOperationExecutionService(
            directImporter: BundleFASTQOperationImporter(destinationDirectory: destinationRoot)
        )
        let inputDisplayName = request.independentOperationInputDisplayName
        let attributedDisplayTitle = inputDisplayName.map {
            "\(request.operationDisplayTitle) — \($0)"
        } ?? request.operationDisplayTitle
        let startTime = Date()
        // This launch declares no bundle lock, so `begin` cannot refuse it today.
        // A refusal would launch nothing and return nil. If a lock is added here,
        // the refused branch must also discard `ownedAnalysisDirectory`.
        // A demultiplex writes straight into its run folder (`FASTQOperationPlanner.executionOutputDirectory`), so the
        // launch command spells it and a running or failed row still shows a command that runs again.
        var beginOutputPath = "<derived>"
        if case .derivative(.demultiplex, _, _) = request { beginOutputPath = workingDirectory.path }
        let began = Self.beginFASTQLaunchRequestOperation(
            title: "FASTQ: \(attributedDisplayTitle)",
            request: request,
            executionService: executionService,
            routeContext: operationRouteContext,
            outputTargetPath: beginOutputPath
        ) { opID in
            OperationCenter.shared.log(id: opID, level: .info, message: "Starting \(attributedDisplayTitle)")
            // An analysis directory (or the batch root around a batch child's
            // output) appears in the sidebar only once this operation completes.
            OperationCenter.shared.trackAnalysisOutput(ownedAnalysisDirectory ?? workingDirectory, for: opID)

            viewerController.updateFASTQOperationStatus("Running FASTQ/FASTA operation...")

            let task = Task.detached(priority: .userInitiated) { [weak self] in
                do {
                    let result: FASTQOperationExecutionResult
                    if AppUITestConfiguration.current.isEnabled,
                       AppUITestConfiguration.current.backendMode == .deterministic,
                       case .assemble(let assemblyRequest, let outputMode) = request {
                        let uiTestRequest = assemblyRequest.replacingOutputDirectory(with: workingDirectory)
                        try AppUITestAssemblyBackend.writeResult(for: uiTestRequest)
                        result = FASTQOperationExecutionResult(
                            resolvedRequest: .assemble(request: uiTestRequest, outputMode: outputMode),
                            executedInvocations: [],
                            importedURLs: [workingDirectory],
                            groupedContainerURL: outputMode == .groupedResult ? workingDirectory : nil
                        )
                    } else {
                        result = try await executionService.execute(
                            request: request,
                            workingDirectory: workingDirectory,
                            logHandler: { level, message in
                                DispatchQueue.main.async {
                                    MainActor.assumeIsolated {
                                        OperationCenter.shared.log(id: opID, level: level, message: message)
                                    }
                                }
                            },
                            progress: { [weak self] fraction, message in
                                DispatchQueue.main.async {
                                    MainActor.assumeIsolated {
                                        self?.viewerController.updateFASTQOperationStatus(message)
                                        _ = OperationCenter.shared.updateWithLog(
                                            id: opID,
                                            progress: fraction,
                                            detail: message
                                        )
                                    }
                                }
                            }
                        )
                    }
                    let elapsed = Date().timeIntervalSince(startTime)
                    let completionTarget = result.groupedContainerURL ?? result.importedURLs.last
                    // The output paths are known now. This reads the imported manifests, so it stays off the main actor.
                    let rowCommand = FASTQOperationRowCommand.refinement(for: result)
                    let (chanceNotice, floorLimitLine) = FASTQDemultiplexChanceNotice.rowWords(for: result)

                    DispatchQueue.main.async { [weak self] in
                        MainActor.assumeIsolated {
                            OperationCenter.shared.log(id: opID, level: .info, message: "Completed in \(String(format: "%.1f", elapsed))s")
                            FASTQDemultiplexChanceNotice.log(chanceNotice, floorLimitLine, id: opID, in: OperationCenter.shared)
                            FASTQOperationRowCommand.apply(rowCommand, to: opID)
                            let completionDetail = "Done in \(String(format: "%.1f", elapsed))s"
                            guard FASTQOperationCompletion.complete(
                                id: opID,
                                detail: FASTQDemultiplexChanceNotice.rowDetail(chanceNotice, floorLimitLine, completionDetail),
                                result: result,
                                warning: chanceNotice != nil
                            ) else { return }
                            guard let self else { return }
                            if let completionTarget {
                                self.recordUITestEvent(
                                    "fastq.operation.completed target=\(completionTarget.lastPathComponent)"
                                )
                                self.refreshSidebarAndSelectDerivedURL(completionTarget) { [weak self] in
                                    guard let self else { return }
                                    switch result.resolvedRequest {
                                    case .assemble:
                                        self.displayAssemblyAnalysisFromSidebar(at: completionTarget)
                                    case .map:
                                        self.displayMappingAnalysisFromSidebar(at: completionTarget)
                                    default:
                                        break
                                    }
                                    self.requestInspectorDocumentModeAfterDownload()
                                }
                            } else {
                                self.sidebarController.requestReloadFromFilesystem()
                                self.requestInspectorDocumentModeAfterDownload()
                            }
                        }
                    }
                } catch is CancellationError {
                    let elapsed = Date().timeIntervalSince(startTime)
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            OperationCenter.shared.log(
                                id: opID,
                                level: .info,
                                message: "Cancelled after \(String(format: "%.1f", elapsed))s"
                            )
                            if let failedRunDirectory {
                                AnalysesFolder.discardFailedAnalysisDirectory(failedRunDirectory)
                            }
                            _ = OperationCenter.shared.acknowledgeCancellation(id: opID, detail: "Cancelled by user")
                        }
                    }
                } catch {
                    let elapsed = Date().timeIntervalSince(startTime)
                    let errorDesc = error.localizedDescription
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            if let failedRunDirectory {
                                AnalysesFolder.discardFailedAnalysisDirectory(failedRunDirectory)
                            }
                            OperationCenter.shared.log(
                                id: opID,
                                level: .error,
                                message: "Failed after \(String(format: "%.1f", elapsed))s: \(errorDesc)"
                            )
                            _ = OperationCenter.shared.fail(
                                id: opID,
                                detail: "Failed after \(String(format: "%.1f", elapsed))s",
                                errorMessage: errorDesc,
                                errorDetail: "\(error)"
                            )
                        }
                    }
                }
            }
            OperationCenter.shared.setCancelCallback(for: opID) { task.cancel() }
        }
        return began.startedID
    }

    /// Polls `center.items` until the item with `id` reaches a terminal
    /// (`!isActive`) state, or is no longer present at all (a finished item
    /// can be trimmed out of the list by `OperationCenter`'s retention
    /// limit; its absence is treated as terminal, since only
    /// already-finished items are ever trimmed). Used exclusively to
    /// serialize the `.assemble` per-bundle fan-out (review round 2):
    /// dispatching child k+1 only after child k's own operation has
    /// completed, cancelled, or failed, while still letting each child run
    /// through its own independent `Task.detached` (so its failure is
    /// isolated and does not abort the remaining children).
    ///
    /// `center` defaults to `OperationCenter.shared` for production call
    /// sites; tests inject an isolated `OperationCenter()` instance
    /// (matching this file's/`OperationRoutingTests`' existing pattern for
    /// every other `OperationCenter`-touching behavioral test) so they can
    /// drive `start`/`complete`/`fail` deterministically without touching
    /// global state shared with other tests.
    ///
    /// Polling (rather than a Combine subscription on `center.changes`) is
    /// deliberate: this gates between multi-minute assembler runs, not
    /// fine-grained realtime UI updates, so a short fixed poll interval
    /// adds negligible latency while avoiding any
    /// subscription-lifetime/cancellable-management complexity for a
    /// one-shot "wait until terminal" check.
    func awaitOperationTerminal(
        id: UUID,
        center: OperationCenter = .shared,
        pollInterval: Duration = .milliseconds(200)
    ) async {
        await Self.pollUntilOperationTerminal(id: id, center: center, pollInterval: pollInterval)
    }

    /// The `static`, `self`-free polling body `awaitOperationTerminal`
    /// delegates to (BG5, batch-results-grouping spec §6). Exists as a
    /// separate `static` function -- not merely inlined into the instance
    /// method above -- so the Savont fan-out's completion barrier (below,
    /// intentionally CONCURRENT dispatch, unlike the `.assemble` fan-out's
    /// sequential one) can await every child's terminal state from a
    /// context that captures only VALUES (`OperationCenter.shared` and each
    /// child's opID), with no dependency on `self` surviving until the
    /// barrier resolves -- if the controller deallocates mid-batch, the
    /// barrier and the empty-batch cleanup that follows it must still run.
    static func pollUntilOperationTerminal(
        id: UUID,
        center: OperationCenter = .shared,
        pollInterval: Duration = .milliseconds(200)
    ) async {
        while true {
            guard let item = center.items.first(where: { $0.id == id }) else {
                return
            }
            if !item.state.isActive {
                return
            }
            // A cancelled waiter still owns its child-drain barrier. An
            // uncancelled delay avoids a busy loop while the child tears down.
            await withCheckedContinuation { continuation in
                let seconds = Double(pollInterval.components.seconds) + Double(pollInterval.components.attoseconds) / 1e18
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0.001, seconds)) {
                    continuation.resume()
                }
            }
        }
    }

    func outputDirectoryWritesIntoCurrentProject(_ outputDirectory: URL) -> Bool {
        guard let currentProjectURL = sidebarController.currentProjectURL?.standardizedFileURL else {
            return false
        }
        let projectPath = currentProjectURL.resolvingSymlinksInPath().path
        let outputPath = outputDirectory.resolvingSymlinksInPath().path
        return outputPath == projectPath || outputPath.hasPrefix(projectPath + "/")
    }

    func uniqueFASTQOperationOutputDirectory(
        in parentDirectory: URL,
        request: FASTQOperationLaunchRequest,
        preferredFolderName: String? = nil
    ) -> URL {
        let stem: String
        if let preferredFolderName,
           !preferredFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            stem = FASTQDemultiplexOutputFolderName.sanitize(preferredFolderName)
        } else {
            let baseName = request.persistedOperationTitle
                .lowercased()
                .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            stem = baseName.isEmpty ? "fastq-operation" : baseName
        }

        var candidate = parentDirectory.appendingPathComponent(stem, isDirectory: true)
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = parentDirectory.appendingPathComponent("\(stem)-\(counter)", isDirectory: true)
            counter += 1
        }
        return candidate
    }

    /// Rebases/reloads the sidebar and selects a newly-derived output.
    ///
    /// The recursive project scan (`reloadFromFilesystemAsync`) runs off the main
    /// actor; only the cheap apply and the selection happen back on it once the
    /// scan returns. Callers that invoke this from a synchronous
    /// `MainActor.assumeIsolated` completion cannot themselves `await`, so this
    /// method stays synchronous and does the reload-dependent follow-up (including
    /// `didSelect`) inside its own detached continuation instead.
    func refreshSidebarAndSelectDerivedURL(_ url: URL, didSelect: (@MainActor () -> Void)? = nil) {
        let standardizedURL = url.standardizedFileURL
        let containingDirectory = standardizedURL.deletingLastPathComponent()
        let currentProject = sidebarController.currentProjectURL?.standardizedFileURL

        let targetRoot: URL
        if let currentProject, isURL(standardizedURL, inside: currentProject) {
            targetRoot = currentProject
        } else if let activeProject = DocumentManager.shared.activeProject?.url.standardizedFileURL,
                  isURL(standardizedURL, inside: activeProject) {
            targetRoot = activeProject
        } else {
            targetRoot = containingDirectory
        }

        mainSplitLogger.info("refreshSidebarAndSelectDerivedURL: derived='\(standardizedURL.path, privacy: .public)' targetRoot='\(targetRoot.path, privacy: .public)'")
        if currentProject != targetRoot {
            mainSplitLogger.info("refreshSidebarAndSelectDerivedURL: Rebasing sidebar project root to '\(targetRoot.path, privacy: .public)'")
            sidebarController.openProject(at: targetRoot)
            finishRefreshSidebarAndSelectDerivedURL(standardizedURL, didSelect: didSelect)
            return
        }

        // Plain `Task`: this method is already running on the main actor
        // (MainSplitViewController is @MainActor), so the task inherits that
        // isolation without an explicit, and here redundant, `@MainActor` hop.
        Task { [weak self, weak sidebarController] in
            await sidebarController?.reloadFromFilesystemAsync(notifyUnchangedSelectionRefresh: true)?.value
            self?.finishRefreshSidebarAndSelectDerivedURL(standardizedURL, didSelect: didSelect)
        }
    }

    private func finishRefreshSidebarAndSelectDerivedURL(_ standardizedURL: URL, didSelect: (@MainActor () -> Void)?) {
        // A run's output is a selection a person asked for, so the focus rule of the viewer shown takes it.
        let selected = sidebarController.selectItem(forURL: standardizedURL, explicit: true)
        if !selected {
            mainSplitLogger.warning("refreshSidebarAndSelectDerivedURL: Could not select derived output '\(standardizedURL.path, privacy: .public)' after reload")
            recordUITestEvent("sidebar.selection.failed \(standardizedURL.lastPathComponent)")
            return
        }
        recordUITestEvent("sidebar.selection.succeeded \(standardizedURL.lastPathComponent)")
        didSelect?()
    }

    /// Returns true when `url` is inside `directory` using resolved paths.
    func isURL(_ url: URL, inside directory: URL) -> Bool {
        let child = url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let parent = directory.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        return child.count >= parent.count && child.starts(with: parent)
    }

    func requestInspectorDocumentModeAfterDownload() {
        NotificationCenter.default.post(
            name: .showInspectorRequested,
            object: nil,
            userInfo: [
                NotificationUserInfoKey.inspectorTab: "document",
                NotificationUserInfoKey.windowStateScope: windowStateScope
            ]
        )
    }

    func displayImportedProjectFile(at url: URL) {
        refreshSidebarAndSelectDerivedURL(url)
        guard let selectedItem = sidebarController.selectedItems().first,
              selectedItem.url?.standardizedFileURL == url.standardizedFileURL else {
            return
        }
        displayContent(for: selectedItem)
    }

    /// Loads a genomics file in the background using structured concurrency.
    func loadGenomicsFileInBackground(url: URL) {
        loadExternalDocument(at: url)
    }
}
