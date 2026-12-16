// ONTImportWorkflow.swift - Workflow-layer ONT import with canonical provenance
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

public struct ONTImportWorkflow: Sendable {
    public enum CallerKind: String, Sendable {
        case cli
        case gui
    }

    public enum ImportError: Error, LocalizedError, Sendable, Equatable {
        case outputAlreadyExists([String])
        case optimizationRequiresFlattenedStorage
        case missingFlattenedPayload(String)
        case missingBarcodeFolder(String)
        /// Fix rounds 2 and 3 of lane F-TGCLUMP (Codex S1, RECHECK2 B): what the rollback could not undo. `paths` are
        /// this import's and safe to remove, `unconfirmed` stay where they are, and `setAside` maps another import's
        /// output the rollback kept to the place it belongs.
        case rollbackIncomplete(original: String, paths: [String], unconfirmed: [String] = [], setAside: [String: String] = [:])
        /// Another import or a Replace put a new output under this import's name while it was publishing.
        case outputReplaced(String)
        /// A storage step left more than one FASTQ file in a bundle, so its reads would be counted twice.
        case storageLeftPayloads(bundle: String, files: [String])
        /// A storage step stored more reads than the barcode was assigned.
        case storageAddedReads(bundle: String, assigned: Int, stored: Int)
        /// The reads a bundle stores differ from the reads Trim Galore's report says it wrote.
        case storageCountDisagrees(bundle: String, reported: Int, stored: Int)

        public var errorDescription: String? {
            switch self {
            case .outputAlreadyExists(let paths):
                return "ONT import output already exists: \(paths.joined(separator: ", "))"
            case .optimizationRequiresFlattenedStorage:
                return "ONT import storage optimization requires flattened storage mode."
            case .missingFlattenedPayload(let path):
                return "ONT import could not find a flattened FASTQ payload in \(path)."
            case .missingBarcodeFolder(let bundle):
                return "ONT import could not match '\(bundle)' to a barcode folder of the source, "
                    + "so it could not record which files the bundle came from. Import the run folder again."
            case .rollbackIncomplete(let original, let paths, let unconfirmed, let setAside):
                var words = "The ONT import failed, and LGE could not undo all of it."
                if !paths.isEmpty {
                    words += " Remove \(paths.joined(separator: ", ")), which this import wrote, before importing again."
                }
                for (kept, home) in setAside.sorted(by: { $0.key < $1.key }) {
                    words += " Another import's \(URL(fileURLWithPath: home).lastPathComponent) was set aside at \(kept) "
                        + "and could not be put back. Move it back to \(home) only once nothing else holds that name, "
                        + "and do not overwrite what is there now."
                }
                if !unconfirmed.isEmpty {
                    words += " LGE kept \(unconfirmed.joined(separator: ", ")) because it could not confirm this import "
                        + "wrote them, so check them before removing anything."
                }
                return words + " The import itself failed with this error. \(original)"
            case .outputReplaced(let path):
                return "Another import or a Replace put a new \(URL(fileURLWithPath: path).lastPathComponent) in "
                    + "\(URL(fileURLWithPath: path).deletingLastPathComponent().path) while this import was publishing, so this "
                    + "import stopped and left it as it is. Import the run folder again into a new folder."
            case .storageLeftPayloads(let bundle, let files):
                return "\(bundle) holds \(files.joined(separator: ", ")) after storage optimization, so its reads would be "
                    + "counted twice. The import stopped and published nothing. Check that the project folder can be written, then import again."
            case .storageAddedReads(let bundle, let assigned, let stored):
                return "\(bundle) stores \(stored) reads after storage optimization, more than the \(assigned) reads its "
                    + "barcode was assigned, so the import stopped and published nothing. Import the run folder again."
            case .storageCountDisagrees(let bundle, let reported, let stored):
                return "\(bundle) stores \(stored) reads after Trim Galore, but Trim Galore's report says it wrote "
                    + "\(reported), so the import stopped and published nothing. Import the run folder again."
            }
        }
    }

