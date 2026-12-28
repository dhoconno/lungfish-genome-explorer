// StagedReadExtractionBundle.swift - Publish a completed read extraction without replacing another result
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Darwin
import Foundation
import LungfishCore
import LungfishIO

extension ReadExtractionService {
    /// A CLI can check before launching tools. Publication must still claim the name exclusively.
    package static func availableBundleURL(
        sourceName: String, selectionDescription: String, in outputDirectory: URL
    ) throws -> URL {
        let name = ExtractionBundleNaming.bundleName(source: sourceName, selection: selectionDescription)
        let destination = outputDirectory.appendingPathComponent("\(name).\(FASTQBundle.directoryExtension)")
        var info = stat()
        let status = destination.path.withCString { Darwin.lstat($0, &info) }
        if status == 0 { throw StagedReadExtractionBundle.occupied(destination) }
        guard errno == ENOENT else {
            throw ExtractionError.bundleCreationFailed("Could not check \(destination.lastPathComponent).")
        }
        return destination
    }
}

/// A private sibling holds all writes. No failure handler ever removes or rewrites the public name.
package struct StagedReadExtractionBundle {
    package let directory: URL
    private let destination: URL
    private let identity: FileSystemObjectIdentity
    private var moved: [(source: URL, staged: URL, identity: FileSystemObjectIdentity?)] = []

    private var prepared: [String: FileSystemObjectIdentity]?

    static func occupied(_ destination: URL) -> ExtractionError {
        .bundleCreationFailed("\(destination.lastPathComponent) already exists. Choose a different bundle name or output folder.")
    }

    package init(destination: URL) throws {
        self.destination = destination
        let parent = destination.deletingLastPathComponent()
        directory = parent.appendingPathComponent(".extract-\(UUID().uuidString).staging", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
            )
            identity = try FileSystemObjectIdentity.noFollow(directory)
        } catch {
            throw ExtractionError.bundleCreationFailed("Could not stage the bundle. \(error.localizedDescription)")
        }
    }

    package mutating func movePayloads(_ sources: [URL], fileManager: FileManager = .default) throws {
        for source in sources {
            try Task.checkCancellation()
            let staged = directory.appendingPathComponent(source.lastPathComponent)
            let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else {
                throw ExtractionError.bundleCreationFailed("Expected a regular file at \(source.lastPathComponent).")
            }
            // A second source with the same name must never delete the first one.
            try fileManager.moveItem(at: source, to: staged)
            let owner = try? FileSystemObjectIdentity.noFollow(staged)
            moved.append((source, staged, owner))
            guard owner != nil else { throw CocoaError(.fileReadUnknown) }
        }
    }

    // Detect replacement of a prepared child or a late addition before attempting recursive cleanup.
    private func inventory() throws -> [String: FileSystemObjectIdentity] {
        var entries: [String: FileSystemObjectIdentity] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: directory.path) {
            entries[path] = try FileSystemObjectIdentity.noFollow(directory.appendingPathComponent(path))
        }
        return entries
    }

    package var ownsPublishedDirectory: Bool {
        (try? FileSystemObjectIdentity.noFollow(destination)) == identity
    }

    package mutating func publish() throws {
        guard try FileSystemObjectIdentity.noFollow(directory) == identity else { throw CocoaError(.fileReadUnknown) }
        for entry in moved {
            guard let expected = entry.identity, try FileSystemObjectIdentity.noFollow(entry.staged) == expected else {
                throw CocoaError(.fileReadUnknown)
            }
        }
        prepared = try inventory()
        // The fallback on volumes without native exclusive rename needs cooperating publishers.
        // Keep the lock inode stable across runs. It may have been present before this extraction.
        let lockURL = destination.deletingLastPathComponent().appendingPathComponent(".extract-bundle.lock")
        let lock = try OwnedRunLock.acquire(at: lockURL)
        defer { lock.release() }
        try Task.checkCancellation()
        guard try FileSystemObjectIdentity.noFollow(directory) == identity, try inventory() == prepared else {
            throw CocoaError(.fileReadUnknown)
        }
        do {
            try PortableRename.exclusive(directory, to: destination)
        } catch let failure as POSIXError where failure.code == .EEXIST || failure.code == .ENOTEMPTY {
            throw Self.occupied(destination)
        }
    }

    package func restore(after failure: Error, payloadFirst: Bool = false) throws -> Never {
        // A failed record write can leave metadata in this directory after some or all of the
        // FASTQs went back to private CLI staging. Report both locations for manual recovery.
        var restored: [URL] = []
        do {
            guard try FileSystemObjectIdentity.noFollow(directory) == identity else { throw CocoaError(.fileReadUnknown) }
            if let prepared, try inventory() != prepared { throw CocoaError(.fileReadUnknown) }
            // Treat a read and its metadata as a pair. A new occupant at either
            // path would pair different samples if we restored only the other one.
            if payloadFirst {
                for entry in moved {
                    var info = stat()
                    guard lstat(entry.source.path, &info) != 0, errno == ENOENT,
                          let owner = entry.identity, try FileSystemObjectIdentity.noFollow(entry.staged) == owner else {
                        throw CocoaError(.fileWriteFileExists)
                    }
                }
            }
            for entry in payloadFirst ? moved : Array(moved.reversed()) {
                guard let owner = entry.identity, try FileSystemObjectIdentity.noFollow(entry.staged) == owner else {
                    throw CocoaError(.fileReadUnknown)
                }
                // A new occupant at the original name owns it. Keep the unreturned payload for recovery.
                try PortableRename.exclusive(entry.staged, to: entry.source)
                restored.append(entry.source)
            }
            guard try FileSystemObjectIdentity.noFollow(directory) == identity else { throw CocoaError(.fileReadUnknown) }
            if var remaining = prepared {
                for entry in moved { remaining.removeValue(forKey: entry.staged.lastPathComponent) }
                guard try inventory() == remaining else { throw CocoaError(.fileReadUnknown) }
                try FileManager.default.removeItem(at: directory)
            } else if directory.path.withCString({ Darwin.rmdir($0) }) != 0 {
                // No complete inventory exists. Keep a nonempty stage rather than deleting unknown entries.
                throw CocoaError(.fileWriteUnknown)
            }
        } catch {
            throw ScientificPublicationRecoveryRequired(
                originalError: failure, restorationError: error, recoveryURLs: [directory] + restored
            )
        }
        if failure is CancellationError || failure is ExtractionError { throw failure }
        throw ExtractionError.bundleCreationFailed(failure.localizedDescription)
    }
}

