// VariantSampleMetadataMutationService.swift - Provenanced variant sample metadata edits
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
import LungfishWorkflow
import LungfishCore

package struct VariantSampleMetadataMutationResult: Sendable, Equatable {
    let updatedCountsByDatabase: [String: Int]
    let provenanceURL: URL?
    /// What the edit did with a record at the bundle's root that it could not read (`ProvenanceWriter.readStandingRecord`).
    package var provenanceWarning: String? = nil

    package var totalUpdated: Int {
        updatedCountsByDatabase.values.reduce(0, +)
    }
}

package struct VariantSampleMetadataMutationRow: Sendable, Equatable {
    let name: String
    let sourceFile: String
    let metadata: [String: String]

    package init(name: String, sourceFile: String, metadata: [String: String]) {
        self.name = name
        self.sourceFile = sourceFile
        self.metadata = metadata
    }
}

package struct VariantSampleMetadataMutationService {
    private let fileManager: FileManager
    private let writeProvenance: (ProvenanceEnvelope, URL, VariantMutationPublication) throws -> URL

    package init(
        fileManager: FileManager = .default,
        provenanceWriter: ProvenanceWriter = ProvenanceWriter()
    ) {
        self.fileManager = fileManager
        self.writeProvenance = { envelope, bundleURL, publication in
            try provenanceWriter.observingPublications { try publication.observeProvenance($0) }
                .write(envelope, to: bundleURL)
        }
    }

    package init(
        fileManager: FileManager = .default,
        writeProvenance: @escaping (ProvenanceEnvelope, URL) throws -> URL
    ) {
        self.fileManager = fileManager
        self.writeProvenance = { envelope, bundleURL, _ in try writeProvenance(envelope, bundleURL) }
    }

    package func updateSampleMetadata(
        sampleName: String,
        sourceFile: String? = nil,
        metadata: [String: String],
        bundleURL: URL,
        targets rawTargets: [VariantSampleMetadataImportTarget]
    ) throws -> VariantSampleMetadataMutationResult {
        try performMutation(
            kind: .editSample(sampleName: sampleName, sourceFile: sourceFile, metadataKeys: Array(metadata.keys).sorted()),
            bundleURL: bundleURL,
            targets: rawTargets
        ) { database, _ in
            guard try sampleMatches(database: database, sampleName: sampleName, sourceFile: sourceFile) else {
                return 0
            }
            try database.updateSampleMetadata(name: sampleName, metadata: metadata)
            return 1
        }
    }

    package func deleteMetadataField(
        fieldName: String,
        sampleRows: [VariantSampleMetadataMutationRow],
        bundleURL: URL,
        targets rawTargets: [VariantSampleMetadataImportTarget]
    ) throws -> VariantSampleMetadataMutationResult {
        try performMutation(
            kind: .deleteField(fieldName: fieldName, sampleCount: sampleRows.count),
            bundleURL: bundleURL,
            targets: rawTargets
        ) { database, _ in
            let dbSourceBySample = database.allSourceFiles()
            var updatedCount = 0
            for sample in sampleRows {
                guard let dbSource = dbSourceBySample[sample.name],
                      sourceFileMatches(dbSource, sample.sourceFile) else {
                    continue
                }
                var updated = sample.metadata
                updated.removeValue(forKey: fieldName)
                try database.updateSampleMetadata(name: sample.name, metadata: updated)
                updatedCount += 1
            }
            return updatedCount
        }
    }

    private func performMutation(
        kind: MutationKind,
        bundleURL rawBundleURL: URL,
        targets rawTargets: [VariantSampleMetadataImportTarget],
        mutate: (VariantDatabase, VariantSampleMetadataImportTarget) throws -> Int
    ) throws -> VariantSampleMetadataMutationResult {
        let bundleURL = rawBundleURL.standardizedFileURL
        let targets = uniqueTargets(rawTargets)
        guard !targets.isEmpty else {
            return VariantSampleMetadataMutationResult(updatedCountsByDatabase: [:], provenanceURL: nil)
        }

        // The record of how the bundle was made, read before the edit writes anything. The edit joins it as its last step
        // (VARIANT-EDIT-REPLACES-BUNDLE-RECORD), and a bundle with no record gets the edit's own. One that cannot be read is
        // kept beside it, and the result says so (RECORD-UNREADABLE-AT-EDIT).
        let (standing, kept, provenanceWarning) = try ProvenanceWriter.readStandingRecord(inBundle: bundleURL)
        // It moves before the publication snapshots the bundle's root, whose rollback witness covers the record. An edit that
        // ends with no new record (it failed or was cancelled) moves the kept record back to its own name.
        defer {
            let recordURL = bundleURL.appendingPathComponent(ProvenanceWriter.provenanceFilename)
            if let kept, !fileManager.fileExists(atPath: recordURL.path) { _ = try? PortableRename.exclusive(kept, to: recordURL) }
        }
        let runClock = ProvenanceRunClock()
        // Route through the same recovery path as variant deletion
        // (`VariantMutationPublication`) instead of a bespoke backup/restore
        // that used `try?` to swallow restore failures and deleted its only
        // backup copy via `defer` regardless of whether restore succeeded.
        // On an unrecoverable failure this throws `ScientificPublicationRecoveryRequired`,
        // which keeps the backup/snapshot and surfaces both the original and
        // the restoration error rather than silently discarding one.
        let publication = try VariantMutationPublication(
            databaseURLs: targets.map(\.databaseURL),
            bundleURL: bundleURL,
            fileManager: fileManager
        )
        do {
            let databaseInputs = try targets.map { try publication.inputDescriptor(for: $0.databaseURL) }
            let contextInputs = try contextInputDescriptors(bundleURL: bundleURL)
            var updatedCounts: [String: Int] = [:]
            for target in targets {
                let database = publication.database(at: target.databaseURL)
                let count = try mutate(database, target)
                if count > 0 {
                    updatedCounts[target.databaseURL.path] = count
                }
            }

            guard !updatedCounts.isEmpty else {
                publication.commit(retainConsumedInputs: false)
                // No record is written, so a kept record goes back to its name and the bundle is as it was.
                if let kept { _ = try? PortableRename.exclusive(kept, to: bundleURL.appendingPathComponent(ProvenanceWriter.provenanceFilename)) }
                return VariantSampleMetadataMutationResult(updatedCountsByDatabase: [:], provenanceURL: nil)
            }

            try publication.checkpoint()
            let updatedTargets = targets.filter { updatedCounts[$0.databaseURL.path] != nil }
            let databaseOutputs = try updatedTargets.map {
                try ProvenanceFileDescriptor.file(url: $0.databaseURL, format: .unknown, role: .output)
            }
            let completedAt = runClock.now
            let envelope = try provenanceEnvelope(
                kind: kind,
                bundleURL: bundleURL,
                targets: updatedTargets,
                contextInputs: contextInputs,
                databaseInputs: databaseInputs.filter { input in
                    updatedCounts[input.originPath ?? input.path] != nil
                },
                databaseOutputs: databaseOutputs,
                updatedCounts: updatedCounts,
                startedAt: runClock.startedAt,
                completedAt: completedAt
            )
            // A joined record keeps only the edit's step, so that step carries the edit's options and counts.
            var run = envelope
            if standing != nil, let own = run.steps.indices.last {
                run.steps[own].resolvedOptions = run.options.resolvedDefaults
                    .merging(run.options.defaults) { $1 }.merging(run.options.explicit) { $1 }
            }
            let provenanceURL = try writeProvenance(joiningTheStandingRecord(run, standing: standing), bundleURL, publication)
            publication.commit()
            return VariantSampleMetadataMutationResult(
                updatedCountsByDatabase: updatedCounts,
                provenanceURL: provenanceURL,
                provenanceWarning: provenanceWarning
            )
        } catch {
            try publication.rollback(after: error)
        }
    }

    private func provenanceEnvelope(
        kind: MutationKind,
        bundleURL: URL,
        targets: [VariantSampleMetadataImportTarget],
        contextInputs: [ProvenanceFileDescriptor],
        databaseInputs: [ProvenanceFileDescriptor],
        databaseOutputs: [ProvenanceFileDescriptor],
        updatedCounts: [String: Int],
        startedAt: Date,
        completedAt: Date
    ) throws -> ProvenanceEnvelope {
        let argv = kind.argv(bundleURL: bundleURL)
        let targetOptions = Dictionary(
            uniqueKeysWithValues: targets.map {
                ($0.databaseURL.path, ParameterValue.string($0.trackName ?? $0.databaseURL.lastPathComponent))
            }
        )
        let updatedOptions = Dictionary(
            uniqueKeysWithValues: updatedCounts.map { path, count in
                (path, ParameterValue.integer(count))
            }
        )
        let step = ProvenanceStep(
            toolName: LungfishAppIdentity.recordedToolName,
            toolVersion: WorkflowRun.currentAppVersion,
            argv: argv,
            durableReplayArgv: argv,
            reproducibleCommand: argv.map(shellEscape).joined(separator: " "),
            inputs: contextInputs + databaseInputs,
            outputs: databaseOutputs,
            exitStatus: 0,
            wallTimeSeconds: completedAt.timeIntervalSince(startedAt),
            startedAt: startedAt,
            completedAt: completedAt
        )

        var builder = ProvenanceRunBuilder(
            workflowName: kind.workflowName,
            workflowVersion: WorkflowRun.currentAppVersion,
            toolName: LungfishAppIdentity.recordedToolName,
            toolVersion: WorkflowRun.currentAppVersion,
            toolKind: LungfishAppIdentity.recordedToolKind
        )
        .argv(argv)
        .durableReplayArgv(argv)
        .reproducibleCommand(argv.map(shellEscape).joined(separator: " "))
        .options(
            explicit: kind.explicitOptions(bundleURL: bundleURL).merging([
                "targets": .dictionary(targetOptions)
            ]) { _, rhs in rhs },
            defaults: [
                "rollbackOnFailure": .boolean(true),
                "provenanceRequired": .boolean(true)
            ],
            resolved: [
                "targetCount": .integer(targets.count),
                "totalUpdated": .integer(updatedCounts.values.reduce(0, +)),
                "updatedCounts": .dictionary(updatedOptions)
            ]
        )
        .runtime(ProvenanceRuntimeIdentity())
        .step(step)

        for contextURL in contextURLs(bundleURL: bundleURL) {
            builder = try builder.input(contextURL, format: formatForContextURL(contextURL), role: .input)
        }
        for target in targets {
            builder = try builder.output(target.databaseURL, format: .unknown, role: .output)
        }

        return try builder.complete(exitStatus: 0, startedAt: startedAt, endedAt: completedAt)
    }

    private func sampleMatches(
        database: VariantDatabase,
        sampleName: String,
        sourceFile: String?
    ) throws -> Bool {
        guard database.sampleNames().contains(sampleName) else {
            return false
        }
        guard let sourceFile else {
            return true
        }
        guard let dbSource = database.allSourceFiles()[sampleName] else {
            return false
        }
        return sourceFileMatches(dbSource, sourceFile)
    }

    private func contextInputDescriptors(bundleURL: URL) throws -> [ProvenanceFileDescriptor] {
        try contextURLs(bundleURL: bundleURL).map {
            try ProvenanceFileDescriptor.file(url: $0, format: formatForContextURL($0), role: .input)
        }
    }

    private func contextURLs(bundleURL: URL) -> [URL] {
        let manifestURL = bundleURL.appendingPathComponent(BundleManifest.filename)
        guard fileManager.fileExists(atPath: manifestURL.path) else {
            return []
        }
        return [manifestURL.standardizedFileURL]
    }

    private func formatForContextURL(_ url: URL) -> FileFormat {
        switch url.pathExtension.lowercased() {
        case "json":
            return .json
        default:
            return .unknown
        }
    }

    private func uniqueTargets(_ targets: [VariantSampleMetadataImportTarget]) -> [VariantSampleMetadataImportTarget] {
        var seen = Set<String>()
        var result: [VariantSampleMetadataImportTarget] = []
        for target in targets {
            guard seen.insert(target.databaseURL.path).inserted else { continue }
            result.append(target)
        }
        return result
    }

    private func sourceFileMatches(_ lhs: String, _ rhs: String) -> Bool {
        lhs.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare(rhs.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
    }

    private func shellEscape(_ value: String) -> String {
        guard !value.isEmpty else { return "''" }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "/._-:=,+"))
        if value.unicodeScalars.allSatisfy({ allowed.contains($0) }) {
            return value
        }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

private enum MutationKind {
    case editSample(sampleName: String, sourceFile: String?, metadataKeys: [String])
    case deleteField(fieldName: String, sampleCount: Int)

    var workflowName: String {
        switch self {
        case .editSample:
            return "Variant sample metadata edit"
        case .deleteField:
            return "Variant sample metadata column deletion"
        }
    }

    func argv(bundleURL: URL) -> [String] {
        switch self {
        case .editSample(let sampleName, let sourceFile, _):
            var argv = [
                LungfishAppIdentity.recordedToolName,
                "variant-sample-metadata",
                "edit",
                "--bundle", bundleURL.path,
                "--sample", sampleName
            ]
            if let sourceFile {
                argv.append(contentsOf: ["--source-file", sourceFile])
            }
            return argv
        case .deleteField(let fieldName, _):
            return [
                LungfishAppIdentity.recordedToolName,
                "variant-sample-metadata",
                "delete-field",
                "--bundle", bundleURL.path,
                "--field", fieldName
            ]
        }
    }

    func explicitOptions(bundleURL: URL) -> [String: ParameterValue] {
        switch self {
        case .editSample(let sampleName, let sourceFile, let metadataKeys):
            var options: [String: ParameterValue] = [
                "bundle": .file(bundleURL),
                "sampleName": .string(sampleName),
                "metadataKeys": .array(metadataKeys.map { .string($0) })
            ]
            if let sourceFile {
                options["sourceFile"] = .string(sourceFile)
            }
            return options
        case .deleteField(let fieldName, let sampleCount):
            return [
                "bundle": .file(bundleURL),
                "fieldName": .string(fieldName),
                "candidateSampleCount": .integer(sampleCount)
            ]
        }
    }
}
