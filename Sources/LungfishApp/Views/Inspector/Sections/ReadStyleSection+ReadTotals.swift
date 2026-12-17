// ReadStyleSection+ReadTotals.swift - What the Inspector's Total Mapped and Total Unmapped rows count
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

/// The totals of the counted alignment tracks, by the kind of count each track gives. Reads come from flagstat's
/// `primary` lines. A track whose database has no such lines (flagstat before samtools 1.9, text that did not parse,
/// or a hand-made database) has only idxstats alignment records, which count a supplementary alignment again beside
/// its read. The two kinds are never added into one number.
struct ReadTotalsByKind: Equatable {
    private(set) var readsMapped: Int64 = 0
    private(set) var readsUnmapped: Int64 = 0
    private(set) var readTracks = 0
    private(set) var alignmentsMapped: Int64 = 0
    private(set) var alignmentsUnmapped: Int64 = 0
    private(set) var alignmentTracks = 0
    /// Counted tracks that hold no count of either kind, so they add nothing and their totals are unknown.
    private(set) var unmeasuredTracks = 0

    var countedTracks: Int { readTracks + alignmentTracks + unmeasuredTracks }
    var tracksWithFlags = 0
    var tracksWithChromosomes = 0
    var chromosomeCount: Int?

    init(missingDatabases: Int = 0) {
        unmeasuredTracks = missingDatabases
    }

    /// Adds one counted track, as reads when it has them and else as its per-sequence alignment records.
    mutating func add(reads: (mapped: Int64, unmapped: Int64)?, alignments: [(mapped: Int64, unmapped: Int64)]) {
        if let reads {
            readsMapped += reads.mapped
            readsUnmapped += reads.unmapped
            readTracks += 1
        } else if !alignments.isEmpty {
            alignmentsMapped += alignments.reduce(0) { $0 + $1.mapped }
            alignmentsUnmapped += alignments.reduce(0) { $0 + $1.unmapped }
            alignmentTracks += 1
        } else {
            unmeasuredTracks += 1
        }
    }

    /// What the two Total rows show: the reads when any track has them, else the alignment records.
    var shownMapped: Int64 { readTracks > 0 ? readsMapped : alignmentsMapped }
    var shownUnmapped: Int64 { readTracks > 0 ? readsUnmapped : alignmentsUnmapped }
}

/// A row for the alignment records of the tracks that have no read counts, shown apart from the reads.
struct AlignmentOnlyRow: Identifiable, Equatable {
    let label: String
    let value: Int64
    var id: String { label }
}

extension ReadStyleSectionViewModel {
    /// True when no counted track has read counts, so the two totals are alignment records.
    private var totalsAreAlignments: Bool { totalsByKind.readTracks == 0 && totalsByKind.alignmentTracks > 0 }

    /// True when counted tracks were offered and none of them holds a count of either kind, so the two totals are unknown.
    var totalsAreUnmeasured: Bool {
        totalsByKind.readTracks == 0 && totalsByKind.alignmentTracks == 0 && totalsByKind.unmeasuredTracks > 0
    }

    private var hasPartialCounts: Bool { totalsByKind.unmeasuredTracks > 0 && !totalsAreUnmeasured }

    private func countLabel(_ label: String) -> String {
        let prefix = hasPartialCounts ? "Partial" : "Total"
        return "\(prefix) \(label)" + (totalsAreAlignments ? " (alignments)" : "")
    }

    var totalMappedLabel: String { countLabel("Mapped") }
    var totalUnmappedLabel: String { countLabel("Unmapped") }
    var mappedPercentLabel: String { totalsAreAlignments ? "Mapped % (alignments)" : "Mapped %" }
    var chromosomeCountText: String { totalsByKind.chromosomeCount.map { String($0) } ?? "Not recorded" }

    /// A track can have flagstat but no chromosome rows, or the reverse.
    var flagStatsTitle: String {
        totalsByKind.tracksWithFlags < totalsByKind.countedTracks ? "Flag Statistics (partial)" : "Flag Statistics"
    }

