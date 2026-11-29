// FASTQMetadataStore.swift - Sidecar JSON metadata persistence for FASTQ files
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import os.log

private let logger = Logger(subsystem: "com.lungfish.io", category: "FASTQMetadataStore")

// MARK: - FASTQMetadataStore

/// Reads and writes sidecar metadata JSON files alongside FASTQ files.
///
/// ```swift
/// // Save after computing statistics
/// let metadata = PersistedFASTQMetadata(
///     computedStatistics: stats,
///     enaReadRecord: enaRecord
/// )
/// FASTQMetadataStore.save(metadata, for: fastqURL)
///
/// // Load on next open
/// if let cached = FASTQMetadataStore.load(for: fastqURL) {
///     // Use cached.computedStatistics instead of re-computing
/// }
/// ```
public enum FASTQMetadataStore {

    /// Returns the sidecar metadata URL for a given FASTQ file.
    ///
    /// Example: `/path/to/SRR123.fastq.gz` → `/path/to/SRR123.fastq.gz.lungfish-meta.json`
    public static func metadataURL(for fastqURL: URL) -> URL {
        fastqURL.appendingPathExtension("lungfish-meta.json")
    }

    /// Loads persisted metadata from the sidecar JSON, if it exists.
    ///
    /// - Parameter fastqURL: The URL of the FASTQ file.
    /// - Returns: The persisted metadata, or nil if no sidecar exists or it
    ///   cannot be read.
    public static func load(for fastqURL: URL) -> PersistedFASTQMetadata? {
        do {
            return try loadIfPresent(for: fastqURL)
        } catch {
            logger.warning("Failed to load FASTQ metadata: \(error)")
            return nil
        }
    }

    private static func fileSize(of url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
    }

    /// Loads the sidecar, or nil when there is none. Unlike ``load(for:)`` it
    /// throws when a sidecar exists but cannot be read or decoded, so a caller
    /// that rewrites the sidecar never replaces a file it could not read.
    public static func loadIfPresent(for fastqURL: URL) throws -> PersistedFASTQMetadata? {
        let url = metadataURL(for: fastqURL)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var metadata = try decoder.decode(PersistedFASTQMetadata.self, from: Data(contentsOf: url))
        // A file replaced under the same name has another size. What was counted of the old file goes, the roles
        // recorded with the count included, so every reader of the sidecar sees no stale proof.
        if let count = metadata.recordedReadCount, let size = fileSize(of: fastqURL), size != count.storedSizeBytes {
            metadata.recordedReadCount = nil
            metadata.readClassification = nil
        }
        return metadata
    }

    /// Loads the sidecar like ``loadIfPresent(for:)``, but a sidecar that exists and cannot be read or decoded is
    /// first moved beside itself as `<sidecar>.unreadable-<date>`, and nil comes back. A caller that then writes a
    /// fresh sidecar deletes nothing (ruling UX-a item (c)). It throws only when the move fails.
    public static func loadSettingAsideUnreadable(for fastqURL: URL) throws -> PersistedFASTQMetadata? {
        do {
            return try loadIfPresent(for: fastqURL)
        } catch {
            let url = metadataURL(for: fastqURL)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd-HHmmss"
            let copy = url.deletingLastPathComponent()
                .appendingPathComponent("\(url.lastPathComponent).unreadable-\(formatter.string(from: Date()))")
            try FileManager.default.moveItem(at: url, to: copy)
            logger.warning("Set aside the unreadable FASTQ sidecar as \(copy.lastPathComponent, privacy: .public): \(error)")
            return nil
        }
    }

    /// Saves metadata to the sidecar JSON file. A failed write is logged, not
    /// reported. Use ``write(_:for:)`` when the caller must know.
    ///
    /// - Parameters:
    ///   - metadata: The metadata to persist.
    ///   - fastqURL: The URL of the FASTQ file.
    public static func save(_ metadata: PersistedFASTQMetadata, for fastqURL: URL) {
        // Do not create orphan metadata files when the FASTQ was deleted.
        guard FileManager.default.fileExists(atPath: fastqURL.path) else {
            logger.debug("Skipping FASTQ metadata save because source file is missing: \(fastqURL.lastPathComponent, privacy: .public)")
            return
        }
        do {
            try write(metadata, for: fastqURL)
            logger.info("Saved FASTQ metadata to \(metadataURL(for: fastqURL).lastPathComponent)")
        } catch {
            logger.warning("Failed to save FASTQ metadata: \(error)")
        }
    }

    /// Writes the sidecar like ``save(_:for:)``, but throws when it was not
    /// written, including when the FASTQ it describes is missing.
    public static func write(_ metadata: PersistedFASTQMetadata, for fastqURL: URL) throws {
        guard FileManager.default.fileExists(atPath: fastqURL.path) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: fastqURL.path])
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        // A count that came along with a sidecar copied from another file says nothing of this one.
        var bound = metadata
        if let count = bound.recordedReadCount, fileSize(of: fastqURL) != count.storedSizeBytes {
            bound.recordedReadCount = nil
        }
        try encoder.encode(bound).write(to: metadataURL(for: fastqURL), options: .atomic)
    }

    /// Deletes the sidecar metadata file if it exists.
    ///
    /// - Parameter fastqURL: The URL of the FASTQ file.
    public static func delete(for fastqURL: URL) {
        let url = metadataURL(for: fastqURL)
        try? FileManager.default.removeItem(at: url)
    }
}
