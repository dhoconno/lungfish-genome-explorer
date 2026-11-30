// ProvenanceRehydrator.swift - Rewrites staged CLI provenance for GUI-owned bundles
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

public enum ProvenanceRehydrationError: Error, LocalizedError, Sendable, Equatable {
    case missingSourceProvenance(String)
    case outputPathNotMapped(String)

    public var errorDescription: String? {
        switch self {
        case .missingSourceProvenance(let directory):
            return "No readable provenance sidecar exists in \(directory)."
        case .outputPathNotMapped(let path):
            return "Provenance output path was not mapped into the final bundle: \(path)"
        }
    }
}

public enum ProvenanceRehydrator {
    @discardableResult
    public static func rehydrate(
        sourceDirectory: URL,
        finalDirectory: URL,
        pathMap: [String: String]
    ) throws -> ProvenanceEnvelope {
        try rehydrate(
            sourceDirectory: sourceDirectory,
            finalDirectory: finalDirectory,
            pathMap: pathMap,
            outputMode: .strict
        )
    }

    /// - Parameter cancellationCheck: called between the chunks of each hash the rewrite makes of a recorded output.
    ///   A throw stops the rehydration before it writes anything (2.13 row COPY-CANCEL-CHECKS).
    @discardableResult
    public static func rehydrateSelectedOutputs(
        sourceDirectory: URL,
        finalDirectory: URL,
        pathMap: [String: String],
        argumentPathMap: [String: String]? = nil,
        preserveOriginMetadata: Bool = true,
        cancellationCheck: () throws -> Void = {}
    ) throws -> ProvenanceEnvelope {
        try rehydrate(
            sourceDirectory: sourceDirectory,
            finalDirectory: finalDirectory,
            pathMap: pathMap,
            argumentPathMap: argumentPathMap,
            outputMode: .selectedOnly,
            preserveOriginMetadata: preserveOriginMetadata,
            cancellationCheck: cancellationCheck
        )
    }

    private static func rehydrate(
        sourceDirectory: URL,
        finalDirectory: URL,
        pathMap: [String: String],
        argumentPathMap: [String: String]? = nil,
        outputMode: OutputMode,
        preserveOriginMetadata: Bool = true,
        cancellationCheck: () throws -> Void = {}
    ) throws -> ProvenanceEnvelope {
        guard let loadedSource = try loadSourceProvenance(
            sourceDirectory: sourceDirectory,
            pathMap: pathMap
        ) else {
            throw ProvenanceRehydrationError.missingSourceProvenance(sourceDirectory.path)
        }
        let sourceProvenanceURL = loadedSource.url
        let sourceEnvelope = loadedSource.envelope
        let replayPathMap = pathMap.merging(argumentPathMap ?? [:]) { _, argumentPath in argumentPath }
        let selectedProjection = outputMode == .selectedOnly
            ? selectedProjection(for: sourceEnvelope.steps, pathMap: pathMap)
            : nil
        let outputs = try rewriteOutputs(
            sourceEnvelope.outputs,
            pathMap: pathMap,
            sourceProvenancePath: sourceProvenanceURL.path,
            selectedProjection: selectedProjection,
            preserveOriginMetadata: preserveOriginMetadata,
            cancellationCheck: cancellationCheck
        )
        let output = try rewritePrimaryOutput(
            sourceEnvelope.output,
            rewrittenOutputs: outputs,
            pathMap: pathMap,
            sourceProvenancePath: sourceProvenanceURL.path,
            selectedProjection: selectedProjection,
            preserveOriginMetadata: preserveOriginMetadata,
            cancellationCheck: cancellationCheck
        )
        let steps = try rewriteSteps(
            sourceEnvelope.steps,
            pathMap: pathMap,
            replayPathMap: replayPathMap,
            sourceProvenancePath: sourceProvenanceURL.path,
            selectedProjection: selectedProjection,
            preserveOriginMetadata: preserveOriginMetadata,
            cancellationCheck: cancellationCheck
        )

        let topLevelReplayArgv = rewriteArguments(
            sourceEnvelope.durableReplayArgv ?? sourceEnvelope.argv,
            pathMap: replayPathMap
        )
        let rehydrated = try sourceEnvelope.with { copy in
            copy.durableReplayArgv = topLevelReplayArgv
            copy.reproducibleCommand = commandLine(
                from: topLevelReplayArgv, fallback: sourceEnvelope.reproducibleCommand, pathMap: replayPathMap
            )
            copy.options = rewriteOptions(sourceEnvelope.options, pathMap: replayPathMap)
            // The nested run's parameters merge into the options after this change, so they take the same map.
            copy.legacyRun?.parameters = sourceEnvelope.legacyRun?.parameters.mapValues {
                rewriteParameterValue($0, pathMap: replayPathMap)
            } ?? [:]
            copy.files = try rewriteTopLevelFiles(
                sourceEnvelope.files,
                pathMap: pathMap,
                sourceProvenancePath: sourceProvenanceURL.path,
                selectedProjection: selectedProjection,
                preserveOriginMetadata: preserveOriginMetadata,
                cancellationCheck: cancellationCheck
            )
            copy.output = output
            copy.outputs = outputs
            copy.steps = steps
        }

        try ProvenanceWriter(signingProvider: nil).write(rehydrated, to: finalDirectory)
        return rehydrated
    }