/// Payload descriptors name their public destinations. Writes belong only in directory.
package struct ExtractionBundleRecording: Sendable {
    package let directory: URL
    package let destination: URL
    package let payloads: [FileRecord]
}

package struct ExtractionBundleOwnershipChanged: LocalizedError {
    let name: String
    package var errorDescription: String? {
        "The published bundle \(name) changed or could not be verified. Check the output folder before retrying."
    }
}

extension ReadExtractionService {
    /// Let the CLI finish its command record before the one exclusive rename.
    package func createRecordedBundle(
        from result: ExtractionResult, sourceName: String, selectionDescription: String,
        metadata: ExtractionMetadata, in outputDirectory: URL, runClock: ProvenanceRunClock,
        record: @Sendable (ExtractionBundleRecording) async throws -> Void
    ) async throws -> URL {
        var prepared = try prepareExtraction(
            from: result, sourceName: sourceName, selectionDescription: selectionDescription,
            metadata: metadata, in: outputDirectory, runClock: runClock
        )
        do {
            try await record(prepared.record)
            try prepared.stage.publish()
        } catch {
            try prepared.stage.restore(after: error)
        }

        // The destination may already have changed. Never roll back or write through this name.
        let destination = prepared.record.destination
        guard prepared.stage.ownsPublishedDirectory else {
            throw ExtractionBundleOwnershipChanged(name: destination.lastPathComponent)
        }
        return destination
    }
}
