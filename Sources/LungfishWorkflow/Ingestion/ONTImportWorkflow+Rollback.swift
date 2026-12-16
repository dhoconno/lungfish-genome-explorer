// ONTImportWorkflow+Rollback.swift - An ONT import publishes its staged outputs and rolls back only what it owns
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO

extension ONTImportWorkflow {

    /// What an import plans to write into its output folder, and what that folder held when the import began.
    struct RollbackPlan {
        let outputDirectory: URL
        let stagingOutputDirectory: URL
        let bundleURLs: [URL]
        let metadataURLs: [URL]
        let preexistingOutputPaths: Set<String>
        let manifestURL: URL
        let provenanceURL: URL
    }

    /// The device and file number of a file or folder. A rename within a volume keeps both, so an output that still
    /// has them is the one this import moved, and a bundle a Replace or another import put under the same name is not.
    struct FileIdentity: Equatable {
        let device: Int
        let fileNumber: Int

        init?(of url: URL) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let device = attributes[.systemNumber] as? Int,
                  let fileNumber = attributes[.systemFileNumber] as? Int else { return nil }
            self.device = device
            self.fileNumber = fileNumber
        }
    }

    /// What this import put into its output folder: each output it moved there, with the identity it had there, and
    /// whether this import made the folder.
    struct Publication {
        var moved: [(url: URL, identity: FileIdentity?)] = []
        var createdOutputDirectory = false
    }

    /// Calls at the moments another import can race this one: just after an output moves in, and just after the
    /// rollback sets an output aside. Tests use them to stand in for that other import. Every import passes none.
    struct PublicationProbes {
        var afterMove: ((URL) throws -> Void)?
        var afterSetAside: ((URL) throws -> Void)?

        init(afterMove: ((URL) throws -> Void)? = nil, afterSetAside: ((URL) throws -> Void)? = nil) {
            self.afterMove = afterMove
            self.afterSetAside = afterSetAside
        }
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

    /// Moves each staged output into the output folder with one exclusive rename, so an output another import put
    /// there first stops the publish and is never replaced, and adds it to `publication` with its identity once it is
    /// there. The output folder counts as this import's only when this import made it (fix round 2, Codex S1).
    func publishStagedOutputs(
        _ plan: RollbackPlan, publication: inout Publication, probes: PublicationProbes = PublicationProbes()
    ) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: plan.outputDirectory.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try fm.createDirectory(at: plan.outputDirectory, withIntermediateDirectories: false)
            publication.createdOutputDirectory = true
        } catch let error as CocoaError where error.code == .fileWriteFileExists {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: plan.outputDirectory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                throw error
            }
        }
        let stagedArtifacts = try fm.contentsOfDirectory(
            at: plan.stagingOutputDirectory,
            includingPropertiesForKeys: nil,
            options: []
        )
        for stagedURL in stagedArtifacts {
            let finalURL = plan.outputDirectory.appendingPathComponent(stagedURL.lastPathComponent)
            do {
                _ = try PortableRename.exclusive(stagedURL, to: finalURL)
            } catch let error as POSIXError where error.code == .EEXIST {
                throw ImportError.outputAlreadyExists([finalURL.path])
            }
            try probes.afterMove?(finalURL)
            publication.moved.append((finalURL, FileIdentity(of: finalURL)))
        }
        try? fm.removeItem(at: plan.stagingOutputDirectory)
    }

    /// Rolls back and gives the error the import throws: `error` itself when everything this import owns is gone, and
    /// otherwise ``ImportError/rollbackIncomplete(original:paths:)``, which names what is left (fix round 2, Codex S1).
    func rolledBack(
        _ plan: RollbackPlan, publication: Publication = Publication(), after error: Error,
        probes: PublicationProbes = PublicationProbes()
    ) -> Error {
        let left = rollback(plan, publication: publication, probes: probes)
        guard !left.isEmpty else { return error }
        return ImportError.rollbackIncomplete(original: error.localizedDescription, paths: left.sorted())
    }

    /// Removes what this import owns: each output it moved into the output folder that still has the identity it had
    /// there, its staging folder, and the output folder when this import made it and it is empty. Returns the paths it
    /// could not remove or put back.
    ///
    /// Fix round 1 of lane F-TGCLUMP (Codex S1) removed only what this import moved, where the rollback once removed
    /// every planned output absent at preflight, another import's included. Fix round 2 (Codex recheck S1) checks the
    /// identity, since a Replace or another import can put a new bundle under a published name, reports a removal that
    /// fails, and keeps an output folder another import made after this import began.
    func rollback(
        _ plan: RollbackPlan, publication: Publication = Publication(), probes: PublicationProbes = PublicationProbes()
    ) -> [String] {
        let fm = FileManager.default
        var left: [String] = []
        if !publication.moved.isEmpty {
            // Each output is moved aside into the staging folder before its identity is read there.
            try? fm.createDirectory(at: plan.stagingOutputDirectory, withIntermediateDirectories: true)
        }
        for (url, identity) in publication.moved.reversed() {
            if let path = removeIfOwned(url, identity: identity, asideIn: plan.stagingOutputDirectory, probes: probes) {
                left.append(path)
            }
        }
        // A staging folder that holds another import's output, which could not be put back, stays.
        let holdsAnother = left.contains { $0.hasPrefix(plan.stagingOutputDirectory.path + "/") }
        if !holdsAnother, fm.fileExists(atPath: plan.stagingOutputDirectory.path) {
            do { try fm.removeItem(at: plan.stagingOutputDirectory) } catch { left.append(plan.stagingOutputDirectory.path) }
        }
        if publication.createdOutputDirectory {
            // rmdir removes the folder only while it is empty, so a folder another import has published into stays.
            _ = plan.outputDirectory.withUnsafeFileSystemRepresentation { path in path.map { rmdir($0) } }
        }
        return left
    }

    /// Moves `url` aside with one exclusive rename, removes it there when it has `identity`, and otherwise moves it
    /// back, so the name holds another import's output again. Returns the path of anything left, or nil.
    private func removeIfOwned(
        _ url: URL, identity: FileIdentity?, asideIn folder: URL, probes: PublicationProbes
    ) -> String? {
        let fm = FileManager.default
        let aside = folder.appendingPathComponent("rollback-\(UUID().uuidString)-\(url.lastPathComponent)")
        do {
            _ = try PortableRename.exclusive(url, to: aside)
        } catch {
            // Nothing there means nothing of this import's is left under the name.
            return fm.fileExists(atPath: url.path) ? url.path : nil
        }
        try? probes.afterSetAside?(url)
        guard let identity, FileIdentity(of: aside) == identity else {
            do {
                _ = try PortableRename.exclusive(aside, to: url)
                // An output whose identity this import could not read stays, and the error names it.
                return identity == nil ? url.path : nil
            } catch {
                return aside.path
            }
        }
        do {
            try fm.removeItem(at: aside)
            return nil
        } catch {
            return aside.path
        }
    }

    static func outputPathKey(_ url: URL) -> String {
        url.standardizedFileURL.path
    }
}
