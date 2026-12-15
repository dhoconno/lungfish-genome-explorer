// FASTQChildBundleWriter.swift - The manifest of a child bundle that holds its own reads
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

/// Writes the manifest of a child bundle that holds its own reads.
public enum FASTQChildBundleWriter {
    /// Saves the `.full` manifest of `outputFASTQ` in `storageBundleURL`, named for `manifestBundleURL`. The child is its
    /// own root, and its checksum names the one reads file.
    public static func writeFullChildManifest(
        for outputFASTQ: URL,
        in storageBundleURL: URL,
        manifestBundleURL: URL,
        parentRelativePath: String,
        lineage: [FASTQDerivativeOperation],
        operation: FASTQDerivativeOperation,
        stats: FASTQDatasetStatistics,
        pairingMode: IngestionMetadata.PairingMode?,
        qualityScoresArePlaceholders: Bool
    ) throws {
        let checksum = try PayloadChecksum.sha256Hex(fileAt: outputFASTQ)
        let manifest = FASTQDerivedBundleManifest(
            name: manifestBundleURL.deletingPathExtension().lastPathComponent,
            parentBundleRelativePath: parentRelativePath,
            rootBundleRelativePath: ".",
            rootFASTQFilename: outputFASTQ.lastPathComponent,
            payload: .full(fastqFilename: outputFASTQ.lastPathComponent),
            lineage: lineage,
            operation: operation,
            cachedStatistics: stats,
            pairingMode: pairingMode,
            sequenceFormat: .fastq,
            payloadChecksums: PayloadChecksum(checksums: [
                outputFASTQ.lastPathComponent: checksum,
            ]),
            materializationState: .materialized(checksum: checksum),
            qualityScoresArePlaceholders: qualityScoresArePlaceholders ? true : nil
        )
        try FASTQBundle.saveDerivedManifest(manifest, in: storageBundleURL)
    }
}
