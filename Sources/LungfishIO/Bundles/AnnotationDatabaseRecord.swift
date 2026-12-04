// AnnotationDatabaseRecord.swift - SQLite-backed annotation metadata database
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import SQLite3
import os.log

// MARK: - AnnotationDatabaseRecord

/// A single annotation record from the SQLite database.
public struct AnnotationDatabaseRecord: Sendable {
    public let rowID: Int64?
    public let name: String
    public let type: String
    public let chromosome: String
    public let start: Int
    public let end: Int
    public let strand: String
    /// GFF3 attributes string (semicolon-delimited key=value pairs), if available.
    public let attributes: String?
    /// Number of blocks (BED12 column 9). Nil for single-interval features.
    public let blockCount: Int?
    /// Comma-separated block sizes (BED12 column 10), e.g. "120,300,200".
    public let blockSizes: String?
    /// Comma-separated block starts relative to `start` (BED12 column 11), e.g. "0,500,2000".
    public let blockStarts: String?
    /// Gene name extracted from the GFF3 `gene` attribute, for cross-feature search.
    public let geneName: String?

    public init(rowID: Int64? = nil, name: String, type: String, chromosome: String, start: Int, end: Int, strand: String, attributes: String? = nil, blockCount: Int? = nil, blockSizes: String? = nil, blockStarts: String? = nil, geneName: String? = nil) {
        self.rowID = rowID
        self.name = name
        self.type = type
        self.chromosome = chromosome
        self.start = start
        self.end = end
        self.strand = strand
        self.attributes = attributes
        self.blockCount = blockCount
        self.blockSizes = blockSizes
        self.blockStarts = blockStarts
        self.geneName = geneName
    }
}

// MARK: - AnnotationDatabaseRecord → SequenceAnnotation

