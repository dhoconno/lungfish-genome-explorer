// ExtractReadsCommand+BundleStaging.swift - Keep a bundle's intermediate FASTQs out of shared output paths
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
import LungfishWorkflow

struct ReadIDBundleStaging: Sendable {
    let directory: URL
    private let identity: FileSystemObjectIdentity

    init?(for command: ExtractReadsSubcommand, directory parent: URL, base: String) throws {
        guard command.indexFile == nil, command.createBundle || command.bundleName != nil else { return nil }

        // Every strategy below wraps its result at this same destination. Refuse an occupied
        // bundle before producing any loose FASTQ. The service rechecks at publication.
        do {
            _ = try ReadExtractionService.availableBundleURL(
                sourceName: command.bundleName ?? base, selectionDescription: "extract", in: parent
            )
        } catch LungfishWorkflow.ExtractionError.bundleCreationFailed(let reason) {
            throw ExtractReadsRefusal(reason)
        }

        guard command.byId, command.bamFile == nil else { return nil }

        // The service moves the finished FASTQs into the bundle, retaining their basenames.
        // A loose file beside that bundle can already have exactly the same basename.
        directory = parent.appendingPathComponent(".extract-bundle-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        identity = try FileSystemObjectIdentity.noFollow(directory)
    }

    func checkPayloads(_ result: ReadExtractionResult) throws {
        let parent = directory.standardizedFileURL.path
        guard try FileSystemObjectIdentity.noFollow(directory) == identity,
              result.fastqURLs.allSatisfy({ $0.deletingLastPathComponent().standardizedFileURL.path == parent }) else {
            throw ExtractReadsRefusal("The extraction folder changed. Choose a new output folder and try again.")
        }
    }

    /// Restoring a moved FASTQ can fail if someone else now owns its original path.
    /// Disarm deferred cleanup of that directory and preserve the service's recovery error.
    static func publish(
        retainingOnRecovery staging: inout Self?, _ operation: () async throws -> URL
    ) async throws -> URL {
        do {
            return try await operation()
        } catch let recovery as ScientificPublicationRecoveryRequired {
            staging = nil
            throw recovery
        }
    }

    func discard() {
        guard (try? FileSystemObjectIdentity.noFollow(directory)) == identity else { return }
        try? FileManager.default.removeItem(at: directory)
    }
}
