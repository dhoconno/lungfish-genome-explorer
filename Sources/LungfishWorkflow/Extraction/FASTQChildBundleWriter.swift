// FASTQChildBundleWriter.swift - The manifest of a child bundle that holds its own reads
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

/// Writes the manifest of a child bundle that holds its own reads. The importer of the dialog's results and the amplicon
/// downsample writer both build their manifests here, so every full child follows one rule for its root and checksums.
public enum FASTQChildBundleWriter {
    /// The manifest of a child whose `payload` names its own reads files. The child is its own root (`"."`) with its first
    /// member, the one root rule of ``FASTQDerivedPayloadRoot/fullChildRoot(of:)``. `payloadChecksums` holds the SHA-256
    /// of each member that `checksums` names, and the materialization state names the root member's.
    public static func fullChildManifest(
        name: String,
        parentRelativePath: String,
        payload: FASTQDerivativePayload,
        checksums: [String: String],
        lineage: [FASTQDerivativeOperation],
        operation: FASTQDerivativeOperation,
        stats: FASTQDatasetStatistics,
        pairingMode: IngestionMetadata.PairingMode?,
        qualityScoresArePlaceholders: Bool = false
    ) -> FASTQDerivedBundleManifest {
        let root = FASTQDerivedPayloadRoot.fullChildRoot(of: payload)
            ?? (FASTQDerivedPayloadRoot.selfRootPath, checksums.keys.sorted().first ?? "")
        return FASTQDerivedBundleManifest(
            name: name,
            parentBundleRelativePath: parentRelativePath,
            rootBundleRelativePath: root.relativePath,
            rootFASTQFilename: root.rootFASTQFilename,
            payload: payload,
            lineage: lineage,
            operation: operation,
            cachedStatistics: stats,
            pairingMode: pairingMode,
            sequenceFormat: .fastq,
            payloadChecksums: PayloadChecksum(checksums: checksums),
            materializationState: checksums[root.rootFASTQFilename].map { .materialized(checksum: $0) },
            qualityScoresArePlaceholders: qualityScoresArePlaceholders ? true : nil
        )
    }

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
        let manifest = fullChildManifest(
            name: manifestBundleURL.deletingPathExtension().lastPathComponent,
            parentRelativePath: parentRelativePath,
            payload: .full(fastqFilename: outputFASTQ.lastPathComponent),
            checksums: [outputFASTQ.lastPathComponent: checksum],
            lineage: lineage,
            operation: operation,
            stats: stats,
            pairingMode: pairingMode,
            qualityScoresArePlaceholders: qualityScoresArePlaceholders
        )
        try FASTQBundle.saveDerivedManifest(manifest, in: storageBundleURL)
    }
}
