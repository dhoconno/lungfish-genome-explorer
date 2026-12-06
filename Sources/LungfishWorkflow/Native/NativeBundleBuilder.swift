// NativeBundleBuilder.swift - Bundle builder using native tools
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import os.log
import LungfishCore
import LungfishIO

// MARK: - NativeBundleBuilder

/// Builds `.lungfishref` reference genome bundles using native bioinformatics tools.
///
/// The workflow still uses these external tools while building bundles:
/// - `bgzip` - FASTA compression (from htslib)
/// - `samtools faidx` - FASTA indexing
/// - `bcftools` - VCF to BCF conversion
///
/// Only the micromamba bootstrap remains bundled; the actual build tools are
/// resolved from app bundle search paths or managed environments.
///
/// Deliberately NOT `@MainActor`: `build()` performs synchronous whole-file
/// I/O (FASTA/BED/VCF parsing, bundle tree enumeration) that must not block
/// the main thread. Callers construct one builder per build, invoke `build()`
/// from whatever actor/task suits them (a background `Task` for GUI callers,
/// directly for CLI callers), and hop to `@MainActor` themselves only to
/// apply the `progressHandler` callback to UI state. This type has no stored
/// state that is shared across actor boundaries: each instance is created
/// and driven to completion by a single caller, and the `progressHandler`
/// closure (not the `@Published` properties) is how progress is reported
/// off-actor.
public final class NativeBundleBuilder: ObservableObject {

    // MARK: - Published Properties

    @Published public private(set) var currentStep: BuildStep = .validating
    @Published public private(set) var progress: Double = 0.0
    @Published public private(set) var statusMessage: String = ""
    @Published public private(set) var isBuilding: Bool = false
    @Published public private(set) var errors: [String] = []
    @Published public private(set) var toolStatus: ToolStatus = .notChecked

    // MARK: - Types

    /// Status of native tool availability.
    public enum ToolStatus: String, Sendable {
        case notChecked = "Not Checked"
        case checking = "Checking"
        case ready = "Ready"
        case missingTools = "Missing Tools"
    }

    /// Information about missing tools.
    public struct MissingToolsInfo: Sendable {
        public let missingTools: [NativeTool]

        public var description: String {
            let toolNames = missingTools.map { $0.rawValue }.joined(separator: ", ")
            return "Required managed tools are unavailable: \(toolNames). Verify the micromamba bootstrap and managed tool environments are installed correctly."
        }
    }

    // MARK: - Private Properties

    private let logger = Logger(
        subsystem: LogSubsystem.workflow,
        category: "NativeBundleBuilder"
    )

    private var isCancelled: Bool = false
    private let toolRunner: NativeToolRunner

    private struct FASTAProcessingResult {
        let genomeInfo: GenomeInfo
        let provenanceSteps: [NativeBuildToolProvenanceStep]
    }

    private struct NativeBuildToolProvenanceStep {
        let toolName: String
        let toolVersion: String
        let command: [String]
        let inputURLs: [URL]
        let outputURLs: [URL]
        let exitCode: Int32
        let wallTime: TimeInterval
        let stderr: String?
        let dependsOnPrevious: Bool
    }

    // MARK: - Initialization

    public init(toolRunner: NativeToolRunner = .shared) {
        self.toolRunner = toolRunner
    }

    // MARK: - Tool Checking

    /// Checks if all required native tools are available.
    ///
    /// - Parameter requiredTools: The tools needed for the build.
    /// - Returns: Information about missing tools, or nil if all are available.
    public func checkRequiredTools(
        requiredTools: Set<NativeTool> = [.samtools, .bgzip]
    ) async -> MissingToolsInfo? {
        toolStatus = .checking

        var missingTools: [NativeTool] = []

        for tool in requiredTools {
            let available = await toolRunner.isToolAvailable(tool)
            if !available {
                missingTools.append(tool)
            }
        }

        if missingTools.isEmpty {
            toolStatus = .ready
            return nil
        }

        toolStatus = .missingTools

        return MissingToolsInfo(missingTools: missingTools)
    }

    // MARK: - Public API

    /// Builds a reference genome bundle using native tools.
    public func build(
        configuration: BuildConfiguration,
        progressHandler: (@Sendable (BuildStep, Double, String) -> Void)? = nil
    ) async throws -> URL {
        isBuilding = true
        isCancelled = false
        progress = 0.0
        errors = []

        defer { isBuilding = false }

        logger.info("Starting native bundle build: \(configuration.name)")

        let bundleName = configuration.name
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "/", with: "-")
        let publishedBundleURL = configuration.outputDirectory
            .appendingPathComponent("\(bundleName).lungfishref")
        let stagingBundleURL = try makeStagingBundleURL(for: publishedBundleURL)
        var didCreateStagingBundle = false
        var didPublishBundle = false
        let buildClock = ProvenanceRunClock()
        let provenanceRunID = await ProvenanceRecorder.shared.beginRun(
            name: provenanceWorkflowName(for: configuration),
            parameters: provenanceParameters(for: configuration, bundleURL: publishedBundleURL), toolKind: configuration.provenanceToolKind
        )

