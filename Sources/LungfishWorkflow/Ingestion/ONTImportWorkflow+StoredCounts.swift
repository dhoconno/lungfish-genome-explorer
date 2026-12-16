// ONTImportWorkflow+StoredCounts.swift - An ONT import records the reads Trim Galore stored and removed
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

extension ONTImportWorkflow {

    /// The reads each barcode was assigned and the reads its bundle stores after a storage tool that removes reads.
    ///
    /// Trim Galore, which a user may name as the storage tool, trims reads and removes short ones. The manifest keeps
    /// the reads each barcode was assigned, so its accounting balances and its assignment rate holds, and the record
    /// names the reads each bundle stores and the reads storage removed, apart from the assignment (fix round 1 of
    /// lane F-TGCLUMP, Codex S2). Keys are bundle folder names, which stay the same from staging to publish. No bundle
    /// stores more than it was assigned, which ``storageAccounting(of:reportedWritten:)`` checks (fix round 2).
    struct StorageAccounting: Sendable {
        let assigned: [String: Int]
        let stored: [String: Int]

        var totalRemoved: Int {
            stored.reduce(0) { $0 + (assigned[$1.key] ?? $1.value) - $1.value }
        }

        /// Adds the bundle's stored and removed reads to a bundle's record, or the totals to the run's record.
        func record(into resolved: inout [String: ParameterValue], bundleName: String?) {
            if let bundleName {
                guard let kept = stored[bundleName] else { return }
                resolved["storedReadCount"] = .integer(kept)
                resolved["readsRemovedByStorage"] = .integer((assigned[bundleName] ?? kept) - kept)
            } else {
                resolved["storedReadCount"] = .integer(stored.values.reduce(0, +))
                resolved["readsRemovedByStorage"] = .integer(totalRemoved)
            }
        }
    }

    /// Measures every bundle of `result` again and stores what it measured before the import publishes anything.
    ///
    /// Fix round 2 (Codex recheck S1). A bundle that stores more reads than its barcode was assigned, or other than
    /// the reads Trim Galore's report says it wrote (`reportedWritten`, by bundle folder name), stops the import, where
    /// a negative removal once read as zero.
    static func storageAccounting(of result: ONTImportResult, reportedWritten: [String: Int]) async throws -> StorageAccounting {
        var assigned: [String: Int] = [:]
        for barcode in result.manifest.barcodes {
            assigned[barcode.bundleRelativePath] = barcode.readCount
        }
        var stored: [String: Int] = [:]
        for bundleURL in result.bundleURLs {
            let name = bundleURL.lastPathComponent
            let count = try await measureAndStoreStatistics(ofBundle: bundleURL).readCount
            if let given = assigned[name], count > given {
                throw ImportError.storageAddedReads(bundle: name, assigned: given, stored: count)
            }
            if let written = reportedWritten[name], written != count {
                throw ImportError.storageCountDisagrees(bundle: name, reported: written, stored: count)
            }
            stored[name] = count
        }
        return StorageAccounting(assigned: assigned, stored: stored)
    }

    /// The reads each bundle's storage step says it wrote, by bundle folder name: the sum of `readsWritten` over the
    /// steps that record it, which is Trim Galore's single-end step (``FASTQIngestionPipeline/trimGaloreResolvedOptions(_:)``).
    /// A bundle whose steps record none has no entry.
    static func reportedReadsWritten(_ stepsByBundle: [String: [ProvenanceStep]]) -> [String: Int] {
        var written: [String: Int] = [:]
        for (bundlePath, steps) in stepsByBundle {
            let counts = steps.compactMap { step -> Int? in
                if case .integer(let count)? = step.resolvedOptions["readsWritten"] { return count }
                return nil
            }
            if !counts.isEmpty { written[URL(fileURLWithPath: bundlePath).lastPathComponent] = counts.reduce(0, +) }
        }
        return written
    }

    /// A storage step leaves one FASTQ file in a flattened bundle: its output, after it removed the payload it read.
    /// A payload left beside the output would be read again by every tool and counted twice, so the import stops
    /// (fix round 2, Codex recheck S1).
    static func requireOnePayload(in bundleURL: URL) throws {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: bundleURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        )) ?? []
        let payloads = contents.filter {
            FASTQBundle.isFASTQFileURL($0) && $0.lastPathComponent != "preview.fastq" && !$0.lastPathComponent.hasPrefix("._")
        }
        guard !payloads.isEmpty else { throw ImportError.missingFlattenedPayload(bundleURL.path) }
        guard payloads.count == 1 else {
            throw ImportError.storageLeftPayloads(
                bundle: bundleURL.lastPathComponent, files: payloads.map(\.lastPathComponent).sorted()
            )
        }
    }

    /// Measures the reads a bundle stores now, writes them to its sidecars with a write that throws, and returns
    /// them. A statistics file that cannot be written stops the import, so no import publishes the counts from before
    /// the storage tool ran (fix round 1, Codex S2). `ONTDirectoryImporter.remeasureStoredStatistics(ofBundle:)` logs
    /// a failed write and goes on, which suits the binning that keeps every read and not a tool that removes some.
    static func measureAndStoreStatistics(ofBundle bundleURL: URL) async throws -> FASTQDatasetStatistics {
        guard let payloads = FASTQBundle.resolveAllFASTQURLs(for: bundleURL), !payloads.isEmpty else {
            throw ImportError.missingFlattenedPayload(bundleURL.path)
        }
        let collector = FASTQStatisticsCollector()
        let reader = FASTQReader(validateSequence: false)
        var processed = 0
        for payload in payloads {
            for try await record in reader.records(from: payload) {
                collector.process(record)
                processed += 1
                if processed % 2_000 == 0 { try Task.checkCancellation() }
            }
            try Task.checkCancellation()
        }
        let statistics = collector.finalize()
        var metadata = FASTQMetadataStore.load(for: bundleURL) ?? PersistedFASTQMetadata()
        metadata.computedStatistics = statistics
        try FASTQMetadataStore.write(metadata, for: bundleURL)
        if !FASTQBundle.isMultiFileBundle(bundleURL),
           let payloadURL = FASTQBundle.resolvePrimaryFASTQURL(for: bundleURL)?.standardizedFileURL,
           payloadURL != bundleURL.standardizedFileURL {
            var payloadMetadata = FASTQMetadataStore.load(for: payloadURL) ?? metadata
            payloadMetadata.computedStatistics = statistics
            try FASTQMetadataStore.write(payloadMetadata, for: payloadURL)
        }
        return statistics
    }
}
