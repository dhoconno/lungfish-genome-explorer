// ONTImportWorkflow+ChunkBinning.swift - Quality binning of the chunks a chunked ONT import stores
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
import os

extension ONTImportWorkflow {
    /// The reads a chunked bundle's preview holds, as the importer writes it.
    static let chunkedPreviewReadCount = 1000

    /// Whether an import's binning reaches the reads it stores. Optimize Storage bins through clumpify, and a chunked
    /// import bins each chunk (lane C2-ONTBIN, owner answer OQ1). A flattened import without Optimize Storage keeps
    /// every score, and so does Trim Galore, which bins nothing (lane F-TGCLUMP).
    static func appliesQualityBinning(storageMode: ONTImportStorageMode, optimization: OptimizationConfig) -> Bool {
        guard optimization.qualityBinning != .none else { return false }
        return optimization.optimizeStorage ? optimization.clumpingTool != .trimGalore : storageMode == .chunked
    }

    /// Bins every chunk of each chunked bundle and rebuilds the bundle's preview from the binned chunks.
    ///
    /// Each pass reads the run's own chunk and writes the bundle's stored copy with `reformat.sh`, so a step's input
    /// is the source file and its output the stored one. The bundles sit in the import's staging folder, which a
    /// failure removes whole. The source manifest takes each chunk's new size.
    static func binChunkedPayloads(
        bundleURLs: [URL],
        config: ONTImportConfig,
        optimization: OptimizationConfig,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> [String: [ProvenanceStep]] {
        guard config.storageMode == .chunked,
              appliesQualityBinning(storageMode: config.storageMode, optimization: optimization) else {
            return [:]
        }
        let pipeline = FASTQIngestionPipeline()
        let fm = FileManager.default
        var stepsByBundle: [String: [ProvenanceStep]] = [:]
        for (bundleIndex, bundleURL) in bundleURLs.enumerated() {
            let manifest = try FASTQSourceFileManifest.load(from: bundleURL)
            let chunkURLs = manifest.resolveFileURLs(relativeTo: bundleURL)
            guard chunkURLs.count == manifest.files.count else {
                throw FASTQIngestionError.qualityBinningFailed("\(bundleURL.lastPathComponent) lists a chunk outside the bundle")
            }
            let barcode = bundleURL.deletingPathExtension().lastPathComponent
            var entries: [FASTQSourceFileManifest.SourceFileEntry] = []
            var steps: [ProvenanceStep] = []
            for (entry, chunkURL) in zip(manifest.files, chunkURLs) {
                try Task.checkCancellation()
                let done = Double(bundleIndex) + Double(entries.count) / Double(max(1, chunkURLs.count))
                progress(done / Double(max(1, bundleURLs.count)), "\(barcode): binning quality scores of \(chunkURL.lastPathComponent)")
                // The copy goes first, so the pass writes a new file and never writes through a link into the run.
                try fm.removeItem(at: chunkURL)
                let step = try await pipeline.binQualities(
                    of: URL(fileURLWithPath: entry.originalPath),
                    into: chunkURL,
                    scheme: optimization.qualityBinning,
                    threads: optimization.threads
                )
                steps.append(ProvenanceStep(stepExecution: step))
                let size = ((try? fm.attributesOfItem(atPath: chunkURL.path))?[.size] as? NSNumber)?.int64Value ?? 0
                entries.append(FASTQSourceFileManifest.SourceFileEntry(
                    filename: entry.filename,
                    originalPath: entry.originalPath,
                    sizeBytes: size,
                    isSymlink: false
                ))
            }
            try FASTQSourceFileManifest(version: manifest.version, files: entries).save(to: bundleURL)
            let previewURL = bundleURL.appendingPathComponent("preview.fastq")
            if fm.fileExists(atPath: previewURL.path) {
                try await ONTDirectoryImporter().generatePreview(
                    fromChunks: chunkURLs,
                    to: previewURL,
                    maxReads: chunkedPreviewReadCount
                )
            }
            stepsByBundle[stableCanonicalURL(bundleURL).path] = steps
        }
        return stepsByBundle
    }
}

/// Keeps an import's progress in order when a step runs after the importer ends: the binning of a chunked import's
/// chunks, or Optimize Storage and the recount after it. The importer takes the first 80 percent of the bar and the
/// later step the rest. The importer's last word, such as "Import complete (5 reads, 0.4s)", is held back and said
/// once by `finish()`, which the workflow calls once the import is published and its record written, so it is the
/// row's last detail and an import that fails or is cancelled never says complete (Optimize Storage since fix round
/// 1 of lane F-TGCLUMP and every import since fix round 2, Codex S3). An import with no later step reports its other
/// words as the importer says them.
struct ChunkBinningProgress: Sendable {
    private static let importShare = 0.8
    private let binsChunks: Bool
    private let report: @Sendable (Double, String) -> Void
    private let lastImportWord = OSAllocatedUnfairLock<String?>(initialState: nil)

    init(
        storageMode: ONTImportStorageMode,
        optimization: ONTImportWorkflow.OptimizationConfig,
        report: @escaping @Sendable (Double, String) -> Void
    ) {
        binsChunks = optimization.optimizeStorage
            || ONTImportWorkflow.appliesQualityBinning(storageMode: storageMode, optimization: optimization)
        self.report = report
    }

    func importer(_ fraction: Double, _ message: String) {
        if message.hasPrefix(ONTDirectoryImporter.completionPrefix) {
            // The importer's last word waits for finish(), so an import says it once, after it is published.
            lastImportWord.withLock { $0 = message }
            return
        }
        report(binsChunks ? fraction * Self.importShare : fraction, message)
    }

    func binning(_ fraction: Double, _ message: String) {
        guard binsChunks else { return report(fraction, message) }
        report(Self.importShare + fraction * (1 - Self.importShare), message)
    }

    func finish() {
        guard let word = lastImportWord.withLock({ $0 }) else { return }
        report(1.0, word)
    }
}