        do {
            try prepareOutputDestination(for: publishedBundleURL)

            // Step 1: Validate inputs
            try await executeStep(.validating, progressHandler: progressHandler) {
                try self.validateInputs(configuration)
            }

            try checkCancellation()

            // Step 2: Check tool availability
            updateProgress(.creatingStructure, 0.05, "Checking native tools...", progressHandler)

            let requiredTools = determineRequiredTools(for: configuration)
            if let missingInfo = await checkRequiredTools(requiredTools: requiredTools) {
                throw NativeBundleBuildError.missingTools(missingInfo)
            }

            try checkCancellation()

            // Step 3: Create bundle structure
            try await executeStep(.creatingStructure, progressHandler: progressHandler) {
                try self.createBundleStructure(at: stagingBundleURL)
            }
            didCreateStagingBundle = true

            try checkCancellation()

            // Step 4: Process FASTA with native tools
            let fastaProcessingResult = try await processFASTAWithNativeTools(
                configuration: configuration,
                bundleURL: stagingBundleURL,
                progressHandler: progressHandler
            )
            let genomeInfo = fastaProcessingResult.genomeInfo

            try checkCancellation()

            // The record store goes in before the annotations, so the builder reads each record's topology through the
            // one reader every extraction route uses, and a feature past the end of a circular record is stored across
            // its origin, where those routes read it as crossing (GFF3-BED-END-PAST-CIRCULAR-LENGTH-CLIPPED).
            let recordStoreInfo = try embedReferenceRecordStore(
                from: configuration.referenceRecordStoreURL,
                in: stagingBundleURL,
                chromosomes: genomeInfo.chromosomes
            )
            let topology = BundleManifest(
                name: configuration.name, identifier: configuration.identifier, source: configuration.source,
                genome: genomeInfo, metadata: configuration.metadata, recordStore: recordStoreInfo
            )

            // Step 5: Convert annotations
            let (annotationInfos, annotationWarnings) = try await processAnnotationsWithNativeTools(
                configuration: configuration,
                bundleURL: stagingBundleURL,
                chromosomeSizes: genomeInfo.chromosomes.map { ($0.name, $0.length) },
                isCircularRecord: { topology.isCircularRecord(named: $0, inBundleAt: stagingBundleURL) },
                progressHandler: progressHandler
            )
            let warnings = configuration.warnings + annotationWarnings

            try checkCancellation()

            // Step 6: Convert variants
            let variantInfos = try await processVariantsWithNativeTools(
                configuration: configuration,
                bundleURL: stagingBundleURL,
                progressHandler: progressHandler
            )

            try checkCancellation()

            // Step 7: Process signal tracks
            let signalInfos = try await processSignalTracks(
                configuration: configuration,
                bundleURL: stagingBundleURL,
                progressHandler: progressHandler
            )

            try checkCancellation()

            // Step 8: Generate manifest
            try await executeStep(.generatingManifest, progressHandler: progressHandler) {
                let manifest = BundleManifest(
                    name: configuration.name,
                    identifier: configuration.identifier,
                    source: configuration.source,
                    genome: genomeInfo,
                    annotations: annotationInfos,
                    variants: variantInfos,
                    tracks: signalInfos,
                    metadata: configuration.metadata,
                    warnings: warnings,
                    recordStore: recordStoreInfo
                )

                try manifest.save(to: stagingBundleURL)
            }

            try checkCancellation()

            // Step 9: Validate bundle
            try await executeStep(.validatingBundle, progressHandler: progressHandler) {
                try self.validateBundle(at: stagingBundleURL)
            }

            try await writeBundleProvenance(
                configuration: configuration,
                stagingBundleURL: stagingBundleURL,
                publishedBundleURL: publishedBundleURL,
                runID: provenanceRunID,
                wallTime: buildClock.elapsed,
                nativeToolSteps: fastaProcessingResult.provenanceSteps,
                warnings: warnings
            )

            try publishBundle(from: stagingBundleURL, to: publishedBundleURL)
            didPublishBundle = true

            updateProgress(.complete, 1.0, "Bundle created successfully", progressHandler)

            logger.info("Native bundle build complete: \(publishedBundleURL.path)")

            return publishedBundleURL

        } catch {
            await ProvenanceRecorder.shared.completeRun(provenanceRunID, status: (isCancelled || Task.isCancelled) ? .cancelled : .failed)
            if didCreateStagingBundle, !didPublishBundle, FileManager.default.fileExists(atPath: stagingBundleURL.path) {
                try? FileManager.default.removeItem(at: stagingBundleURL)
            }

            logger.error("Native bundle build failed: \(error.localizedDescription)")
            throw error
        }
    }

    /// Cancels the current build.
    public func cancel() {
        isCancelled = true
        logger.info("Build cancellation requested")
    }

    // MARK: - Private Methods

    private func checkCancellation() throws {
        if isCancelled || Task.isCancelled { // A SIGTERM cancels the task, not a builder the caller owns.
            throw BundleBuildError.cancelled
        }
    }

    private func determineRequiredTools(for configuration: BuildConfiguration) -> Set<NativeTool> {
        var tools: Set<NativeTool> = [.samtools]

        if configuration.compressFASTA {
            tools.insert(.bgzip)
        }

        if !configuration.variantFiles.isEmpty {
            tools.insert(.bcftools)
        }

        return tools
    }

    private func provenanceWorkflowName(for configuration: BuildConfiguration) -> String {
        configuration.provenanceWorkflowName ?? "NativeBundleBuilder.build"
    }

    private func provenanceParameters(
        for configuration: BuildConfiguration,
        bundleURL: URL
    ) -> [String: ParameterValue] {
        var parameters: [String: ParameterValue] = [
            "name": .string(configuration.name),
            "identifier": .string(configuration.identifier),
            "output_directory": .file(configuration.outputDirectory),
            "bundle_path": .file(bundleURL),
            "compress_fasta": .boolean(configuration.compressFASTA),
            "annotation_count": .integer(configuration.annotationFiles.count),
            "variant_count": .integer(configuration.variantFiles.count),
            "signal_count": .integer(configuration.signalFiles.count),
        ]

        if let sourceURL = configuration.source.sourceURL {
            parameters["source_url"] = sourceURL.isFileURL ? .file(sourceURL) : .string(sourceURL.absoluteString)
        }

        let inputURLs = provenanceInputURLs(for: configuration)
        if !inputURLs.isEmpty {
            parameters["input_files"] = .array(inputURLs.map { .file($0) })
        }

        if !configuration.annotationFiles.isEmpty {
            parameters["annotation_ids"] = .array(configuration.annotationFiles.map { .string($0.id) })
        }
        if !configuration.warnings.isEmpty {
            parameters["warnings"] = .array(configuration.warnings.map(warningParameter))
        }

        return parameters
    }

    private func writeBundleProvenance(
        configuration: BuildConfiguration,
        stagingBundleURL: URL,
        publishedBundleURL: URL,
        runID: UUID,
        wallTime: TimeInterval,
        nativeToolSteps: [NativeBuildToolProvenanceStep],
        warnings: [BundleWarning]
    ) async throws {
        let workflowName = provenanceWorkflowName(for: configuration)
        let inputRecords = provenanceInputURLs(for: configuration).map {
            ProvenanceRecorder.fileRecord(url: $0, role: .input)
        }
        let outputRecords = try bundleOutputFileRecords(
            at: stagingBundleURL,
            publishedBundleURL: publishedBundleURL
        )
        let command = configuration.provenanceCommand ?? fallbackProvenanceCommand(
            for: configuration,
            bundleURL: publishedBundleURL
        )

        // Each tool step below ran under this one (plan decision S6) when it is a CLI step. The builder's own
        // name is no command a script can run, and `bundle create` takes the tool steps over into a CLI step
        // of its own, so the steps record no parent then.
        let isCLIStep = command.first.map { URL(fileURLWithPath: $0).lastPathComponent } == CLICommandIdentity.executableName
        let importStepID = await ProvenanceRecorder.shared.recordStep(
            runID: runID,
            toolName: workflowName,
            toolVersion: WorkflowRun.currentAppVersion,
            command: command,
            durableReplayArgv: command,
            inputs: inputRecords,
            outputs: outputRecords,
            exitCode: 0,
            wallTime: wallTime,
            stderr: warningsStderr(warnings)
        )
        func record(_ url: URL, _ role: FileRole) -> FileRecord {
            provenanceFileRecord(for: url, stagingBundleURL: stagingBundleURL, publishedBundleURL: publishedBundleURL, role: role)
        }
        var previousNativeStepID: UUID?
        for step in nativeToolSteps {
            let inputs = provenanceInputURLs(for: step, configuration: configuration).map { record($0, .input) }
            let outputs = step.outputURLs.map { record($0, .output) }
            previousNativeStepID = await ProvenanceRecorder.shared.recordStep(
                runID: runID,
                toolName: step.toolName,
                toolVersion: step.toolVersion,
                command: step.command,
                inputs: inputs,
                outputs: outputs,
                exitCode: step.exitCode,
                wallTime: step.wallTime,
                stderr: step.stderr,
                dependsOn: step.dependsOnPrevious ? previousNativeStepID.map { [$0] } ?? [] : [],
                parentStepID: isCLIStep ? importStepID : nil
            ) ?? previousNativeStepID
        }
        await ProvenanceRecorder.shared.completeRun(runID, status: .completed)
        try await ProvenanceRecorder.shared.save(
            runID: runID,
            to: stagingBundleURL,
            bundleLayoutRoot: publishedBundleURL,
            options: recordStoreProvenanceOptions(
                configuration: configuration,
                bundleURL: publishedBundleURL
            )
        )
    }

    private func provenanceFileRecord(
        for url: URL,
        stagingBundleURL: URL,
        publishedBundleURL: URL,
        role: FileRole
    ) -> FileRecord {
        let standardizedURL = url.standardizedFileURL
        let stagingPath = stagingBundleURL.standardizedFileURL.path
        if standardizedURL.path.hasPrefix(stagingPath + "/") {
            return publishedFileRecord(
                forStagedURL: standardizedURL,
                stagingBundleURL: stagingBundleURL,
                publishedBundleURL: publishedBundleURL,
                role: role
            )
        }
        return ProvenanceRecorder.fileRecord(url: standardizedURL, role: role)
    }

    private func provenanceInputURLs(
        for step: NativeBuildToolProvenanceStep,
        configuration: BuildConfiguration
    ) -> [URL] {
        guard configuration.provenanceInputFiles != nil else {
            return step.inputURLs
        }

        let durableInputs = provenanceInputURLs(for: configuration)
        guard !durableInputs.isEmpty else {
            return step.inputURLs
        }

        let transientInputPaths = Set(
            ([configuration.fastaURL]
                + configuration.annotationFiles.map(\.url)
                + configuration.variantFiles.map(\.url)
                + configuration.signalFiles.map(\.url)
                + [configuration.referenceRecordStoreURL].compactMap { $0 })
                .map { $0.standardizedFileURL.path }
        )
        var resolved: [URL] = []
        for inputURL in step.inputURLs {
            if transientInputPaths.contains(inputURL.standardizedFileURL.path) {
                resolved.append(contentsOf: durableInputs)
            } else {
                resolved.append(inputURL)
            }
        }
        return uniqueExistingFileURLs(resolved)
    }

    private func provenanceInputURLs(for configuration: BuildConfiguration) -> [URL] {
        if let provenanceInputFiles = configuration.provenanceInputFiles {
            return uniqueExistingFileURLs(provenanceInputFiles)
        }

        var urls = [configuration.fastaURL]
        urls.append(contentsOf: configuration.annotationFiles.map(\.url))
        urls.append(contentsOf: configuration.variantFiles.map(\.url))
        urls.append(contentsOf: configuration.signalFiles.map(\.url))
        if let referenceRecordStoreURL = configuration.referenceRecordStoreURL {
            urls.append(referenceRecordStoreURL)
        }
        return uniqueExistingFileURLs(urls)
    }

    private func uniqueExistingFileURLs(_ urls: [URL]) -> [URL] {
        var seen: Set<String> = []
        var unique: [URL] = []
        for url in urls where url.isFileURL {
            let path = url.standardizedFileURL.path
            guard FileManager.default.fileExists(atPath: path), !seen.contains(path) else { continue }
            seen.insert(path)
            unique.append(url.standardizedFileURL)
        }
        return unique
    }

    private func bundleOutputFileRecords(
        at stagingBundleURL: URL,
        publishedBundleURL: URL
    ) throws -> [FileRecord] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: stagingBundleURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [],
            errorHandler: nil
        ) else {
            return []
        }

        let provenanceURL = stagingBundleURL
            .appendingPathComponent(ProvenanceRecorder.provenanceFilename)
            .standardizedFileURL
        var outputURLs: [URL] = []

        for case let fileURL as URL in enumerator {
            let standardized = fileURL.standardizedFileURL
            if standardized.path == provenanceURL.path {
                continue
            }
            let values = try standardized.resourceValues(forKeys: [.isRegularFileKey])
            if values.isRegularFile == true {
                outputURLs.append(standardized)
            }
        }

        return outputURLs
            .sorted { $0.path < $1.path }
            .map {
                publishedFileRecord(
                    forStagedURL: $0,
                    stagingBundleURL: stagingBundleURL,
                    publishedBundleURL: publishedBundleURL,
                    role: .output
                )
            }
    }

    private func publishedFileRecord(
        forStagedURL stagedURL: URL,
        stagingBundleURL: URL,
        publishedBundleURL: URL,
        role: FileRole
    ) -> FileRecord {
        let stagedRecord = ProvenanceRecorder.fileRecord(url: stagedURL, role: role)
        let publishedURL = publishedOutputURL(
            forStagedURL: stagedURL,
            stagingBundleURL: stagingBundleURL,
            publishedBundleURL: publishedBundleURL
        )
        return FileRecord(
            path: publishedURL.path,
            sha256: stagedRecord.sha256,
            sizeBytes: stagedRecord.sizeBytes,
            format: stagedRecord.format,
            role: stagedRecord.role
        )
    }

    private func publishedOutputURL(
        forStagedURL stagedURL: URL,
        stagingBundleURL: URL,
        publishedBundleURL: URL
    ) -> URL {
        let stagingPath = stagingBundleURL.standardizedFileURL.path
        let stagedPath = stagedURL.standardizedFileURL.path
        guard stagedPath.hasPrefix(stagingPath + "/") else {
            return publishedBundleURL.appendingPathComponent(stagedURL.lastPathComponent)
        }
        let relativePath = String(stagedPath.dropFirst(stagingPath.count + 1))
        return publishedBundleURL.appendingPathComponent(relativePath)
    }

    private func fallbackProvenanceCommand(
        for configuration: BuildConfiguration,
        bundleURL: URL
    ) -> [String] {
        var command = [
            "NativeBundleBuilder.build",
            "--name", configuration.name,
            "--identifier", configuration.identifier,
            "--fasta", configuration.fastaURL.path,
            "--output-directory", configuration.outputDirectory.path,
            "--bundle", bundleURL.path,
            "--compress-fasta", String(configuration.compressFASTA),
        ]

        for annotation in configuration.annotationFiles {
            command.append(contentsOf: ["--annotation", annotation.url.path])
        }
        for variant in configuration.variantFiles {
            command.append(contentsOf: ["--variant", variant.url.path])
        }

        if let recordStoreURL = configuration.referenceRecordStoreURL,
           configuration.provenanceInputFiles == nil {
            command.append(contentsOf: ["--record-store", recordStoreURL.path])
        }

        for signal in configuration.signalFiles {
            command.append(contentsOf: ["--signal", signal.url.path])
        }

        return command
    }

    private func executeStep(
        _ step: BuildStep,
        progressHandler: (@Sendable (BuildStep, Double, String) -> Void)?,
        operation: () throws -> Void
    ) async throws {
        updateProgress(step, calculateProgress(for: step, subProgress: 0.0), step.rawValue, progressHandler)
        try operation()
        updateProgress(step, calculateProgress(for: step, subProgress: 1.0), step.rawValue, progressHandler)
    }

    private func updateProgress(
        _ step: BuildStep,
        _ progress: Double,
        _ message: String,
        _ handler: (@Sendable (BuildStep, Double, String) -> Void)?
    ) {
        self.currentStep = step
        self.progress = progress
        self.statusMessage = message
        handler?(step, progress, message)
    }

    private func calculateProgress(for step: BuildStep, subProgress: Double) -> Double {
        var baseProgress: Double = 0.0

        for s in BuildStep.allCases {
            if s == step {
                return baseProgress + (s.progressWeight * subProgress)
            }
            baseProgress += s.progressWeight
        }

        return baseProgress
    }

    private func validateInputs(_ configuration: BuildConfiguration) throws {
        logger.info("Validating input files")

        let fileManager = FileManager.default

        guard fileManager.fileExists(atPath: configuration.fastaURL.path) else {
            throw BundleBuildError.inputFileNotFound(configuration.fastaURL)
        }

        guard fileManager.isReadableFile(atPath: configuration.fastaURL.path) else {
            throw BundleBuildError.inputFileNotReadable(configuration.fastaURL)
        }

        for annotation in configuration.annotationFiles {
            guard fileManager.fileExists(atPath: annotation.url.path) else {
                throw BundleBuildError.inputFileNotFound(annotation.url)
            }
        }

        for variant in configuration.variantFiles {
            guard fileManager.fileExists(atPath: variant.url.path) else {
                throw BundleBuildError.inputFileNotFound(variant.url)
            }
        }

        if let recordStoreURL = configuration.referenceRecordStoreURL {
            guard fileManager.fileExists(atPath: recordStoreURL.path) else {
                throw BundleBuildError.inputFileNotFound(recordStoreURL)
            }
            guard fileManager.isReadableFile(atPath: recordStoreURL.path) else {
                throw BundleBuildError.inputFileNotReadable(recordStoreURL)
            }
            _ = try GenBankRecordDatabase(url: recordStoreURL)
            if configuration.provenanceInputFiles != nil,
               configuration.provenanceCommand == nil {
                throw BundleBuildError.unsupportedProvenanceConfiguration(
                    "Transient prepared inputs require an explicit high-level provenance replay command."
                )
            }
        }

        logger.info("Input validation complete")
    }

    private func createBundleStructure(at bundleURL: URL) throws {
        logger.info("Creating bundle structure at \(bundleURL.path)")

        let fileManager = FileManager.default

        if fileManager.fileExists(atPath: bundleURL.path) {
            throw BundleBuildError.outputBundleAlreadyExists(bundleURL)
        }

        let directories = [
            bundleURL,
            bundleURL.appendingPathComponent("genome"),
            bundleURL.appendingPathComponent("annotations"),
            bundleURL.appendingPathComponent("variants"),
            bundleURL.appendingPathComponent("tracks"),
            bundleURL.appendingPathComponent("metadata")
        ]

        for dir in directories {
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        logger.info("Bundle structure created")
    }

    private func embedReferenceRecordStore(
        from sourceURL: URL?,
        in bundleURL: URL,
        chromosomes: [ChromosomeInfo]
    ) throws -> ReferenceRecordStoreInfo? {
        guard let sourceURL else { return nil }
        let sourceDatabase = try GenBankRecordDatabase(url: sourceURL)
        let rows = try sourceDatabase.records()
        var identityErrors: [String] = []
        if rows.count != chromosomes.count {
            identityErrors.append(
                "Record store count \(rows.count) does not match FASTA sequence count \(chromosomes.count)."
            )
        }
        for (index, pair) in zip(rows, chromosomes).enumerated() {
            let (row, chromosome) = pair
            if row.sourceOrdinal != index {
                identityErrors.append(
                    "Record store source order \(row.sourceOrdinal) does not match FASTA order \(index)."
                )
            }
            if row.sequenceName != chromosome.name {
                identityErrors.append(
                    "Record store sequence name '\(row.sequenceName)' does not match FASTA sequence name '\(chromosome.name)' at order \(index)."
                )
            }
            if Int64(row.sequenceLength) != chromosome.length {
                identityErrors.append(
                    "Record store sequence length \(row.sequenceLength) does not match FASTA length \(chromosome.length) for '\(chromosome.name)'."
                )
            }
        }
        guard identityErrors.isEmpty else {
            throw BundleBuildError.validationFailed(identityErrors)
        }
        let relativePath = "metadata/genbank_records.sqlite"
        let destinationURL = bundleURL.appendingPathComponent(relativePath)
        try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
        let database = try GenBankRecordDatabase(url: destinationURL)
        return ReferenceRecordStoreInfo(
            schemaVersion: GenBankRecordDatabase.schemaVersion,
            format: ReferenceRecordStoreInfo.supportedFormat,
            databasePath: relativePath,
            recordCount: try database.recordCount()
        )
    }

    private func recordStoreProvenanceOptions(
        configuration: BuildConfiguration,
        bundleURL: URL
    ) -> ProvenanceOptions? {
        guard configuration.referenceRecordStoreURL != nil || !configuration.warnings.isEmpty else { return nil }
        var explicit = provenanceParameters(for: configuration, bundleURL: bundleURL)
        var defaults: [String: ParameterValue] = [:]
        var resolvedDefaults: [String: ParameterValue] = [:]
        guard configuration.referenceRecordStoreURL != nil else {
            return ProvenanceOptions(explicit: explicit, defaults: defaults, resolvedDefaults: resolvedDefaults)
        }
        let durableURL = configuration.provenanceInputFiles?.first
            ?? configuration.referenceRecordStoreURL
        guard let durableURL else { return nil }

        let key: String
        if configuration.provenanceInputFiles != nil {
            key = "reference_source"
        } else {
            key = "reference_record_store"
        }
        explicit[key] = .file(durableURL)
        defaults[key] = .string("none")
        resolvedDefaults[key] = .file(durableURL)
        return ProvenanceOptions(
            explicit: explicit,
            defaults: defaults,
            resolvedDefaults: resolvedDefaults
        )
    }

    private func warningParameter(_ warning: BundleWarning) -> ParameterValue {
        var fields: [String: ParameterValue] = [
            "category": .string(warning.category),
            "code": .string(warning.code),
            "message": .string(warning.message),
        ]
        if let value = warning.recordIdentifier { fields["recordIdentifier"] = .string(value) }
        if let value = warning.featureType { fields["featureType"] = .string(value) }
        if let value = warning.recordFieldKey { fields["recordFieldKey"] = .string(value) }
        if let value = warning.sourceLocation { fields["sourceLocation"] = .string(value) }
        if let value = warning.lineNumber { fields["lineNumber"] = .integer(value) }
        return .dictionary(fields)
    }

    private func warningsStderr(_ warnings: [BundleWarning]) -> String? {
        guard !warnings.isEmpty else { return nil }
        return warnings.map { warning in
            var context: [String] = []
            if let value = warning.recordIdentifier { context.append("record \(value)") }
            if let value = warning.recordFieldKey { context.append("field \(value)") }
            if let value = warning.featureType { context.append("feature \(value)") }
            if let value = warning.sourceLocation { context.append("location \(value)") }
            if let value = warning.lineNumber { context.append("line \(value)") }
            let suffix = context.isEmpty ? "" : " [\(context.joined(separator: ", "))]"
            return "\(warning.category)/\(warning.code): \(warning.message)\(suffix)"
        }.joined(separator: "\n")
    }

    private func prepareOutputDestination(for publishedBundleURL: URL) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: publishedBundleURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        if fileManager.fileExists(atPath: publishedBundleURL.path) {
            throw BundleBuildError.outputBundleAlreadyExists(publishedBundleURL)
        }
    }

    private func makeStagingBundleURL(for publishedBundleURL: URL) throws -> URL {
        let parentURL = publishedBundleURL.deletingLastPathComponent()
        let baseName = publishedBundleURL.deletingPathExtension().lastPathComponent
        let stagingName = ".\(baseName).building-\(UUID().uuidString)"
        return parentURL.appendingPathComponent(stagingName, isDirectory: true)
    }

    private func publishBundle(from stagingBundleURL: URL, to publishedBundleURL: URL) throws {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: publishedBundleURL.path) {
            throw BundleBuildError.outputBundleAlreadyExists(publishedBundleURL)
        }
        try fileManager.moveItem(at: stagingBundleURL, to: publishedBundleURL)
    }

    // MARK: - FASTA Processing with Native Tools

    private func processFASTAWithNativeTools(
        configuration: BuildConfiguration,
        bundleURL: URL,
        progressHandler: (@Sendable (BuildStep, Double, String) -> Void)?
    ) async throws -> FASTAProcessingResult {
        logger.info("Processing FASTA with native tools")
        var provenanceSteps: [NativeBuildToolProvenanceStep] = []

        let genomeDir = bundleURL.appendingPathComponent("genome")
        let fastaFilename = "sequence.fa"

        // Parse chromosomes from FASTA, before the copy, so a refused name copies nothing
        let chromosomes = try parseFASTAForChromosomes(configuration.fastaURL)

        // Copy FASTA to bundle
        let destinationFASTA = genomeDir.appendingPathComponent(fastaFilename)
        try FileManager.default.copyItem(at: configuration.fastaURL, to: destinationFASTA)
        try ThymineAlphabet.normalizeFASTAFile(at: destinationFASTA)

        var finalFASTAPath = destinationFASTA

        if configuration.compressFASTA {
            updateProgress(
                .compressingFASTA,
                calculateProgress(for: .compressingFASTA, subProgress: 0.0),
                "Compressing FASTA with bgzip...",
                progressHandler
            )

            // Use bgzip to compress
            let bgzipClock = ProvenanceRunClock()
            let result = try await toolRunner.bgzipCompress(
                inputPath: destinationFASTA,
                keepOriginal: false
            )
            let bgzipWallTime = bgzipClock.elapsed

            if result.isSuccess {
                finalFASTAPath = URL(fileURLWithPath: destinationFASTA.path + ".gz")
                logger.info("FASTA compressed successfully")
                provenanceSteps.append(
                    NativeBuildToolProvenanceStep(
                        toolName: NativeTool.bgzip.rawValue,
                        toolVersion: await toolRunner.getToolVersion(.bgzip) ?? "unknown",
                        command: result.arguments,
                        inputURLs: [configuration.fastaURL],
                        outputURLs: [finalFASTAPath],
                        exitCode: result.exitCode,
                        wallTime: bgzipWallTime,
                        stderr: result.stderr,
                        dependsOnPrevious: false
                    )
                )
                // Remove uncompressed original if bgzip didn't (belt and suspenders)
                if FileManager.default.fileExists(atPath: destinationFASTA.path) {
                    try? FileManager.default.removeItem(at: destinationFASTA)
                }
            } else {
                logger.warning("bgzip compression failed (exit \(result.exitCode)): \(result.stderr)")
                // Clean up partial .gz if bgzip failed (e.g. timeout)
                let partialGz = URL(fileURLWithPath: destinationFASTA.path + ".gz")
                if FileManager.default.fileExists(atPath: partialGz.path) {
                    try? FileManager.default.removeItem(at: partialGz)
                }
                provenanceSteps.append(
                    NativeBuildToolProvenanceStep(
                        toolName: NativeTool.bgzip.rawValue,
                        toolVersion: await toolRunner.getToolVersion(.bgzip) ?? "unknown",
                        command: result.arguments,
                        inputURLs: [configuration.fastaURL],
                        outputURLs: [],
                        exitCode: result.exitCode,
                        wallTime: bgzipWallTime,
                        stderr: result.stderr,
                        dependsOnPrevious: false
                    )
                )
                // Fall back to uncompressed
            }

            updateProgress(
                .compressingFASTA,
                calculateProgress(for: .compressingFASTA, subProgress: 1.0),
                "FASTA compression complete",
                progressHandler
            )
        }

        // Create FASTA index using samtools
        updateProgress(
            .indexingFASTA,
            calculateProgress(for: .indexingFASTA, subProgress: 0.0),
            "Creating FASTA index with samtools...",
            progressHandler
        )

        let indexClock = ProvenanceRunClock()
        let indexResult = try await toolRunner.indexFASTA(fastaPath: finalFASTAPath)
        let indexWallTime = indexClock.elapsed
        let indexURL = URL(fileURLWithPath: finalFASTAPath.path + ".fai")
        let gzipIndexURL = URL(fileURLWithPath: finalFASTAPath.path + ".gzi")

        if !indexResult.isSuccess {
            logger.warning("samtools faidx failed: \(indexResult.stderr)")
            provenanceSteps.append(
                NativeBuildToolProvenanceStep(
                    toolName: NativeTool.samtools.rawValue,
                    toolVersion: await toolRunner.getToolVersion(.samtools) ?? "unknown",
                    command: indexResult.arguments,
                    inputURLs: [finalFASTAPath],
                    outputURLs: [],
                    exitCode: indexResult.exitCode,
                    wallTime: indexWallTime,
                    stderr: indexResult.stderr,
                    dependsOnPrevious: configuration.compressFASTA
                )
            )
            // Fall back to manual index creation
            try createFASTAIndex(chromosomes: chromosomes, indexURL: indexURL)
            provenanceSteps.append(
                NativeBuildToolProvenanceStep(
                    toolName: "NativeBundleBuilder.createFASTAIndex",
                    toolVersion: WorkflowRun.currentAppVersion,
                    command: [
                        "NativeBundleBuilder.createFASTAIndex",
                        "--input", finalFASTAPath.path,
                        "--output", indexURL.path,
                    ],
                    inputURLs: [finalFASTAPath],
                    outputURLs: [indexURL],
                    exitCode: 0,
                    wallTime: 0,
                    stderr: nil,
                    dependsOnPrevious: true
                )
            )
        } else {
            var indexOutputs = [indexURL]
            if FileManager.default.fileExists(atPath: gzipIndexURL.path) {
                indexOutputs.append(gzipIndexURL)
            }
            provenanceSteps.append(
                NativeBuildToolProvenanceStep(
                    toolName: NativeTool.samtools.rawValue,
                    toolVersion: await toolRunner.getToolVersion(.samtools) ?? "unknown",
                    command: indexResult.arguments,
                    inputURLs: [finalFASTAPath],
                    outputURLs: indexOutputs,
                    exitCode: indexResult.exitCode,
                    wallTime: indexWallTime,
                    stderr: indexResult.stderr,
                    dependsOnPrevious: configuration.compressFASTA
                )
            )
        }

        updateProgress(
            .indexingFASTA,
            calculateProgress(for: .indexingFASTA, subProgress: 1.0),
            "FASTA indexing complete",
            progressHandler
        )

        let totalLength = chromosomes.reduce(0) { $0 + $1.length }
        let isCompressed = finalFASTAPath.pathExtension == "gz"

        let relativePath = isCompressed ? "genome/\(fastaFilename).gz" : "genome/\(fastaFilename)"
        let indexPath = "\(relativePath).fai"
        let gzipIndexPath = isCompressed ? "\(relativePath).gzi" : nil

        return FASTAProcessingResult(
            genomeInfo: GenomeInfo(
                path: relativePath,
                indexPath: indexPath,
                gzipIndexPath: gzipIndexPath,
                totalLength: totalLength,
                chromosomes: chromosomes
            ),
            provenanceSteps: provenanceSteps
        )
    }

    // MARK: - Annotation Processing with Native Tools

    private func processAnnotationsWithNativeTools(
        configuration: BuildConfiguration,
        bundleURL: URL,
        chromosomeSizes: [(String, Int64)],
        isCircularRecord: (String) -> Bool,
        progressHandler: (@Sendable (BuildStep, Double, String) -> Void)?
    ) async throws -> (tracks: [AnnotationTrackInfo], warnings: [BundleWarning]) {
        guard !configuration.annotationFiles.isEmpty else {
            return ([], [])
        }
        var warnings: [BundleWarning] = []

        logger.info("Processing \(configuration.annotationFiles.count) annotation files with native tools")

        updateProgress(
            .convertingAnnotations,
            calculateProgress(for: .convertingAnnotations, subProgress: 0.0),
            "Converting annotations...",
            progressHandler
        )

        var annotationInfos: [AnnotationTrackInfo] = []
        let annotationsDir = bundleURL.appendingPathComponent("annotations")

        for (index, input) in configuration.annotationFiles.enumerated() {
            let subProgress = Double(index) / Double(configuration.annotationFiles.count)
            updateProgress(
                .convertingAnnotations,
                calculateProgress(for: .convertingAnnotations, subProgress: subProgress),
                "Converting \(input.name)...",
                progressHandler
            )

            let dbOutputPath = "annotations/\(input.id).db"
            let dbOutputURL = annotationsDir.appendingPathComponent("\(input.id).db")

            // Detect if this is a GFF3/GTF file — go directly to SQLite, no BED/BigBed intermediate
            var detectionURL = input.url
            if detectionURL.pathExtension.lowercased() == "gz" {
                detectionURL = detectionURL.deletingPathExtension()
            }
            let ext = detectionURL.pathExtension.lowercased()
            let isGFF3 = ["gff", "gff3", "gtf"].contains(ext)
            let isGenBank = isGenBankAnnotation(detectionURL)

            if isGFF3 {
                // GFF3/GTF → SQLite directly
                // Decompress if gzipped — URL.lines does not handle gzip transparently.
                // Never decompress the source file in-place; use a working copy instead.
                var gffInput = input.url
                var temporaryInputs: [URL] = []
                if input.url.pathExtension.lowercased() == "gz" {
                    let workingGzipURL = annotationsDir.appendingPathComponent("\(input.id).working.gff.gz")
                    try? FileManager.default.removeItem(at: workingGzipURL)
                    try FileManager.default.copyItem(at: input.url, to: workingGzipURL)

                    let decompressResult = try await toolRunner.bgzipDecompress(inputPath: workingGzipURL)
                    if decompressResult.isSuccess {
                        gffInput = workingGzipURL.deletingPathExtension()
                        temporaryInputs = [workingGzipURL, gffInput]
                    } else {
                        logger.warning("GFF3 decompress failed, trying as-is: \(decompressResult.combinedOutput)")
                        try? FileManager.default.removeItem(at: workingGzipURL)
                    }
                }

                let (dbRecordCount, repeatedLines, endsPast) = try await AnnotationDatabase.createFromGFF3(
                    countingRepeatsIn: gffInput,
                    outputURL: dbOutputURL,
                    chromosomeSizes: chromosomeSizes,
                    isCircularSequence: isCircularRecord
                )
                warnings += endPastSequenceWarnings(endsPast)
                for tempURL in temporaryInputs {
                    try? FileManager.default.removeItem(at: tempURL)
                }
                logger.info("Created GFF3 annotation database with \(dbRecordCount) records for \(input.name)")

                let trackInfo = AnnotationTrackInfo(
                    id: input.id,
                    name: input.name,
                    description: annotationDescription(for: input, featureCount: dbRecordCount, repeatedLines: repeatedLines),
                    path: dbOutputPath,
                    databasePath: dbRecordCount > 0 ? dbOutputPath : nil,
                    annotationType: input.annotationType,
                    featureCount: dbRecordCount
                )
                annotationInfos.append(trackInfo)
            } else {
                // GenBank/BED → BED → SQLite (existing pipeline, no BigBed)
                let bedURL = annotationsDir.appendingPathComponent("\(input.id).bed")
                _ = try await convertAnnotationToBED(
                    from: input.url,
                    to: bedURL
                )

                warnings += endPastSequenceWarnings(
                    try clipBEDCoordinates(bedURL: bedURL, chromosomeSizes: chromosomeSizes, isCircular: isCircularRecord)
                )

                let dbRecordCount = try AnnotationDatabase.createFromBED(bedURL: bedURL, outputURL: dbOutputURL)
                logger.info("Created annotation database with \(dbRecordCount) records for \(input.name)")

                let trackPath: String
                if isGenBank {
                    let gffOutputPath = "annotations/\(input.id).gff3"
                    let gffOutputURL = annotationsDir.appendingPathComponent("\(input.id).gff3")
                    let database = try AnnotationDatabase(url: dbOutputURL)
                    try AnnotationDatabaseGFFExporter.export(database: database, to: gffOutputURL)
                    trackPath = gffOutputPath
                    logger.info("Created GenBank-derived GFF3 sidecar for \(input.name)")
                } else {
                    trackPath = dbOutputPath
                }

                // Clean up BED file — no longer needed since we don't create BigBed
                try? FileManager.default.removeItem(at: bedURL)

                let trackInfo = AnnotationTrackInfo(
                    id: input.id,
                    name: input.name,
                    description: annotationDescription(for: input, featureCount: dbRecordCount),
                    path: trackPath,
                    databasePath: dbRecordCount > 0 ? dbOutputPath : nil,
                    annotationType: input.annotationType,
                    featureCount: dbRecordCount
                )
                annotationInfos.append(trackInfo)
            }
        }

        updateProgress(
            .convertingAnnotations,
            calculateProgress(for: .convertingAnnotations, subProgress: 1.0),
            "Annotation conversion complete",
            progressHandler
        )

        return (annotationInfos, warnings)
    }

    /// The bundle's warnings for the features of one annotation file whose end ran past the end of their sequence: the
    /// first five by name, with their sequence and type, then one that counts the rest (R-BIO item 3, UX 1).
    private func endPastSequenceWarnings(_ features: [AnnotationDatabase.EndPastSequence]) -> [BundleWarning] {
        let code = "feature_end_past_sequence"
        var warnings = features.prefix(AnnotationDatabase.endPastSequenceNamedLimit).map { feature in
            BundleWarning(
                category: "annotation.import", code: code, message: AnnotationDatabase.endPastSequenceWords(feature),
                recordIdentifier: feature.sequence, featureType: feature.type
            )
        }
        if features.count > AnnotationDatabase.endPastSequenceNamedLimit {
            warnings.append(BundleWarning(
                category: "annotation.import", code: code,
                message: AnnotationDatabase.endPastSequenceMoreWords(features.count - AnnotationDatabase.endPastSequenceNamedLimit)
            ))
        }
        return warnings
    }

    private func annotationDescription(for input: AnnotationInput, featureCount: Int, repeatedLines: Int = 0) -> String? {
        if let description = input.description {
            return description
        }

        var detectionURL = input.url
        if detectionURL.pathExtension.lowercased() == "gz" {
            detectionURL = detectionURL.deletingPathExtension()
        }
        let ext = detectionURL.pathExtension.lowercased()
        guard featureCount == 0, ["gff", "gff3", "gtf"].contains(ext) else {
            return AnnotationDatabase.repeatedLinesSkippedWords(repeatedLines)
        }
        return "No annotations found in source GFF3"
    }

    // MARK: - Variant Processing with Native Tools

    private func processVariantsWithNativeTools(
        configuration: BuildConfiguration,
        bundleURL: URL,
        progressHandler: (@Sendable (BuildStep, Double, String) -> Void)?
    ) async throws -> [VariantTrackInfo] {
        guard !configuration.variantFiles.isEmpty else {
            return []
        }

        logger.info("Processing \(configuration.variantFiles.count) variant files with native tools")

        updateProgress(
            .convertingVariants,
            calculateProgress(for: .convertingVariants, subProgress: 0.0),
            "Converting variants...",
            progressHandler
        )

        var variantInfos: [VariantTrackInfo] = []
        let variantsDir = bundleURL.appendingPathComponent("variants")

        let hasBcftools = await toolRunner.isToolAvailable(.bcftools)

        for (index, input) in configuration.variantFiles.enumerated() {
            let subProgress = Double(index) / Double(configuration.variantFiles.count)
            updateProgress(
                .convertingVariants,
                calculateProgress(for: .convertingVariants, subProgress: subProgress),
                "Converting \(input.name)...",
                progressHandler
            )

            let outputPath = "variants/\(input.id).bcf"
            let indexPath = "variants/\(input.id).bcf.csi"
            let outputURL = variantsDir.appendingPathComponent("\(input.id).bcf")

            if hasBcftools {
                let result = try await toolRunner.convertVCFtoBCF(
                    vcfPath: input.url,
                    outputPath: outputURL
                )

                if !result.isSuccess {
                    logger.warning("bcftools conversion failed for \(input.name): \(result.stderr)")
                    throw BundleBuildError.variantConversionFailed(
                        input.name,
                        "bcftools failed to create a real BCF/CSI pair: \(result.stderr)"
                    )
                }
            } else {
                throw BundleBuildError.variantConversionFailed(
                    input.name,
                    "bcftools is required to create a real BCF/CSI pair"
                )
            }

            // Create SQLite variant database from VCF for fast region queries
            let dbOutputPath = "variants/\(input.id).db"
            let dbOutputURL = variantsDir.appendingPathComponent("\(input.id).db")
            var dbRecordCount = 0
            do {
                dbRecordCount = try VariantDatabase.createFromVCF(vcfURL: input.url, outputURL: dbOutputURL)
                logger.info("Created variant database with \(dbRecordCount) records for \(input.name)")
            } catch {
                logger.warning("Failed to create variant database for \(input.name): \(error.localizedDescription)")
            }

            let trackInfo = VariantTrackInfo(
                id: input.id,
                name: input.name,
                description: input.description,
                path: outputPath,
                indexPath: indexPath,
                databasePath: dbRecordCount > 0 ? dbOutputPath : nil,
                variantType: input.variantType,
                // The rows of the database just written, as the attach route counts (VCF-GZ-BUNDLE-CREATE-ZERO-COUNT).
                variantCount: dbRecordCount > 0 ? dbRecordCount : nil
            )
            variantInfos.append(trackInfo)
        }

        updateProgress(
            .convertingVariants,
            calculateProgress(for: .convertingVariants, subProgress: 1.0),
            "Variant conversion complete",
            progressHandler
        )

        return variantInfos
    }

    // MARK: - Signal Track Processing

    private func processSignalTracks(
        configuration: BuildConfiguration,
        bundleURL: URL,
        progressHandler: (@Sendable (BuildStep, Double, String) -> Void)?
    ) async throws -> [SignalTrackInfo] {
        guard !configuration.signalFiles.isEmpty else {
            return []
        }

        var signalInfos: [SignalTrackInfo] = []
        let tracksDir = bundleURL.appendingPathComponent("tracks")

        for input in configuration.signalFiles {
            let ext = input.url.pathExtension.lowercased()
            guard ext == "bw" || ext == "bigwig" else {
                throw BundleBuildError.signalConversionFailed(
                    input.name,
                    "NativeBundleBuilder requires an existing BigWig signal track. \(input.url.lastPathComponent) is not converted to .bw because bedGraph-to-BigWig conversion is not provenance-recorded in this builder."
                )
            }

            let outputPath = "tracks/\(input.id).bw"
            let outputURL = tracksDir.appendingPathComponent("\(input.id).bw")

            try FileManager.default.copyItem(at: input.url, to: outputURL)

            let trackInfo = SignalTrackInfo(
                id: input.id,
                name: input.name,
                description: input.description,
                path: outputPath,
                signalType: input.signalType
            )
            signalInfos.append(trackInfo)
        }

        return signalInfos
    }

    // MARK: - Helper Methods

    func parseFASTAForChromosomes(_ fastaURL: URL) throws -> [ChromosomeInfo] {
        guard let fileHandle = FileHandle(forReadingAtPath: fastaURL.path) else {
            throw BundleBuildError.inputFileNotReadable(fastaURL)
        }
        defer { try? fileHandle.close() }

        var chromosomes: [ChromosomeInfo] = []
        var currentChromName: String?
        var currentChromDescription: String?
        var currentLength: Int64 = 0
        var lineBasesFirst: Int?
        var lineWidthFirst: Int?
        var sequenceStartOffset: Int64 = 0

        let data = fileHandle.readDataToEndOfFile()
        guard let content = String(data: data, encoding: .utf8) else {
            throw BundleBuildError.invalidFASTAFormat("Cannot read file as UTF-8")
        }

        var byteOffset: Int64 = 0
        let lines = content.components(separatedBy: .newlines)

        for line in lines {
            let lineLength = line.utf8.count

            if line.hasPrefix(">") {
                if let chromName = currentChromName {
                    let chromInfo = ChromosomeInfo(
                        name: chromName,
                        length: currentLength,
                        offset: sequenceStartOffset,
                        lineBases: lineBasesFirst ?? 50,
                        lineWidth: (lineWidthFirst ?? 50) + 1,
                        fastaDescription: currentChromDescription
                    )
                    chromosomes.append(chromInfo)
                }

                let headerLine = String(line.dropFirst())
                // samtools ends a name at any whitespace C isspace() takes, the ASCII whitespace characters.
                let headerParts = headerLine.split(maxSplits: 1, whereSeparator: { $0.isASCII && $0.isWhitespace })
                currentChromName = headerParts.first.map(String.init) ?? headerLine
                currentChromDescription = headerParts.count > 1 ? String(headerParts[1]) : nil
                currentLength = 0
                lineBasesFirst = nil
                lineWidthFirst = nil
                sequenceStartOffset = byteOffset + Int64(lineLength) + 1
            } else if !line.isEmpty {
                let basesInLine = line.filter { !$0.isWhitespace }.count
                currentLength += Int64(basesInLine)

                if lineBasesFirst == nil && basesInLine > 0 {
                    lineBasesFirst = basesInLine
                    lineWidthFirst = lineLength
                }
            }

            byteOffset += Int64(lineLength) + 1
        }

        if let chromName = currentChromName {
            let chromInfo = ChromosomeInfo(
                name: chromName,
                length: currentLength,
                offset: sequenceStartOffset,
                lineBases: lineBasesFirst ?? 50,
                lineWidth: (lineWidthFirst ?? 50) + 1,
                fastaDescription: currentChromDescription
            )
            chromosomes.append(chromInfo)
        }

        if chromosomes.isEmpty {
            throw BundleBuildError.invalidFASTAFormat("No sequences found in FASTA file")
        }

        // The index keeps one record of a name, and the annotation and BED steps key a dictionary by it (lane N3).
        if let refusal = BundleBuildError.repeatedNames(in: chromosomes.map(\.name)) { throw refusal }

        return chromosomes
    }

    private func createFASTAIndex(chromosomes: [ChromosomeInfo], indexURL: URL) throws {
        var indexLines: [String] = []

        for chrom in chromosomes {
            let line = "\(chrom.name)\t\(chrom.length)\t\(chrom.offset)\t\(chrom.lineBases)\t\(chrom.lineWidth)"
            indexLines.append(line)
        }

        let indexContent = indexLines.joined(separator: "\n") + "\n"
        try indexContent.write(to: indexURL, atomically: true, encoding: .utf8)
    }

    private func isGenBankAnnotation(_ url: URL) -> Bool {
        ["gb", "gbk", "genbank", "gbff", "embl"].contains(url.pathExtension.lowercased())
    }

    /// Converts an annotation file to BED12+ format.
    ///
    /// Detects GenBank files by extension and routes them through the full
    /// ``GenBankReader`` pipeline, which preserves real feature types and all
    /// qualifiers. Other formats (GFF3, BED) are handled by ``AnnotationConverter``.
    ///
    /// - Parameters:
    ///   - sourceURL: The annotation file to convert.
    ///   - outputURL: The BED output file path.
    /// - Returns: The number of features written.
    private func convertAnnotationToBED(from sourceURL: URL, to outputURL: URL) async throws -> Int {
        // Detect GenBank format and use the full GenBankReader pipeline
        var detectionURL = sourceURL
        if detectionURL.pathExtension.lowercased() == "gz" {
            detectionURL = detectionURL.deletingPathExtension()
        }
        if isGenBankAnnotation(detectionURL) {
            return try await convertGenBankToBED(from: sourceURL, to: outputURL)
        }

        // Existing code for GFF3/BED formats
        let converter = AnnotationConverter()

        // Use BED12 format so feature type lands in column 12 (standard BigBed layout)
        // and extra columns 13-14 carry the GFF3 feature type + attributes.
        // Display-time filtering in the viewer handles zoom-dependent visibility.
        let options = AnnotationConverter.ConversionOptions(bedFormat: .bed12)
        _ = try await converter.convertToBED(
            from: sourceURL,
            output: outputURL,
            options: options
        )

        guard let content = try? String(contentsOf: outputURL, encoding: .utf8) else {
            return 0
        }

        return content.components(separatedBy: .newlines)
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            .count
    }

    /// The BED12 blocks of a feature's parts, ascending and with no overlap, as BED12 requires. GenBank ribosomal
    /// frameshift joins and `order()` give overlapping parts, so a part that starts inside the blocks before it starts
    /// where they end, and a part that adds no base, such as one inside an earlier part, leaves no block and no interval
    /// that ends before it starts (BED12-OVERLAP-NUDGE-TRAPS). Both GenBank importers take their blocks from here.
    static func bed12Blocks(of intervals: [AnnotationInterval]) -> [AnnotationInterval] {
        var blocks = intervals.sorted { $0.start < $1.start }
        for i in blocks.indices.dropFirst() where blocks[i].start < blocks[i - 1].end {
            blocks[i] = AnnotationInterval(start: blocks[i - 1].end, end: max(blocks[i - 1].end, blocks[i].end))
        }
        return blocks.filter { $0.start < $0.end }
    }

    /// Converts a GenBank file to BED12+ format using the full ``GenBankReader`` pipeline.
    ///
    /// Each ``SequenceAnnotation`` is converted to a BED12 line with two extra columns:
    /// - Column 13: the real GenBank feature type (e.g. "CDS", "gene", "mRNA")
    /// - Column 14: all qualifiers serialized as `key=value;key=value`
    ///
    /// Multi-interval features (join locations) are represented using proper BED12
    /// blocks (blockCount, blockSizes, blockStarts). Source features are skipped
    /// since they span the entire sequence and are not useful for display.
    ///
    /// - Parameters:
    ///   - sourceURL: The GenBank file to convert (may be .gz compressed).
    ///   - outputURL: The BED output file path.
    /// - Returns: The number of features written.
    func convertGenBankToBED(from sourceURL: URL, to outputURL: URL) async throws -> Int {
        logger.info("Converting GenBank file to BED12+: \(sourceURL.lastPathComponent)")

        let reader = try GenBankReader(url: sourceURL)
        let records = try await reader.readAllRecoveringAnnotations().records

        // Collect all BED lines with sort keys, then sort by chromosome + start
        struct BEDEntry {
            let chromosome: String
            let start: Int
            let line: String
        }

        var entries: [BEDEntry] = []

        // Character set for qualifier value percent-encoding.
        // We must encode characters that would break the key=value;key=value format:
        // semicolons, equals signs, tabs, newlines, and percent itself.
        var allowedCharacters = CharacterSet.urlQueryAllowed
        allowedCharacters.remove(charactersIn: ";=\t\n%")

        for record in records {
            let chromName = record.locus.name

            for annotation in record.annotations {
                // Skip source features — they span the entire sequence
                if annotation.type == .source {
                    continue
                }

                let chromosome = annotation.chromosome ?? chromName
                let intervals = annotation.intervals.sorted { $0.start < $1.start }
                guard !intervals.isEmpty else { continue }

                // BED columns 1-3: chrom, chromStart, chromEnd
                // BED column 4: name
                let name = annotation.name

                // BED column 5: score (0-1000, use 0 as default)
                let score = 0

                // BED column 6: strand
                let strand = annotation.strand.rawValue

                // BED column 9: itemRgb (use type default color)
                let color = annotation.type.defaultColor
                let r = Int(color.red * 255)
                let g = Int(color.green * 255)
                let b = Int(color.blue * 255)
                let itemRgb = "\(r),\(g),\(b)"

                // BED columns 10-12: blockCount, blockSizes, blockStarts
                // Keep blocks in ascending order without overlap for BED12 validity.
                // GenBank ribosomal frameshift joins can produce overlapping intervals.
                let resolvedIntervals = Self.bed12Blocks(of: intervals)
                guard let featureStart = resolvedIntervals.first?.start,
                      let featureEnd = resolvedIntervals.last?.end else {
                    continue
                }
                // BED columns 7-8: thickStart, thickEnd (same as feature bounds)
                let thickStart = featureStart
                let thickEnd = featureEnd

                let blockCount = resolvedIntervals.count
                let blockSizes = resolvedIntervals.map { "\($0.end - $0.start)" }.joined(separator: ",") + ","
                let blockStarts = resolvedIntervals.map { "\($0.start - featureStart)" }.joined(separator: ",") + ","

                // Column 13: real GenBank feature type (preserve original key when present)
                let featureType = annotation.qualifiers[GenBankReader.rawFeatureTypeQualifierKey]?.firstValue
                    ?? annotation.type.rawValue

                // Column 14: all qualifiers as key=value;key=value
                let qualifierPairs: [String] = annotation.qualifiers
                    .filter { $0.key != GenBankReader.rawFeatureTypeQualifierKey }
                    .sorted { $0.key < $1.key }
                    .map { key, qualifier in
                        let joinedValues = qualifier.values.joined(separator: ",")
                        let encodedValues = joinedValues.addingPercentEncoding(withAllowedCharacters: allowedCharacters) ?? joinedValues
                        return "\(key)=\(encodedValues)"
                    }
                let qualifiersString = qualifierPairs.joined(separator: ";")

                let bedLine = [
                    chromosome,
                    String(featureStart),
                    String(featureEnd),
                    name,
                    String(score),
                    strand,
                    String(thickStart),
                    String(thickEnd),
                    itemRgb,
                    String(blockCount),
                    blockSizes,
                    blockStarts,
                    featureType,
                    qualifiersString
                ].joined(separator: "\t")

                entries.append(BEDEntry(chromosome: chromosome, start: featureStart, line: bedLine))
            }
        }

        // Sort by chromosome then start position
        entries.sort { a, b in
            if a.chromosome != b.chromosome {
                return a.chromosome < b.chromosome
            }
            return a.start < b.start
        }

        let bedContent = entries.map(\.line).joined(separator: "\n")
        try bedContent.write(to: outputURL, atomically: true, encoding: .utf8)

        logger.info("GenBank conversion complete: \(entries.count) features written")
        return entries.count
    }

    /// Clips BED coordinates to chromosome boundaries before SQLite import. On a record `isCircular` names, a line whose
    /// end runs past the record's length goes on across the origin as two parts, `start..len` and `1..end-len`, which
    /// the topology reader reads as crossing (ruling R-BIO item 3). Returns the lines whose end ran past the length of
    /// any other record and were cut there, for the bundle's warnings.
    @discardableResult
    func clipBEDCoordinates(
        bedURL: URL, chromosomeSizes: [(String, Int64)], isCircular: (String) -> Bool = { _ in false }
    ) throws -> [AnnotationDatabase.EndPastSequence] {
        var chromSizeMap: [String: Int64] = [:]
        for (name, size) in chromosomeSizes where chromSizeMap.updateValue(size, forKey: name) != nil {
            throw BundleBuildError.duplicateSequenceName(name)
        }

        guard let content = try? String(contentsOf: bedURL, encoding: .utf8) else {
            return []
        }

        var clippedLines: [String] = []
        var clippedCount = 0
        var endsPast: [AnnotationDatabase.EndPastSequence] = []
        var circularByName: [String: Bool] = [:]  // asked only for a line past the end, and once a record

        for line in content.components(separatedBy: .newlines) {
            if line.isEmpty || line.hasPrefix("#") {
                clippedLines.append(line)
                continue
            }

            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count >= 3,
                  let chrom = fields.first.map(String.init),
                  let chromSize = chromSizeMap[chrom],
                  let start = Int64(fields[1]),
                  let end = Int64(fields[2]) else {
                clippedLines.append(line)
                continue
            }

            if end > chromSize {
                let circular = circularByName[chrom] ?? isCircular(chrom)
                circularByName[chrom] = circular
                if circular, let parts = AnnotationDatabase.partsAcrossOrigin(
                    Self.bedIntervals(fields, start: Int(start), end: Int(end)), length: Int(chromSize)
                ) {
                    clippedLines.append(Self.bedFields(fields, across: parts).joined(separator: "\t"))
                    continue
                }
                let type = fields.count > 12 ? String(fields[12]) : "gene"  // named as `createFromBED` names a row
                let name = fields.count > 3 && !fields[3].isEmpty ? String(fields[3]) : "\(type):\(chrom):\(start)-\(end)"
                endsPast.append((name: name, type: type, sequence: chrom, end: Int(end), length: Int(chromSize),
                                 basesLeftOut: Int(max(1, end - max(start, chromSize)))))
            }

            // Clip coordinates to chromosome boundaries
            let clippedStart = max(0, min(start, chromSize))
            let clippedEnd = max(clippedStart, min(end, chromSize))

            var needsClip = clippedStart != start || clippedEnd != end

            // Rebuild the line with clipped coordinates
            var newFields = fields.map(String.init)
            newFields[1] = String(clippedStart)
            newFields[2] = String(clippedEnd)

            // Also clip thickStart/thickEnd to chromEnd (BED12 validity)
            if fields.count >= 8 {
                if let thick6 = Int64(fields[6]) {
                    let ct6 = max(clippedStart, min(thick6, clippedEnd))
                    if ct6 != thick6 { needsClip = true }
                    newFields[6] = String(ct6)
                }
                if let thick7 = Int64(fields[7]) {
                    let ct7 = max(clippedStart, min(thick7, clippedEnd))
                    if ct7 != thick7 { needsClip = true }
                    newFields[7] = String(ct7)
                }
            }

            // Clip block sizes so no block extends past chromEnd
            if fields.count >= 12 {
                let featureLen = clippedEnd - clippedStart
                let sizes = fields[10].split(separator: ",").compactMap { Int64($0) }
                let starts = fields[11].split(separator: ",").compactMap { Int64($0) }
                if sizes.count == starts.count && !sizes.isEmpty {
                    var clippedSizes: [Int64] = []
                    var clippedStarts: [Int64] = []
                    for i in 0..<sizes.count {
                        let bs = max(0, min(starts[i], featureLen))
                        let be = max(bs, min(starts[i] + sizes[i], featureLen))
                        if be > bs {
                            clippedStarts.append(bs)
                            clippedSizes.append(be - bs)
                        }
                    }
                    if !clippedSizes.isEmpty {
                        newFields[9] = String(clippedSizes.count)
                        newFields[10] = clippedSizes.map(String.init).joined(separator: ",") + ","
                        newFields[11] = clippedStarts.map(String.init).joined(separator: ",") + ","
                    }
                }
            }

            if needsClip {
                clippedCount += 1
                // Skip features that would have zero or negative length after clipping
                if clippedEnd <= clippedStart {
                    continue
                }
            }

            clippedLines.append(newFields.joined(separator: "\t"))
        }

        // A line whose end ran past its record is returned for the bundle's warnings. Any other clip, of a start below 0
        // or of a thick end, is logged.
        if clippedCount > endsPast.count {
            logger.info("Clipped \(clippedCount - endsPast.count) BED features at a start below 0 or a thick end")
        }

        let clippedContent = clippedLines.joined(separator: "\n")
        try clippedContent.write(to: bedURL, atomically: true, encoding: .utf8)
        return endsPast
    }

    /// The parts of a BED line (0-based, end exclusive): its blocks when the line has a whole BED12 block list, each cut
    /// to the line's span, and otherwise its span.
    static func bedIntervals(_ fields: [Substring], start: Int, end: Int) -> [(start: Int, end: Int)] {
        guard fields.count >= 12, let count = Int(fields[9]), count > 0 else { return [(start: start, end: end)] }
        let sizes = fields[10].split(separator: ",").compactMap { Int($0) }
        let offsets = fields[11].split(separator: ",").compactMap { Int($0) }
        guard sizes.count >= count, offsets.count >= count else { return [(start: start, end: end)] }
        return (0..<count).map { index in
            (start: max(start, start + offsets[index]), end: min(end, start + offsets[index] + sizes[index]))
        }
    }

    /// The BED line's fields with its parts across the origin as a BED12 block list, padded to 12 columns with the
    /// values `createFromBED` reads for a missing column, and every later column kept. A thick span across the origin
    /// cannot be written, so it is the whole span, which `createFromBED` does not read.
    static func bedFields(_ fields: [Substring], across parts: [(start: Int, end: Int)]) -> [String] {
        var newFields = fields.map(String.init)
        let missing = ["", "", "", "", "0", ".", "", "", "0", "", "", ""]
        while newFields.count < 12 { newFields.append(missing[newFields.count]) }
        let start = parts[0].start, end = parts.map(\.end).max() ?? parts[0].end
        newFields[1] = String(start)
        newFields[2] = String(end)
        newFields[6] = String(start)
        newFields[7] = String(end)
        newFields[9] = String(parts.count)
        newFields[10] = parts.map { String($0.end - $0.start) }.joined(separator: ",") + ","
        newFields[11] = parts.map { String($0.start - start) }.joined(separator: ",") + ","
        return newFields
    }

    private func validateBundle(at bundleURL: URL) throws {
        logger.info("Validating bundle at \(bundleURL.path)")

        var validationErrors: [String] = []
        let fileManager = FileManager.default

        guard fileManager.fileExists(atPath: bundleURL.path) else {
            validationErrors.append("Bundle directory does not exist")
            throw BundleBuildError.validationFailed(validationErrors)
        }

        let manifestURL = bundleURL.appendingPathComponent("manifest.json")
        guard fileManager.fileExists(atPath: manifestURL.path) else {
            validationErrors.append("manifest.json not found")
            throw BundleBuildError.validationFailed(validationErrors)
        }

        do {
            let manifest = try BundleManifest.load(from: bundleURL)
            let manifestErrors = manifest.validate()
            validationErrors.append(contentsOf: manifestErrors.map { $0.localizedDescription })

            if let genome = manifest.genome {
                if let genomePath = try? BundleManifest.validatedBundleMemberURL(
                    for: genome.path,
                    in: bundleURL,
                    field: "genome.path"
                ) {
                    if !fileManager.fileExists(atPath: genomePath.path) {
                        validationErrors.append("Genome file not found: \(genome.path)")
                    }
                }

                if let indexPath = try? BundleManifest.validatedBundleMemberURL(
                    for: genome.indexPath,
                    in: bundleURL,
                    field: "genome.indexPath"
                ) {
                    if !fileManager.fileExists(atPath: indexPath.path) {
                        validationErrors.append("Genome index not found: \(genome.indexPath)")
                    }
                }
            }

        } catch {
            validationErrors.append("Failed to load manifest: \(error.localizedDescription)")
        }

        if !validationErrors.isEmpty {
            throw BundleBuildError.validationFailed(validationErrors)
        }

        logger.info("Bundle validation passed")
    }
}

// MARK: - NativeBundleBuildError

/// Errors specific to native bundle building.
public enum NativeBundleBuildError: Error, LocalizedError, Sendable {
    /// Required tools are missing.
    case missingTools(NativeBundleBuilder.MissingToolsInfo)

    /// Tool execution failed.
    case toolFailed(NativeTool, String)

    public var errorDescription: String? {
        switch self {
        case .missingTools(let info):
            return info.description
        case .toolFailed(let tool, let reason):
            return "Tool '\(tool.rawValue)' failed: \(reason)"
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .missingTools:
            return "The app bundle is missing required bioinformatics tools. Please reinstall the application."
        case .toolFailed:
            return "Check the tool output for more details."
        }
    }
}
