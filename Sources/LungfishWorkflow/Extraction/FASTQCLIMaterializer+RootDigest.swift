// FASTQCLIMaterializer+RootDigest.swift - A virtual barcode's rebuild checks its root against the digest it recorded
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

extension FASTQCLIMaterializer {

    /// Starts the check of a virtual child's root against the digest demultiplexing recorded (bundle panel L8).
    ///
    /// The sizes are compared at once, so a root of another size is refused before anything is written. The digest of
    /// the root files is then computed beside the rebuild, which reads the same files, and
    /// ``finishRootDigestCheck(_:manifest:rootBundleURL:discarding:)`` compares it. Nil when the manifest records no
    /// digest this build can check: such a child rebuilds as before.
    func startRootDigestCheck(
        manifest: FASTQDerivedBundleManifest,
        rootBundleURL: URL
    ) throws -> Task<FASTQRootDigest, Error>? {
        guard let recorded = manifest.rootDigest, recorded.isCheckable else { return nil }
        let urls = (try? FASTQBundle.rootSequenceURLs(rootFASTQFilename: manifest.rootFASTQFilename, in: rootBundleURL)) ?? []
        guard recorded.sizesMatch(urls) else {
            throw Self.rootChanged(manifest, rootBundleURL: rootBundleURL)
        }
        return Task.detached {
            try FASTQRootDigest.compute(of: urls, in: rootBundleURL, shouldContinue: { !Task.isCancelled })
        }
    }

    /// Waits for the digest started by ``startRootDigestCheck(manifest:rootBundleURL:)`` and, when the root's bytes
    /// differ from the recorded ones, deletes the rebuilt reads at `outputURL` and refuses in words.
    func finishRootDigestCheck(
        _ check: Task<FASTQRootDigest, Error>?,
        manifest: FASTQDerivedBundleManifest,
        rootBundleURL: URL,
        discarding outputURL: URL
    ) async throws {
        guard let check, let recorded = manifest.rootDigest else { return }
        let now: FASTQRootDigest
        do {
            now = try await check.value
        } catch {
            try? FileManager.default.removeItem(at: outputURL)
            throw error
        }
        guard recorded.sameBytes(as: now) else {
            try? FileManager.default.removeItem(at: outputURL)
            throw Self.rootChanged(manifest, rootBundleURL: rootBundleURL)
        }
    }

    private static func rootChanged(_ manifest: FASTQDerivedBundleManifest, rootBundleURL: URL) -> FASTQCLIMaterializerError {
        .rootChanged(child: manifest.name, root: rootBundleURL.deletingPathExtension().lastPathComponent)
    }
}
