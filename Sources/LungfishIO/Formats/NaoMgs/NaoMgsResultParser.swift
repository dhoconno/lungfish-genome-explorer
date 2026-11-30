// NaoMgsResultParser.swift - Parser for NAO-MGS workflow results
// Copyright (c) 2025 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Owner: File Format Expert (Role 06)

import Foundation
import os.log

private let logger = Logger(subsystem: "com.lungfish.io", category: "NaoMgsResultParser")

// MARK: - NaoMgsResultParser

/// Parser for NAO-MGS metagenomic surveillance pipeline results.
///
/// Parses the primary `virus_hits_final.tsv.gz` output file produced by the
/// [nao-mgs-workflow](https://github.com/securebio/nao-mgs-workflow). The parser
/// handles both plain TSV and gzip-compressed TSV files.
///
/// ## Usage
///
/// ```swift
/// let parser = NaoMgsResultParser()
///
/// // Parse a single file
/// let hits = try await parser.parseVirusHits(at: virusHitsURL)
///
/// // Load a complete result set from a directory
/// let result = try await parser.loadResults(from: resultsDir, sampleName: "sample1")
///
/// ```
///
/// ## Column Mapping
///
/// The parser auto-detects column positions from the TSV header, so it is
/// resilient to column reordering. Missing optional columns produce empty
/// strings or zero values rather than parse errors.
public final class NaoMgsResultParser: @unchecked Sendable {

    /// Required columns -- at least `seq_id` and `sample` must be present.
    /// Taxonomy ID can come from `taxid` OR `aligner_taxid_lca`.
    private static let requiredColumns: Set<String> = [
        "sample", "seq_id"
    ]

    /// Maps header names to their column indices.
    ///
    /// Supports both the original NAO-MGS column names (v1.x with `taxid`,
    /// `sseqid`, `cigar`, etc.) and the current format (v2.x with
    /// `aligner_taxid_lca`, `prim_align_genome_id_all`, etc.).
    internal struct ColumnMap {
        let sample: Int
        let seqId: Int
        let taxId: Int
        let bestAlignmentScore: Int?
        let cigar: Int?
        let queryStart: Int?
        let queryEnd: Int?
        let refStart: Int?
        let refEnd: Int?
        let readSequence: Int?
        let readQuality: Int?
        let subjectSeqId: Int?
        let subjectTitle: Int?
        let bitScore: Int?
        let eValue: Int?
        let percentIdentity: Int?
        // v2 columns
        let queryLen: Int?
        let queryLenRev: Int?
        let queryRC: Int?
        let queryRCRev: Int?
        let editDistance: Int?
        let editDistanceRev: Int?
        let fragmentLength: Int?
        let pairStatus: Int?
        let refStartRev: Int?
        let readSequenceRev: Int?
        let readQualityRev: Int?
        let bestAlignmentScoreRev: Int?

