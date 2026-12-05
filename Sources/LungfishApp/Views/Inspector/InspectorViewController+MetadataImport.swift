// InspectorViewController.swift - Selection details inspector
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import SwiftUI
import LungfishCore
import LungfishIO
import LungfishGenotypeUI
import LungfishOperations
import LungfishWorkflow
import LungfishKit
import os.log

extension InspectorViewController {
    // MARK: - Metadata Import

    private struct SampleMetadataImportContext {
        let knownSampleIds: Set<String>
        let identityIndex: SampleIdentityIndex?
        let identityInputURLs: [URL]
        let bundleURL: URL?
        let applyStore: (SampleMetadataStore) -> Void
    }

    private enum InspectorSampleMetadataImportError: LocalizedError {
        case noImportContext
        case unreadableFile
        case noSampleColumn
        case writeDenied

        var errorDescription: String? {
            switch self {
            case .noImportContext:
                return "No sample list is available for the current result."
            case .unreadableFile:
                return "The selected metadata file could not be read."
            case .noSampleColumn:
                return "No column in this file contains values matching the known sample IDs."
            case .writeDenied:
                return "The current project cannot be modified right now."
            }
        }
    }

    @objc func handleMetadataImportRequested(_ notification: Notification) {
        _ = handleMetadataImportRequested(notification, shouldPresentPanel: true)
    }

    @discardableResult
    func handleMetadataImportRequested(
        _ notification: Notification,
        shouldPresentPanel: Bool
    ) -> Bool {
        guard ScopedEventFilter.accept(notification, for: windowStateScope) else { return false }
        guard shouldPresentPanel else { return true }

        presentMetadataImportPanel()
        return true
    }

