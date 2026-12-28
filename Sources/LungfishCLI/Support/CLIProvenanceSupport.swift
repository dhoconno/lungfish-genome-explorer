import Darwin
import Foundation
import LungfishWorkflow

enum CLIProvenanceSupport {
    static func condaCommand(toolName: String, environment: String, arguments: [String]) -> [String] {
        ["micromamba", "run", "-n", environment, toolName] + arguments
    }

    static func resolvedOptions(
        explicit: [String: ParameterValue],
        defaults: [String: ParameterValue],
        resolved: [String: ParameterValue]? = nil
    ) -> [String: ParameterValue] {
        var merged = defaults
        for (key, value) in explicit {
            merged[key] = value
        }
        if let resolved {
            for (key, value) in resolved {
                merged[key] = value
            }
        }
        return merged
    }

    static func detectCondaToolVersion(
        toolName: String,
        environment: String,
        flags: [String] = ["--version", "-v"],
        fallback: String = "unknown"
    ) async -> String {
        for flag in flags {
            do {
                let result = try await CondaManager.shared.runTool(
                    name: toolName,
                    arguments: [flag],
                    environment: environment,
                    timeout: 30
                )
                if let version = parseCondaToolVersion(
                    result.stdout, stderr: result.stderr, exitCode: result.exitCode,
                    storageRoot: CondaManager.shared.rootPrefix
                ) {
                    return version
                }
            } catch {
                continue
            }
        }
        return fallback
    }

    /// The version in a probe's output, or nil when it printed none. `output` is stdout, and
    /// `storageRoot` is the conda root the tool ran under.
    ///
    /// This is the CLI call site of `ProbeVersionText.reading(exitCode:stdout:stderr:storageRoot:)`,
    /// the one parser that `detectToolVersion` and `NativeToolRunner.parseVersionProbe` call too, so
    /// all three read a path, a `v` token, an echoed java command and an error line the same way.
    static func parseCondaToolVersion(
        _ output: String, stderr: String = "", exitCode: Int32 = 0, storageRoot: URL? = nil
    ) -> String? {
        ProbeVersionText.reading(exitCode: exitCode, stdout: output, stderr: stderr, storageRoot: storageRoot)?.version
    }

    static func bundlePayloadURLs(in bundleURL: URL) -> [URL] {
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(
            at: bundleURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [],
            errorHandler: nil
        ) else {
            return []
        }

        let rootProvenancePath = bundleURL
            .appendingPathComponent(ProvenanceRecorder.provenanceFilename)
            .standardizedFileURL
            .path
        let provenanceDirectoryPrefix = bundleURL
            .appendingPathComponent(ProvenanceWriter.bundleProvenanceDirectoryName, isDirectory: true)
            .standardizedFileURL
            .path + "/"

        var payloadURLs: [URL] = []
        for case let fileURL as URL in enumerator {
            let standardized = fileURL.standardizedFileURL
            guard standardized.path != rootProvenancePath,
                  !standardized.path.hasPrefix(provenanceDirectoryPrefix),
                  !isProvenanceArtifactFilename(standardized.lastPathComponent)
            else {
                continue
            }
            guard (try? standardized.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                continue
            }
            payloadURLs.append(standardized)
        }

        return payloadURLs.sorted { $0.path < $1.path }
    }

    private static func isProvenanceArtifactFilename(_ filename: String) -> Bool {
        filename == ProvenanceRecorder.provenanceFilename
            || filename.contains(".lungfish-provenance.json")
    }