        init(headers: [String]) throws {
            var map: [String: Int] = [:]
            for (index, header) in headers.enumerated() {
                map[header.lowercased().trimmingCharacters(in: .whitespaces)] = index
            }

            // Validate required columns
            for required in NaoMgsResultParser.requiredColumns {
                guard map[required] != nil else {
                    throw NaoMgsError.invalidHeader(
                        "Missing required column '\(required)'. Found: \(headers.joined(separator: ", "))"
                    )
                }
            }

            // Taxonomy ID: try `taxid` first, then `aligner_taxid_lca`, then `aligner_taxid_top`
            guard let taxIdIdx = map["taxid"] ?? map["aligner_taxid_lca"] ?? map["aligner_taxid_top"] else {
                throw NaoMgsError.invalidHeader(
                    "Missing taxonomy column. Need 'taxid', 'aligner_taxid_lca', or 'aligner_taxid_top'. Found: \(headers.joined(separator: ", "))"
                )
            }

            self.sample = map["sample"]!
            self.seqId = map["seq_id"]!
            self.taxId = taxIdIdx

            // Alignment score: v1 `best_alignment_score` or v2 `prim_align_best_alignment_score`
            self.bestAlignmentScore = map["best_alignment_score"]
                ?? map["prim_align_best_alignment_score"]
                ?? map["aligner_length_normalized_score_mean"]

            // CIGAR: v1 `cigar` or newer v2 `prim_align_cigar`
            self.cigar = map["cigar"] ?? map["prim_align_cigar"]

            // Query coordinates: v1 only
            self.queryStart = map["query_start"]
            self.queryEnd = map["query_end"]

            // Reference start: v1 `ref_start` or v2 `prim_align_ref_start`
            self.refStart = map["ref_start"] ?? map["prim_align_ref_start"]
            self.refEnd = map["ref_end"]

            // Sequence and quality: v1 `read_sequence`/`read_quality` or v2 `query_seq`/`query_qual`
            self.readSequence = map["read_sequence"] ?? map["query_seq"]
            self.readQuality = map["read_quality"] ?? map["query_qual"]

            // Subject/reference ID: v1 `sseqid` or v2 `prim_align_genome_id_all`
            self.subjectSeqId = map["sseqid"] ?? map["prim_align_genome_id_all"]

            // Subject title: v1 only
            self.subjectTitle = map["stitle"]

            // BLAST scores: v1 only (v2 uses alignment scores instead)
            self.bitScore = map["bitscore"]
            self.eValue = map["evalue"]
            self.percentIdentity = map["pident"]

            // v2-specific columns
            self.queryLen = map["query_len"]
            self.queryLenRev = map["query_len_rev"]
            self.queryRC = map["prim_align_query_rc"]
            self.queryRCRev = map["prim_align_query_rc_rev"]
            self.editDistance = map["prim_align_edit_distance"]
            self.editDistanceRev = map["prim_align_edit_distance_rev"]
            self.fragmentLength = map["prim_align_fragment_length"]
            self.pairStatus = map["prim_align_pair_status"]
            self.refStartRev = map["prim_align_ref_start_rev"]
            self.readSequenceRev = map["query_seq_rev"]
            self.readQualityRev = map["query_qual_rev"]
            self.bestAlignmentScoreRev = map["prim_align_best_alignment_score_rev"]
        }
    }

    public init() {}

    // MARK: - Header Validation