    private func presentMetadataImportPanel() {
        let panel = FeatureFilePanelFactory.inspectorTextMetadataImportPanel()

        guard let window = self.view.window else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.handleMetadataImport(from: url)
                }
            }
        }
    }

    private func handleMetadataImport(from url: URL) {
        guard let context = currentSampleMetadataImportContext() else {
            showMetadataImportAlert(
                title: "No Samples Available",
                message: InspectorSampleMetadataImportError.noImportContext.localizedDescription
            )
            return
        }
        guard let data = try? Data(contentsOf: url) else {
            showMetadataImportAlert(
                title: "Metadata Import Failed",
                message: InspectorSampleMetadataImportError.unreadableFile.localizedDescription
            )
            return
        }

        guard let scanResult = try? SampleMetadataStore.scanForSampleColumn(
            csvData: data,
            knownSampleIds: context.knownSampleIds
        ) else {
            showMetadataImportAlert(
                title: "Metadata Import Failed",
                message: InspectorSampleMetadataImportError.unreadableFile.localizedDescription
            )
            return
        }

        guard let best = scanResult.bestColumn else {
            showMetadataImportAlert(
                title: "No Sample Column Found",
                message: "No column in this file contains values matching the known sample IDs. Check that your metadata file includes a column with sample names."
            )
            return
        }

        if best.matchCount == scanResult.totalRows {
            finishMetadataImportAndReportErrors(
                data: data,
                sourceURL: url,
                scanResult: scanResult,
                sampleColumnIndex: best.index,
                context: context
            )
        } else {
            let alert = NSAlert()
            alert.messageText = "Confirm Sample Column"
            alert.informativeText = "Column \"\(best.name)\" matched \(best.matchCount) of \(scanResult.totalRows) rows to sample IDs. Use this column?"
            alert.alertStyle = .informational
            alert.addButton(withTitle: "Use \"\(best.name)\"")
            if scanResult.candidates.count > 1 {
                alert.addButton(withTitle: "Choose Another\u{2026}")
            }
            alert.addButton(withTitle: "Cancel")

            guard let window = self.view.window else { return }
            alert.beginSheetModal(for: window) { [weak self] response in
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        switch response {
                        case .alertFirstButtonReturn:
                            self.finishMetadataImportAndReportErrors(
                                data: data,
                                sourceURL: url,
                                scanResult: scanResult,
                                sampleColumnIndex: best.index,
                                context: context
                            )
                        case .alertSecondButtonReturn where scanResult.candidates.count > 1:
                            self.showSampleColumnPicker(
                                data: data,
                                sourceURL: url,
                                scanResult: scanResult,
                                context: context
                            )
                        default:
                            break
                        }
                    }
                }
            }
        }
    }

    private func showSampleColumnPicker(
        data: Data,
        sourceURL: URL,
        scanResult: MetadataColumnScanResult,
        context: SampleMetadataImportContext
    ) {
        let alert = NSAlert()
        alert.messageText = "Select Sample Column"
        alert.informativeText = "Choose which column contains sample IDs:"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")

        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 280, height: 25), pullsDown: false)
        for candidate in scanResult.candidates {
            popup.addItem(withTitle: "\(candidate.name) (\(candidate.matchCount) of \(scanResult.totalRows) matched)")
            popup.lastItem?.tag = candidate.index
        }
        alert.accessoryView = popup

        guard let window = self.view.window else { return }
        alert.beginSheetModal(for: window) { [weak self] response in
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, response == .alertFirstButtonReturn else { return }
                    let selectedIndex = popup.selectedItem?.tag ?? scanResult.candidates[0].index
                    self.finishMetadataImportAndReportErrors(
                        data: data,
                        sourceURL: sourceURL,
                        scanResult: scanResult,
                        sampleColumnIndex: selectedIndex,
                        context: context
                    )
                }
            }
        }
    }

    private func currentSampleMetadataImportContext() -> SampleMetadataImportContext? {
        if let genotypeDocument = viewModel.documentSectionViewModel.genotypeResultDocument {
            guard !genotypeDocument.sampleIds.isEmpty else { return nil }
            return SampleMetadataImportContext(
                knownSampleIds: Set(genotypeDocument.sampleIds),
                identityIndex: nil,
                identityInputURLs: [],
                bundleURL: genotypeDocument.bundleURL,
                applyStore: { [weak self] store in
                    guard let self,
                          let state = self.viewModel.documentSectionViewModel.genotypeResultDocument else { return }
                    self.viewModel.documentSectionViewModel.updateGenotypeResultDocument(
                        state.replacing(sampleMetadataStore: store)
                    )
                    self.onGenotypeSampleMetadataImported?(store)
                }
            )
        }

        if let presentationContext = viewModel.documentSectionViewModel.sampleMetadataPresentationContext {
            return SampleMetadataImportContext(
                knownSampleIds: presentationContext.identityIndex.canonicalSampleIDs,
                identityIndex: presentationContext.identityIndex,
                identityInputURLs: presentationContext.identityInputURLs,
                bundleURL: presentationContext.finalResultURL,
                applyStore: { [weak self, presentationContext] store in
                    presentationContext.updateSampleMetadataStore(store)
                    self?.viewModel.documentSectionViewModel.sampleMetadataStore = store
                }
            )
        }

        let classifierSampleIds = Set(viewModel.documentSectionViewModel.classifierSampleEntries.map(\.id))
        guard !classifierSampleIds.isEmpty else { return nil }
        return SampleMetadataImportContext(
            knownSampleIds: classifierSampleIds,
            identityIndex: nil,
            identityInputURLs: [],
            bundleURL: viewModel.documentSectionViewModel.bundleAttachmentStore?.bundleURL,
            applyStore: { [weak self] store in
                self?.viewModel.documentSectionViewModel.sampleMetadataStore = store
            }
        )
    }

    private func finishMetadataImportAndReportErrors(
        data: Data,
        sourceURL: URL,
        scanResult: MetadataColumnScanResult,
        sampleColumnIndex: Int,
        context: SampleMetadataImportContext
    ) {
        do {
            _ = try finishMetadataImport(
                data: data,
                sourceURL: sourceURL,
                scanResult: scanResult,
                sampleColumnIndex: sampleColumnIndex,
                context: context
            )
        } catch {
            presentFailure(InspectorFailureReports.importSampleMetadata(error), in: view.window)
        }
    }

    @discardableResult
    private func finishMetadataImport(
        data: Data,
        sourceURL: URL,
        scanResult: MetadataColumnScanResult,
        sampleColumnIndex: Int,
        context: SampleMetadataImportContext
    ) throws -> SampleMetadataStore {
        if let bundleURL = context.bundleURL,
           !canWriteProjectOutputs(bundleURL: bundleURL, workflowName: "Sample metadata import") {
            throw InspectorSampleMetadataImportError.writeDenied
        }

        let result = try SampleMetadataBundleImportService().importMetadata(
            data: data,
            sourceURL: sourceURL,
            scanResult: scanResult,
            sampleColumnIndex: sampleColumnIndex,
            knownSampleIds: context.knownSampleIds,
            identityIndex: context.identityIndex,
            identityInputURLs: context.identityInputURLs,
            bundleURL: context.bundleURL
        )
        context.applyStore(result.store)
        return result.store
    }

    private func showMetadataImportAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        if let window = self.view.window {
            alert.beginSheetModal(for: window)
        }
    }

    func testingImportMetadata(from url: URL) throws {
        guard let context = currentSampleMetadataImportContext() else {
            throw InspectorSampleMetadataImportError.noImportContext
        }
        guard let data = try? Data(contentsOf: url) else {
            throw InspectorSampleMetadataImportError.unreadableFile
        }
        let scanResult = try SampleMetadataStore.scanForSampleColumn(
            csvData: data,
            knownSampleIds: context.knownSampleIds
        )
        guard let best = scanResult.bestColumn else {
            throw InspectorSampleMetadataImportError.noSampleColumn
        }
        try finishMetadataImport(
            data: data,
            sourceURL: url,
            scanResult: scanResult,
            sampleColumnIndex: best.index,
            context: context
        )
    }

    /// Updates the NVD manifest in the Document section.
    ///
    /// - Parameter manifest: The NVD manifest, or nil to clear
    public func updateNvdManifest(_ manifest: NvdManifest?) {
        viewModel.documentSectionViewModel.updateNvdManifest(manifest)
    }

    func assemblyContextRows(
        result: AssemblyResult,
        provenance: AssemblyProvenance?,
        scientificProvenance: ProvenanceEnvelope? = nil
    ) -> [(String, String)] {
        var rows: [(String, String)] = [
            ("Assembler", provenance?.assembler ?? result.tool.displayName),
            ("Read Type", result.readType.displayName),
        ]

        if let version = provenance?.assemblerVersion ?? result.assemblerVersion, !version.isEmpty {
            rows.append(("Version", version))
        }
        if let options = scientificProvenance?.options {
            // Recorded by `lungfish-cli assemble` for every run; "default"
            // means no curated profile was applied.
            let profile = (options.explicit["profile"] ?? options.resolvedDefaults["profile"])?.stringValue
            if let profile, !profile.isEmpty, profile != "default" {
                rows.append(("Profile", profile))
            }
            let basis = (options.explicit["profileBasis"] ?? options.resolvedDefaults["profileBasis"])?.stringValue
            if let basis, !basis.isEmpty {
                rows.append(("Profile Basis", basis))
            }
        }
        if let provenance {
            rows.append(("Execution Backend", provenance.executionBackend.rawValue))
            if let managedEnvironment = provenance.managedEnvironment, !managedEnvironment.isEmpty {
                rows.append(("Environment", managedEnvironment))
            }
            if let launcherCommand = provenance.launcherCommand, !launcherCommand.isEmpty {
                rows.append(("Launcher", launcherCommand))
            }
            rows.append(("Run Date", Self.assemblyDateFormatter.string(from: provenance.assemblyDate)))
            rows.append(("Host", "\(provenance.hostOS) • \(provenance.hostArchitecture)"))
            rows.append(("Lungfish", provenance.lungfishVersion))
            rows.append(("Mode", provenance.parameters.mode))
            rows.append(("K-mer Sizes", provenance.parameters.kmerSizes))
            rows.append(("Threads", String(provenance.parameters.threads)))
            rows.append(("Memory", "\(provenance.parameters.memoryGB) GB"))
            rows.append(("Minimum Contig Length", "\(provenance.parameters.minContigLength) bp"))
        }

        if provenance == nil, let scientificProvenance {
            let runtime = scientificProvenance.runtimeIdentity
            rows.append(("Workflow", scientificProvenance.workflowName))
            rows.append(("Workflow Version", scientificProvenance.workflowVersion ?? "Not recorded"))
            rows.append(("Workflow Command", scientificProvenance.reproducibleCommand))
            rows.append(("Run Date", Self.assemblyDateFormatter.string(from: scientificProvenance.createdAt)))
            rows.append(("Host", "\(runtime.operatingSystemVersion ?? "Not recorded") • \(runtime.architecture ?? "Not recorded")"))
            rows.append(("Lungfish", runtime.appVersion ?? "Not recorded"))
            if let environment = runtime.condaEnvironment, !environment.isEmpty {
                rows.append(("Environment", environment))
            }
            if let container = runtime.containerImage, !container.isEmpty {
                rows.append(("Container", container))
            }
            if let exitStatus = scientificProvenance.exitStatus {
                rows.append(("Exit Status", String(exitStatus)))
            }
        }

        rows.append(("Wall Time", String(format: "%.1fs", result.wallTimeSeconds)))
        rows.append(("Contigs", "\(result.statistics.contigCount)"))
        rows.append(("Total Assembled bp", "\(result.statistics.totalLengthBP)"))
        rows.append(("N50", "\(result.statistics.n50) bp"))
        rows.append(("L50", "\(result.statistics.l50)"))
        rows.append(("Longest Contig", "\(result.statistics.largestContigBP) bp"))
        rows.append(("Global GC", String(format: "%.1f%%", result.statistics.gcPercent)))
        rows.append(("Command", provenance?.commandLine ?? result.commandLine))
        rows.append(("Output Directory", result.outputDirectory.path))

        return rows
    }

    func assemblyArtifactRows(result: AssemblyResult) -> [AssemblyDocumentArtifactRow] {
        let legacyURL = result.outputDirectory.appendingPathComponent(AssemblyProvenance.filename)
        let canonicalURL = result.outputDirectory.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
        let provenanceURL = !FileManager.default.fileExists(atPath: legacyURL.path)
            && FileManager.default.fileExists(atPath: canonicalURL.path) ? canonicalURL : legacyURL
        return [
            .init(label: "Contigs FASTA", fileURL: result.contigsPath),
            .init(label: "Scaffolds FASTA", fileURL: result.scaffoldsPath),
            .init(label: "Graph", fileURL: result.graphPath),
            .init(label: "Log", fileURL: result.logPath),
            .init(label: "Parameters", fileURL: result.paramsPath),
            .init(
                label: "Provenance",
                fileURL: provenanceURL
            ),
        ]
    }

    private static let assemblyDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    /// Injects the shared AI assistant service used by the embedded inspector tab.
    public func setAIAssistantService(_ service: AIAssistantService) {
        viewModel.aiAssistantService = service
    }

    /// Populates the sample section view model from the bundle's variant databases.
    ///
    /// Opens each variant database and aggregates sample names and metadata field names.
    func updateSampleSection(from bundle: ReferenceBundle) {
        var allSampleNames: [String] = []
        var sampleNameSet = Set<String>()
        var allMetadataFields: Set<String> = []
        var allSampleMetadata: [String: [String: String]] = [:]
        var allSourceFiles: [String: String] = [:]
        var dbByTrackId: [String: VariantDatabase] = [:]
        var variantDBURLs: [URL] = []

        for vTrackId in bundle.variantTrackIds {
            guard let trackInfo = bundle.variantTrack(id: vTrackId),
                  let dbPath = trackInfo.databasePath else { continue }
            guard let dbURL = try? BundleManifest.validatedBundleMemberURL(
                for: dbPath,
                in: bundle.url,
                field: "variants[\(vTrackId)].databasePath"
            ) else { continue }
            guard FileManager.default.fileExists(atPath: dbURL.path) else { continue }
            do {
                let db = try VariantDatabase(url: dbURL)
                dbByTrackId[vTrackId] = db
                variantDBURLs.append(dbURL)
                for name in db.sampleNames() where sampleNameSet.insert(name).inserted {
                    allSampleNames.append(name)
                }
                let fields = db.metadataFieldNames()
                allMetadataFields.formUnion(fields)

                // Load per-sample metadata and source files
                for (name, metadata) in db.allSampleMetadata() {
                    allSampleMetadata[name] = metadata
                }
                let sources = db.allSourceFiles()
                for (name, file) in sources {
                    allSourceFiles[name] = file
                }
            } catch {
                inspectorLogger.warning("updateSampleSection: Failed to open variant database '\(vTrackId, privacy: .public)': \(error.localizedDescription)")
            }
        }

        let sampleCount = allSampleNames.count
        viewModel.sampleSectionViewModel.update(
            sampleCount: sampleCount,
            sampleNames: allSampleNames,
            metadataFields: allMetadataFields.sorted(),
            sampleMetadata: allSampleMetadata,
            sourceFiles: allSourceFiles
        )

        // Wire save callback for metadata editing
        let capturedURLs = variantDBURLs
        let capturedBundleURL = bundle.url
        viewModel.sampleSectionViewModel.onSaveMetadata = { [weak self] sampleName, metadata in
            // canWriteProjectOutputs already presents an alert on denial
            // (ProjectWriteGatePresenter.presentBlockedWrite), so no
            // additional alert is needed here -- just report failure so
            // SampleSectionViewModel.saveMetadataEdits() rolls back its
            // optimistic write (AS13 / task E4).
            guard self?.canWriteProjectOutputs(
                bundleURL: capturedBundleURL,
                workflowName: "Sample metadata edit"
            ) == true else { return false }
            do {
                let targets = capturedURLs.map {
                    VariantSampleMetadataImportTarget(databaseURL: $0)
                }
                let result = try VariantSampleMetadataMutationService().updateSampleMetadata(
                    sampleName: sampleName,
                    metadata: metadata,
                    bundleURL: capturedBundleURL,
                    targets: targets
                )
                inspectorLogger.info("updateSampleSection: Saved metadata for '\(sampleName)' to \(result.totalUpdated) variant database(s)")
                return true
            } catch {
                inspectorLogger.warning("updateSampleSection: Failed to save metadata: \(error.localizedDescription)")
                // AS13 (task E4): this path previously only logged a
                // warning with no user-facing indication that the edit
                // was lost. The write-blocked path above already alerts;
                // this is the other failure mode (mutation threw despite
                // write access being granted).
                if let window = self?.view.window {
                    self?.presentFailure(InspectorFailureReports.saveSampleMetadata(sampleName: sampleName, error), in: window)
                }
                return false
            }
        }

        // Wire import callback
        viewModel.sampleSectionViewModel.onImportMetadata = { [weak self] in
            self?.presentMetadataImportPanel(variantDBURLs: capturedURLs, bundle: bundle)
        }

        // Wire variant databases for track-aware genotype lookups.
        viewModel.variantSectionViewModel.variantDatabasesByTrackId = dbByTrackId

        inspectorLogger.info("updateSampleSection: \(sampleCount) samples, \(allMetadataFields.count) metadata fields, \(allSourceFiles.count) source files")
    }

    /// Presents an open panel for importing sample metadata from TSV/CSV.
    private func presentMetadataImportPanel(variantDBURLs: [URL], bundle: ReferenceBundle) {
        guard canWriteProjectOutputs(bundleURL: bundle.url, workflowName: "Sample metadata import") else {
            return
        }
        let panel = FeatureFilePanelFactory.variantSampleMetadataImportPanel()

        guard let window = view.window else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let fileURL = panel.url else { return }
            guard self?.canWriteProjectOutputs(
                bundleURL: bundle.url,
                workflowName: "Sample metadata import"
            ) == true else { return }
            let ext = fileURL.pathExtension.lowercased()
            let format: MetadataFormat = ext == "csv" ? .csv : .tsv

            do {
                let targets = variantDBURLs.map {
                    VariantSampleMetadataImportTarget(databaseURL: $0)
                }
                let result = try VariantSampleMetadataImportService(toolName: LungfishAppIdentity.recordedToolName, toolKind: LungfishAppIdentity.recordedToolKind).importMetadata(
                    from: fileURL,
                    format: format,
                    bundleURL: bundle.url,
                    targets: targets
                )
                inspectorLogger.info("importSampleMetadata: Updated \(result.totalUpdated) samples from \(fileURL.lastPathComponent)")
                // Refresh the sample section
                self?.updateSampleSection(from: bundle)
            } catch {
                self?.presentFailure(InspectorFailureReports.importSampleMetadata(error), in: window)
            }
        }
    }

    func makeReadDisplaySettingsPayload(from vm: ReadStyleSectionViewModel) -> [AnyHashable: Any] {
        var payload: [AnyHashable: Any] = [
            NotificationUserInfoKey.showReads: vm.showReads,
            NotificationUserInfoKey.maxReadRows: Int(vm.maxReadRows),
            NotificationUserInfoKey.maxDisplayedDepth: ReadViewportPolicy.clampMaxDisplayedDepth(Int(vm.maxDisplayedDepth)),
            NotificationUserInfoKey.limitReadRows: vm.limitReadRows,
            NotificationUserInfoKey.verticalCompressContig: vm.verticallyCompressContig,
            NotificationUserInfoKey.minMapQ: Int(vm.minMapQ),
            NotificationUserInfoKey.showMismatches: vm.showMismatches,
            NotificationUserInfoKey.showSoftClips: vm.showSoftClips,
            NotificationUserInfoKey.showIndels: vm.showIndels,
            NotificationUserInfoKey.showStrandColors: vm.showStrandColors,
            NotificationUserInfoKey.readSortMode: vm.readSortMode.rawValue,
            NotificationUserInfoKey.readColorMode: vm.readColorMode.rawValue,
            NotificationUserInfoKey.consensusMaskingEnabled: vm.consensusMaskingEnabled,
            NotificationUserInfoKey.consensusGapThresholdPercent: Int(vm.consensusGapThresholdPercent),
            NotificationUserInfoKey.consensusMinDepth: Int(vm.consensusMinDepth),
            NotificationUserInfoKey.coverageScaleMode: vm.coverageScaleMode.rawValue,
            NotificationUserInfoKey.consensusMaskingMinDepth: Int(vm.consensusMaskingMinDepth),
            NotificationUserInfoKey.consensusMinMapQ: Int(vm.consensusMinMapQ),
            NotificationUserInfoKey.consensusMinBaseQ: Int(vm.consensusMinBaseQ),
            NotificationUserInfoKey.showConsensusTrack: vm.showConsensusTrack,
            NotificationUserInfoKey.consensusMode: vm.consensusMode.rawValue,
            NotificationUserInfoKey.consensusUseAmbiguity: vm.consensusUseAmbiguity,
            NotificationUserInfoKey.excludeFlags: vm.computedExcludeFlags,
            NotificationUserInfoKey.selectedReadGroups: vm.selectedReadGroups,
            NotificationUserInfoKey.visibleAlignmentTrackID: vm.selectedVisibleAlignmentTrackID ?? "",
            NotificationUserInfoKey.msaNumberingMode: vm.msaNumberingMode.rawValue,
            NotificationUserInfoKey.msaConsensusLowSupportThresholdPercent: Int(vm.msaConsensusLowSupportThresholdPercent),
            NotificationUserInfoKey.msaConsensusHighGapThresholdPercent: Int(vm.msaConsensusHighGapThresholdPercent),
            NotificationUserInfoKey.msaConsensusMaskSymbolMode: vm.msaConsensusMaskSymbolMode.rawValue,
            NotificationUserInfoKey.msaReferenceRowID: vm.selectedMSAReferenceRowID ?? "",
            NotificationUserInfoKey.msaResidueIdentityDisplayMode: vm.msaResidueIdentityDisplayMode.rawValue,
        ]
        if let position = vm.readSortPosition {
            payload[NotificationUserInfoKey.readSortPosition] = position
        }
        return payload
    }

    /// Updates the Inspector from explicit detached-evidence capabilities.  This
    /// path intentionally does not call any bundle or mapping setup method.
    func updateClassifierAlignmentInspector(
        capabilities: ClassifierAlignmentInspectorCapabilities,
        applySettings: @escaping ([AnyHashable: Any]) -> Void,
        consensusScopeState: @escaping () -> (scope: AlignmentConsensusScope, unavailableMessage: String?) = { (.wholeContig, nil) },
        setConsensusScope: @escaping (AlignmentConsensusScope) -> Void = { _ in },
        extractConsensus: @escaping () -> Void = {}
    ) {
        let readStyle = viewModel.readStyleSectionViewModel
        let sameEvidence = readStyle.classifierEvidenceCapabilities?.bamPath == capabilities.bamPath
            && readStyle.classifierEvidenceCapabilities?.indexPath == capabilities.indexPath
            && readStyle.classifierEvidenceCapabilities?.selectedTrack.id == capabilities.selectedTrack.id
            && readStyle.classifierEvidenceCapabilities?.provenanceID == capabilities.provenanceID
        if sameEvidence {
            readStyle.refreshClassifierEvidence(capabilities)
        } else {
            readStyle.configureClassifierEvidence(capabilities)
        }
        viewModel.selectionSectionViewModel.referenceBundle = nil
        viewModel.documentSectionViewModel.referenceTrackCapabilities = nil
        viewModel.documentSectionViewModel.alignmentTrackRows = []
        viewModel.documentSectionViewModel.selectVisibleAlignmentTrack = nil
        viewModel.documentSectionViewModel.removeDerivedAlignmentTrack = nil
        viewModel.documentSectionViewModel.visibleAlignmentTrackID = sameEvidence
            ? readStyle.selectedVisibleAlignmentTrackID
            : capabilities.selectedTrack.id
        if !sameEvidence {
            readStyle.onSettingsChanged = { [weak self] in
                guard let self else { return }
                applySettings(self.makeReadDisplaySettingsPayload(from: self.viewModel.readStyleSectionViewModel))
            }
            applySettings(makeReadDisplaySettingsPayload(from: readStyle))
        }
        let scopeState = consensusScopeState()
        readStyle.consensusScope = scopeState.scope
        readStyle.consensusExtractionAvailabilityMessage = scopeState.unavailableMessage
        readStyle.onConsensusScopeChanged = { scope in
            setConsensusScope(scope)
            let updated = consensusScopeState()
            readStyle.consensusScope = updated.scope
            readStyle.consensusExtractionAvailabilityMessage = updated.unavailableMessage
        }
        readStyle.supportsConsensusExtraction = true
        readStyle.onExtractConsensusRequested = extractConsensus
        if case .available = capabilities.status, let provenanceURL = capabilities.provenanceSourceURL {
            viewModel.provenanceSectionViewModel.load(
                item: .init(url: provenanceURL, sidebarType: nil, contentMode: .metagenomics, displayName: capabilities.result),
                clearWhenUnavailable: true,
                // The viewer still shows the classifier result, so its affected-results strip stays.
                speaksForViewer: false
            )
        } else {
            viewModel.provenanceSectionViewModel.clear(speaksForViewer: false)
        }
    }

    private func syncAlignmentTrackInventory(from bundle: ReferenceBundle) {
        viewModel.documentSectionViewModel.updateAlignmentTrackInventory(
            from: bundle,
            visibleTrackID: viewModel.readStyleSectionViewModel.selectedVisibleAlignmentTrackID
        )
        viewModel.documentSectionViewModel.selectVisibleAlignmentTrack = { [weak self] trackID in
            self?.setVisibleAlignmentTrackSelection(trackID)
        }
        viewModel.documentSectionViewModel.removeDerivedAlignmentTrack = { [weak self] trackID in
            self?.removeDerivedAlignmentTrack(trackID)
        }
    }

    private func setVisibleAlignmentTrackSelection(_ trackID: String?) {
        viewModel.readStyleSectionViewModel.selectedVisibleAlignmentTrackID = trackID
        viewModel.documentSectionViewModel.visibleAlignmentTrackID = trackID
        viewModel.readStyleSectionViewModel.onSettingsChanged?()
    }

    private func removeDerivedAlignmentTrack(_ trackID: String) {
        guard let bundleURL = viewModel.documentSectionViewModel.bundleURL else {
            presentSimpleAlert(title: "No Bundle Loaded", message: "Load a .lungfishref bundle before removing a derived alignment.")
            return
        }
        guard let row = viewModel.documentSectionViewModel.alignmentTrackRows.first(where: { $0.id == trackID }),
              row.isRemovable else {
            presentSimpleAlert(title: "Source Alignment", message: "Only derived filtered alignments can be removed from this control.")
            return
        }
        guard let split = parent as? MainSplitViewController else { return }
        guard OperationCenter.shared.canStartOperation(on: bundleURL) else {
            if let holder = OperationCenter.shared.activeLockHolder(for: bundleURL) {
                presentSimpleAlert(
                    title: "Operation in Progress",
                    message: "\"\(holder.title)\" is currently running on this bundle. Please wait for it to finish."
                )
            }
            return
        }

        confirmRemoveDerivedAlignment(rowName: row.name) { [weak self] confirmed in
            guard confirmed, let self else { return }
            self.runRemoveDerivedAlignmentWorkflow(
                trackID: trackID,
                trackName: row.name,
                bundleURL: bundleURL,
                shouldReloadMappingViewer: split.viewerController.activeMappingViewportController != nil
            )
        }
    }

    private func confirmRemoveDerivedAlignment(
        rowName: String,
        completion: @escaping (Bool) -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = "Remove Derived Alignment?"
        alert.informativeText = "This removes \"\(rowName)\" and its BAM, index, and metadata files from this bundle. The source alignment is not changed."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.applyLungfishDestructiveStyle()

        if let window = view.window ?? NSApp.keyWindow {
            alert.beginSheetModal(for: window) { response in
                completion(response == .alertFirstButtonReturn)
            }
        } else {
            NSSound.beep()
            completion(false)
        }
    }

    private func runRemoveDerivedAlignmentWorkflow(
        trackID: String,
        trackName: String,
        bundleURL: URL,
        shouldReloadMappingViewer: Bool
    ) {
        guard canWriteProjectOutputs(bundleURL: bundleURL, workflowName: "Derived alignment removal") else { return }
        guard OperationCenter.shared.canStartOperation(on: bundleURL) else {
            if let holder = OperationCenter.shared.activeLockHolder(for: bundleURL) {
                presentSimpleAlert(
                    title: "Operation in Progress",
                    message: "\"\(holder.title)\" is currently running on this bundle. Please wait for it to finish."
                )
            }
            return
        }

        Self.beginRemoveDerivedAlignmentOperation(
            trackName: trackName,
            trackID: trackID,
            bundleURL: bundleURL,
            routeContext: operationRouteContext(for: bundleURL)
        ) { operationID in
            // `lungfish-cli bam remove-track` removes the track and writes its record (2.10 A51).
            Self.runRemoveDerivedAlignmentThroughCLI(
                bundleURL: bundleURL, trackID: trackID, operationID: operationID
            ) { [weak self] outcome in
                let detail: String
                switch outcome {
                case .success(let completed):
                    detail = completed.message ?? "Removed derived alignment track \"\(trackName)\"."
                case .failure(let error):
                    let message = error.localizedDescription
                    OperationCenterCLIBridge.failOperation(operationID, detail: message, fallbackMessage: message)
                    self?.presentSimpleAlert(title: "Remove Derived Alignment Failed", message: message)
                    return
                }
                guard let self, let split = self.parent as? MainSplitViewController else {
                    _ = OperationCenter.shared.complete(id: operationID, detail: detail) // The command removed the track and no Inspector is left to reload.
                    return
                }
                split.sidebarController.requestReloadFromFilesystem()
                do {
                    if self.viewModel.readStyleSectionViewModel.selectedVisibleAlignmentTrackID == trackID {
                        self.setVisibleAlignmentTrackSelection(nil)
                    }
                    if shouldReloadMappingViewer {
                        try split.viewerController.reloadMappingViewerBundleIfDisplayed()
                    } else {
                        try split.viewerController.displayBundle(at: bundleURL)
                    }
                    _ = OperationCenter.shared.complete(id: operationID, detail: detail)
                } catch {
                    _ = OperationCenter.shared.fail(id: operationID, detail: error.localizedDescription)
                    self.presentFailure(InspectorFailureReports.reloadBundleAfterDerivedAlignmentRemoval(
                        inMappingViewer: shouldReloadMappingViewer, error))
                }
            }
        }
    }

    /// Populates the read style section with alignment statistics from the bundle's metadata DBs.
    func updateAlignmentSection(from bundle: ReferenceBundle) {
        viewModel.documentSectionViewModel.referenceTrackCapabilities =
            ReferenceBundleTrackCapabilities(bundle: bundle)
        viewModel.readStyleSectionViewModel.loadStatistics(from: bundle)
        syncAlignmentTrackInventory(from: bundle)
        viewModel.readStyleSectionViewModel.supportsConsensusExtraction = false
        viewModel.readStyleSectionViewModel.onExtractConsensusRequested = nil

        // Wire the settings-changed callback to post notification
        viewModel.readStyleSectionViewModel.onSettingsChanged = { [weak self] in
            guard let self else { return }
            self.viewModel.documentSectionViewModel.visibleAlignmentTrackID =
                self.viewModel.readStyleSectionViewModel.selectedVisibleAlignmentTrackID
            NotificationCenter.default.post(
                name: .readDisplaySettingsChanged,
                object: self,
                userInfo: self.windowScopedUserInfo(
                    self.makeReadDisplaySettingsPayload(from: self.viewModel.readStyleSectionViewModel)
                )
            )
        }

        viewModel.readStyleSectionViewModel.onMarkDuplicatesRequested = { [weak self] in
            self?.runMarkDuplicatesWorkflow()
        }

        viewModel.readStyleSectionViewModel.onCreateDeduplicatedBundleRequested = { [weak self] in
            self?.runCreateDeduplicatedBundleWorkflow()
        }

        viewModel.readStyleSectionViewModel.onCreateFilteredAlignmentRequested = { [weak self] request in
            self?.runCreateFilteredAlignmentWorkflow(request)
        }

        viewModel.readStyleSectionViewModel.onConvertMappedReadsToAnnotationsRequested = { [weak self] request in
            self?.runConvertMappedReadsToAnnotationsWorkflow(request)
        }

        viewModel.readStyleSectionViewModel.onCallVariantsRequested = { [weak self] in
            self?.runCallVariantsWorkflow()
        }

        viewModel.readStyleSectionViewModel.onPrimerTrimRequested = { [weak self] in
            self?.runPrimerTrimWorkflow()
        }

        inspectorLogger.info("updateAlignmentSection: \(bundle.alignmentTrackIds.count) alignment tracks loaded")
    }

    func updateMappingAlignmentSection(
        from bundle: ReferenceBundle,
        hiddenVariantTrackIDs: Set<String> = [],
        applySettings: @escaping ([AnyHashable: Any]) -> Void
    ) {
        syncEmbeddedVariantTrackVisibility(from: bundle, hiddenTrackIDs: hiddenVariantTrackIDs)
        viewModel.selectionSectionViewModel.referenceBundle = bundle
        viewModel.documentSectionViewModel.bundleURL = bundle.url
        viewModel.documentSectionViewModel.referenceTrackCapabilities =
            ReferenceBundleTrackCapabilities(bundle: bundle)
        viewModel.readStyleSectionViewModel.loadStatistics(from: bundle)
        syncAlignmentTrackInventory(from: bundle)
        viewModel.readStyleSectionViewModel.supportsConsensusExtraction = true
        let mappingScopeState: () -> (scope: AlignmentConsensusScope, unavailableMessage: String?) = { [weak self] in
            guard let split = self?.parent as? MainSplitViewController,
                  let controller = split.viewerController.activeMappingViewportController else {
                return (.wholeContig, AlignmentScientificActionError.contextUnavailable.localizedDescription)
            }
            return controller.consensusScopeState()
        }
        let scopeState = mappingScopeState()
        viewModel.readStyleSectionViewModel.consensusScope = scopeState.scope
        viewModel.readStyleSectionViewModel.consensusExtractionAvailabilityMessage = scopeState.unavailableMessage
        viewModel.readStyleSectionViewModel.onConsensusScopeChanged = { [weak self] scope in
            guard let split = self?.parent as? MainSplitViewController,
                  let controller = split.viewerController.activeMappingViewportController else { return }
            controller.setConsensusScope(scope)
            let updated = mappingScopeState()
            self?.viewModel.readStyleSectionViewModel.consensusScope = updated.scope
            self?.viewModel.readStyleSectionViewModel.consensusExtractionAvailabilityMessage = updated.unavailableMessage
        }
        if let split = parent as? MainSplitViewController,
           let controller = split.viewerController.activeMappingViewportController {
            controller.onConsensusActionStateChanged = { [weak self] in
                guard let self else { return }
                let updated = mappingScopeState()
                self.viewModel.readStyleSectionViewModel.consensusScope = updated.scope
                self.viewModel.readStyleSectionViewModel.consensusExtractionAvailabilityMessage = updated.unavailableMessage
            }
        }
        let identityGate = EmbeddedAlignmentIdentityGate(block: viewModel.readStyleSectionViewModel)
        viewModel.readStyleSectionViewModel.onSettingsChanged = { [weak self] in
            guard let self else { return }
            self.viewModel.documentSectionViewModel.visibleAlignmentTrackID =
                self.viewModel.readStyleSectionViewModel.selectedVisibleAlignmentTrackID
            applySettings(identityGate.payload(
                from: self.makeReadDisplaySettingsPayload(from: self.viewModel.readStyleSectionViewModel)
            ))
            if let split = self.parent as? MainSplitViewController {
                split.viewerController.activeMappingViewportController?.refreshAlignmentActionContextFilters()
            }
        }
        viewModel.readStyleSectionViewModel.onExtractConsensusRequested = { [weak self] in
            guard let self,
                  let split = self.parent as? MainSplitViewController else { return }
            split.viewerController.activeMappingViewportController?.activeSequenceViewerController
                .presentAlignmentConsensusGeneration()
        }
        viewModel.readStyleSectionViewModel.onMarkDuplicatesRequested = { [weak self] in
            self?.runMarkDuplicatesWorkflow()
        }
        viewModel.readStyleSectionViewModel.onCreateDeduplicatedBundleRequested = { [weak self] in
            self?.runCreateDeduplicatedBundleWorkflow()
        }
        viewModel.readStyleSectionViewModel.onCreateFilteredAlignmentRequested = { [weak self] request in
            self?.runCreateFilteredAlignmentWorkflow(request)
        }
        viewModel.readStyleSectionViewModel.onConvertMappedReadsToAnnotationsRequested = { [weak self] request in
            self?.runConvertMappedReadsToAnnotationsWorkflow(request)
        }
        viewModel.readStyleSectionViewModel.onCallVariantsRequested = { [weak self] in
            self?.runCallVariantsWorkflow()
        }
        viewModel.readStyleSectionViewModel.onPrimerTrimRequested = { [weak self] in
            self?.runPrimerTrimWorkflow()
        }
        applySettings(identityGate.payload(from: makeReadDisplaySettingsPayload(from: viewModel.readStyleSectionViewModel)))
        inspectorLogger.info("updateMappingAlignmentSection: \(bundle.alignmentTrackIds.count) alignment tracks loaded")
    }

    /// Offers the embedded viewer's variant tracks as View > Annotations toggles.
    ///
    /// Embedded viewers do not publish `.bundleDidLoad`, so the main window's
    /// index-completion path never fills this inventory for them. The toggles
    /// post `.variantFilterChanged`, which the embedded viewer and its Variants
    /// drawer already honor.
    func syncEmbeddedVariantTrackVisibility(from bundle: ReferenceBundle, hiddenTrackIDs: Set<String>) {
        MainWindowController.synchronizeVariantFilterState(
            viewModel.annotationSectionViewModel,
            variantTypes: [],
            tracks: bundle.manifest.variants.map { VariantTrackVisibilityItem(id: $0.id, name: $0.name) },
            hiddenTrackIDs: hiddenTrackIDs
        )
    }

    func updateReferenceBundleTrackSections(
        from bundle: ReferenceBundle,
        hiddenVariantTrackIDs: Set<String> = [],
        applySettings: @escaping ([AnyHashable: Any]) -> Void
    ) {
        syncEmbeddedVariantTrackVisibility(from: bundle, hiddenTrackIDs: hiddenVariantTrackIDs)
        updateReferenceBundleDocumentState(
            manifest: bundle.manifest,
            bundleURL: bundle.url,
            bundle: bundle
        )
        updateAlignmentSection(from: bundle)
        let referenceScopeState: () -> (scope: AlignmentConsensusScope, unavailableMessage: String?) = { [weak self] in
            guard let split = self?.parent as? MainSplitViewController,
                  let controller = split.viewerController.referenceBundleViewportController else {
                return (.wholeContig, AlignmentScientificActionError.contextUnavailable.localizedDescription)
            }
            return controller.consensusScopeState()
        }
        let scopeState = referenceScopeState()
        viewModel.readStyleSectionViewModel.supportsConsensusExtraction = true
        viewModel.readStyleSectionViewModel.consensusScope = scopeState.scope
        viewModel.readStyleSectionViewModel.consensusExtractionAvailabilityMessage = scopeState.unavailableMessage
        viewModel.readStyleSectionViewModel.onConsensusScopeChanged = { [weak self] scope in
            guard let self,
                  let split = self.parent as? MainSplitViewController,
                  let controller = split.viewerController.referenceBundleViewportController else { return }
            controller.setConsensusScope(scope)
            let updated = referenceScopeState()
            self.viewModel.readStyleSectionViewModel.consensusScope = updated.scope
            self.viewModel.readStyleSectionViewModel.consensusExtractionAvailabilityMessage = updated.unavailableMessage
        }
        if let split = parent as? MainSplitViewController,
           let controller = split.viewerController.referenceBundleViewportController {
            controller.onConsensusActionStateChanged = { [weak self] in
                guard let self else { return }
                let updated = referenceScopeState()
                self.viewModel.readStyleSectionViewModel.consensusScope = updated.scope
                self.viewModel.readStyleSectionViewModel.consensusExtractionAvailabilityMessage = updated.unavailableMessage
            }
        }
        viewModel.readStyleSectionViewModel.onExtractConsensusRequested = { [weak self] in
            guard let self, let split = self.parent as? MainSplitViewController else { return }
            split.viewerController.referenceBundleViewportController?.activeSequenceViewerController
                .presentAlignmentConsensusGeneration()
        }
        let identityGate = EmbeddedAlignmentIdentityGate(block: viewModel.readStyleSectionViewModel)
        viewModel.readStyleSectionViewModel.onSettingsChanged = { [weak self] in
            guard let self else { return }
            self.viewModel.documentSectionViewModel.visibleAlignmentTrackID =
                self.viewModel.readStyleSectionViewModel.selectedVisibleAlignmentTrackID
            applySettings(identityGate.payload(
                from: self.makeReadDisplaySettingsPayload(from: self.viewModel.readStyleSectionViewModel)
            ))
            if let split = self.parent as? MainSplitViewController {
                split.viewerController.referenceBundleViewportController?.refreshAlignmentActionContextFilters()
            }
        }
        applySettings(identityGate.payload(from: makeReadDisplaySettingsPayload(from: viewModel.readStyleSectionViewModel)))
        inspectorLogger.info("updateReferenceBundleTrackSections: \(bundle.alignmentTrackIds.count) alignment tracks loaded")
    }

}