    var chromosomeStatsTitle: String {
        let count = chromosomeStats.count
        return totalsByKind.tracksWithChromosomes < totalsByKind.countedTracks
            ? "Per-Chromosome (partial, \(count) rows)" : "Per-Chromosome (\(count) rows)"
    }

    /// A share requires a complete denominator greater than zero.
    var mappedPercent: Double? {
        guard !hasPartialCounts else { return nil }
        let total = totalMappedReads + totalUnmappedReads
        return total > 0 ? Double(totalMappedReads) / Double(total) * 100 : nil
    }

    /// The alignment records of the tracks that have no read counts, apart from the reads of the others.
    var alignmentOnlyRows: [AlignmentOnlyRow] {
        guard totalsByKind.readTracks > 0, totalsByKind.alignmentTracks > 0 else { return [] }
        return [
            AlignmentOnlyRow(label: "Mapped (alignments only)", value: totalsByKind.alignmentsMapped),
            AlignmentOnlyRow(label: "Unmapped (alignments only)", value: totalsByKind.alignmentsUnmapped),
        ]
    }

    /// Explain partial counts and distinguish reads from alignment records.
    var alignmentCountsNote: String? {
        if totalsAreUnmeasured {
            return "The statistics hold no read counts. Run the mapping or import the alignment again to count its reads."
        }
        let measured = totalsByKind.readTracks + totalsByKind.alignmentTracks
        let scope = hasPartialCounts ? "Counts available for \(measured) of \(measured + totalsByKind.unmeasuredTracks) tracks. " : ""
        guard totalsByKind.alignmentTracks > 0 else {
            return hasPartialCounts ? scope + "Import the missing alignments again to count their reads." : nil
        }
        if totalsByKind.readTracks > 0 {
            return scope + "Some tracks have no read counts. Their alignments are listed separately and not added to the reads. Run the mapping or import those alignments again to count their reads."
        }
        return scope + "These totals count alignments, so a read that aligns in more than one place counts once for each place. Run the mapping or import the alignment again to count its reads."
    }

    /// Read counts come from primary records. Per-sequence rows count alignments, including supplementary records.
    static func addStatistics(
        from database: AlignmentMetadataDatabase,
        to totals: inout ReadTotalsByKind,
        chromosomes: inout [ChromosomeReadStat],
        flags: inout [FlagStatEntry]
    ) {
        let flagRows = database.flagStats()
        if !flagRows.isEmpty { totals.tracksWithFlags += 1 }
        for row in flagRows {
            flags.append(FlagStatEntry(category: row.category, qcPass: row.qcPass, qcFail: row.qcFail))
        }
        let reads = database.primaryReadCounts()
        totals.add(reads: reads, alignments: reads == nil ? alignmentRecordCounts(of: database, flagStats: flagRows) : [])
        let rows = database.chromosomeStats()
        if !rows.isEmpty { totals.tracksWithChromosomes += 1 }
        for row in rows {
            chromosomes.append(ChromosomeReadStat(
                chromosome: row.chromosome, length: row.length, mappedReads: row.mappedReads, unmappedReads: row.unmappedReads
            ))
        }
    }

    /// The alignment records of a database with no `primary` lines, as the one pair the Total rows add. They follow the
    /// order the header of a mapping result and `bundle list` use. Flagstat's `mapped` and `total` lines come first, and
    /// their difference holds the unmapped records that have no reference (idxstats' `*` row, which the database skips).
    /// The per-sequence sums come next, with the database's own correction on the unmapped side. A database with
    /// neither has no count, so the result is empty.
    static func alignmentRecordCounts(
        of database: AlignmentMetadataDatabase,
        flagStats: [AlignmentMetadataDatabase.FlagStatRecord]
    ) -> [(mapped: Int64, unmapped: Int64)] {
        func count(_ category: String) -> Int64? {
            flagStats.first { $0.category == category }.map { $0.qcPass + $0.qcFail }
        }
        if let mapped = count("mapped"), let total = count("total"), total >= mapped {
            return [(mapped: mapped, unmapped: total - mapped)]
        }
        guard !database.chromosomeStats().isEmpty else { return [] }
        return [(mapped: database.totalMappedReads(), unmapped: database.totalUnmappedReads())]
    }
}
