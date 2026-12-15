// FASTQStatisticsDisplayRules.swift - Which stored FASTQ statistics a view shows, and the words for missing scores
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

/// The rules a FASTQ view applies to stored statistics before it shows them (Phase 3.0 lane DEMUX-STATS).
enum FASTQStatisticsDisplayRules {

    /// The words shown in place of mean Q, Q20 and Q30 for reads that carry no quality scores.
    static let noQualityScores = "No quality scores"

    /// The tooltip of the read table's blank Mean Q cell for reads built from sequence counts, whose written Q40 no
    /// instrument measured (READ-TABLE-BLANK-MEANQ, ruling BIO-QUALITY Q2).
    static let noMeasuredQuality = "No measured quality: these reads were built from sequence counts."

    /// The label of the dataset mean quality on every surface that shows it (Phase 3.3 lane MEANQ, BIO-MEANQ).
    /// The figure is the Phred value of the mean error probability over all bases, which seqkit calls AvgQual, and
    /// not the mean of the Phred scores that FastQC shows, so the words say so.
    static let meanQualityLabel = "Mean Q (error rate)"

    /// The help text on the Inspector row and the statistics card. It says which mean the figure is.
    static let meanQualityHelp = "Phred value of the average error probability of all bases, the figure seqkit reports as AvgQual. A few very low bases pull it far down, so read it with Q20 and Q30. The average of the Phred scores is higher."

    /// `statistics` when a view can show them as stored, or nil when it measures the reads instead.
    ///
    /// A record that counts reads and gives the longest of them 0 bases was never measured (`isMeasured`). Bundles
    /// demultiplexed before this lane stored real lengths beside GC 0, mean Q 0 and no score histogram (walk WF-8b).
    /// Counted reads give GC or a score, so that shape was not counted, and the view measures those reads. A FASTA
    /// record counts GC and has no scores, so it is shown as stored. Reads with no G, no C and no scores are measured
    /// again too, which costs one pass and shows the same numbers.
    static func storedStatisticsToShow(_ statistics: FASTQDatasetStatistics) -> FASTQDatasetStatistics? {
        guard statistics.isMeasured else { return nil }
        let notCounted = statistics.baseCount > 0
            && statistics.gcContent == 0
            && statistics.meanQuality == 0
            && statistics.qualityScoreHistogram.isEmpty
        return notCounted ? nil : statistics
    }

    /// `statistics` as a view shows them for `manifest`. Reads that carry placeholder scores keep no quality figure, so a
    /// bundle stored before the mark existed (a Fluidigm bundle whose manifest holds Mean Q 40, Q20 100% and Q30 100%)
    /// reads "No quality scores" as a new one does (`FASTQQualityScoreOrigin`, QUALITY-2 BIO review B1).
    ///
    /// Given `bundleURL`, it reads the bundle's reads, and a `.fastq.gz` file starts a gzip child, so it is called off
    /// the main actor. The dashboard asks the reads in its background work and applies this same rule
    /// (`displayDerivedFASTQDataset`, lane L10).
    static func statisticsToShow(
        _ statistics: FASTQDatasetStatistics,
        of manifest: FASTQDerivedBundleManifest,
        in bundleURL: URL? = nil
    ) -> FASTQDatasetStatistics {
        let placeholders = FASTQQualityScoreOrigin.carryPlaceholderScores(manifest)
            || bundleURL.map { FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: $0) } == true
        return placeholders ? statistics.withoutQualities : statistics
    }

    /// `statistics` as a view shows them for a plain bundle, which has no derived manifest to hold a mark: the reads
    /// themselves are asked (lane FLUIDIGM-UNLINKED, ruling BIO-FLUIDIGM-UNLINKED item 4). It reads the reads, so it is
    /// called off the main actor, as `loadFASTQDatasetInBackground` asks them (lane X10-8R).
    static func statisticsToShow(_ statistics: FASTQDatasetStatistics, readsAt sourceURL: URL) -> FASTQDatasetStatistics {
        FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: sourceURL) ? statistics.withoutQualities : statistics
    }

    /// Whether the reads carry no quality scores at all, as FASTA records and bridged reads do (ONT-BIO Backlog 3).
    /// A record with a mean Q, Q20 or Q30 above 0 has scores whichever producer built it, and `seqkit stats -a -T`
    /// gives those three numbers with no score histogram, so the empty histogram alone does not say the reads have no
    /// scores (DEMUX-STATS BIO review B1). A placeholder score on every base counts as none.
    static func hasNoQualityScores(_ statistics: FASTQDatasetStatistics) -> Bool {
        guard statistics.readCount > 0 else { return false }
        let neverScored = statistics.qualityScoreHistogram.isEmpty
            && statistics.meanQuality == 0
            && statistics.q20Percentage == 0
            && statistics.q30Percentage == 0
        return neverScored || holdsOnlyAPlaceholderScore(statistics)
    }

    /// A score of Q2 or below on every counted base, the rule LungfishIO holds for the app, the search index and the
    /// workflow (`FASTQDatasetStatistics.holdsOnlyAPlaceholderScore`).
    static func holdsOnlyAPlaceholderScore(_ statistics: FASTQDatasetStatistics) -> Bool {
        statistics.holdsOnlyAPlaceholderScore
    }

    /// Whether the cached score histogram and per-position summaries describe scores the reads carry. Both chart
    /// guards (the sparkline strip and the Inspector) ask this, so a flat Q2 that stands for no scores draws no chart
    /// beside a card that says "No quality scores" (QUALITY-BIO SF1).
    static func hasQualityReport(_ statistics: FASTQDatasetStatistics) -> Bool {
        !statistics.perPositionQuality.isEmpty && !statistics.qualityScoreHistogram.isEmpty
            && !hasNoQualityScores(statistics)
    }

    static func meanQualityText(_ statistics: FASTQDatasetStatistics) -> String {
        hasNoQualityScores(statistics) ? noQualityScores : String(format: "%.1f", statistics.meanQuality)
    }

    static func q20Text(_ statistics: FASTQDatasetStatistics) -> String {
        hasNoQualityScores(statistics) ? noQualityScores : String(format: "%.1f%%", statistics.q20Percentage)
    }

    static func q30Text(_ statistics: FASTQDatasetStatistics) -> String {
        hasNoQualityScores(statistics) ? noQualityScores : String(format: "%.1f%%", statistics.q30Percentage)
    }

    // MARK: - Words while the reads of an older bundle are measured

    /// The overlay line while the reads of a bundle are counted. The mapping words say "the alignment statistics for"
    /// in the same shape, and the three periods match the overlay's other message, "Computing FASTQ statistics...".
    static func measuringWords(for name: String) -> String {
        "Measuring the read statistics for \(name)..."
    }

    /// The same line with the number of reads counted so far, once the count has started.
    static func measuringProgressWords(for name: String, readsCounted: Int) -> String {
        measuringWords(for: name) + " \(readsCounted) reads counted"
    }

    /// The alert when measuring fails. The next step comes first and the reason last, because a raw reason can be long
    /// and would push the next step out of sight. The reads are copied to the system volume, so a full disk is as
    /// likely as a missing root bundle.
    static func measuringFailureWords(for name: String, reason: String) -> (title: String, detail: String) {
        (
            "Could Not Measure the Read Statistics for \(name)",
            "Select another item, then select this bundle again to try once more. "
                + "If it keeps failing, check that the bundle it was made from is still in the project "
                + "and that the disk has room for a copy of its reads. "
                + "The numbers stored with this bundle were never measured from its reads, so none are shown. "
                + "Reason: \(reason)"
        )
    }
}