/// Forwards the Inspector's read-style payload to an embedded reference or
/// mapping viewport, carrying the alignment-identity keys (visible track and
/// read groups) only when the Inspector's own choice of them changes.
///
/// The embedded viewport treats those keys as a navigation request, not a
/// display setting. For a mapping result an empty track ID means "All
/// Alignments" and rebuilds the contig list from scratch, clearing the
/// selected contig. Clicking a contig or sequence row also focuses the viewer
/// on that row's own track and read groups without the Inspector knowing.
/// Re-sending the Inspector's unchanged choice with every display toggle, such
/// as "Hide high-gap sites", therefore reset the list, blanked the viewport and
/// dropped the consensus evidence behind "Extract Consensus…".
@MainActor
final class EmbeddedAlignmentIdentityGate {
    private static let trackKey: AnyHashable = NotificationUserInfoKey.visibleAlignmentTrackID
    private static let readGroupsKey: AnyHashable = NotificationUserInfoKey.selectedReadGroups

    /// The block whose person-made changes the gate counts. Weak, since the block holds the closure that holds the gate.
    private weak var block: ReadStyleSectionViewModel?
    private var lastSent: (track: AnyHashable?, trackPicks: Int, readGroupPicks: Int)?

    init(block: ReadStyleSectionViewModel) {
        self.block = block
    }

