// ClumpifyDiskNeed.swift - The free disk a Mac import needs before BBTools clumpify reorders one sample's reads
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import os.log
import LungfishCore

private let logger = Logger(subsystem: LogSubsystem.workflow, category: "ClumpifyDiskNeed")

/// The free disk space a Mac import asks for before BBTools clumpify reorders one sample's reads (C5 lane DISK, the
/// BIO and QA ruling "a free-disk check before clumpify").
///
/// The automatic clumping choice names clumpify for every sample of short reads whatever its size (C5 O49, D5), so a
/// large import now writes clumpify's work where it wrote none before. Before each sample's clumpify the import refuses
/// that sample when the volume holding clumpify's work folder has less free space than ``needBytes(inputBytes:)``. It
/// never skips clumpify for lack of disk instead, since a choice that depends on the host's disk is what O49 and D5
/// removed.
///
/// clumpify's work folder is the ingestion config's `outputDirectory`. The pipeline names its output file there, hands
/// the folder to the storage step as the working directory of every clumpify launch, and the step writes its split
/// scratch there. In a batch import it is the sample's workspace under the project's `.tmp` folder.
public enum ClumpifyDiskNeed {

    /// Free bytes asked for each byte of the sample's read files. C4's node run of one sample peaked at 5,463,083,200
    /// bytes of work for 422,847,301 bytes of reads. Past the reads and the tool environment that is 4.0 times the
    /// reads, and the 1.25 margin of CHTC's plan makes 5.
    public static let multiple: Int64 = 5

    /// The free bytes one sample needs: five times the size on disk of its read files. A negative size counts as zero,
    /// and a product past `Int64.max` is `Int64.max`, so a very large input never wraps into a small need.
    public static func needBytes(inputBytes: Int64) -> Int64 {
        let (product, overflow) = max(0, inputBytes).multipliedReportingOverflow(by: multiple)
        return overflow ? Int64.max : product
    }

    /// Reads the free bytes of the volume that holds a folder, nil when the volume does not answer. A `Sendable`
    /// closure, so it runs wherever the import runs and never on the main actor.
    public typealias FreeSpaceReader = @Sendable (URL) -> Int64?

    /// The Mac's reading of the folder's volume through ``VolumeFreeSpace``: the bytes available for important usage,
    /// which count the space the system can purge, else the plain available capacity, which an exFAT drive answers when
    /// it reads 0 for important usage. nil when the volume does not answer. ``StagingScratchNeed`` reads through it too.
    /// It is ``RunFitPreflight/volumeFreeSpace``, which reads through a new URL on every call and finds the volume of the
    /// nearest folder above one that does not exist yet.
    public static let volumeFreeSpace: FreeSpaceReader = RunFitPreflight.volumeFreeSpace

    /// The reader the pipeline consults. A task-local, so a test replaces it for one import without a change to the
    /// batch importer. Nothing outside a test sets it.
    @TaskLocal public static var freeSpaceReader: FreeSpaceReader = ClumpifyDiskNeed.volumeFreeSpace

    /// The size on disk of the read files, in bytes, measured now. A symbolic link counts as the file it names, and a
    /// file that cannot be read counts as zero.
    public static func inputBytes(of files: [URL]) -> Int64 {
        files.reduce(Int64(0)) { total, url in
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)
            return total + max(0, attributes?[.size] as? Int64 ?? 0)
        }
    }

    /// What the check decided for one sample.
    public enum Verdict: Equatable, Sendable {
        /// The volume has at least the bytes the reads need.
        case enough
        /// The volume has less free space than clumpify needs, so the sample is refused.
        case tooLittle(needBytes: Int64, freeBytes: Int64)
        /// The volume did not answer, so the import goes ahead. `logLine` names the folder.
        case unreadable(logLine: String)
    }

    /// Compares the free space of the volume holding `folder` with what the reads need. Free space equal to the need
    /// passes. The reader is a parameter, so a test decides what the volume holds.
    public static func verdict(inputFiles: [URL], folder: URL, freeSpace: FreeSpaceReader) -> Verdict {
        let need = needBytes(inputBytes: inputBytes(of: inputFiles))
        guard let free = freeSpace(folder) else {
            return .unreadable(
                logLine: "Could not read the free space of the disk that holds \(folder.path), "
                    + "so the free-disk check before clumpify is skipped for this sample."
            )
        }
        return free < need ? .tooLittle(needBytes: need, freeBytes: free) : .enough
    }

    /// Refuses the sample when its disk is too small, before clumpify starts or writes anything for it. A volume that
    /// does not answer lets the import go ahead with one log line that names the folder.
    ///
    /// - Throws: ``FASTQIngestionError/insufficientDiskForClumpify(needBytes:freeBytes:folder:)``.
    static func require(
        inputFiles: [URL],
        folder: URL,
        freeSpace: FreeSpaceReader = ClumpifyDiskNeed.freeSpaceReader
    ) throws {
        switch verdict(inputFiles: inputFiles, folder: folder, freeSpace: freeSpace) {
        case .enough:
            return
        case .unreadable(let logLine):
            logger.warning("\(logLine, privacy: .public)")
        case .tooLittle(let need, let free):
            throw FASTQIngestionError.insufficientDiskForClumpify(needBytes: need, freeBytes: free, folder: folder)
        }
    }

    /// The refusal the import shows, with the sizes in the Finder's units. It names no sample, since the batch puts the
    /// sample's one label in front of every error, and it leads with what the Import FASTQ sheet lets a person do and
    /// names the command line step last, as ``BBToolsOutOfMemory`` does.
    static func refusal(needBytes: Int64, freeBytes: Int64, folder: URL) -> String {
        let need = ByteCountFormatter.string(fromByteCount: needBytes, countStyle: .file)
        var free = ByteCountFormatter.string(fromByteCount: freeBytes, countStyle: .file)
        if free == need { free = "just under " + free }
        return "Optimizing storage needs about \(need) free to reorder this sample's reads, and the disk that holds "
            + "\(folderShown(for: folder).path) has \(free) free, so this sample was not imported and its original files "
            + "were kept. Free up space on that disk or turn off Optimize storage in the Import FASTQ sheet, then import "
            + "again. On the command line, import fastq --no-optimize-storage skips clumping."
    }

    /// The folder the refusal names. A batch import works in `<project>/.tmp/fastq-import-<id>`, which is removed when the
    /// sample fails, so the sentence names the project that holds it. Any other work folder is named as it is.
    static func folderShown(for workFolder: URL) -> URL {
        let parent = workFolder.deletingLastPathComponent()
        return parent.lastPathComponent == ".tmp" ? parent.deletingLastPathComponent() : workFolder
    }
}