    /// Validates the header of a NAO-MGS TSV file without parsing any data rows.
    ///
    /// Reads only the first non-empty line from the file, splits it as
    /// tab-separated headers, and attempts to build a ``ColumnMap``.  If the
    /// required columns (`seq_id`, `sample`, and a taxonomy column) are present
    /// the method returns `true`; otherwise it throws ``NaoMgsError/invalidHeader(_:)``.
    ///
    /// For gzip-compressed files the method spawns a short-lived `gzip -dc`
    /// process and reads only the first line before terminating the pipe, so
    /// memory usage is negligible regardless of file size.
    ///
    /// - Parameter url: Path to a `.tsv` or `.tsv.gz` virus-hits file.
    /// - Returns: `true` when the header contains all required columns.
    /// - Throws: ``NaoMgsError/fileNotFound(_:)`` or ``NaoMgsError/invalidHeader(_:)``.
    public func validateHeader(at url: URL) async throws -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw NaoMgsError.fileNotFound(url)
        }

        let headerLine: String

        if url.isGzipCompressed {
            // Use gzip -dc piped through a single read so we never decompress
            // more than a few kilobytes, even for multi-GB files.
            headerLine = try await readFirstLineGzip(at: url)
        } else {
            // Plain text -- read only the first non-empty line via URL.lines.
            guard let line = try await url.lines.first(where: {
                !$0.trimmingCharacters(in: .whitespaces).isEmpty
            }) else {
                throw NaoMgsError.invalidHeader("File is empty")
            }
            headerLine = line
        }

        let headers = headerLine.split(separator: "\t", omittingEmptySubsequences: false)
            .map { String($0) }
        _ = try ColumnMap(headers: headers)
        return true
    }

    /// Reads only the first line from a gzip-compressed file using `gzip -dc`.
    ///
    /// The process is terminated immediately after the first newline is read,
    /// so memory and CPU usage are minimal regardless of the compressed file size.
    private func readFirstLineGzip(at url: URL) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let child: GzipChildStream
                do {
                    child = try GzipChildStream(decompressing: url)
                } catch {
                    continuation.resume(throwing: error)
                    return
                }

                var buffer = Data()
                let chunkSize = 8192

                // Read until we find a newline
                while true {
                    let chunk = child.readChunk(upTo: chunkSize)
                    if chunk.isEmpty { break }
                    buffer.append(chunk)
                    if buffer.contains(UInt8(ascii: "\n")) { break }
                }

                // The first line is in hand. Closing cancels the run, which stops a gzip that still runs, and the
                // child is reaped before the line is returned.
                child.close()

                guard let raw = String(data: buffer, encoding: .utf8) else {
                    continuation.resume(
                        throwing: NaoMgsError.invalidHeader("Could not decode header as UTF-8")
                    )
                    return
                }

                let firstLine = raw.components(separatedBy: .newlines)
                    .first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
                    ?? ""

                if firstLine.isEmpty {
                    continuation.resume(
                        throwing: NaoMgsError.invalidHeader("File is empty or header line is blank")
                    )
                } else {
                    continuation.resume(returning: firstLine)
                }
            }
        }
    }

    // MARK: - Parsing

    /// Parses a `virus_hits_final.tsv(.gz)` file into an array of virus hits.
    ///
    /// The parser streams the file line-by-line for memory efficiency.
    /// Gzip-compressed files are auto-detected by the `.gz` extension.
    ///
    /// - Parameter url: Path to the virus_hits_final.tsv or .tsv.gz file.
    /// - Returns: Array of parsed virus hits.
    /// - Throws: ``NaoMgsError`` if the file is missing or malformed.
    public func parseVirusHits(
        at url: URL,
        lineProgress: (@Sendable (Int) -> Void)? = nil
    ) async throws -> [NaoMgsVirusHit] {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw NaoMgsError.fileNotFound(url)
        }

        logger.info("Parsing NAO-MGS virus hits from \(url.lastPathComponent)")

        var hits: [NaoMgsVirusHit] = []
        var columnMap: ColumnMap?
        var lineNumber = 0

        for try await line in url.linesAutoDecompressing() {
            lineNumber += 1

            if lineProgress != nil, lineNumber % 1000 == 0 {
                lineProgress?(lineNumber)
            }

            // Skip empty lines
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            // First non-empty line is the header
            if columnMap == nil {
                let headers = trimmed.split(separator: "\t", omittingEmptySubsequences: false)
                    .map { String($0) }
                columnMap = try ColumnMap(headers: headers)
                continue
            }

            // Parse data row
            let fields = trimmed.split(separator: "\t", omittingEmptySubsequences: false)
                .map { String($0) }

            guard let map = columnMap else { continue }

            // Require at least enough fields for the required columns
            let minFields = max(map.sample, map.seqId, map.taxId) + 1
            guard fields.count >= minFields else {
                logger.warning("Skipping line \(lineNumber): only \(fields.count) fields, need \(minFields)")
                continue
            }

            let taxIdStr = fields[map.taxId]
            guard let taxId = Int(taxIdStr) else {
                // Some rows may have "NA" for taxonomy -- skip them
                if taxIdStr != "NA" {
                    logger.warning("Skipping line \(lineNumber): invalid taxid '\(taxIdStr)'")
                }
                continue
            }

            // One hit for each placed mate, decided as `NaoMgsDatabase.createStreaming` decides it, so every route
            // counts what the app counts (ruling W2-BIO R-3, NAOMGS-PARSER-DROPS-SECOND-MATE). A mate is placed when
            // its sequence is not empty or NA and its start parses (0 is a start). NAO-MGS writes NA for a mate that
            // did not pass its alignment filters, and a row whose only placed mate is the second is kept.
            let readSeq = naoStringField(fields, map.readSequence)
            let readSeqRev = naoStringField(fields, map.readSequenceRev)
            let r1Placed = !readSeq.isEmpty && readSeq != "NA"
                && (map.refStart == nil || naoParsedIntField(fields, map.refStart) != nil)
            let r2Placed = !readSeqRev.isEmpty && readSeqRev != "NA" && naoParsedIntField(fields, map.refStartRev) != nil
            let bitScore = naoDoubleField(fields, map.bitScore)
            let pident = naoDoubleField(fields, map.percentIdentity)

            func mateHit(
                seq: String, qual: String, start: Int, end: Int, cigar: String, score: Double, edit: Int, qLen: Int,
                rc: Int?, queryStart: Int = 0, queryEnd: Int = 0
            ) -> NaoMgsVirusHit {
                let length = qLen > 0 ? qLen : seq.count
                let rcStr = naoStringField(fields, rc).lowercased()
                return NaoMgsVirusHit(
                    sample: fields[map.sample],
                    seqId: fields[map.seqId],
                    taxId: taxId,
                    bestAlignmentScore: score,
                    // Where the file gives no CIGAR, a full-length match, as the streaming import takes it.
                    cigar: cigar.isEmpty || cigar == "NA" ? "\(length)M" : cigar,
                    queryStart: queryStart,
                    queryEnd: queryEnd,
                    refStart: start,
                    refEnd: end,
                    readSequence: seq,
                    readQuality: qual,
                    subjectSeqId: naoStringField(fields, map.subjectSeqId),
                    subjectTitle: naoStringField(fields, map.subjectTitle),
                    // The alignment score stands in for the bit score when the file has none (v2).
                    bitScore: bitScore > 0 ? bitScore : score,
                    eValue: naoDoubleField(fields, map.eValue),
                    // v1 gives pident, and v2 derives it from the edit distance: (1 - edit / length) * 100.
                    percentIdentity: pident > 0 ? pident : (length > 0 ? max(0, (1.0 - Double(edit) / Double(length)) * 100.0) : 0),
                    editDistance: edit,
                    fragmentLength: naoIntField(fields, map.fragmentLength),
                    isReverseComplement: rcStr == "true" || rcStr == "1",
                    pairStatus: naoStringField(fields, map.pairStatus),
                    queryLength: length
                )
            }
            if r1Placed {
                hits.append(mateHit(
                    seq: readSeq, qual: naoStringField(fields, map.readQuality),
                    start: naoIntField(fields, map.refStart), end: naoIntField(fields, map.refEnd),
                    cigar: naoStringField(fields, map.cigar), score: naoDoubleField(fields, map.bestAlignmentScore),
                    edit: naoIntField(fields, map.editDistance), qLen: naoIntField(fields, map.queryLen), rc: map.queryRC,
                    queryStart: naoIntField(fields, map.queryStart), queryEnd: naoIntField(fields, map.queryEnd)
                ))
            }
            if r2Placed {
                hits.append(mateHit(
                    seq: readSeqRev, qual: naoStringField(fields, map.readQualityRev),
                    start: naoIntField(fields, map.refStartRev), end: 0,
                    cigar: "", score: naoDoubleField(fields, map.bestAlignmentScoreRev),
                    edit: naoIntField(fields, map.editDistanceRev), qLen: naoIntField(fields, map.queryLenRev),
                    rc: map.queryRCRev
                ))
            }
        }

        lineProgress?(lineNumber)
        logger.info("Parsed \(hits.count) virus hits from \(url.lastPathComponent)")
        return hits
    }

    /// Loads a complete NAO-MGS result set from a directory.
    ///
    /// Searches for `virus_hits_final.tsv.gz` (or `.tsv`) in the directory,
    /// parses it, and aggregates results by taxon.
    ///
    /// - Parameters:
    ///   - directory: Path to the NAO-MGS output directory.
    ///   - sampleName: Sample name override. If nil, derived from the first hit.
    /// - Returns: Aggregated ``NaoMgsResult``.
    /// - Throws: ``NaoMgsError`` if no result files are found.
    public func loadResults(
        from directory: URL,
        sampleName: String? = nil,
        lineProgress: (@Sendable (Int) -> Void)? = nil
    ) async throws -> NaoMgsResult {
        let fm = FileManager.default

        // If the user passed a file directly (not a directory), use it
        var isDir: ObjCBool = false
        let virusHitsFile: URL
        if fm.fileExists(atPath: directory.path, isDirectory: &isDir), !isDir.boolValue {
            // It's a file, not a directory
            virusHitsFile = directory
        } else {
            // Search for virus_hits files in the directory
            // Try standard name first, then any *virus_hits*.tsv.gz pattern
            let candidates = [
                directory.appendingPathComponent("virus_hits_final.tsv.gz"),
                directory.appendingPathComponent("virus_hits_final.tsv"),
            ]

            if let found = candidates.first(where: { fm.fileExists(atPath: $0.path) }) {
                virusHitsFile = found
            } else if let contents = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil),
                      let match = contents.first(where: {
                          let name = $0.lastPathComponent.lowercased()
                          return name.contains("virus_hits") && (name.hasSuffix(".tsv") || name.hasSuffix(".tsv.gz"))
                      }) {
                virusHitsFile = match
            } else {
                throw NaoMgsError.missingResultFiles(directory)
            }
        }

        let hits = try await parseVirusHits(at: virusHitsFile, lineProgress: lineProgress)

        let resolvedSampleName = sampleName
            ?? hits.first?.sample
            ?? directory.lastPathComponent

        let summaries = aggregateByTaxon(hits)

        return NaoMgsResult(
            virusHits: hits,
            taxonSummaries: summaries,
            totalHitReads: hits.count,
            sampleName: resolvedSampleName,
            sourceDirectory: directory,
            virusHitsFile: virusHitsFile
        )
    }

    // MARK: - Aggregation

    /// Aggregates virus hits by taxonomy ID into per-taxon summaries.
    ///
    /// - Parameter hits: Array of virus hits to aggregate.
    /// - Returns: Array of taxon summaries sorted by hit count descending.
    public func aggregateByTaxon(_ hits: [NaoMgsVirusHit]) -> [NaoMgsTaxonSummary] {
        // Group by taxId
        var groups: [Int: [NaoMgsVirusHit]] = [:]
        for hit in hits {
            groups[hit.taxId, default: []].append(hit)
        }

        let summaries: [NaoMgsTaxonSummary] = groups.map { taxId, taxHits in
            // Use explicit percentIdentity when available (v1 format); otherwise
            // derive from edit distance: identity = (1 - editDist/queryLen) * 100.
            let totalIdentity = taxHits.reduce(0.0) { sum, hit in
                if hit.percentIdentity > 0 { return sum + hit.percentIdentity }
                let len = hit.queryLength > 0 ? hit.queryLength : hit.readSequence.count
                guard len > 0 else { return sum }
                return sum + max(0, (1.0 - Double(hit.editDistance) / Double(len)) * 100.0)
            }
            let totalBitScore = taxHits.reduce(0.0) { $0 + $1.bitScore }
            let totalEditDistance = taxHits.reduce(0) { $0 + $1.editDistance }
            let accessions = Array(Set(taxHits.map(\.subjectSeqId).filter { !$0.isEmpty })).sorted()
            let duplicateCount = estimatePCRDuplicateCount(for: taxHits)

            // Derive the organism name from the first subject title.
            // NAO-MGS stitle often has the format "Accession Description Species"
            let name = taxHits.first?.subjectTitle ?? "Unknown (taxid: \(taxId))"

            return NaoMgsTaxonSummary(
                taxId: taxId,
                name: name,
                hitCount: taxHits.count,
                avgIdentity: taxHits.isEmpty ? 0 : totalIdentity / Double(taxHits.count),
                avgBitScore: taxHits.isEmpty ? 0 : totalBitScore / Double(taxHits.count),
                avgEditDistance: taxHits.isEmpty ? 0 : Double(totalEditDistance) / Double(taxHits.count),
                accessions: accessions,
                pcrDuplicateCount: duplicateCount
            )
        }

        return summaries.sorted { $0.hitCount > $1.hitCount }
    }

    /// Estimates PCR duplicates from NAO-MGS hits by grouping identical alignments.
    ///
    /// Uses the same basic heuristic as miniBAM duplicate visualization:
    /// alignments with identical accession/start/end/strand are considered
    /// duplicates, and all but one in each group are counted as PCR dups.
    private func estimatePCRDuplicateCount(for hits: [NaoMgsVirusHit]) -> Int {
        guard !hits.isEmpty else { return 0 }

        var groups: [String: Int] = [:]
        for hit in hits {
            let strand = hit.isReverseComplement ? "R" : "F"
            let readLength = hit.queryLength > 0 ? hit.queryLength : max(0, hit.readSequence.count)
            let inferredRefEnd = max(hit.refEnd, hit.refStart + max(1, readLength))
            let key = "\(hit.subjectSeqId)|\(hit.refStart)|\(inferredRefEnd)|\(strand)"
            groups[key, default: 0] += 1
        }

        return groups.values.reduce(0) { sum, count in
            sum + max(0, count - 1)
        }
    }

}

