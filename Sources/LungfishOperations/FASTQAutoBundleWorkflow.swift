// FASTQAutoBundleWorkflow.swift - Provenanced wrapping of naked project FASTQ files
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Darwin
import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow

package struct FASTQAutoBundleResult: Sendable {
    let bundleURL: URL
    let payloadURL: URL
    let provenanceURL: URL
}

enum FASTQAutoBundleError: Error, LocalizedError, Sendable, Equatable {
    case publishedNeedsReview(String)
    case sourceIsNotFASTQ(String)
    case sourceAlreadyInsideBundle(String)
    case destinationExists(String)
    case destinationParentUnavailable(String)
    case sourceProvenanceDoesNotDescribeSource(String)

    var errorDescription: String? {
        switch self {
        case .publishedNeedsReview(let path):
            return "The bundle was published, but its ownership or the original record changed. Check both locations before retrying: \(path)"
        case .sourceIsNotFASTQ(let path):
            return "Source is not a FASTQ file: \(path)"
        case .sourceAlreadyInsideBundle(let path):
            return "FASTQ file is already inside a .\(FASTQBundle.directoryExtension) bundle: \(path)"
        case .destinationExists(let path):
            return "FASTQ bundle already exists: \(path)"
        case .destinationParentUnavailable(let path):
            return "Could not create FASTQ bundle parent directory: \(path)"
        case .sourceProvenanceDoesNotDescribeSource(let path):
            return "Source provenance does not describe the FASTQ being wrapped: \(path)"
        }
    }
}

