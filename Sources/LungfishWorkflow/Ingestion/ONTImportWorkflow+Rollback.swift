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

        /// What a look at a path found: an entry with its identity, nothing, or an entry LGE could not read, such as
        /// one in a folder that denies traversal (fix round 4, Codex RECHECK3 S2).
        enum Inspection: Equatable {
            case present(FileIdentity)
            case absent
            case unreadable
        }

        init(device: Int, fileNumber: Int) {
            self.device = device
            self.fileNumber = fileNumber
        }

        init?(of url: URL) {
            guard case .present(let identity) = Self.inspect(url) else { return nil }
            self = identity
        }

        /// Looks at `url` without following a final link. Only a missing entry, or a missing folder on the way to it,
        /// reads as absent.
        static func inspect(_ url: URL) -> Inspection {
            do {
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                guard let device = attributes[.systemNumber] as? Int,
                      let fileNumber = attributes[.systemFileNumber] as? Int else { return .unreadable }
                return .present(FileIdentity(device: device, fileNumber: fileNumber))
            } catch {
                let underlying = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError
                let missing = (error as? CocoaError)?.code == .fileReadNoSuchFile
                    || (underlying?.domain == NSPOSIXErrorDomain && [ENOENT, ENOTDIR].contains(Int32(underlying?.code ?? 0)))
                return missing ? .absent : .unreadable
            }
        }
    }

    /// What this import put into its output folder: each output it moved there, with the identity it had before the
    /// move exposed it (nil when the moved output no longer had it), and the identity of the output folder when this
    /// import made it (fix round 3, Codex RECHECK2 A and F).
    struct Publication {
        var moved: [(url: URL, identity: FileIdentity?)] = []
        var createdOutputDirectory: FileIdentity?

        /// Throws when `url`, an output this import moved, no longer holds what it moved, so the final records are
        /// never written into a bundle another import or a Replace put there (fix round 3, Codex RECHECK2 A).
        func requireOwned(_ url: URL) throws {
            let key = ONTImportWorkflow.outputPathKey(url)
            guard let entry = moved.first(where: { ONTImportWorkflow.outputPathKey($0.url) == key }) else { return }
            guard let identity = entry.identity, FileIdentity(of: url) == identity else {
                throw ImportError.outputReplaced(url.path)
            }
        }

        /// After a record write to `url` failed: the record there is this import's only while it still has the identity
        /// this import moved in. Anything else, another writer's record the writer restored or a new one it left, is
        /// unconfirmed, so the rollback keeps it and names it and never removes it. Round 3 took whatever the name held
        /// as this import's (fix round 4, Codex RECHECK3 S1).
        mutating func distrustIfChanged(_ url: URL) {
            let key = ONTImportWorkflow.outputPathKey(url)
            guard let index = moved.firstIndex(where: { ONTImportWorkflow.outputPathKey($0.url) == key }),
                  let identity = moved[index].identity else { return }
            if FileIdentity.inspect(url) != .present(identity) { moved[index].identity = nil }
        }
    }

    /// What a rollback could not undo, by whose it is (fix round 3, Codex RECHECK2 B).
    struct RollbackLeftovers: Equatable {
        /// This import's outputs it could not remove, which are safe to remove.
        var owned: [String] = []
        /// Outputs this import could not confirm are its own, kept where they are.
        var unconfirmed: [String] = []
        /// Another import's outputs set aside and not put back: where each is kept, and where it belongs.
        var setAside: [String: String] = [:]

        var isEmpty: Bool { owned.isEmpty && unconfirmed.isEmpty && setAside.isEmpty }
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
            publication.createdOutputDirectory = FileIdentity(of: plan.outputDirectory)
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
            // The identity is read while only this import can see the output, since a rename within a volume keeps
            // it (EXTERNAL-VOLUMES.md, ExFAT included for written files), and checked once the output is exposed.
            let identity = FileIdentity(of: stagedURL)
            do {
                _ = try PortableRename.exclusive(stagedURL, to: finalURL)
            } catch let error as POSIXError where error.code == .EEXIST {
                throw ImportError.outputAlreadyExists([finalURL.path])
            }
            try probes.afterMove?(finalURL)
            let exposed = FileIdentity(of: finalURL)
            publication.moved.append((finalURL, identity != nil && exposed == identity ? identity : nil))
        }
        try? fm.removeItem(at: plan.stagingOutputDirectory)
    }

    /// Rolls back and gives the error the import throws: `error` itself when everything this import owns is gone, and
    /// otherwise ``ImportError/rollbackIncomplete(original:paths:unconfirmed:setAside:)``, which names what is left by
    /// whose it is (fix round 2, Codex S1, and fix round 3, Codex RECHECK2 B).
    func rolledBack(
        _ plan: RollbackPlan, publication: Publication = Publication(), after error: Error,
        probes: PublicationProbes = PublicationProbes()
    ) -> Error {
        let left = rollback(plan, publication: publication, probes: probes)
        guard !left.isEmpty else { return error }
        let original = error is CancellationError ? "The import was cancelled." : error.localizedDescription
        return ImportError.rollbackIncomplete(
            original: original, paths: left.owned.sorted(), unconfirmed: left.unconfirmed.sorted(), setAside: left.setAside
        )
    }

    /// Removes what this import owns: each output it moved into the output folder that still has the identity it had
    /// before the move exposed it, its staging folder, and the output folder while it is the empty folder this import
    /// made. Returns what it could not remove or put back, by whose it is.
    ///
    /// Fix round 1 of lane F-TGCLUMP (Codex S1) removed only what this import moved, where the rollback once removed
    /// every planned output absent at preflight, another import's included. Fix round 2 (Codex recheck S1) checks the
    /// identity, since a Replace or another import can put a new bundle under a published name, reports a removal that
    /// fails, and keeps an output folder another import made after this import began. Fix round 3 (Codex RECHECK2)
    /// takes each identity before the output is exposed, sorts what is left by whose it is, and keeps an output folder
    /// that is no longer the one this import made.
    func rollback(
        _ plan: RollbackPlan, publication: Publication = Publication(), probes: PublicationProbes = PublicationProbes()
    ) -> RollbackLeftovers {
        let fm = FileManager.default
        var left = RollbackLeftovers()
        if !publication.moved.isEmpty {
            // Each output is moved aside into the staging folder before its identity is read there.
            try? fm.createDirectory(at: plan.stagingOutputDirectory, withIntermediateDirectories: true)
        }
        for (url, identity) in publication.moved.reversed() {
            switch removeIfOwned(url, identity: identity, asideIn: plan.stagingOutputDirectory, probes: probes) {
            case .done: break
            case .owned(let path): left.owned.append(path)
            case .unconfirmed(let path): left.unconfirmed.append(path)
            case .setAside(let kept, let home): left.setAside[kept] = home
            }
        }
        // A staging folder that holds another import's output, which could not be put back, stays.
        if left.setAside.isEmpty, fm.fileExists(atPath: plan.stagingOutputDirectory.path) {
            do { try fm.removeItem(at: plan.stagingOutputDirectory) } catch { left.owned.append(plan.stagingOutputDirectory.path) }
        }
        if let made = publication.createdOutputDirectory, FileIdentity(of: plan.outputDirectory) == made {
            // rmdir removes the folder only while it is empty, so a folder another import has published into stays.
            _ = plan.outputDirectory.withUnsafeFileSystemRepresentation { path in path.map { rmdir($0) } }
        }
        return left
    }

    /// What became of one output in a rollback.
    private enum Undo {
        case done
        case owned(String)
        case unconfirmed(String)
        case setAside(kept: String, home: String)
    }

    /// Moves `url` aside with one exclusive rename, removes it there when it has `identity`, and otherwise moves it
    /// back, so the name holds another import's output again. An output whose identity is unknown stays untouched.
    private func removeIfOwned(
        _ url: URL, identity: FileIdentity?, asideIn folder: URL, probes: PublicationProbes
    ) -> Undo {
        let fm = FileManager.default
        guard let identity else { return FileIdentity.inspect(url) == .absent ? .done : .unconfirmed(url.path) }
        let aside = folder.appendingPathComponent("rollback-\(UUID().uuidString)-\(url.lastPathComponent)")
        do {
            _ = try PortableRename.exclusive(url, to: aside)
        } catch {
            // What cannot be moved is this import's when it still has its identity, another's when it has another, and
            // unconfirmed when LGE cannot even look at it (fix round 4, Codex RECHECK3 S2).
            switch FileIdentity.inspect(url) {
            case .absent: return .done
            case .present(let found): return found == identity ? .owned(url.path) : .done
            case .unreadable: return .unconfirmed(url.path)
            }
        }
        try? probes.afterSetAside?(url)
        guard FileIdentity(of: aside) == identity else {
            do {
                _ = try PortableRename.exclusive(aside, to: url)
                return .done
            } catch {
                return .setAside(kept: aside.path, home: url.path)
            }
        }
        do {
            try fm.removeItem(at: aside)
            return .done
        } catch {
            return .owned(aside.path)
        }
    }

    static func outputPathKey(_ url: URL) -> String {
        url.standardizedFileURL.path
    }
}
