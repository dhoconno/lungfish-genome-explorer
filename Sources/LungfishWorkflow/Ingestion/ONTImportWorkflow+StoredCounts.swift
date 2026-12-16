// ONTImportWorkflow+StoredCounts.swift - The manifest of an ONT import counts the reads Trim Galore stored
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

extension ONTImportWorkflow {

    /// The import's result with each barcode's reads and bases counted from what its bundle stores now.
    ///
    /// The importer counts the reads it reads from the run folder. Trim Galore, which a user may name as the storage
    /// tool, trims reads and removes short ones, so after it ran each bundle's statistics are measured again and the
    /// manifest takes them (lane F-TGCLUMP). The manifest's input count stays the run folder's, so it still says how
    /// many reads the import read. The manifest is written again in `outputDirectory`, where the importer wrote it.
    static func countingStoredReads(of result: ONTImportResult, in outputDirectory: URL) throws -> ONTImportResult {
        let old = result.manifest
        let barcodes = zip(old.barcodes, result.bundleURLs).map { barcode, bundleURL in
            guard let stored = FASTQMetadataStore.load(for: bundleURL)?.computedStatistics else { return barcode }
            return BarcodeResult(
                barcodeID: barcode.barcodeID,
                sampleName: barcode.sampleName,
                forwardSequence: barcode.forwardSequence,
                reverseSequence: barcode.reverseSequence,
                readCount: stored.readCount,
                baseCount: stored.baseCount,
                meanQuality: barcode.meanQuality,
                meanReadLength: barcode.meanReadLength,
                bundleRelativePath: barcode.bundleRelativePath
            )
        }
        let manifest = DemultiplexManifest(
            version: old.version,
            runID: old.runID,
            demultiplexedAt: old.demultiplexedAt,
            barcodeKit: old.barcodeKit,
            parameters: old.parameters,
            barcodes: barcodes,
            unassigned: old.unassigned,
            outputDirectoryRelativePath: old.outputDirectoryRelativePath,
            inputReadCount: old.inputReadCount,
            multiStepProvenance: old.multiStepProvenance,
            mateCalls: old.mateCalls
        )
        try manifest.save(to: outputDirectory)
        return ONTImportResult(
            manifest: manifest,
            bundleURLs: result.bundleURLs,
            flowCellID: result.flowCellID,
            sampleID: result.sampleID,
            basecallModel: result.basecallModel,
            totalReadCount: barcodes.reduce(0) { $0 + $1.readCount },
            wallClockSeconds: result.wallClockSeconds
        )
    }
}