    /// An existing folder record can be the only account of an earlier export.
    /// Leave it and its signing files in place. A file keeps its own focused
    /// record. Runs with several outputs or none also need a whole-run record.
    private static func writeSharedDirectoryRecord(
        _ envelope: ProvenanceEnvelope, in directory: URL, writer: ProvenanceWriter,
        hasSingleFileRecord: Bool
    ) throws {
        let canonical = directory.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
        let reserved = ProvenancePublicationArtifacts.sidecarArtifacts(for: canonical).contains { url in
            var metadata = stat()
            return url.path.withCString { Darwin.lstat($0, &metadata) == 0 || errno != ENOENT }
        }
        // A loose file inside a project or bundle never owns its root or roll-up.
        if !reserved && !ProvenanceWriter.isBundleDirectory(directory) {
            do {
                try writer.writeNew(envelope, toSidecar: canonical)
                return
            } catch ProvenanceWriterError.exclusivePublicationFailed(_, let code) where code == EEXIST {
                // Another writer published first. Keep its record too.
            }
        }
        if !hasSingleFileRecord {
            let identifier = directory.appendingPathComponent(".lungfish-run-\(envelope.id.uuidString)")
            let run = ProvenanceRecorder.fileSidecarURL(for: identifier)
            try writer.writeNew(envelope, toSidecar: run)
        }
    }