    public struct OptimizationConfig: Sendable {
        /// Whether a storage tool runs on each bundle, decided once `auto` is resolved for ONT reads, so `auto` that
        /// resolves to no tool stores what `none` stores (fix round 1 of lane F-TGCLUMP, Codex S2).
        public let optimizeStorage: Bool
        /// The tool Optimize Storage asks for. BBTools clumpify unless the caller names another, which is what
        /// `--optimize-storage` alone has always run (lane F-TGCLUMP). `none` when nothing is asked.
        public let requestedClumpingTool: ClumpingTool
        /// The tool that runs on each bundle. `auto` follows the platform rule for ONT reads, which clumps nothing.
        public let clumpingTool: ClumpingTool
        public let qualityBinning: QualityBinningScheme
        public let threads: Int

        public static let disabled = OptimizationConfig(optimizeStorage: false, qualityBinning: .none)

        public init(
            optimizeStorage: Bool,
            clumpingTool: ClumpingTool = .bbtools,
            qualityBinning: QualityBinningScheme = IngestionPlatform.ont.defaultQualityBinning,
            threads: Int = 4
        ) {
            let requested = optimizeStorage ? clumpingTool : ClumpingTool.none
            let resolved = requested == .auto ? ClumpingTool.automaticChoice(for: .oxfordNanopore).tool : requested
            self.requestedClumpingTool = requested
            self.clumpingTool = resolved
            self.optimizeStorage = resolved != ClumpingTool.none
            self.qualityBinning = qualityBinning
            self.threads = threads
        }
    }

    public struct CommandContext: Sendable {
        public let caller: CallerKind
        public let workflowName: String
        public let workflowVersion: String
        public let toolName: String
        public let toolVersion: String
        public let argv: [String]
        public let durableReplayArgv: [String]?
        public let reproducibleCommand: String
        public let explicitOptions: [String: ParameterValue]
        public let defaultOptions: [String: ParameterValue]
        public let resolvedOptions: [String: ParameterValue]
        public let runtimeIdentity: ProvenanceRuntimeIdentity
        public let stderr: String?

        public init(
            caller: CallerKind,
            workflowName: String,
            workflowVersion: String,
            toolName: String,
            toolVersion: String,
            argv: [String],
            durableReplayArgv: [String]? = nil,
            reproducibleCommand: String,
            explicitOptions: [String: ParameterValue],
            defaultOptions: [String: ParameterValue],
            resolvedOptions: [String: ParameterValue],
            runtimeIdentity: ProvenanceRuntimeIdentity = ProvenanceRuntimeIdentity(),
            stderr: String? = nil
        ) {
            self.caller = caller
            self.workflowName = workflowName
            self.workflowVersion = workflowVersion
            self.toolName = toolName
            self.toolVersion = toolVersion
            self.argv = argv
            self.durableReplayArgv = durableReplayArgv
            self.reproducibleCommand = reproducibleCommand
            self.explicitOptions = explicitOptions
            self.defaultOptions = defaultOptions
            self.resolvedOptions = resolvedOptions
            self.runtimeIdentity = runtimeIdentity
            self.stderr = stderr
        }
    }

    public struct Result: Sendable {
        public let importResult: ONTImportResult
        public let provenanceEnvelope: ProvenanceEnvelope
        public let provenanceURLs: [URL]
        /// The reads the storage tool removed across every bundle, Trim Galore's. Nil when the tool keeps every read.
        public let readsRemovedByStorage: Int?

        public init(
            importResult: ONTImportResult,
            provenanceEnvelope: ProvenanceEnvelope,
            provenanceURLs: [URL],
            readsRemovedByStorage: Int? = nil
        ) {
            self.readsRemovedByStorage = readsRemovedByStorage
            self.importResult = importResult
            self.provenanceEnvelope = provenanceEnvelope
            self.provenanceURLs = provenanceURLs
        }
    }

