// ReadStyleSection+MeanDepth.swift - Per-sequence read statistics and the measured mean depth
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow

/// Per-chromosome read statistics for display.
public struct ChromosomeReadStat: Identifiable {
    public var id: String { chromosome }
    public let chromosome: String
    public let length: Int64
    public let mappedReads: Int64
    public let unmappedReads: Int64
    /// The alignment file the depth is measured from. Nil where no single file stands for the sequence.
    public let alignmentURL: URL?
    /// The mean depth over the whole sequence as `samtools coverage` measured it. Nil until it is measured, and where it cannot be.
    public let measuredMeanDepth: Double?

    public init(
        chromosome: String, length: Int64, mappedReads: Int64, unmappedReads: Int64,
        alignmentURL: URL? = nil, measuredMeanDepth: Double? = nil
    ) {
        self.chromosome = chromosome
        self.length = length
        self.mappedReads = mappedReads
        self.unmappedReads = unmappedReads
        self.alignmentURL = alignmentURL
        self.measuredMeanDepth = measuredMeanDepth
    }

    /// The depth the Inspector shows: the measured mean depth, or nil for no row. No read length is assumed (EST-COVERAGE-150BP).
    public var estimatedCoverage: Double? {
        length > 0 ? measuredMeanDepth : nil
    }

    func withMeasuredMeanDepth(_ depth: Double) -> ChromosomeReadStat {
        ChromosomeReadStat(
            chromosome: chromosome, length: length, mappedReads: mappedReads, unmappedReads: unmappedReads,
            alignmentURL: alignmentURL, measuredMeanDepth: depth
        )
    }
}

extension ReadStyleSectionViewModel {
    /// The measurement the Inspector runs, `samtools coverage` through `AlignmentMeanDepth`. Tests put a stand-in here.
    @MainActor static var meanDepthMeasure: @Sendable (URL, String) async -> Double? = { url, chromosome in
        await AlignmentMeanDepth.measure(alignmentURL: url, chromosome: chromosome)
    }

    /// The mean depths measured this session, keyed by `meanDepthKey` (DEPTH-REMEASURE-EVERY-LOAD).
    @MainActor static var keptMeanDepths: [String: Double] = [:]

    /// The file's path, the sequence, and the file's size, modification date and inode, as `stat` reads them through
    /// any link, or nil when the file cannot be read. A replaced, touched or moved file gets a new key.
    static func meanDepthKey(alignmentURL: URL, chromosome: String) -> String? {
        var info = stat()
        guard stat(alignmentURL.path, &info) == 0 else { return nil }
        let modified = "\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)"
        return [alignmentURL.path, chromosome, "\(info.st_size)", modified, "\(info.st_ino)"].joined(separator: "\u{0}")
    }

    /// A one-sequence bundle shows its mean depth. It is measured off the main thread, so none shows until it returns,
    /// and none where it cannot be measured. `stats` gains the alignment file the figure is measured from, which the
    /// bundle's own resolver gives, so a BAM linked by an absolute path or found by its bookmark is the file measured
    /// (DEPTH-LINKED-BAM-NO-ROW). The run is kept in `meanDepthTask`: a new run cancels the earlier one, and a run that
    /// was cancelled shows nothing. A figure is measured once per unchanged file in a session: a load of a file measured
    /// before shows the kept figure at once and starts no run (DEPTH-REMEASURE-EVERY-LOAD).
    func startMeanDepthMeasurement(
        for stats: inout [ChromosomeReadStat],
        databases: [(trackID: String, db: AlignmentMetadataDatabase)],
        countedTrackIDs: Set<String>,
        in bundle: ReferenceBundle
    ) {
        guard stats.count == 1, let only = stats.first,
              let source = databases.first(where: { countedTrackIDs.contains($0.trackID) && !$0.db.chromosomeStats().isEmpty }),
              let track = bundle.alignmentTrack(id: source.trackID),
              let path = try? bundle.resolveAlignmentPath(track) else { return }
        let alignmentURL = URL(fileURLWithPath: path)
        let chromosome = only.chromosome
        let key = Self.meanDepthKey(alignmentURL: alignmentURL, chromosome: chromosome)
        let kept = key.flatMap { Self.keptMeanDepths[$0] }
        stats = [ChromosomeReadStat(
            chromosome: chromosome, length: only.length, mappedReads: only.mappedReads,
            unmappedReads: only.unmappedReads, alignmentURL: alignmentURL, measuredMeanDepth: kept
        )]
        meanDepthTask?.cancel()
        meanDepthTask = nil
        guard kept == nil else { return }
        let measure = Self.meanDepthMeasure
        meanDepthTask = Task { [weak self] in
            guard let depth = await measure(alignmentURL, chromosome) else { return }
            // A figure measured in full is kept even when its run was cancelled, so it is not measured again.
            if let key { Self.keptMeanDepths[key] = depth }
            guard !Task.isCancelled else { return }
            guard let self else { return }
            self.chromosomeStats = self.chromosomeStats.map {
                $0.alignmentURL == alignmentURL && $0.chromosome == chromosome ? $0.withMeasuredMeanDepth(depth) : $0
            }
        }
    }
}
