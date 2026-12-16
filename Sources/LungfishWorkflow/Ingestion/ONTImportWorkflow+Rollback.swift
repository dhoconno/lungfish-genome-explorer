// ONTImportWorkflow+Rollback.swift - An ONT import publishes its staged outputs and rolls back only what it moved
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

extension ONTImportWorkflow {

    /// What an import plans to write into its output folder, and what that folder held when the import began.
    struct RollbackPlan {
        let outputDirectory: URL
        let stagingOutputDirectory: URL
        let outputDirectoryExisted: Bool
        let bundleURLs: [URL]
        let metadataURLs: [URL]
        let preexistingOutputPaths: Set<String>
        let manifestURL: URL
        let provenanceURL: URL
    }

    func makeRollbackPlan(outputDirectory: URL, plannedBundleURLs: [URL]) -> RollbackPlan {
        let fm = FileManager.default
        let manifestURL = outputDirectory.appendingPathComponent(DemultiplexManifest.filename)
        let provenanceURL = outputDirectory.appendingPathComponent(ProvenanceWriter.provenanceFilename)
        let metadataURLs = plannedBundleURLs.map(FASTQMetadataStore.metadataURL(for:))
        var preexistingOutputPaths = Set<String>()
        for url in plannedBundleURLs + metadataURLs + [manifestURL, provenanceURL]
            where fm.fileExists(atPath: url.path) {
            preexistingOutputPaths.insert(Self.outputPathKey(url))
        }
        return RollbackPlan(
            outputDirectory: outputDirectory,
            stagingOutputDirectory: outputDirectory.deletingLastPathComponent().appendingPathComponent(
                ".\(outputDirectory.lastPathComponent).ont-import-staging-\(UUID().uuidString)", isDirectory: true
            ),
            outputDirectoryExisted: fm.fileExists(atPath: outputDirectory.path),
            bundleURLs: plannedBundleURLs,
            metadataURLs: metadataURLs,
            preexistingOutputPaths: preexistingOutputPaths,
            manifestURL: manifestURL,
            provenanceURL: provenanceURL
        )
    }

    func preflightOutputs(_ plan: RollbackPlan) throws {
        let conflicts = (plan.bundleURLs + plan.metadataURLs + [plan.manifestURL, plan.provenanceURL])
            .filter { plan.preexistingOutputPaths.contains(Self.outputPathKey($0)) }
            .map { $0.path }
            .sorted()
        guard conflicts.isEmpty else {
            throw ImportError.outputAlreadyExists(conflicts)
        }
    }

    /// Moves each staged output into the output folder and adds it to `published` once it is there, so a rollback
    /// knows what this import moved. An output another import put there first stops the publish.
    func publishStagedOutputs(_ plan: RollbackPlan, published: inout [URL]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: plan.outputDirectory, withIntermediateDirectories: true)
        let stagedArtifacts = try fm.contentsOfDirectory(
            at: plan.stagingOutputDirectory,
            includingPropertiesForKeys: nil,
            options: []
        )
        for stagedURL in stagedArtifacts {
            let finalURL = plan.outputDirectory.appendingPathComponent(stagedURL.lastPathComponent)
            if fm.fileExists(atPath: finalURL.path) {
                throw ImportError.outputAlreadyExists([finalURL.path])
            }
            try fm.moveItem(at: stagedURL, to: finalURL)
            published.append(finalURL)
        }
        try? fm.removeItem(at: plan.stagingOutputDirectory)
    }

    /// Removes what this import made: its staging folder, the outputs it moved into the output folder (`published`),
    /// and the output folder when this import made it and it is empty.
    ///
    /// Fix round 1 of lane F-TGCLUMP (Codex S1). Two imports of one run folder into one project, which the window
    /// starts when a folder is dropped twice, both pass their preflight before either publishes. The rollback once
    /// removed every planned output that was absent at preflight, so the late import's failure, or its refusal of the
    /// taken destination, removed the bundles, manifest and record the first import had published.
    func rollback(_ plan: RollbackPlan, published: [URL] = []) {
        let fm = FileManager.default
        for url in published {
            try? fm.removeItem(at: url)
        }
        try? fm.removeItem(at: plan.stagingOutputDirectory)
        // rmdir removes a folder only while it is empty, so one another import is publishing into stays.
        if !plan.outputDirectoryExisted {
            _ = plan.outputDirectory.withUnsafeFileSystemRepresentation { path in path.map { rmdir($0) } }
        }
    }

    static func outputPathKey(_ url: URL) -> String {
        url.standardizedFileURL.path
    }
}