    /// The first payload is passed through whole so the viewport starts from
    /// the Inspector's choice. Later payloads drop the track when it matches
    /// the last one sent and the person chose nothing in the picker since, so
    /// All Alignments chosen while a row is focused still reaches the viewport
    /// (MAPPING-ROW-FOCUS-PICKER-READS-ALL). They drop the read groups unless
    /// the person changed the list since the last payload. A mapping row owns
    /// its groups, and Reset View or a restore writes the block's list without
    /// sending it, so a value compare would send that list with the next change
    /// of the block (READ-GROUPS-BLOCK-ECHO-CLEARS-ROW).
    func payload(from full: [AnyHashable: Any]) -> [AnyHashable: Any] {
        var payload = full
        let track = full[Self.trackKey] as? AnyHashable
        let trackPicks = block?.visibleAlignmentPicks ?? 0
        let readGroupPicks = block?.readGroupPicks ?? 0
        if let lastSent {
            if track != nil && track == lastSent.track && trackPicks == lastSent.trackPicks {
                payload.removeValue(forKey: Self.trackKey)
            }
            // All Alignments clears the viewer's groups unless the payload names them, so it carries the block's list.
            let sendsAllAlignments = payload[Self.trackKey] as? String == ""
            if readGroupPicks == lastSent.readGroupPicks && !sendsAllAlignments {
                payload.removeValue(forKey: Self.readGroupsKey)
            }
        }
        lastSent = (track, trackPicks, readGroupPicks)
        return payload
    }
}