extension AnnotationDatabaseRecord {
    /// The phase of a CDS row's first base in transcription order, the one reader of the stored phase (BIO ruling on
    /// lane 13.65 R3, ARCH 1). In order it is the import's `lungfish_cds_phase`, then for a row of one block its own
    /// column 8 (`lungfish_gff_phase`), then GenBank's `codon_start` less 1, each only when it gives 0, 1 or 2. A merged
    /// row of a database built before the key reads nil, since its `lungfish_gff_phase` is the first line's in file
    /// order and not the 5' one (ARCH 4). Nil for any type but CDS.
    public var fivePrimePhase: Int? {
        guard AnnotationType.from(rawString: type) == .cds, let attributes else { return nil }
        let pairs = AnnotationDatabase.parseAttributes(attributes)
        func phase(_ key: String, less: Int = 0) -> Int? {
            guard let value = pairs[key].flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }) else { return nil }
            return (0...2).contains(value - less) ? value - less : nil
        }
        if let stored = phase(GFF3ExportIdentifiers.cdsPhaseKey) { return stored }
        if (blockCount ?? 1) <= 1, let own = phase(GFF3ExportIdentifiers.phaseKey) { return own }
        return phase("codon_start", less: 1)
    }

    /// The type a stored type string gives an annotation, and the string to keep. A string that
    /// `AnnotationType.from(rawString:)` lists gives its case and nothing to keep. Any other string (misc_RNA, lnc_RNA,
    /// snRNA, rep_origin, LTR and the like) gives `.misc_feature`, the INSDC generic and the fallback of `GenBankReader`,
    /// and the string, which the exporters write as it was stored. The fallback was `.gene`, so an export wrote these
    /// features as genes, with no word (BIO-MISC-RNA-AS-GENE-17R).
    public static func annotationType(forStoredType stored: String) -> (type: AnnotationType, rawType: String?) {
        guard let listed = AnnotationType.from(rawString: stored) else { return (.misc_feature, stored) }
        return (listed, nil)
    }

    /// Converts this database record to a `SequenceAnnotation` for rendering.
    ///
    /// Block data (blockCount/blockSizes/blockStarts) is used to create multi-interval
    /// annotations for discontinuous features (e.g., mRNA with exons). When block data
    /// is absent (v2 schema or single-interval features), a single interval is created.
    ///
    /// - Parameter trackID: The id of the manifest track whose database holds the record. When given it is set as the
    ///   `annotation_db_track_id` qualifier, which names the database of a row (the GFF3 export reads it).
    public func toAnnotation(trackID: String? = nil) -> SequenceAnnotation {
        let (annotationType, rawType) = Self.annotationType(forStoredType: type)

        let strandValue: Strand
        switch strand {
        case "+": strandValue = .forward
        case "-": strandValue = .reverse
        default: strandValue = .unknown
        }

        // Build intervals from BED12 block data if available. A row an import stored before it refused negative spans
        // reads clamped, since `AnnotationInterval.init` stops the process on a start below 0 or an end before the start:
        // the span starts at 0 or later and ends at its start or later, and in a block list with a block that starts
        // below 0 or has a size below 0 each block reads cut at 0 and a block left empty is dropped, so no base the row
        // does not name reads as part of the feature (ANNOTATION-RECORD-NEGATIVE-SPAN-TRAP).
        let spanStart = max(0, start), spanEnd = max(max(0, start), end)
        var intervals: [AnnotationInterval]
        if let bc = blockCount, bc > 1,
           let sizes = blockSizes, let starts = blockStarts {
            let sizeArr = sizes.split(separator: ",").compactMap { Int($0) }
            let startArr = starts.split(separator: ",").compactMap { Int($0) }
            if sizeArr.count >= bc && startArr.count >= bc
                && (0..<bc).allSatisfy({ start + startArr[$0] >= 0 && sizeArr[$0] >= 0 }) {
                intervals = (0..<bc).map { i in
                    AnnotationInterval(
                        start: start + startArr[i],
                        end: start + startArr[i] + sizeArr[i]
                    )
                }
            } else if sizeArr.count >= bc && startArr.count >= bc {
                let cut = (0..<bc).compactMap { i -> AnnotationInterval? in
                    let blockStart = max(0, start + startArr[i]), blockEnd = start + startArr[i] + sizeArr[i]
                    return blockEnd > blockStart ? AnnotationInterval(start: blockStart, end: blockEnd) : nil
                }
                intervals = cut.isEmpty ? [AnnotationInterval(start: spanStart, end: spanEnd)] : cut
            } else {
                intervals = [AnnotationInterval(start: spanStart, end: spanEnd)]
            }
        } else {
            intervals = [AnnotationInterval(start: spanStart, end: spanEnd)]
        }

        // Parse qualifiers from GFF3-style attributes
        var qualifiers: [String: AnnotationQualifier] = [:]
        if let attrs = attributes {
            for pair in attrs.split(separator: ";") {
                let kv = pair.split(separator: "=", maxSplits: 1)
                if kv.count == 2 {
                    let key = String(kv[0])
                    let value = String(kv[1]).removingPercentEncoding ?? String(kv[1])
                    qualifiers[key] = AnnotationQualifier(value)
                }
            }
        }

        // A GenBank row whose location text names the same spans as its blocks reloads its parts in the order the reader
        // stored them, so it reads as the record did (docs/formats/genbank-locations.md, "The annotation database"). A
        // row whose blocks were clipped, or whose text the reader refuses alone, keeps ascending blocks. A part on another
        // strand than the row's, as in a mixed-strand CDS whose row says ".", keeps its own strand
        // (BUNDLE-RELOAD-MIXED-STRAND-PARTS-ONE-STRAND).
        var fivePrimeIndex: Int?
        if intervals.count > 1,
           let text = qualifiers[GenBankReader.rawLocationQualifierKey]?.firstValue?.filter({ !$0.isWhitespace }),
           let stored = (try? GenBankReader.parseLocation(text, lineNumber: 0).0)
               ?? (try? GenBankReader.parseLocation(text, lineNumber: 0, circularLength: intervals.map(\.end).max()).0),
           stored.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }).map({ [$0.start, $0.end] })
               == intervals.map({ [$0.start, $0.end] }) {
            intervals = stored.map {
                AnnotationInterval(start: $0.start, end: $0.end, strand: $0.strand == strandValue ? nil : $0.strand)
            }
            fivePrimeIndex = text.hasPrefix("complement(") ? intervals.count - 1 : 0
        }

        // The 5' phase goes on the interval first in reading order, where `GenBankReader` puts `/codon_start` and
        // `TranslationEngine` reads it, and every other interval keeps none (BIO ruling on lane 13.65 R3). On ascending
        // blocks that is the lowest on plus and the highest on minus.
        if let phase = fivePrimePhase,
           let first = fivePrimeIndex ?? (strandValue == .reverse
               ? intervals.indices.max(by: { intervals[$0].start < intervals[$1].start })
               : intervals.indices.min(by: { intervals[$0].start < intervals[$1].start })) {
            intervals[first].phase = phase
        }
        // A type the enum does not list keeps its stored string, unless the stored attributes hold a raw type already.
        if let rawType, qualifiers[GenBankReader.rawFeatureTypeQualifierKey] == nil {
            qualifiers[GenBankReader.rawFeatureTypeQualifierKey] = AnnotationQualifier(rawType)
        }
        if let rowID {
            qualifiers[GFF3ExportIdentifiers.rowIDKey] = AnnotationQualifier(String(rowID))
        }
        if let trackID {
            qualifiers[GFF3ExportIdentifiers.trackIDKey] = AnnotationQualifier(trackID)
        }
        if let geneName, qualifiers["gene_name"] == nil {
            qualifiers["gene_name"] = AnnotationQualifier(geneName)
        }

        return SequenceAnnotation(
            type: annotationType,
            name: name,
            chromosome: chromosome,
            intervals: intervals,
            strand: strandValue,
            qualifiers: qualifiers
        )
    }
}

