// FASTQDatasetViewController+FirstRecords.swift - The first records of a FASTQ file, for both previews
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

extension FASTQDatasetViewController {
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