    @discardableResult
    static func recordSingleStepRun(
        name: String,
        parameters: [String: ParameterValue],
        defaults: [String: ParameterValue] = [:],
        resolved: [String: ParameterValue]? = nil,
        toolName: String,
        toolVersion: String,
        command: [String],
        stepID: UUID = UUID(),
        stepCommand: [String]? = nil,
        stepInputs: [FileRecord]? = nil,
        stepOutputs: [FileRecord]? = nil,
        extraSteps: [ProvenanceStep] = [],
        inputs: [FileRecord],
        outputs: [FileRecord],
        consumedInputSnapshotPaths: Set<String> = [],
        recordedOutputSnapshotPaths: Set<String> = [],
        exitCode: Int32,
        wallTime: TimeInterval,
        peakMemoryBytes: UInt64? = nil,
        stderr: String?,
        status: RunStatus,
        outputDirectory: URL,
        writeFileSidecars: Bool = true,
        sharedOutputDirectory: Bool = false,
        looseFiles: LooseReadIDPublication? = nil,
        stagedBundle: ExtractionBundleRecording? = nil,
        envelopeTransform: ((ProvenanceEnvelope) throws -> ProvenanceEnvelope)? = nil,
        publicationArtifactDidWrite:
            (@Sendable (ProvenanceWriterMutation) throws -> Void)? = nil
    ) async throws -> ProvenanceEnvelope {
        if let stagedBundle {
            guard looseFiles == nil, !sharedOutputDirectory, writeFileSidecars,
                  outputDirectory == stagedBundle.destination, outputs == stagedBundle.payloads else {
                throw ExtractReadsRefusal("The bundle record does not match the staged extraction.")
            }
        }
        let completedAt = Date()
        let startedAt = completedAt.addingTimeInterval(-wallTime)
        let runtimeIdentity = ProvenanceRuntimeIdentity()
        let stepInputDescriptors = (stepInputs ?? inputs).map { ProvenanceFileDescriptor(fileRecord: $0) }
        let stepOutputDescriptors = (stepOutputs ?? outputs).map { ProvenanceFileDescriptor(fileRecord: $0) }
        let step = ProvenanceStep(
            id: stepID,
            toolName: toolName,
            toolVersion: toolVersion,
            argv: stepCommand ?? command,
            inputs: stepInputDescriptors,
            outputs: stepOutputDescriptors,
            exitStatus: Int(exitCode),
            wallTimeSeconds: wallTime,
            peakMemoryBytes: peakMemoryBytes,
            stderr: stderr,
            startedAt: startedAt,
            completedAt: completedAt
        )
        let compatibilityRun = WorkflowRun(
            name: name,
            startTime: startedAt,
            endTime: completedAt,
            status: status,
            appVersion: WorkflowRun.currentAppVersion,
            hostOS: WorkflowRun.currentHostOS,
            runtime: WorkflowRuntime(
                appVersion: runtimeIdentity.appVersion ?? WorkflowRun.currentAppVersion,
                hostOS: runtimeIdentity.operatingSystemVersion ?? WorkflowRun.currentHostOS,
                user: runtimeIdentity.user
            ),
            steps: ([step] + extraSteps).map {
                compatibilityStep(
                    from: $0,
                    fallbackStart: startedAt,
                    fallbackEnd: completedAt,
                    runtimeIdentity: runtimeIdentity
                )
            },
            parameters: parameters
        )

        var builder = ProvenanceRunBuilder(
            workflowName: name,
            workflowVersion: WorkflowRun.currentAppVersion,
            toolName: toolName,
            toolVersion: toolVersion
        )
        .argv(command)
        .durableReplayArgv(command)
        .options(
            explicit: parameters,
            defaults: defaults,
            resolved: resolvedOptions(explicit: parameters, defaults: defaults, resolved: resolved)
        )
        .runtime(runtimeIdentity)

        for input in inputs {
            builder = try appendInputRecord(
                input,
                to: builder,
                consumedSnapshot: consumedInputSnapshotPaths.contains(
                    URL(fileURLWithPath: input.path).canonicalFilePath
                )
            )
        }
        for output in outputs {
            // An output whose digest the command read itself (before it published the file) is recorded as read.
            builder = try appendOutputRecord(
                output,
                to: builder,
                recordedSnapshot: stagedBundle != nil
                    || recordedOutputSnapshotPaths.contains(URL(fileURLWithPath: output.path).canonicalFilePath)
            )
        }

        builder = builder.step(step)

        for extraStep in extraSteps {
            builder = builder.step(extraStep)
        }

        let completed = try builder.complete(
            exitStatus: Int(exitCode),
            stderr: stderr,
            startedAt: startedAt,
            endedAt: completedAt,
            legacyWorkflowRun: compatibilityRun
        )
        // A command that adds its run to a record that stands in the folder merges it here, so the
        // folder's record and every output's sidecar carry the history (`fastq ingest`, A47 M3).
        let envelope = try envelopeTransform?(completed) ?? completed

        let writer = publicationArtifactDidWrite.map {
            ProvenanceWriter(publicationMutationDidOccur: $0)
        } ?? ProvenanceWriter()
        if let looseFiles {
            guard sharedOutputDirectory, writeFileSidecars, outputDirectory == looseFiles.directory else {
                throw ExtractReadsRefusal("The extraction record does not match its output folder.")
            }
            try looseFiles.publish(envelope, writer: writer) {
                try writeSharedDirectoryRecord(
                    envelope, in: outputDirectory, writer: writer, hasSingleFileRecord: outputs.count == 1
                )
            }
            return envelope
        }
        if let stagedBundle {
            try writer.write(envelope, to: stagedBundle.directory, bundleLayoutRoot: outputDirectory)
        } else if sharedOutputDirectory {
            try writeSharedDirectoryRecord(
                envelope, in: outputDirectory, writer: writer,
                hasSingleFileRecord: writeFileSidecars && outputs.count == 1
            )
        } else {
            try writer.write(envelope, to: outputDirectory)
        }

        guard writeFileSidecars else { return envelope }
        for output in outputs {
            guard !shouldUseDescriptorVerbatim(for: output.path) else {
                continue
            }
            let outputURL = stagedBundle?.directory.appendingPathComponent(output.filename)
                ?? URL(fileURLWithPath: output.path)
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: outputURL.path, isDirectory: &isDirectory),
                  !isDirectory.boolValue else {
                if stagedBundle != nil { throw CocoaError(.fileReadUnknown) }
                if isDirectory.boolValue {
                    let focusedEnvelope = envelope.focusedOnOutput(ProvenanceFileDescriptor(fileRecord: output))
                    try writer.write(focusedEnvelope, to: outputURL)
                }
                continue
            }
            var focusedEnvelope = envelope.focusedOnOutput(ProvenanceFileDescriptor(fileRecord: output))
            // The steps that write this output may read only scratch copies (a paired fastp trim re-interleaves fastp's
            // own outputs), and the focus then drops every input of the run, so the sidecar would name files that are
            // gone and none the person gave (FASTP-TRIM-RECORD-FACTS). It keeps the run's inputs in that case.
            let runInputPaths = Set(inputs.map { URL(fileURLWithPath: $0.path).canonicalFilePath })
            let isRunInput = { (descriptor: ProvenanceFileDescriptor) in
                descriptor.role == .input && runInputPaths.contains(URL(fileURLWithPath: descriptor.path).canonicalFilePath)
            }
            if !focusedEnvelope.files.contains(where: isRunInput) {
                focusedEnvelope.files += envelope.files.filter(isRunInput)
            }
            try writer.write(focusedEnvelope, toSidecar: ProvenanceRecorder.fileSidecarURL(for: outputURL))
        }
        return envelope
    }

    private static func appendInputRecord(
        _ record: FileRecord,
        to builder: ProvenanceRunBuilder,
        consumedSnapshot: Bool = false
    ) throws -> ProvenanceRunBuilder {
        if consumedSnapshot {
            return try builder.consumedInputSnapshot(
                ProvenanceFileDescriptor(fileRecord: record)
            )
        }
        if shouldUseDescriptorVerbatim(for: record.path)
            || isDirectoryRecord(record) {
            return try builder.input(ProvenanceFileDescriptor(fileRecord: record))
        }
        return try builder.input(URL(fileURLWithPath: record.path), format: record.format, role: record.role)
    }

    private static func appendOutputRecord(
        _ record: FileRecord,
        to builder: ProvenanceRunBuilder,
        recordedSnapshot: Bool = false
    ) throws -> ProvenanceRunBuilder {
        if recordedSnapshot {
            return try builder.recordedOutputSnapshot(ProvenanceFileDescriptor(fileRecord: record))
        }
        if shouldUseDescriptorVerbatim(for: record.path) || isDirectoryRecord(record) {
            return try builder.output(ProvenanceFileDescriptor(fileRecord: record))
        }
        return try builder.output(URL(fileURLWithPath: record.path), format: record.format, role: record.role)
    }

    private static func isDirectoryRecord(_ record: FileRecord) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: record.path, isDirectory: &isDirectory)
            && isDirectory.boolValue
    }

    private static func compatibilityStep(
        from step: ProvenanceStep,
        fallbackStart: Date,
        fallbackEnd: Date,
        runtimeIdentity: ProvenanceRuntimeIdentity
    ) -> StepExecution {
        StepExecution(
            id: step.id,
            toolName: step.toolName,
            toolVersion: step.toolVersion,
            githubReleaseVersion: step.githubReleaseVersion,
            containerImage: runtimeIdentity.containerImage,
            containerDigest: runtimeIdentity.containerDigest,
            command: legacyCommand(argv: step.argv, reproducibleCommand: step.reproducibleCommand),
            durableReplayArgv: step.durableReplayArgv,
            inputs: step.inputs.map(FileRecord.init(provenanceFile:)),
            outputs: step.outputs.map(FileRecord.init(provenanceFile:)),
            exitCode: step.exitStatus.map(Int32.init),
            wallTime: step.wallTimeSeconds,
            peakMemoryBytes: step.peakMemoryBytes,
            stderr: step.stderr,
            dependsOn: step.dependsOn,
            startTime: step.startedAt ?? fallbackStart,
            endTime: step.completedAt ?? fallbackEnd
        )
    }

    private static func legacyCommand(argv: [String], reproducibleCommand: String) -> [String] {
        if !argv.isEmpty {
            return argv
        }
        let trimmed = reproducibleCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return []
        }
        return ["/bin/sh", "-lc", trimmed]
    }

    private static func shouldUseDescriptorVerbatim(for path: String) -> Bool {
        guard path.contains("://") else {
            return false
        }
        guard let scheme = URLComponents(string: path)?.scheme else {
            return false
        }
        return scheme.lowercased() != "file"
    }
}