// MARK: - Field Helpers (module-internal, used by NaoMgsDatabase.createStreaming)

/// Safely extracts a string field from the row, returning empty string if missing.
func naoStringField(_ fields: [String], _ index: Int?) -> String {
    guard let idx = index, idx < fields.count else { return "" }
    return fields[idx]
}

/// Extracts an integer field, returning nil if missing, empty, `NA` or not a whole number.
/// A start of 0 is a value (the first base), so a caller that asks whether a mate has a start tests this and not `naoIntField`.
func naoParsedIntField(_ fields: [String], _ index: Int?) -> Int? {
    guard let idx = index, idx < fields.count else { return nil }
    return Int(fields[idx])
}

/// Safely extracts an integer field, returning 0 if missing or unparseable.
func naoIntField(_ fields: [String], _ index: Int?) -> Int {
    naoParsedIntField(fields, index) ?? 0
}

/// Safely extracts a double field, returning 0.0 if missing or unparseable.
func naoDoubleField(_ fields: [String], _ index: Int?) -> Double {
    guard let idx = index, idx < fields.count else { return 0.0 }
    return Double(fields[idx]) ?? 0.0
}

// MARK: - Substring Overloads (zero-copy for streaming import)

/// Safely extracts a string field from a Substring array.
func naoStringField(_ fields: [Substring], _ index: Int?) -> String {
    guard let idx = index, idx < fields.count else { return "" }
    return String(fields[idx])
}

/// Extracts an integer field from a Substring array, returning nil if missing, empty, `NA` or not a whole number.
func naoParsedIntField(_ fields: [Substring], _ index: Int?) -> Int? {
    guard let idx = index, idx < fields.count else { return nil }
    return Int(fields[idx])
}

/// Safely extracts an integer field from a Substring array.
func naoIntField(_ fields: [Substring], _ index: Int?) -> Int {
    naoParsedIntField(fields, index) ?? 0
}

/// Safely extracts a double field from a Substring array.
func naoDoubleField(_ fields: [Substring], _ index: Int?) -> Double {
    guard let idx = index, idx < fields.count else { return 0.0 }
    return Double(fields[idx]) ?? 0.0
}