    private enum OutputMode {
        case strict
        case selectedOnly
    }

    private static func loadSourceProvenance(
        sourceDirectory: URL,
        pathMap: [String: String]
    ) throws -> (url: URL, envelope: ProvenanceEnvelope)? {
        var candidateURLs: [URL] = []
        for sourcePath in pathMap.keys {
            let sourceURL = URL(fileURLWithPath: sourcePath)
            candidateURLs.append(ProvenanceRecorder.fileSidecarURL(for: sourceURL))
            if let bundleSidecarURL = ProvenanceWriter.bundleOutputSidecarURL(
                for: sourceURL,
                inBundle: sourceDirectory
            ) {
                candidateURLs.append(bundleSidecarURL)
            }
        }
        candidateURLs.append(sourceDirectory.appendingPathComponent(ProvenanceRecorder.provenanceFilename))
        candidateURLs.append(
            sourceDirectory
                .appendingPathComponent(ProvenanceWriter.bundleProvenanceDirectoryName, isDirectory: true)
                .appendingPathComponent(ProvenanceWriter.bundleRollupFilename)
        )

        var decodedCandidates: [(url: URL, envelope: ProvenanceEnvelope)] = []
        var seen = Set<String>()
        for candidateURL in candidateURLs where seen.insert(candidateURL.standardizedFileURL.path).inserted {
            guard FileManager.default.isReadableFile(atPath: candidateURL.path),
                  let envelope = try ProvenanceEnvelopeReader.load(fromSidecar: candidateURL) else {
                continue
            }
            decodedCandidates.append((candidateURL, envelope))
        }

        try appendDecodedSidecars(
            under: sourceDirectory,
            seen: &seen,
            decodedCandidates: &decodedCandidates
        )
        try appendDecodedSidecars(
            under: sourceDirectory.appendingPathComponent(
                ProvenanceWriter.bundleProvenanceDirectoryName,
                isDirectory: true
            ),
            seen: &seen,
            decodedCandidates: &decodedCandidates
        )

        let mappedSourcePaths = Set(pathMap.keys.map(canonicalPath))
        if mappedSourcePaths.isEmpty {
            return decodedCandidates.first
        }
        // A bundle contains both a complete envelope and per-output sidecars.
        // Prefer the candidate covering the most copied outputs; choosing the
        // first intersecting sidecar can silently discard the rest of a bundle.
        var bestCandidate: (url: URL, envelope: ProvenanceEnvelope)?
        var bestCoverage = 0
        var bestDeclaredCoverage = 0
        for candidate in decodedCandidates {
            let coverage = Set(provenanceOutputPaths(candidate.envelope).map(canonicalPath))
                .intersection(mappedSourcePaths).count
            let declaredPaths = Set((candidate.envelope.outputs.map(\.path)
                + (candidate.envelope.output.map { [$0.path] } ?? [])).map(canonicalPath))
            let declaredCoverage = declaredPaths.intersection(mappedSourcePaths).count
            if coverage > bestCoverage || (coverage > 0 && coverage == bestCoverage && declaredCoverage > bestDeclaredCoverage) {
                bestCandidate = candidate
                bestCoverage = coverage
                bestDeclaredCoverage = declaredCoverage
            }
        }
        return bestCandidate
    }