    public typealias ProvenanceWriterClosure = @Sendable (ProvenanceEnvelope, URL) throws -> URL
    /// Writes to a physical directory while using the third URL as the bundle root
    /// for relative provenance sidecars. Staged imports use this to record final paths.
    public typealias LayoutAwareProvenanceWriterClosure = @Sendable (ProvenanceEnvelope, URL, URL) throws -> URL
    public typealias OptimizationRunnerClosure = @Sendable (
        URL,
        OptimizationConfig,
        @escaping @Sendable (Double, String) -> Void
    ) async throws -> [ProvenanceStep]

    private let importer: ONTDirectoryImporter
    private let provenanceWriter: LayoutAwareProvenanceWriterClosure
    private let optimizationRunner: OptimizationRunnerClosure

    public init(
        importer: ONTDirectoryImporter = ONTDirectoryImporter(),
        optimizationRunner: OptimizationRunnerClosure? = nil
    ) {
        self.init(
            importer: importer,
            layoutAwareProvenanceWriter: { envelope, directory, bundleLayoutRoot in
                try ProvenanceWriter().write(envelope, to: directory, bundleLayoutRoot: bundleLayoutRoot)
            },
            optimizationRunner: optimizationRunner
        )
    }

    public init(
        importer: ONTDirectoryImporter = ONTDirectoryImporter(),
        provenanceWriter: @escaping ProvenanceWriterClosure,
        optimizationRunner: OptimizationRunnerClosure? = nil
    ) {
        self.init(
            importer: importer,
            layoutAwareProvenanceWriter: { envelope, directory, _ in
                try provenanceWriter(envelope, directory)
            },
            optimizationRunner: optimizationRunner
        )
    }

    public init(
        importer: ONTDirectoryImporter = ONTDirectoryImporter(),
        layoutAwareProvenanceWriter: @escaping LayoutAwareProvenanceWriterClosure,
        optimizationRunner: OptimizationRunnerClosure? = nil
    ) {
        self.importer = importer
        self.provenanceWriter = layoutAwareProvenanceWriter
        self.optimizationRunner = optimizationRunner ?? ONTImportWorkflow.defaultOptimizationRunner
    }