// MARK: - Coordinate Transformation for Extraction

extension AnnotationDatabaseRecord {

    /// Transforms this record's coordinates from source chromosome space to
    /// extracted sequence space.
    ///
    /// Handles single-interval and multi-block (BED12) annotations. Clips intervals
    /// to the extraction region boundaries. Returns nil if the annotation is fully
    /// outside the extraction region after clipping.
    ///
    /// - Parameters:
    ///   - extractionStart: Effective start of the extraction region (0-based inclusive)
    ///   - extractionEnd: Effective end of the extraction region (0-based exclusive)
    ///   - isReverseComplement: Whether the extracted sequence was reverse-complemented
    ///   - newChromosome: Chromosome name in the new bundle (from .fai)
    /// - Returns: A new record with transformed coordinates, or nil if fully clipped away
    public func transformed(
        extractionStart: Int,
        extractionEnd: Int,
        isReverseComplement: Bool,
        newChromosome: String
    ) -> AnnotationDatabaseRecord? {
        // Parse blocks into absolute intervals
        var absoluteBlocks: [(start: Int, end: Int)]
        if let bc = blockCount, bc > 1,
           let sizes = blockSizes, let starts = blockStarts {
            let sizeArr = sizes.split(separator: ",").compactMap { Int($0) }
            let startArr = starts.split(separator: ",").compactMap { Int($0) }
            let count = min(bc, min(sizeArr.count, startArr.count))
            absoluteBlocks = (0..<count).map { i in
                (start: start + startArr[i], end: start + startArr[i] + sizeArr[i])
            }
        } else {
            absoluteBlocks = [(start: start, end: end)]
        }

        // Clip blocks to extraction region
        var clippedBlocks: [(start: Int, end: Int)] = []
        for block in absoluteBlocks {
            let clippedStart = max(block.start, extractionStart)
            let clippedEnd = min(block.end, extractionEnd)
            if clippedEnd > clippedStart {
                clippedBlocks.append((start: clippedStart, end: clippedEnd))
            }
        }

        guard !clippedBlocks.isEmpty else { return nil }

        // Transform to new coordinate system
        var transformedBlocks: [(start: Int, end: Int)]
        let newStrand: String

        if isReverseComplement {
            transformedBlocks = clippedBlocks.map { block in
                (start: extractionEnd - block.end, end: extractionEnd - block.start)
            }
            transformedBlocks.reverse()
            switch strand {
            case "+": newStrand = "-"
            case "-": newStrand = "+"
            default: newStrand = strand
            }
        } else {
            transformedBlocks = clippedBlocks.map { block in
                (start: block.start - extractionStart, end: block.end - extractionStart)
            }
            newStrand = strand
        }

        let newStart = transformedBlocks.map(\.start).min()!
        let newEnd = transformedBlocks.map(\.end).max()!

        // Recompute BED12 block fields relative to newStart
        let newBlockCount: Int?
        let newBlockSizes: String?
        let newBlockStarts: String?

        if transformedBlocks.count > 1 {
            newBlockCount = transformedBlocks.count
            newBlockSizes = transformedBlocks.map { "\($0.end - $0.start)" }.joined(separator: ",") + ","
            newBlockStarts = transformedBlocks.map { "\($0.start - newStart)" }.joined(separator: ",") + ","
        } else {
            newBlockCount = nil
            newBlockSizes = nil
            newBlockStarts = nil
        }

        return AnnotationDatabaseRecord(
            name: name,
            type: type,
            chromosome: newChromosome,
            start: newStart,
            end: newEnd,
            strand: newStrand,
            attributes: attributes,
            blockCount: newBlockCount,
            blockSizes: newBlockSizes,
            blockStarts: newBlockStarts,
            geneName: geneName
        )
    }

    /// Serializes this record as a BED12+ tab-separated line compatible with
    /// `AnnotationDatabase.createFromBED()`.
    ///
    /// Format: chrom, start, end, name, score, strand, thickStart, thickEnd, rgb,
    /// blockCount, blockSizes, blockStarts, type, attributes
    public func toBED12PlusLine() -> String {
        let bc = blockCount ?? 1
        let bs = blockSizes ?? "\(end - start),"
        let bst = blockStarts ?? "0,"

        let fields: [String] = [
            chromosome,
            "\(start)",
            "\(end)",
            name,
            "0",
            strand,
            "\(start)",
            "\(end)",
            "0,0,0",
            "\(bc)",
            bs,
            bst,
            type,
            attributes ?? ""
        ]
        return fields.joined(separator: "\t")
    }
}