    private static func appendDecodedSidecars(
        under directory: URL,
        seen: inout Set<String>,
        decodedCandidates: inout [(url: URL, envelope: ProvenanceEnvelope)]
    ) throws {
        guard FileManager.default.fileExists(atPath: directory.path),
              let enumerator = FileManager.default.enumerator(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey]
              ) else {
            return
        }

        for case let candidateURL as URL in enumerator
            where candidateURL.lastPathComponent.hasSuffix(".lungfish-provenance.json") {
            let values = try candidateURL.resourceValues(forKeys: [.isRegularFileKey])
            guard values.isRegularFile == true,
                  seen.insert(candidateURL.standardizedFileURL.path).inserted,
                  let envelope = try ProvenanceEnvelopeReader.load(fromSidecar: candidateURL) else {
                continue
            }
            decodedCandidates.append((candidateURL, envelope))
        }
    }

    private static func provenanceOutputPaths(_ envelope: ProvenanceEnvelope) -> Set<String> {
        Set(
            (envelope.output.map { [$0.path] } ?? [])
                + envelope.outputs.map(\.path)
                + envelope.steps.flatMap { $0.outputs.map(\.path) }
        )
    }

    private struct SelectedProjection {
        let retainedStepIDs: Set<UUID>
        let retainedInputPaths: Set<String>
        let retainedIntermediateOutputPaths: Set<String>
    }

    private static func selectedProjection(
        for steps: [ProvenanceStep],
        pathMap: [String: String]
    ) -> SelectedProjection {
        var retainedStepIDs = Set<UUID>()

        for step in steps where step.outputs.contains(where: { mappedPath(for: $0.path, in: pathMap) != nil }) {
            retainedStepIDs.insert(step.id)
        }

        var changed = true
        while changed {
            changed = false
            let consumedInputPaths = Set(
                steps
                    .filter { retainedStepIDs.contains($0.id) }
                    .flatMap { $0.inputs.map(\.path) }
            )

            for step in steps where retainedStepIDs.contains(step.id) {
                for dependencyID in step.dependsOn where retainedStepIDs.insert(dependencyID).inserted {
                    changed = true
                }
            }

            for step in steps
                where !retainedStepIDs.contains(step.id)
                    && step.outputs.contains(where: { consumedInputPaths.contains($0.path) }) {
                retainedStepIDs.insert(step.id)
                changed = true
            }
        }

        let retainedSteps = steps.filter { retainedStepIDs.contains($0.id) }
        let consumedInputPaths = Set(retainedSteps.flatMap { $0.inputs.map(\.path) })
        let retainedOutputPaths = Set(retainedSteps.flatMap { $0.outputs.map(\.path) })
        let intermediateOutputPaths = consumedInputPaths
            .intersection(retainedOutputPaths)
            .filter { mappedPath(for: $0, in: pathMap) == nil }

        return SelectedProjection(
            retainedStepIDs: retainedStepIDs,
            retainedInputPaths: consumedInputPaths,
            retainedIntermediateOutputPaths: Set(intermediateOutputPaths)
        )
    }

    private static func rewriteTopLevelFiles(
        _ descriptors: [ProvenanceFileDescriptor],
        pathMap: [String: String],
        sourceProvenancePath: String,
        selectedProjection: SelectedProjection?,
        preserveOriginMetadata: Bool,
        cancellationCheck: () throws -> Void
    ) throws -> [ProvenanceFileDescriptor] {
        try descriptors.compactMap { descriptor in
            if descriptor.role == .output {
                return try rewriteOutputDescriptor(
                    descriptor,
                    pathMap: pathMap,
                    sourceProvenancePath: sourceProvenancePath,
                    selectedProjection: selectedProjection,
                    preserveConsumedIntermediates: true,
                    preserveOriginMetadata: preserveOriginMetadata,
                    cancellationCheck: cancellationCheck
                )
            }
            if let selectedProjection,
               selectedProjection.retainedInputPaths.contains(descriptor.path) == false,
               mappedPath(for: descriptor.path, in: pathMap) == nil {
                return nil
            }
            return try rewriteInputDescriptor(
                descriptor,
                pathMap: pathMap,
                sourceProvenancePath: sourceProvenancePath,
                preserveOriginMetadata: preserveOriginMetadata,
                cancellationCheck: cancellationCheck
            )
        }
    }

    private static func rewritePrimaryOutput(
        _ output: ProvenanceFileDescriptor?,
        rewrittenOutputs: [ProvenanceFileDescriptor],
        pathMap: [String: String],
        sourceProvenancePath: String,
        selectedProjection: SelectedProjection?,
        preserveOriginMetadata: Bool,
        cancellationCheck: () throws -> Void
    ) throws -> ProvenanceFileDescriptor? {
        guard let output else {
            return rewrittenOutputs.first
        }
        if selectedProjection != nil, mappedPath(for: output.path, in: pathMap) == nil {
            return rewrittenOutputs.first
        }
        return try rewriteOutputDescriptor(
            output,
            pathMap: pathMap,
            sourceProvenancePath: sourceProvenancePath,
            selectedProjection: selectedProjection,
            preserveConsumedIntermediates: false,
            preserveOriginMetadata: preserveOriginMetadata,
            cancellationCheck: cancellationCheck
        )
    }

    private static func rewriteOutputs(
        _ outputs: [ProvenanceFileDescriptor],
        pathMap: [String: String],
        sourceProvenancePath: String,
        selectedProjection: SelectedProjection?,
        preserveOriginMetadata: Bool,
        cancellationCheck: () throws -> Void
    ) throws -> [ProvenanceFileDescriptor] {
        let rewritten = try outputs.compactMap {
            try rewriteOutputDescriptor(
                $0,
                pathMap: pathMap,
                sourceProvenancePath: sourceProvenancePath,
                selectedProjection: selectedProjection,
                preserveConsumedIntermediates: false,
                preserveOriginMetadata: preserveOriginMetadata,
                cancellationCheck: cancellationCheck
            )
        }
        if selectedProjection != nil, rewritten.isEmpty, let firstOutput = outputs.first {
            throw ProvenanceRehydrationError.outputPathNotMapped(firstOutput.path)
        }
        return rewritten
    }

    private static func rewriteSteps(
        _ steps: [ProvenanceStep],
        pathMap: [String: String],
        replayPathMap: [String: String],
        sourceProvenancePath: String,
        selectedProjection: SelectedProjection?,
        preserveOriginMetadata: Bool,
        cancellationCheck: () throws -> Void
    ) throws -> [ProvenanceStep] {
        let retainedSteps = selectedProjection.map { projection in
            steps.filter { projection.retainedStepIDs.contains($0.id) }
        } ?? steps
        return try retainedSteps.map { step in
            try rewriteStep(
                step,
                pathMap: pathMap,
                replayPathMap: replayPathMap,
                sourceProvenancePath: sourceProvenancePath,
                selectedProjection: selectedProjection,
                preserveOriginMetadata: preserveOriginMetadata,
                cancellationCheck: cancellationCheck
            )
        }
    }

    private static func rewriteStep(
        _ step: ProvenanceStep,
        pathMap: [String: String],
        replayPathMap: [String: String],
        sourceProvenancePath: String,
        selectedProjection: SelectedProjection?,
        preserveOriginMetadata: Bool,
        cancellationCheck: () throws -> Void
    ) throws -> ProvenanceStep {
        let replayArgv = rewriteArguments(step.durableReplayArgv ?? step.argv, pathMap: replayPathMap)
        return try step.with { copy in
            copy.durableReplayArgv = replayArgv
            copy.reproducibleCommand = commandLine(
                from: replayArgv,
                fallback: step.reproducibleCommand,
                pathMap: replayPathMap
            )
            copy.resolvedOptions = step.resolvedOptions.mapValues {
                rewriteParameterValue($0, pathMap: replayPathMap)
            }
            copy.inputs = try step.inputs.map {
                try rewriteInputDescriptor(
                    $0,
                    pathMap: pathMap,
                    sourceProvenancePath: sourceProvenancePath,
                    preserveOriginMetadata: preserveOriginMetadata,
                    cancellationCheck: cancellationCheck
                )
            }
            copy.outputs = try step.outputs.compactMap {
                try rewriteOutputDescriptor(
                    $0,
                    pathMap: pathMap,
                    sourceProvenancePath: sourceProvenancePath,
                    selectedProjection: selectedProjection,
                    preserveConsumedIntermediates: true,
                    preserveOriginMetadata: preserveOriginMetadata,
                    cancellationCheck: cancellationCheck
                )
            }
        }
    }

    private static func rewriteInputDescriptor(
        _ descriptor: ProvenanceFileDescriptor,
        pathMap: [String: String],
        sourceProvenancePath: String,
        preserveOriginMetadata: Bool,
        cancellationCheck: () throws -> Void
    ) throws -> ProvenanceFileDescriptor {
        guard mappedPath(for: descriptor.path, in: pathMap) != nil else {
            return descriptor
        }
        return try rewriteMappedDescriptor(
            descriptor,
            pathMap: pathMap,
            sourceProvenancePath: sourceProvenancePath,
            preserveOriginMetadata: preserveOriginMetadata,
            cancellationCheck: cancellationCheck
        )
    }

    private static func rewriteOutputDescriptor(
        _ descriptor: ProvenanceFileDescriptor,
        pathMap: [String: String],
        sourceProvenancePath: String,
        selectedProjection: SelectedProjection?,
        preserveConsumedIntermediates: Bool,
        preserveOriginMetadata: Bool,
        cancellationCheck: () throws -> Void
    ) throws -> ProvenanceFileDescriptor? {
        guard mappedPath(for: descriptor.path, in: pathMap) != nil else {
            if preserveConsumedIntermediates,
               selectedProjection?.retainedIntermediateOutputPaths.contains(descriptor.path) == true {
                return descriptor
            }
            if selectedProjection != nil {
                return nil
            }
            throw ProvenanceRehydrationError.outputPathNotMapped(descriptor.path)
        }
        return try rewriteMappedDescriptor(
            descriptor,
            pathMap: pathMap,
            sourceProvenancePath: sourceProvenancePath,
            preserveOriginMetadata: preserveOriginMetadata,
            cancellationCheck: cancellationCheck
        )
    }

    private static func rewriteMappedDescriptor(
        _ descriptor: ProvenanceFileDescriptor,
        pathMap: [String: String],
        sourceProvenancePath: String,
        preserveOriginMetadata: Bool,
        cancellationCheck: () throws -> Void
    ) throws -> ProvenanceFileDescriptor {
        guard let finalPath = mappedPath(for: descriptor.path, in: pathMap) else {
            return descriptor
        }
        let finalURL = URL(fileURLWithPath: finalPath)
        // A bundle-level envelope names the bundle directory itself as its
        // primary output. Directories carry no checksum or size, and opening
        // one as a file fails, so relocate the descriptor without hashing it.
        if isDirectory(atPath: finalURL.path) || isDirectory(atPath: descriptor.path) {
            return ProvenanceFileDescriptor(
                path: finalURL.path,
                checksumSHA256: nil,
                fileSize: nil,
                format: descriptor.format,
                role: descriptor.role,
                originPath: preserveOriginMetadata ? descriptor.path : nil,
                sourceProvenancePath: preserveOriginMetadata ? sourceProvenancePath : nil
            )
        }
        return try ProvenanceFileDescriptor.file(
            url: finalURL,
            format: descriptor.format,
            role: descriptor.role,
            originPath: preserveOriginMetadata ? descriptor.path : nil,
            sourceProvenancePath: preserveOriginMetadata ? sourceProvenancePath : nil,
            cancellationCheck: cancellationCheck
        )
    }

    private static func isDirectory(atPath path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
            && isDirectory.boolValue
    }

    private static func mappedPath(for path: String, in pathMap: [String: String]) -> String? {
        if let mapped = pathMap[path] {
            return mapped
        }
        if let mapped = pathMap[URL(fileURLWithPath: path).standardizedFileURL.path] {
            return mapped
        }
        let canonical = canonicalPath(path)
        return pathMap.first { canonicalPath($0.key) == canonical }?.value
    }

    /// One spelling for the two a symlinked folder gives a path, such as `/var/...` and `/private/var/...`
    /// (RIBO-OUTPUT-PATH-SPELLING). Only the folder is resolved, so a file that is itself a link keeps its own path.
    private static func canonicalPath(_ path: String) -> String {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        return url.deletingLastPathComponent().resolvingSymlinksInPath()
            .appendingPathComponent(url.lastPathComponent).path
    }

    private static func rewriteArguments(_ arguments: [String], pathMap: [String: String]) -> [String] {
        arguments.map { rewriteArgument($0, pathMap: pathMap) }
    }

    private static func commandLine(
        from argv: [String],
        fallback: String,
        pathMap: [String: String]
    ) -> String {
        if !argv.isEmpty {
            return argv.map(shellEscape).joined(separator: " ")
        }
        return rewriteShellLikeString(fallback, pathMap: pathMap)
    }

    private static func rewriteArgument(_ argument: String, pathMap: [String: String]) -> String {
        for (source, destination) in replacementPairs(for: pathMap) where argument == source {
            return destination
        }

        guard let equalsIndex = argument.firstIndex(of: "=") else {
            return argument
        }
        let prefix = argument[...equalsIndex]
        let value = String(argument[argument.index(after: equalsIndex)...])
        for (source, destination) in replacementPairs(for: pathMap) where value == source {
            return String(prefix) + destination
        }
        return argument
    }

    private static func replacementPairs(for pathMap: [String: String]) -> [(source: String, destination: String)] {
        var pairs: [(String, String)] = []
        var seen = Set<String>()
        for (source, destination) in pathMap {
            if seen.insert(source).inserted {
                pairs.append((source, destination))
            }
            let standardizedSource = URL(fileURLWithPath: source).standardizedFileURL.path
            if seen.insert(standardizedSource).inserted {
                pairs.append((standardizedSource, destination))
            }
        }
        return pairs.sorted {
            if $0.0.count != $1.0.count {
                return $0.0.count > $1.0.count
            }
            return $0.0 < $1.0
        }
    }

    private static func rewriteOptions(_ options: ProvenanceOptions, pathMap: [String: String]) -> ProvenanceOptions {
        ProvenanceOptions(
            explicit: options.explicit.mapValues { rewriteParameterValue($0, pathMap: pathMap) },
            defaults: options.defaults.mapValues { rewriteParameterValue($0, pathMap: pathMap) },
            resolvedDefaults: options.resolvedDefaults.mapValues { rewriteParameterValue($0, pathMap: pathMap) }
        )
    }

    private static func rewriteParameterValue(_ value: ParameterValue, pathMap: [String: String]) -> ParameterValue {
        switch value {
        case .file(let url):
            let rewritten = rewriteArgument(url.path, pathMap: pathMap)
            return .file(URL(fileURLWithPath: rewritten))
        case .string(let string):
            return .string(rewriteShellLikeString(string, pathMap: pathMap))
        case .array(let values):
            return .array(values.map { rewriteParameterValue($0, pathMap: pathMap) })
        case .dictionary(let values):
            return .dictionary(values.mapValues { rewriteParameterValue($0, pathMap: pathMap) })
        case .integer, .number, .boolean, .null:
            return value
        }
    }

    private static func rewriteShellLikeString(_ string: String, pathMap: [String: String]) -> String {
        do {
            let arguments = try AdvancedCommandLineOptions.parse(string)
            let rewritten = rewriteArguments(arguments, pathMap: pathMap)
            guard rewritten != arguments else {
                return rewriteArgument(string, pathMap: pathMap)
            }
            return rewritten.map(shellEscape).joined(separator: " ")
        } catch {
            return rewriteArgument(string, pathMap: pathMap)
        }
    }
}
