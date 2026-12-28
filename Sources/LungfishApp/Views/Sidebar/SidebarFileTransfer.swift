// SidebarFileTransfer.swift - Keep a standalone export and its record together during sidebar edits
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Darwin
import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow

/// The original menu and drag handlers still own folders and packages. A loose file can have
/// an adjacent record even when the file's name is free. Never adopt or replace such a record.
struct SidebarFileTransfer: Sendable {
    enum Action: Equatable, Sendable { case rename, move, copy }

    let action: Action
    let source: URL
    let destination: URL
    private let payload: Entry
    private let record: Entry?
    private var fromRecord: URL { ProvenanceRecorder.fileSidecarURL(for: source) }
    private var toRecord: URL { ProvenanceRecorder.fileSidecarURL(for: destination) }
    var hasRecord: Bool { record != nil }

    /// lstat distinguishes an absent entry from a dangling link or a path we cannot inspect.
    fileprivate struct Entry: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
        let mode: mode_t
        let links: nlink_t
        let size: off_t
        let modifiedSeconds: Int
        let modifiedNanoseconds: Int

        var isFolder: Bool { mode & S_IFMT == S_IFDIR }
        var isRegular: Bool { mode & S_IFMT == S_IFREG }

        static func read(_ url: URL) throws -> Self? {
            var value = stat()
            guard lstat(url.path, &value) == 0 else {
                if errno == ENOENT { return nil }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            return Self(device: value.st_dev, inode: value.st_ino, mode: value.st_mode,
                        links: value.st_nlink, size: value.st_size, modifiedSeconds: value.st_mtimespec.tv_sec,
                        modifiedNanoseconds: value.st_mtimespec.tv_nsec)
        }
    }

    init?(_ action: Action, from source: URL, to destination: URL) throws {
        guard let item = try Entry.read(source) else { throw SidebarFileTransferError.changed }
        if item.isFolder { return nil }
        guard item.isRegular, !Self.isCompanion(source), !Self.isCompanion(destination) else {
            throw SidebarFileTransferError.ambiguous
        }
        self.action = action
        self.source = source
        self.destination = destination
        payload = item
        record = try Entry.read(ProvenanceRecorder.fileSidecarURL(for: source))
        try checkVacancy()
        try checkOriginal()
        if let record {
            guard item.links == 1, record.isRegular, record.links == 1,
                  let project = ProjectTempDirectory.findProjectRoot(source.deletingLastPathComponent()),
                  ProjectTempDirectory.findProjectRoot(destination.deletingLastPathComponent()) == project else {
                throw SidebarFileTransferError.ambiguous
            }
        } else {
            // A folder or a typed record can claim a file even with no exact adjacent sidecar.
            guard ProvenanceRecorder.findProvenanceReading(for: source) == nil else {
                throw SidebarFileTransferError.ambiguous
            }
            try checkUnclaimedDestination()
        }
    }

    private static func isCompanion(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        let suffix = url.deletingLastPathComponent().appendingPathComponent(ProvenanceRecorder.provenanceFilename)
        return ProvenancePublicationArtifacts.sidecarArtifacts(for: suffix).contains {
            name.hasSuffix($0.lastPathComponent.lowercased())
        }
    }

    private func checkVacancy() throws {
        for url in [destination] + ProvenancePublicationArtifacts.fileSidecarArtifacts(for: destination) {
            guard try Entry.read(url) == nil else { throw SidebarFileTransferError.occupied }
        }
    }

    private func checkUnclaimedDestination() throws {
        guard ProvenanceRecorder.findProvenanceReading(for: destination) == nil else {
            throw SidebarFileTransferError.occupied
        }
    }

    private func checkOriginal() throws {
        guard try Entry.read(source) == payload, try Entry.read(fromRecord) == record else {
            throw SidebarFileTransferError.changed
        }
        if hasRecord {
            let environment = ProcessInfo.processInfo.environment
            guard environment[ProvenanceSigningConfiguration.signingKeyEnvironmentKey] == nil,
                  environment[ProvenanceSigningConfiguration.signingKeyFileEnvironmentKey] == nil else {
                throw SidebarFileTransferError.signed
            }
        }
        for url in ProvenancePublicationArtifacts.fileSidecarArtifacts(for: source) where url != fromRecord {
            guard try Entry.read(url) == nil else { throw SidebarFileTransferError.signed }
        }
    }

