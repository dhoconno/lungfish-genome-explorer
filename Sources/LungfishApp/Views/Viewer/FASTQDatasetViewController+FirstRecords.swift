// FASTQDatasetViewController+FirstRecords.swift - The first records of a FASTQ file, for both previews
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

/// Turns the first records of a FASTQ file into preview rows, numbered from 1 in file order.
/// Free function to avoid @MainActor isolation from the enclosing class.
///
/// `scoresArePlaceholders` is true for reads built from sequence counts, which carry a written Q40 that no instrument
/// measured, so no row shows a Mean Q (`FASTQQualityScoreOrigin`, BIO-QUALITY F3). `datasetHoldsNoScores` is true when the
/// dataset's statistics say "No quality scores", as for reads made from FASTA with Q2 on every base, so no row shows a Mean Q
/// there either and its blank cell says so (READ-TABLE-FASTA-MEANQ-RED).
private func makeFASTQReadPreviewRecords(
    from fastqRecords: [FASTQRecord],
    scoresArePlaceholders: Bool,
    datasetHoldsNoScores: Bool
) -> [FASTQReadPreviewRecord] {
    fastqRecords.enumerated().map { offset, record in
        FASTQReadPreviewRecord(
            index: offset + 1,
            readID: record.identifier,
            sequence: record.sequence,
            length: record.length,
            // Per-read Mean Q uses the same error-probability definition as the
            // dataset Mean Q card and seqkit, not an arithmetic Phred average.
            meanQuality: scoresArePlaceholders || datasetHoldsNoScores || record.quality.isEmpty
                ? nil : record.quality.errorProbabilityMeanQuality,
            scoresArePlaceholders: scoresArePlaceholders
        )
    }
}

extension FASTQDatasetViewController {
    @concurrent static func previewRows(source: URL, dataset: URL, noScores: Bool) async throws -> [FASTQReadPreviewRecord] {
        let reads: [FASTQRecord]
        do {
            reads = try await firstRecords(from: source, limit: 1_000)
        } catch is FASTQError {
            return []
        }
        guard !reads.isEmpty else { return [] }
        // Use the same originating bundle as the cards, even for a linked FASTQ outside the bundle.
        return makeFASTQReadPreviewRecords(
            from: reads,
            scoresArePlaceholders: FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: dataset),
            datasetHoldsNoScores: noScores
        )
    }

    /// Reads the first `limit` records of a FASTQ file, plain or gzip, and stops
    /// there, so a preview of a large file never reads past them. Both previews
    /// use it and neither writes a file. Quality is fixed at Phred+33, as the
    /// read preview has always computed Mean Q, instead of guessed from the
    /// first record. Lines have no length limit, as with seqkit, so an
    /// ultra-long Nanopore read does not turn the preview into a failure.
    nonisolated static func firstRecords(from url: URL, limit: Int) async throws -> [FASTQRecord] {
        let reader = FASTQReader(encoding: .phred33, validateSequence: false, maxLineLength: .max)
        return try await firstRecords(of: reader.records(from: url), limit: limit)
    }

    /// The first `limit` records of `stream`. A cancel ends the line stream early without an error,
    /// so between records it leaves a short list and inside a record the parser reports the cut as a
    /// `FASTQError`. Both end in `CancellationError` here, so a superseded preview shows no failure.
    nonisolated static func firstRecords(
        of stream: AsyncThrowingStream<FASTQRecord, Error>,
        limit: Int
    ) async throws -> [FASTQRecord] {
        let wanted = max(1, limit)
        var records: [FASTQRecord] = []
        records.reserveCapacity(min(wanted, 1_024))
        do {
            for try await record in stream {
                records.append(record)
                if records.count >= wanted { break }
            }
        } catch {
            try Task.checkCancellation()
            throw error
        }
        try Task.checkCancellation()
        return records
    }
}