// MARK: - Errors

public enum AnnotationDatabaseError: Error, LocalizedError, Sendable {
    case openFailed(String)
    case createFailed(String)
    case invalidSchema(String)
    case queryFailed(String)
    case cancelled
    /// The reference names two or more sequences with this name, so a feature on it has no one sequence.
    case duplicateSequenceName(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "Failed to open annotation database: \(msg)"
        case .createFailed(let msg): return "Failed to create annotation database: \(msg)"
        case .invalidSchema(let msg): return "Invalid annotation database schema: \(msg)"
        case .queryFailed(let msg): return "Failed to query annotation database: \(msg)"
        case .cancelled: return "The annotation database query was cancelled."
        case .duplicateSequenceName(let name):
            return "The reference holds two or more sequences named \"\(name)\", so the annotations cannot be matched to one sequence. "
                + "Import the reference again from a FASTA file in which the first word of each header is unique."
        }
    }
}

extension AnnotationDatabase {
    /// The length of each sequence keyed by its name. A bundle built before the import refused repeated
    /// names can hold one name twice. The first such name that `seqids` uses throws
    /// ``AnnotationDatabaseError/duplicateSequenceName(_:)`` before anything is written. A name no line uses
    /// passes, since a feature on another sequence has one sequence to sit on (REPEATED-NAME-REFUSAL-WORDS d).
    static func uniqueChromosomeSizeMap(_ sizes: [(String, Int64)], seqids: Set<String>) throws -> [String: Int64] {
        var map: [String: Int64] = [:]
        for (name, length) in sizes {
            if map.updateValue(length, forKey: name) != nil, seqids.contains(name) {
                throw AnnotationDatabaseError.duplicateSequenceName(name)
            }
        }
        return map
    }

    /// ``createFromGFF3(gffURL:outputURL:chromosomeSizes:)``, which also returns the lines it skipped because each
    /// repeats an earlier line exactly, so the words can say so (GFF3-IMPORT-SKIPPED-LINES-UNSAID), and the import's
    /// warnings, one for each transcript that set aside exons on another sequence or strand
    /// (GFF3-EXON-CHILDREN-BY-ID-ANY-SEQID).
    public static func createFromGFF3(
        countingRepeatsIn gffURL: URL,
        outputURL: URL,
        chromosomeSizes: [(String, Int64)]? = nil
    ) async throws -> (stored: Int, repeatedLinesSkipped: Int, warnings: [String]) {
        var skipped = 0
        var warnings: [String] = []
        let stored = try await createFromGFF3(
            gffURL: gffURL, outputURL: outputURL, chromosomeSizes: chromosomeSizes, buildPlan: .default,
            repeatedLinesSkipped: { skipped = $0 }, importWarnings: { warnings = $0 }
        )
        return (stored, skipped, warnings)
    }

    /// Whether a GFF3 child on `seqid` and `strand` is one of the parts of a transcript on `transcriptSeqid` and
    /// `transcriptStrand`. A child on another sequence, or on a known strand opposite a known transcript strand, is not, as in
    /// trans-splicing, so it gives the transcript no block, and `transcript` is noted in `setAside` for a warning. A child
    /// with strand `.` is a part (GFF3-EXON-CHILDREN-BY-ID-ANY-SEQID, ruling W3-BIO-A).
    static func keepsPart(
        seqid: String, strand: String, of transcriptSeqid: String, _ transcriptStrand: String,
        named transcript: String, noting setAside: inout [String]
    ) -> Bool {
        let knownStrandsDiffer = strand != "." && transcriptStrand != "." && strand != transcriptStrand
        guard seqid != transcriptSeqid || knownStrandsDiffer else { return true }
        setAside.append(transcript)
        return false
    }

    /// One import warning for each transcript in `transcripts`, once each, in the order first named.
    static func exonsElsewhereWarnings(_ transcripts: [String]) -> [String] {
        var named = Set<String>()
        return transcripts.filter { named.insert($0).inserted }.map {
            "The transcript \($0) has exons on another sequence or strand, as in trans-splicing. LGE builds its blocks "
                + "from the exons on its own sequence and strand, so extract the others on their own."
        }
    }

    /// "1 repeated line skipped" or "<n> repeated lines skipped" for a count above zero, and nil for none.
    public static func repeatedLinesSkippedWords(_ count: Int) -> String? {
        count > 0 ? "\(count) repeated line\(count == 1 ? "" : "s") skipped" : nil
    }
}