    /// The sidebar calls this on a worker. Validate a single canonical output, including every
    /// step that claims it. Reuse the workflow rewriter so argv keeps its history and replay follows the output.
    func prepare() throws -> Prepared {
        guard hasRecord else { throw SidebarFileTransferError.ambiguous }
        try checkOriginal()
        try checkVacancy()
        try checkUnclaimedDestination()
        let original = try Data(contentsOf: fromRecord)
        guard let envelope = try? ProvenanceEnvelopeReader.decodeCanonical(original, sidecarURL: fromRecord),
              envelope.schemaVersion == ProvenanceEnvelope.currentSchemaVersion, envelope.legacyRun == nil,
              envelope.output != nil, envelope.outputs.count == 1,
              let selected = ProvenanceRecorder.findProvenanceReading(for: source),
              selected.reading.shape == .envelope, selected.reading.envelope.id == envelope.id else {
            throw SidebarFileTransferError.ambiguous
        }
        guard envelope.signatures.isEmpty, envelope.priorSignatures.isEmpty else {
            throw SidebarFileTransferError.signed
        }
        let digest = try ProvenanceFileHasher.sha256(of: source)
        try validate(envelope, at: source, digest: digest)
        let updated = try GUIImportedProvenanceRehydrator.rewriteOutputDescriptors(
            in: envelope, pathMap: [source.standardizedFileURL.path: destination.standardizedFileURL.path]
        )
        let folder = destination.deletingLastPathComponent()
            .appendingPathComponent(".sidebar-transfer-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        do {
            let stagedRecord = folder.appendingPathComponent(toRecord.lastPathComponent)
            try ProvenanceWriter().writeNew(updated, toSidecar: stagedRecord)
            let rewritten = try Data(contentsOf: stagedRecord)
            let saved = try ProvenanceEnvelopeReader.decodeCanonical(rewritten, sidecarURL: toRecord)
            guard saved.signatures.isEmpty else { throw SidebarFileTransferError.signed }
            try validate(saved, at: destination, digest: digest)
            guard saved.id == envelope.id, saved.options.explicit["selections"] == envelope.options.explicit["selections"],
                  saved.durableReplayArgv == updated.durableReplayArgv else {
                throw SidebarFileTransferError.ambiguous
            }
            let ready: URL
            if action == .copy {
                ready = folder.appendingPathComponent("payload")
                try FileManager.default.copyItem(at: source, to: ready)
                guard try ProvenanceFileHasher.sha256(of: ready) == digest else { throw SidebarFileTransferError.changed }
            } else {
                ready = source
            }
            try checkOriginal()
            guard let readyEntry = try Entry.read(ready), readyEntry.isRegular else {
                throw SidebarFileTransferError.changed
            }
            return Prepared(transfer: self, directory: folder, stagedRecord: stagedRecord,
                            original: original, rewritten: rewritten, ready: ready, readyEntry: readyEntry)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    private func validate(_ envelope: ProvenanceEnvelope, at url: URL, digest: String) throws {
        guard let primary = envelope.output, !envelope.outputs.isEmpty else { throw SidebarFileTransferError.ambiguous }
        let descriptors = [primary] + envelope.outputs + envelope.files.filter { $0.role == .output } +
            envelope.steps.flatMap(\.outputs)
        guard descriptors.allSatisfy({
            $0.path == url.standardizedFileURL.path && $0.checksumSHA256 == digest && $0.fileSize == UInt64(payload.size)
        }) else { throw SidebarFileTransferError.changed }
    }

    struct Prepared: Sendable {
        let transfer: SidebarFileTransfer
        let directory: URL
        let stagedRecord: URL
        let original: Data
        let rewritten: Data
        let ready: URL
        fileprivate let readyEntry: Entry
        private var heldRecord: URL { directory.appendingPathComponent("original") }

        /// A recovery copy must outlive an unsuccessful rollback.
        func discard() {
            do {
                guard try Entry.read(heldRecord) == nil else { return }
                try FileManager.default.removeItem(at: directory)
            } catch { return }
        }

        /// Serialize the short commit with the sidebar's other mutations. Never use a move of
        /// the sole payload as transaction staging, because rolling that transaction back would delete it.
        func publish() throws {
            let item = transfer
            try item.checkOriginal()
            try item.checkVacancy()
            try item.checkUnclaimedDestination()
            guard try Data(contentsOf: item.fromRecord) == original, try Data(contentsOf: stagedRecord) == rewritten,
                  try Entry.read(ready) == readyEntry else { throw SidebarFileTransferError.changed }
            let transaction = try ScientificFilePublicationTransaction(protectedURLs: [item.toRecord],
                                                                       fileDestinations: [item.toRecord])
            var published = false
            var detached = false
            do {
                try transaction.publish(stagedURL: stagedRecord, to: item.toRecord, replacingExisting: false)
                published = true
                if item.action != .copy {
                    _ = try PortableRename.exclusive(item.fromRecord, to: heldRecord)
                    detached = true
                    guard try Entry.read(heldRecord) == item.record, try Data(contentsOf: heldRecord) == original else {
                        throw SidebarFileTransferError.changed
                    }
                    // A second folder record must not silently take over the vacated name.
                    guard ProvenanceRecorder.findProvenanceReading(for: item.source) == nil else {
                        throw SidebarFileTransferError.ambiguous
                    }
                }
                try transaction.validateCurrentOwnership()
                for url in ProvenancePublicationArtifacts.fileSidecarArtifacts(for: item.destination) where url != item.toRecord {
                    guard try Entry.read(url) == nil else { throw SidebarFileTransferError.occupied }
                }
                if detached {
                    for url in ProvenancePublicationArtifacts.fileSidecarArtifacts(for: item.source) {
                        guard try Entry.read(url) == nil else { throw SidebarFileTransferError.changed }
                    }
                } else {
                    try item.checkOriginal()
                }
                guard try Entry.read(ready) == readyEntry, try Entry.read(item.source) == item.payload else {
                    throw SidebarFileTransferError.changed
                }
                // The payload is the last exclusive rename. No throwing operation follows it.
                _ = try PortableRename.exclusive(ready, to: item.destination)
                transaction.commit()
                if detached { try? FileManager.default.removeItem(at: heldRecord) }
            } catch {
                var failure = error
                if detached {
                    do { _ = try PortableRename.exclusive(heldRecord, to: item.fromRecord) }
                    catch { failure = SidebarFileTransferError.recovery(directory) }
                }
                if published {
                    do { try transaction.rollback(after: failure) }
                    catch let recovery as ScientificPublicationRecoveryRequired {
                        throw SidebarFileTransferError.recovery(recovery.recoveryURLs.first ?? directory)
                    }
                }
                transaction.commit()
                throw failure
            }
        }
    }
}
