// DemultiplexingPipeline+RootDigest.swift - Each virtual barcode records the digest of the root it was made from
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

extension DemultiplexingPipeline {
    /// Starts the digest of the run's root reads files (``FASTQRootDigest``), the size and SHA-256 of each file in
    /// `FASTQBundle.rootSequenceURLs` order, for the manifest of each virtual barcode (bundle panel L8).
    ///
    /// It reads the root beside the run's own work, the demultiplexing pass or the rebuild passes over the root, so the
    /// files are read while they are in the page cache and the wait at the manifests is short. Nil when the run has no
    /// root or a root file cannot be read: the barcodes then record no digest and rebuild as before. Cancel the task
    /// when the run ends early.
    func startRootDigest(config: DemultiplexConfig) -> Task<FASTQRootDigest?, Never> {
        guard let rootBundleURL = config.rootBundleURL, let rootFASTQFilename = config.rootFASTQFilename else {
            return Task { nil }
        }
        return Task.detached {
            try? FASTQRootDigest.compute(
                rootFASTQFilename: rootFASTQFilename,
                in: rootBundleURL,
                shouldContinue: { !Task.isCancelled }
            )
        }
    }
}