    public func importDirectory(
        config: ONTImportConfig,
        context: CommandContext,
        optimization: OptimizationConfig = .disabled,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> Result {
        if optimization.optimizeStorage && config.storageMode != .flattened {
            throw ImportError.optimizationRequiresFlattenedStorage
        }

        let runClock = ProvenanceRunClock()
        let layout = try importer.detectLayout(at: config.sourceDirectory)
        let importedBarcodeDirectories = layout.barcodeDirectories.filter {
            config.includeUnclassified || !$0.isUnclassified
        }
        let inputChunkURLs = importedBarcodeDirectories
            .flatMap(\.chunkFiles)
            .map(canonicalURL)
            .sorted { $0.path < $1.path }
        let plannedBundleURLs = expectedBundleURLs(
            outputDirectory: config.outputDirectory,
            barcodeDirectories: importedBarcodeDirectories
        )
        let rollbackPlan = makeRollbackPlan(
            outputDirectory: config.outputDirectory,
            plannedBundleURLs: plannedBundleURLs
        )
        try preflightOutputs(rollbackPlan)

        let stagingConfig = stagedConfig(from: config, outputDirectory: rollbackPlan.stagingOutputDirectory)
        let stagedImportResult: ONTImportResult
        let stagedOptimizationStepsByBundle: [String: [ProvenanceStep]]
        let storage: StorageAccounting?
        // The importer's "Import complete" waits for finish(), after the import is published (fix round 2, Codex S3).
        let ordered = ChunkBinningProgress(storageMode: config.storageMode, optimization: optimization, report: progress)
        do {
            stagedImportResult = try await importer.importDirectory(config: stagingConfig, progress: { ordered.importer($0, $1) })
            stagedOptimizationStepsByBundle = try await optimizeImportedBundlesIfNeeded(
                bundleURLs: stagedImportResult.bundleURLs,
                config: stagingConfig,
                optimization: optimization,
                progress: { ordered.binning($0, $1) }
            )
            // Trim Galore removes reads. The manifest keeps the reads each barcode was assigned, and the record names
            // the reads each bundle stores, measured again, checked against Trim Galore's report and stored before
            // anything is published (fix rounds 1 and 2).
            storage = optimization.clumpingTool == .trimGalore
                ? try await Self.storageAccounting(
                    of: stagedImportResult, reportedWritten: Self.reportedReadsWritten(stagedOptimizationStepsByBundle)
                )
                : nil
        } catch {
            throw rolledBack(rollbackPlan, after: error)
        }
        let completedAt = runClock.now

        var publication = Publication()
        do {
            _ = try writeImportProvenance(
                storage: storage,
                config: stagingConfig,
                context: context,
                optimization: optimization,
                layout: layout,
                importedBarcodeDirectories: importedBarcodeDirectories,
                inputChunkURLs: inputChunkURLs,
                importResult: stagedImportResult,
                optimizationStepsByBundle: stagedOptimizationStepsByBundle,
                startedAt: runClock.startedAt,
                completedAt: completedAt
            )

            try publishStagedOutputs(rollbackPlan, publication: &publication)

            let finalImportResult = finalImportResult(
                from: stagedImportResult,
                outputDirectory: config.outputDirectory
            )
            let finalOptimizationStepsByBundle = remapOptimizationStepsByBundle(
                stagedOptimizationStepsByBundle,
                from: stagedImportResult.bundleURLs,
                to: finalImportResult.bundleURLs
            )
            let finalProvenance = try writeImportProvenance(
                storage: storage,
                config: config,
                context: context,
                optimization: optimization,
                layout: layout,
                importedBarcodeDirectories: importedBarcodeDirectories,
                inputChunkURLs: inputChunkURLs,
                importResult: finalImportResult,
                optimizationStepsByBundle: finalOptimizationStepsByBundle,
                startedAt: runClock.startedAt,
                completedAt: completedAt,
                // Each bundle must still be the one this import moved (fix round 3, Codex RECHECK2 A). After a failed
                // run-record write, a record that no longer has this import's identity is kept and named, never
                // removed, since the writer may have restored another writer's record (fix round 4, RECHECK3 S1).
                // A successful write is the import's last step, so no rollback follows it.
                beforeWritingInto: { try publication.requireOwned($0) },
                afterFailedRunRecordWrite: { publication.distrustIfChanged($0) }
            )

            ordered.finish()
            return Result(
                importResult: finalImportResult,
                provenanceEnvelope: finalProvenance.envelope,
                provenanceURLs: finalProvenance.urls,
                readsRemovedByStorage: storage?.totalRemoved
            )
        } catch {
            throw rolledBack(rollbackPlan, publication: publication, after: error)
        }
    }

    private func writeImportProvenance(
        storage: StorageAccounting?,
        config: ONTImportConfig,
        context: CommandContext,
        optimization: OptimizationConfig,
        layout: ONTDirectoryLayout,
        importedBarcodeDirectories: [ONTBarcodeDirectory],
        inputChunkURLs: [URL],
        importResult: ONTImportResult,
        optimizationStepsByBundle: [String: [ProvenanceStep]],
        startedAt: Date,
        completedAt: Date,
        beforeWritingInto: (URL) throws -> Void = { _ in },
        afterFailedRunRecordWrite: (URL) -> Void = { _ in }
    ) throws -> (envelope: ProvenanceEnvelope, urls: [URL]) {
        let inputDescriptors = try inputChunkURLs.map {
            try ProvenanceFileDescriptor.file(url: $0, format: .fastq, role: .input)
        }
        let parentOutputDescriptors = try parentOutputDescriptors(
            outputDirectory: config.outputDirectory,
            bundleURLs: importResult.bundleURLs
        )
        let parentEnvelope = try provenanceEnvelope(
            storage: storage,
            context: context,
            config: config,
            optimization: optimization,
            layout: layout,
            importedBarcodeCount: importedBarcodeDirectories.count,
            inputDescriptors: inputDescriptors,
            outputDescriptors: parentOutputDescriptors,
            startedAt: startedAt,
            completedAt: completedAt
        )

        let importedOutputDescriptorsByBundle = try concreteOutputDescriptorsByBundle(importResult.bundleURLs)
        var provenanceURLs: [URL] = []
        for bundleURL in importResult.bundleURLs {
            let barcodeDirectory = try barcodeDirectory(
                forBundleURL: bundleURL,
                in: importedBarcodeDirectories
            )
            let childInputDescriptors = try barcodeDirectory.chunkFiles
                .map(canonicalURL)
                .sorted { $0.path < $1.path }
                .map {
                    try ProvenanceFileDescriptor.file(url: $0, format: .fastq, role: .input)
                }
            let bundleKey = canonicalURL(bundleURL).path
            let childOutputDescriptors = importedOutputDescriptorsByBundle[bundleKey] ?? []
            let childEnvelope = try provenanceEnvelope(
                storage: storage,
                context: context,
                config: config,
                optimization: optimization,
                layout: layout,
                importedBarcodeCount: 1,
                inputDescriptors: childInputDescriptors,
                outputDescriptors: childOutputDescriptors,
                startedAt: startedAt,
                completedAt: completedAt,
                barcodeName: barcodeDirectory.barcodeName,
                bundleURL: bundleURL,
                extraSteps: optimizationStepsByBundle[bundleKey] ?? []
            )
            try beforeWritingInto(bundleURL)
            provenanceURLs.append(try provenanceWriter(
                childEnvelope,
                canonicalURL(bundleURL),
                canonicalURL(bundleURL)
            ))
        }
        let runRecordURL = config.outputDirectory.appendingPathComponent(ProvenanceWriter.provenanceFilename)
        try beforeWritingInto(runRecordURL)
        do {
            provenanceURLs.append(try provenanceWriter(
                parentEnvelope,
                canonicalURL(config.outputDirectory),
                canonicalURL(config.outputDirectory)
            ))
        } catch {
            afterFailedRunRecordWrite(runRecordURL)
            throw error
        }

        return (parentEnvelope, provenanceURLs)
    }

    private func provenanceEnvelope(
        storage: StorageAccounting?,
        context: CommandContext,
        config: ONTImportConfig,
        optimization: OptimizationConfig,
        layout: ONTDirectoryLayout,
        importedBarcodeCount: Int,
        inputDescriptors: [ProvenanceFileDescriptor],
        outputDescriptors: [ProvenanceFileDescriptor],
        startedAt: Date,
        completedAt: Date,
        barcodeName: String? = nil,
        bundleURL: URL? = nil,
        extraSteps: [ProvenanceStep] = []
    ) throws -> ProvenanceEnvelope {
        var defaults: [String: ParameterValue] = [
            "includeUnclassified": .boolean(false),
            "concurrency": .integer(4),
            "storageMode": .string(ONTImportStorageMode.chunked.rawValue),
            "optimizeStorage": .boolean(false),
            "qualityBinning": .string(IngestionPlatform.ont.defaultQualityBinning.rawValue),
            "useVirtualConcatenation": .boolean(true),
        ]
        defaults.merge(context.defaultOptions) { _, contextValue in contextValue }

        var resolved = context.resolvedOptions
        resolved["input"] = .file(config.sourceDirectory)
        resolved["output"] = .file(config.outputDirectory)
        resolved["includeUnclassified"] = .boolean(config.includeUnclassified)
        resolved["concurrency"] = .integer(config.maxConcurrentBarcodes)
        resolved["storageMode"] = .string(config.storageMode.rawValue)
        resolved["optimizeStorage"] = .boolean(optimization.optimizeStorage)
        resolved["clumpingTool"] = .string(optimization.requestedClumpingTool.rawValue)
        resolved["resolvedClumpingTool"] = .string(optimization.clumpingTool.rawValue)
        storage?.record(into: &resolved, bundleName: bundleURL?.lastPathComponent)
        resolved["qualityBinning"] = .string(optimization.qualityBinning.rawValue)
        resolved["qualityBinningApplied"] = .boolean(Self.appliesQualityBinning(storageMode: config.storageMode, optimization: optimization))
        resolved["useVirtualConcatenation"] = .boolean(config.useVirtualConcatenation)
        resolved["caller"] = .string(context.caller.rawValue)
        resolved["barcodeDirectoryCount"] = .integer(layout.barcodeDirectories.count)
        resolved["importedBarcodeDirectoryCount"] = .integer(importedBarcodeCount)
        resolved["chunkCount"] = .integer(inputDescriptors.count)
        if let barcodeName {
            resolved["barcode"] = .string(barcodeName)
        }
        if let bundleURL {
            resolved["bundle"] = .file(bundleURL)
        }

        let step = ProvenanceStep(
            toolName: context.toolName,
            toolVersion: context.toolVersion,
            argv: context.argv,
            durableReplayArgv: context.durableReplayArgv,
            reproducibleCommand: context.reproducibleCommand,
            inputs: inputDescriptors,
            outputs: outputDescriptors,
            exitStatus: 0,
            wallTimeSeconds: completedAt.timeIntervalSince(startedAt),
            stderr: context.stderr,
            startedAt: startedAt,
            completedAt: completedAt
        )

        var builder = ProvenanceRunBuilder(
            workflowName: context.workflowName,
            workflowVersion: context.workflowVersion,
            toolName: context.toolName,
            toolVersion: context.toolVersion
        )
        .argv(context.argv)
        .durableReplayArgv(context.durableReplayArgv)
        .reproducibleCommand(context.reproducibleCommand)
        .options(
            explicit: context.explicitOptions,
            defaults: defaults,
            resolved: resolved
        )
        .runtime(context.runtimeIdentity)
        .step(step)

        for extraStep in extraSteps {
            builder = builder.step(extraStep)
        }

        return try builder
        .complete(
            exitStatus: 0,
            stderr: context.stderr,
            startedAt: startedAt,
            endedAt: completedAt
        )
    }

    private func parentOutputDescriptors(outputDirectory: URL, bundleURLs: [URL]) throws -> [ProvenanceFileDescriptor] {
        var descriptors = [
            try ProvenanceFileDescriptor.file(
                url: canonicalURL(outputDirectory.appendingPathComponent(DemultiplexManifest.filename)),
                format: .json,
                role: .output
            ),
        ]
        descriptors.append(contentsOf: bundleURLs.map { bundleURL in
            let canonicalBundleURL = canonicalURL(bundleURL)
            let childProvenanceURL = canonicalBundleURL.appendingPathComponent(ProvenanceWriter.provenanceFilename)
            return ProvenanceFileDescriptor(
                path: canonicalBundleURL.path,
                format: .unknown,
                role: .output,
                sourceProvenancePath: childProvenanceURL.path
            )
        })
        return descriptors.sorted { $0.path < $1.path }
    }

    private func concreteOutputDescriptorsByBundle(
        _ bundleURLs: [URL]
    ) throws -> [String: [ProvenanceFileDescriptor]] {
        var descriptorsByBundle: [String: [ProvenanceFileDescriptor]] = [:]
        for bundleURL in bundleURLs {
            descriptorsByBundle[canonicalURL(bundleURL).path] = try concreteFiles(in: bundleURL).map {
                try ProvenanceFileDescriptor.file(
                    url: $0,
                    format: provenanceFormat(for: $0),
                    role: .output
                )
            }
        }
        return descriptorsByBundle
    }

    private func stagedConfig(from config: ONTImportConfig, outputDirectory: URL) -> ONTImportConfig {
        ONTImportConfig(
            sourceDirectory: config.sourceDirectory,
            outputDirectory: outputDirectory,
            maxConcurrentBarcodes: config.maxConcurrentBarcodes,
            includeUnclassified: config.includeUnclassified,
            storageMode: config.storageMode
        )
    }

    private func finalImportResult(
        from stagedResult: ONTImportResult,
        outputDirectory: URL
    ) -> ONTImportResult {
        ONTImportResult(
            manifest: stagedResult.manifest,
            bundleURLs: stagedResult.bundleURLs.map {
                outputDirectory.appendingPathComponent($0.lastPathComponent, isDirectory: true)
            },
            flowCellID: stagedResult.flowCellID,
            sampleID: stagedResult.sampleID,
            basecallModel: stagedResult.basecallModel,
            totalReadCount: stagedResult.totalReadCount,
            wallClockSeconds: stagedResult.wallClockSeconds
        )
    }

    private func optimizeImportedBundlesIfNeeded(
        bundleURLs: [URL],
        config: ONTImportConfig,
        optimization: OptimizationConfig,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> [String: [ProvenanceStep]] {
        // Binning rewrites the stored scores after the importer measured them, so each binned bundle's statistics
        // are measured again from the reads it stores (Phase 3.0 lane ONT, walk WF-8).
        guard optimization.optimizeStorage else {
            let steps = try await Self.binChunkedPayloads(bundleURLs: bundleURLs, config: config, optimization: optimization, progress: progress)
            for bundleURL in bundleURLs where !steps.isEmpty {
                progress(1.0, "\(bundleURL.deletingPathExtension().lastPathComponent): measuring reads")
                try await ONTDirectoryImporter.remeasureStoredStatistics(ofBundle: bundleURL)
            }
            return steps
        }
        guard config.storageMode == .flattened else {
            throw ImportError.optimizationRequiresFlattenedStorage
        }

        var stepsByBundle: [String: [ProvenanceStep]] = [:]

        for (index, bundleURL) in bundleURLs.enumerated() {
            let bundleKey = canonicalURL(bundleURL).path
            guard FASTQBundle.resolvePrimaryFASTQURL(for: bundleURL) != nil else {
                throw ImportError.missingFlattenedPayload(bundleURL.path)
            }

            stepsByBundle[bundleKey] = try await optimizationRunner(
                bundleURL,
                optimization,
                { fraction, message in
                    let bundleProgress = (Double(index) + fraction) / Double(max(1, bundleURLs.count))
                    progress(bundleProgress, "\(bundleURL.deletingPathExtension().lastPathComponent): \(message)")
                }
            )
            try Self.requireOnePayload(in: bundleURL)
            // Binning rewrites the scores, so they are measured again. Trim Galore's bundles are measured by
            // `storageAccounting(of:)`, which stores what it measures or fails.
            if Self.appliesQualityBinning(storageMode: config.storageMode, optimization: optimization) {
                progress(
                    (Double(index) + 1.0) / Double(max(1, bundleURLs.count)),
                    "\(bundleURL.deletingPathExtension().lastPathComponent): measuring reads"
                )
                try await ONTDirectoryImporter.remeasureStoredStatistics(ofBundle: bundleURL)
            }
        }

        return stepsByBundle
    }

    private static func defaultOptimizationRunner(
        bundleURL: URL,
        optimization: OptimizationConfig,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> [ProvenanceStep] {
        guard let payloadURL = FASTQBundle.resolvePrimaryFASTQURL(for: bundleURL) else {
            throw ImportError.missingFlattenedPayload(bundleURL.path)
        }

        let pipeline = FASTQIngestionPipeline()
        let result = try await pipeline.run(
            config: ingestionConfig(payloadURL: payloadURL, bundleURL: bundleURL, optimization: optimization),
            progress: progress
        )
        updateMetadataAfterOptimization(result: result, bundleURL: bundleURL)
        return result.provenanceSteps.map(ProvenanceStep.init(stepExecution:))
    }

    /// What the default runner asks the pipeline for: the tool Optimize Storage names, run on ONT reads, so a named
    /// tool runs and `auto` follows the platform rule (lane F-TGCLUMP).
    static func ingestionConfig(
        payloadURL: URL,
        bundleURL: URL,
        optimization: OptimizationConfig
    ) -> FASTQIngestionConfig {
        FASTQIngestionConfig(
            inputFiles: [payloadURL],
            pairingMode: .singleEnd,
            outputDirectory: bundleURL,
            threads: max(1, optimization.threads),
            deleteOriginals: true,
            qualityBinning: optimization.qualityBinning,
            clumpingTool: optimization.clumpingTool,
            platform: .oxfordNanopore
        )
    }

    private static func updateMetadataAfterOptimization(
        result: FASTQIngestionResult,
        bundleURL: URL
    ) {
        var metadata = FASTQMetadataStore.load(for: bundleURL) ?? PersistedFASTQMetadata()
        metadata.ingestion = IngestionMetadata(
            isClumpified: result.wasClumpified,
            isCompressed: result.outputFile.pathExtension.lowercased() == "gz",
            pairingMode: .singleEnd,
            qualityBinning: result.qualityBinning.rawValue,
            originalFilenames: result.originalFilenames,
            ingestionDate: Date(),
            originalSizeBytes: result.originalSizeBytes,
            storageInputSizeBytes: result.originalSizeBytes,
            storageOutputSizeBytes: result.finalSizeBytes
        )
        FASTQMetadataStore.save(metadata, for: bundleURL)
    }

    private func barcodeDirectory(
        forBundleURL bundleURL: URL,
        in barcodeDirectories: [ONTBarcodeDirectory]
    ) throws -> ONTBarcodeDirectory {
        let barcodeName = bundleURL.deletingPathExtension().lastPathComponent
        if let barcodeDirectory = barcodeDirectories.first(where: { $0.barcodeName == barcodeName }) {
            return barcodeDirectory
        }
        throw ImportError.missingBarcodeFolder(bundleURL.lastPathComponent)
    }

    private func expectedBundleURLs(
        outputDirectory: URL,
        barcodeDirectories: [ONTBarcodeDirectory]
    ) -> [URL] {
        barcodeDirectories.map { barcodeDirectory in
            outputDirectory.appendingPathComponent(
                "\(barcodeDirectory.barcodeName).\(FASTQBundle.directoryExtension)",
                isDirectory: true
            )
        }
    }

    private func concreteFiles(in directory: URL) throws -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var urls: [URL] = []
        for case let url as URL in enumerator {
            if url.lastPathComponent == ProvenanceWriter.bundleProvenanceDirectoryName {
                enumerator.skipDescendants()
                continue
            }
            if url.lastPathComponent == ProvenanceWriter.provenanceFilename {
                continue
            }
            let values = try url.resourceValues(forKeys: [.isRegularFileKey])
            if values.isRegularFile == true {
                urls.append(canonicalURL(url))
            }
        }
        return urls.sorted { $0.path < $1.path }
    }

    private func canonicalURL(_ url: URL) -> URL {
        Self.stableCanonicalURL(url)
    }

    private func provenanceFormat(for url: URL) -> FileFormat {
        let name = url.lastPathComponent.lowercased()
        if name.hasSuffix(".fastq") || name.hasSuffix(".fq")
            || name.hasSuffix(".fastq.gz") || name.hasSuffix(".fq.gz") {
            return .fastq
        }
        if name.hasSuffix(".json") {
            return .json
        }
        return .unknown
    }

}