package enum FASTQAutoBundleWorkflow {
    private static let workflowName = "FASTQ Auto-Bundle"
    private static let toolName = LungfishAppIdentity.recordedToolName

    package static func wrapNakedFASTQ(
        sourceURL rawSourceURL: URL,
        bundleURL rawBundleURL: URL,
        runtimeIdentity: ProvenanceRuntimeIdentity = ProvenanceRuntimeIdentity(),
        fileManager: FileManager = .default,
        provenanceWriter: ProvenanceWriter = ProvenanceWriter()
    ) throws -> FASTQAutoBundleResult {
        let sourceURL = rawSourceURL.standardizedFileURL
        let bundleURL = rawBundleURL.standardizedFileURL
        guard FASTQBundle.isFASTQFileURL(sourceURL) else {
            throw FASTQAutoBundleError.sourceIsNotFASTQ(sourceURL.path)
        }
        guard !FASTQBundle.isBundleURL(sourceURL.deletingLastPathComponent()) else {
            throw FASTQAutoBundleError.sourceAlreadyInsideBundle(sourceURL.path)
        }
        guard !fileManager.fileExists(atPath: bundleURL.path) else {
            throw FASTQAutoBundleError.destinationExists(bundleURL.path)
        }

        let parentURL = bundleURL.deletingLastPathComponent()
        do {
            try fileManager.createDirectory(at: parentURL, withIntermediateDirectories: true)
        } catch {
            throw FASTQAutoBundleError.destinationParentUnavailable(parentURL.path)
        }

        let sourceMetadataURL = FASTQMetadataStore.metadataURL(for: sourceURL)
        let finalPayloadURL = bundleURL.appendingPathComponent(sourceURL.lastPathComponent)
        let finalMetadataURL = bundleURL.appendingPathComponent(sourceMetadataURL.lastPathComponent)
        let runClock = ProvenanceRunClock()
        let recordURL = ProvenanceRecorder.fileSidecarURL(for: sourceURL)
        let parent = try FileSystemObjectIdentity.noFollow(parentURL)
        // Never split a signed record from its companion files or migrate a linked input.
        for url in [sourceURL, sourceMetadataURL] + ProvenancePublicationArtifacts.fileSidecarArtifacts(for: sourceURL) {
            var info = stat()
            if lstat(url.path, &info) != 0, errno == ENOENT { continue }
            guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
                  UInt64(truncatingIfNeeded: info.st_dev) == parent.device,
                  url == sourceURL || url == sourceMetadataURL || url == recordURL else {
                throw FASTQAutoBundleError.sourceProvenanceDoesNotDescribeSource(sourceURL.path)
            }
        }
        let recordStamp = ProvenanceFileStamp(url: recordURL)
        let sourceDescriptor = try ProvenanceFileDescriptor.file(url: sourceURL, format: .fastq, role: .input)
        let sourceEnvelope = try loadSourceProvenanceEnvelope(for: sourceURL)
        if let sourceEnvelope {
            // Rewriting a step is only valid for the exact output whose bytes we verified.
            // The Inspector can show a renamed pair, but bundling would rewrite its history.
            let outputs = sourceEnvelope.outputs + [sourceEnvelope.output].compactMap { $0 }
                + sourceEnvelope.steps.flatMap(\.outputs) + sourceEnvelope.files.filter { $0.role == .output }
            guard sourceEnvelope.signatures.isEmpty, sourceEnvelope.priorSignatures.isEmpty,
                  sourceEnvelope.legacyRun == nil, Set(outputs.map(\.path)).count == 1,
                  outputs.contains(where: { URL(fileURLWithPath: $0.path).standardizedFileURL == sourceURL }),
                  recordStamp != nil else {
                throw FASTQAutoBundleError.sourceProvenanceDoesNotDescribeSource(sourceURL.path)
            }
            try sourceEnvelope.validateOutputFile(at: sourceURL, recordURL: recordURL)
        }
        guard recordStamp == ProvenanceFileStamp(url: recordURL) else {
            throw FASTQAutoBundleError.sourceProvenanceDoesNotDescribeSource(sourceURL.path)
        }
        let sourceHadMetadata = fileManager.fileExists(atPath: sourceMetadataURL.path)

        var stage = try StagedReadExtractionBundle(destination: bundleURL)
        do {
            try stage.movePayloads(sourceHadMetadata ? [sourceURL, sourceMetadataURL] : [sourceURL],
                                   fileManager: fileManager)

            let completedAt = runClock.now
            let envelope = try provenanceEnvelope(
                sourceEnvelope: sourceEnvelope,
                sourceDescriptor: sourceDescriptor,
                sourceURL: sourceURL,
                bundleURL: bundleURL,
                stagedIn: stage.directory,
                payloadURL: finalPayloadURL,
                metadataURL: sourceHadMetadata ? finalMetadataURL : nil,
                startedAt: runClock.startedAt,
                completedAt: completedAt,
                runtimeIdentity: runtimeIdentity
            )
            // Write only inside our private directory, using the final URLs for all records.
            try provenanceWriter.write(envelope, to: stage.directory, bundleLayoutRoot: bundleURL)
            guard recordStamp == ProvenanceFileStamp(url: recordURL) else {
                throw FASTQAutoBundleError.sourceProvenanceDoesNotDescribeSource(sourceURL.path)
            }
            try stage.publish()
        } catch {
            try stage.restore(after: error, payloadFirst: true)
        }

        // Publication succeeded. A subsequent conflict must never roll back the
        // published directory or recursively remove a new occupant of the old path.
        guard stage.ownsPublishedDirectory else { throw FASTQAutoBundleError.publishedNeedsReview(bundleURL.path) }
        if let recordStamp {
            var info = stat()
            for url in [sourceURL] + ProvenancePublicationArtifacts.fileSidecarArtifacts(for: sourceURL)
            where url != recordURL {
                guard lstat(url.path, &info) != 0, errno == ENOENT else {
                    throw FASTQAutoBundleError.publishedNeedsReview(recordURL.path)
                }
            }
            guard lstat(recordURL.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
                  recordStamp == ProvenanceFileStamp(url: recordURL), unlink(recordURL.path) == 0 else {
                throw FASTQAutoBundleError.publishedNeedsReview(recordURL.path)
            }
        }
        return FASTQAutoBundleResult(
            bundleURL: bundleURL,
            payloadURL: finalPayloadURL,
            provenanceURL: bundleURL.appendingPathComponent(ProvenanceWriter.provenanceFilename)
        )
    }

    private static func provenanceEnvelope(
        sourceEnvelope: ProvenanceEnvelope?,
        sourceDescriptor: ProvenanceFileDescriptor,
        sourceURL: URL,
        bundleURL: URL,
        stagedIn directory: URL,
        payloadURL: URL,
        metadataURL: URL?,
        startedAt: Date,
        completedAt: Date,
        runtimeIdentity: ProvenanceRuntimeIdentity
    ) throws -> ProvenanceEnvelope {
        let bundleDescriptor = ProvenanceFileDescriptor(
            path: bundleURL.path,
            format: .unknown,
            role: .output,
            originPath: sourceURL.path
        )
        func output(_ url: URL, format: FileFormat, origin: String? = nil) throws -> ProvenanceFileDescriptor {
            let staged = directory.appendingPathComponent(url.lastPathComponent)
            let file = try ProvenanceFileDescriptor.file(url: staged, format: format, role: .output)
            return ProvenanceFileDescriptor(
                path: url.path, checksumSHA256: file.checksumSHA256, fileSize: file.fileSize,
                format: format, role: .output, originPath: origin
            )
        }
        let payloadDescriptor = try output(payloadURL, format: .fastq, origin: sourceURL.path)
        guard payloadDescriptor.checksumSHA256 == sourceDescriptor.checksumSHA256,
              payloadDescriptor.fileSize == sourceDescriptor.fileSize else {
            throw FASTQAutoBundleError.sourceProvenanceDoesNotDescribeSource(sourceURL.path)
        }
        let metadataDescriptor = try metadataURL.map {
            try output($0, format: .json)
        }
        let outputs = [bundleDescriptor, payloadDescriptor] + (metadataDescriptor.map { [$0] } ?? [])
        let argv = [
            toolName,
            "fastq",
            "auto-bundle",
            "--input",
            sourceURL.path,
            "--output",
            bundleURL.path
        ]
        let durableArgv = [
            toolName,
            "fastq",
            "auto-bundle",
            "--input",
            payloadURL.path,
            "--output",
            bundleURL.path
        ]
        let step = ProvenanceStep(
            toolName: toolName,
            toolVersion: WorkflowRun.currentAppVersion,
            argv: argv,
            durableReplayArgv: durableArgv,
            reproducibleCommand: argv.map(shellEscape).joined(separator: " "),
            inputs: [sourceDescriptor],
            outputs: outputs,
            exitStatus: 0,
            wallTimeSeconds: completedAt.timeIntervalSince(startedAt),
            startedAt: startedAt,
            completedAt: completedAt
        )

        let rewrittenSourceEnvelope = try sourceEnvelope.map {
            let rewritten = try GUIImportedProvenanceRehydrator.rewriteOutputDescriptors(
                in: $0,
                pathMap: [sourceURL.path: payloadURL.path], finalDescriptor: payloadDescriptor
            )
            try validateRewrittenSourceEnvelope(rewritten, sourceURL: sourceURL)
            return rewritten
        }
        let sourceFiles = rewrittenSourceEnvelope?.files ?? []
        let sourceSteps = rewrittenSourceEnvelope?.steps ?? []
        let files = deduplicated(sourceFiles + [sourceDescriptor] + outputs + sourceSteps.flatMap { $0.inputs + $0.outputs })
        let explicitOptions: [String: ParameterValue] = [
            "sourceFASTQ": .file(sourceURL),
            "outputBundle": .file(bundleURL),
            "outputFASTQ": .file(payloadURL),
            "moveMode": .string("in-place-auto-bundle")
        ]
        let defaultOptions: [String: ParameterValue] = [
            "preserveFASTQMetadataSidecar": .boolean(true),
            "writeBundleProvenance": .boolean(true)
        ]
        return ProvenanceEnvelope(
            id: UUID(),
            createdAt: startedAt,
            workflowName: workflowName,
            workflowVersion: WorkflowRun.currentAppVersion,
            toolName: toolName,
            toolVersion: WorkflowRun.currentAppVersion,
            tool: ProvenanceToolIdentity(name: toolName, version: WorkflowRun.currentAppVersion, kind: LungfishAppIdentity.recordedToolKind),
            argv: argv,
            durableReplayArgv: durableArgv,
            reproducibleCommand: argv.map(shellEscape).joined(separator: " "),
            options: ProvenanceOptions(
                explicit: explicitOptions,
                defaults: defaultOptions,
                resolvedDefaults: defaultOptions.merging(explicitOptions) { _, explicit in explicit }
            ),
            runtimeIdentity: runtimeIdentity,
            files: files,
            output: bundleDescriptor,
            outputs: outputs,
            steps: sourceSteps + [step],
            wallTimeSeconds: completedAt.timeIntervalSince(startedAt),
            exitStatus: 0
        )
    }

    private static func loadSourceProvenanceEnvelope(for sourceURL: URL) throws -> ProvenanceEnvelope? {
        let sidecarURL = ProvenanceRecorder.fileSidecarURL(for: sourceURL)
        guard FileManager.default.fileExists(atPath: sidecarURL.path) else {
            return nil
        }
        return try ProvenanceEnvelopeReader.load(fromSidecar: sidecarURL)
    }

    private static func validateRewrittenSourceEnvelope(
        _ envelope: ProvenanceEnvelope,
        sourceURL: URL
    ) throws {
        let sourcePath = sourceURL.standardizedFileURL.path
        let outputPaths = ([envelope.output].compactMap { $0 } + envelope.outputs + envelope.steps.flatMap(\.outputs))
            .map { URL(fileURLWithPath: $0.path).standardizedFileURL.path }
        if outputPaths.contains(sourcePath) {
            throw FASTQAutoBundleError.sourceProvenanceDoesNotDescribeSource(sourceURL.path)
        }
    }

    private static func deduplicated(_ descriptors: [ProvenanceFileDescriptor]) -> [ProvenanceFileDescriptor] {
        var seen = Set<String>()
        var result: [ProvenanceFileDescriptor] = []
        for descriptor in descriptors {
            let key = "\(descriptor.role.rawValue)\u{0}\(descriptor.path)"
            if seen.insert(key).inserted {
                result.append(descriptor)
            }
        }
        return result
    }

    private static func shellEscape(_ value: String) -> String {
        guard !value.isEmpty else { return "''" }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "/._-:=,+"))
        if value.unicodeScalars.allSatisfy({ allowed.contains($0) }) {
            return value
        }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
