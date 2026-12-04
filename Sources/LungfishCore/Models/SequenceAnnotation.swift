// SequenceAnnotation.swift - Feature annotations with qualifiers
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// A feature annotation on a sequence.
///
/// Annotations represent features like genes, CDS, primers, restriction sites, etc.
/// They support discontinuous features (like intron-containing genes) through
/// multiple intervals.
///
/// ## Example
/// ```swift
/// let annotation = SequenceAnnotation(
///     type: .gene,
///     name: "BRCA1",
///     chromosome: "chr17",
///     intervals: [
///         AnnotationInterval(start: 1000, end: 2000),
///         AnnotationInterval(start: 3000, end: 4000)
///     ],
///     strand: .forward
/// )
/// ```
public struct SequenceAnnotation: Identifiable, Codable, Sendable {
    /// Unique identifier
    public let id: UUID

    /// Type of feature
    public var type: AnnotationType

    /// Feature name
    public var name: String

    /// The chromosome or sequence name this annotation belongs to.
    /// Used to associate annotations with their parent sequence in multi-sequence views.
    public var chromosome: String?

    /// The intervals making up this feature (supports discontinuous features)
    public var intervals: [AnnotationInterval]

    /// Strand orientation
    public var strand: Strand

    /// GFF3/GenBank-style qualifiers
    public var qualifiers: [String: AnnotationQualifier]

    /// Optional custom color for display
    public var color: AnnotationColor?

    /// Optional note or description
    public var note: String?

    /// Parent feature ID (for hierarchical features like gene->mRNA->exon)
    public var parentID: UUID?

    /// Creates a new annotation.
    public init(
        id: UUID = UUID(),
        type: AnnotationType,
        name: String,
        chromosome: String? = nil,
        intervals: [AnnotationInterval],
        strand: Strand = .unknown,
        qualifiers: [String: AnnotationQualifier] = [:],
        color: AnnotationColor? = nil,
        note: String? = nil,
        parentID: UUID? = nil
    ) {
        precondition(!intervals.isEmpty, "Annotation must have at least one interval")
        self.id = id
        self.type = type
        self.name = name
        self.chromosome = chromosome
        // Preserve caller-supplied interval order. For a linear feature
        // this is normally already ascending genomic order, but for a GenBank
        // `join()` location that wraps a circular molecule's origin (for example
        // `join(4000..4200,1..100)`), the caller's order IS transcription order
        // and must not be silently re-sorted into genomic order, which would
        // scramble extraction and translation. Callers that need genomic-ascending
        // order (rendering, BED12/GFF3 block export, bounding-box math) sort
        // locally.
        self.intervals = intervals
        self.strand = strand
        self.qualifiers = qualifiers
        self.color = color
        self.note = note
        self.parentID = parentID
    }

    /// Convenience initializer for single-interval features
    public init(
        id: UUID = UUID(),
        type: AnnotationType,
        name: String,
        chromosome: String? = nil,
        start: Int,
        end: Int,
        strand: Strand = .unknown,
        qualifiers: [String: AnnotationQualifier] = [:],
        color: AnnotationColor? = nil,
        note: String? = nil,
        parentID: UUID? = nil
    ) {
        self.init(
            id: id,
            type: type,
            name: name,
            chromosome: chromosome,
            intervals: [AnnotationInterval(start: start, end: end)],
            strand: strand,
            qualifiers: qualifiers,
            color: color,
            note: note,
            parentID: parentID
        )
    }

    /// The overall bounding region of this annotation
    public var boundingRegion: (start: Int, end: Int) {
        let minStart = intervals.map(\.start).min() ?? 0
        let maxEnd = intervals.map(\.end).max() ?? 0
        return (minStart, maxEnd)
    }

    /// Total length covered by all intervals
    public var totalLength: Int {
        intervals.reduce(0) { $0 + $1.length }
    }

    /// Returns the start position (leftmost coordinate)
    public var start: Int {
        boundingRegion.start
    }

    /// Returns the end position (rightmost coordinate)
    public var end: Int {
        boundingRegion.end
    }

    /// Stable key for per-annotation color overrides, independent of UUID.
    /// Format: `"chrom:start-end:type:name"` — includes type to disambiguate
    /// overlapping features (e.g. a CDS and gene both named "env" at the same locus).
    public var colorOverrideKey: String {
        "\(chromosome ?? ""):\(start)-\(end):\(type.rawValue):\(name)"
    }

    /// Whether this is a discontinuous feature (multiple intervals)
    public var isDiscontinuous: Bool {
        intervals.count > 1
    }

    /// Whether `intervals` are stored in an order that is not genomic-
    /// ascending by start position.
    ///
    /// `SequenceAnnotation.init` preserves caller-supplied interval order
    /// rather than force-sorting it, specifically so an origin-spanning
    /// feature on a circular molecule (GenBank `join(4000..4200,1..100)`) is
    /// not corrupted. By GenBank/GFF3 convention, an ORDINARY linear
    /// feature's location string always lists segments genomic-ascending,
    /// even for a `complement(join(...))` reverse-strand feature (the strand
    /// only affects how the concatenated sequence is later reverse-
    /// complemented, not the order segments are written in). So a stored
    /// order that is NOT genomic-ascending is the signal that a feature wraps
    /// the origin, and its interval order must be used as given rather than
    /// re-sorted by callers that need transcription order
    /// (`TranslationEngine.translateCDS`, `SequenceExtractor`). This must NOT
    /// be confused with "descending order" in general: a descending stored
    /// order does happen to occur for reverse-strand features with only 2
    /// segments where the join text was written descending, but GenBank/GFF3
    /// only ever write ascending, so descending-and-unsorted is exactly the
    /// origin-wrap signal, not a normal case to special-case away.
    public var isOriginSpanning: Bool {
        guard intervals.count > 1 else { return false }
        return !zip(intervals, intervals.dropFirst()).allSatisfy { $0.start <= $1.start }
    }

    /// The qualifier that keeps a GenBank feature's location text as read (`GenBankReader.rawLocationQualifierKey`).
    public static let rawGenBankLocationQualifierKey = "_lf_raw_genbank_location"

    /// The parts from the 5' end of the feature to its 3' end (`docs/formats/genbank-locations.md`).
    ///
    /// When the stored parts are the GenBank location text's parts in its written order, they are in reading order,
    /// reversed under an outermost `complement(`. Otherwise a stored order that is not ascending is the reading order,
    /// and an ascending one reads ascending on plus and descending on minus.
    public var readingOrderIntervals: [AnnotationInterval] {
        // The text sets the order only while the parts are in its written order, as the reader stores them. A
        // database reload gives ascending blocks, which keep the rule below until X1-5 restores the stored order.
        if let text = qualifier(Self.rawGenBankLocationQualifierKey)?.filter({ !$0.isWhitespace }),
           let spans = Self.genBankSpans(text), spans.count == intervals.count,
           zip(spans, intervals).allSatisfy({ span, part in span[0] == part.start && (span[1] == part.end || span[1] < 0) }) {
            return text.hasPrefix("complement(") ? intervals.reversed() : intervals
        }
        if isOriginSpanning { return intervals }
        let ascending = intervals.sorted { $0.start < $1.start }
        return strand == .reverse ? ascending.reversed() : ascending
    }

    /// The 0-based half-open spans a GenBank location names, as the reader stores them, or nil for a form it cannot name.
    /// A span that ends before it starts, such as `16..5`, crosses the origin of a circular record: it names the part
    /// from its start to the record's end, whose end is -1 here, then the part from the record's start to its end.
    private static func genBankSpans(_ text: String) -> [[Int]]? {
        var tokens = text.replacingOccurrences(of: "<", with: "").replacingOccurrences(of: ">", with: "")
        for word in ["complement", "join", "order", "(", ")"] {
            tokens = tokens.replacingOccurrences(of: word, with: ",")
        }
        var spans: [[Int]] = []
        for token in tokens.split(separator: ",") {
            let ends = token.components(separatedBy: "..").flatMap { $0.components(separatedBy: "^") }
            guard ends.count <= 2, let first = Int(ends[0]), let last = Int(ends[ends.count - 1]) else { return nil }
            spans += first > last ? [[first - 1, -1], [0, last]] : [[first - 1, last]]
        }
        return spans
    }

    /// Checks if this annotation overlaps a given range
    public func overlaps(start: Int, end: Int) -> Bool {
        for interval in intervals {
            if interval.start < end && interval.end > start {
                return true
            }
        }
        return false
    }

    /// Returns a qualifier value by key
    public func qualifier(_ key: String) -> String? {
        qualifiers[key]?.firstValue
    }

    /// Returns all values for a qualifier key (qualifiers can be multi-valued)
    public func qualifierValues(_ key: String) -> [String] {
        qualifiers[key]?.values ?? []
    }

    /// Checks if this annotation belongs to a sequence with the given name.
    /// Matches if the chromosome field equals the sequence name, or if chromosome is nil.
    public func belongsToSequence(named sequenceName: String) -> Bool {
        guard let chromosome = chromosome else {
            // If no chromosome is specified, annotation applies to all sequences
            return true
        }
        return chromosome == sequenceName
    }
}

// MARK: - AnnotationInterval

/// A single interval within an annotation (e.g., an exon).
public struct AnnotationInterval: Codable, Sendable, Comparable {
    /// Start position (0-based, inclusive)
    public let start: Int

    /// End position (0-based, exclusive)
    public let end: Int

    /// Optional phase for CDS features (0, 1, or 2)
    public var phase: Int?

    /// Optional strand for this interval when a feature has mixed nested location strands.
    public var strand: Strand?

    public init(start: Int, end: Int, phase: Int? = nil) {
        self.init(start: start, end: end, phase: phase, strand: nil)
    }

    public init(start: Int, end: Int, phase: Int? = nil, strand: Strand?) {
        precondition(start >= 0, "Start must be non-negative")
        precondition(end >= start, "End must be >= start")
        self.start = start
        self.end = end
        self.phase = phase
        self.strand = strand
    }

    /// Length of this interval
    public var length: Int {
        end - start
    }

    public static func < (lhs: AnnotationInterval, rhs: AnnotationInterval) -> Bool {
        if lhs.start != rhs.start {
            return lhs.start < rhs.start
        }
        return lhs.end < rhs.end
    }
}

// MARK: - AnnotationType

/// Types of sequence features
public enum AnnotationType: String, Codable, Sendable, CaseIterable {
    // Gene structure
    case gene
    case mRNA
    case transcript
    case exon
    case intron
    case cds = "CDS"
    case orf = "ORF"
    case translation
    case utr5 = "5'UTR"
    case utr3 = "3'UTR"

    // RNA features
    case tRNA
    case rRNA

    // Regulatory
    case promoter
    case enhancer
    case silencer
    case terminator
    case polyASignal = "polyA_signal"
    case regulatory
    case ncRNA

    // Primers and PCR
    case primer
    case primerPair = "primer_pair"
    case amplicon

    // Restriction sites
    case restrictionSite = "restriction_site"

    // Variation
    case snp = "SNP"
    case variation
    case insertion
    case deletion

    // Structural
    case repeatRegion = "repeat_region"
    case stem_loop
    case misc_feature
    case pseudogene
    case mobileElement = "mobile_element"

    // Protein processing
    case mat_peptide
    case sig_peptide
    case transit_peptide

    // Binding
    case misc_binding
    case protein_bind

    // Assembly
    case contig
    case gap
    case scaffold

    // Misc
    case region
    case source
    case custom

    // FASTQ read-level annotations
    case barcode5p = "barcode_5p"
    case barcode3p = "barcode_3p"
    case adapter5p = "adapter_5p"
    case adapter3p = "adapter_3p"
    case primer5p = "primer_5p"
    case primer3p = "primer_3p"
    case trimQuality = "trim_quality"
    case trimFixed = "trim_fixed"
    case orientMarker = "orient_marker"
    case umiRegion = "umi_region"
    case contaminantMatch = "contaminant_match"

    /// Default color for this annotation type
    public var defaultColor: AnnotationColor {
        switch self {
        case .gene: return AnnotationColor(red: 0.2, green: 0.6, blue: 0.8)       // Blue
        case .mRNA: return AnnotationColor(red: 0.2, green: 0.5, blue: 0.9)       // Darker blue
        case .transcript: return AnnotationColor(red: 0.4, green: 0.4, blue: 0.7) // Muted indigo
        case .cds: return AnnotationColor(red: 0.8, green: 0.4, blue: 0.2)        // Orange
        case .orf: return AnnotationColor(red: 0.1, green: 0.55, blue: 0.25)       // Deep green
        case .translation: return AnnotationColor(red: 0.65, green: 0.25, blue: 0.75) // Violet
        case .exon: return AnnotationColor(red: 0.6, green: 0.6, blue: 0.2)       // Yellow-green
        case .intron: return AnnotationColor(red: 0.6, green: 0.5, blue: 0.4)     // Tan
        case .utr5, .utr3: return AnnotationColor(red: 0.7, green: 0.3, blue: 0.3) // Muted red
        case .tRNA: return AnnotationColor(red: 0.2, green: 0.7, blue: 0.6)       // Cyan-teal
        case .rRNA: return AnnotationColor(red: 0.4, green: 0.6, blue: 0.8)       // Sky blue
        case .region: return AnnotationColor(red: 0.55, green: 0.5, blue: 0.45)   // Warm neutral
        case .promoter: return AnnotationColor(red: 0.9, green: 0.6, blue: 0.1)   // Gold
        case .enhancer: return AnnotationColor(red: 0.85, green: 0.7, blue: 0.2)  // Amber
        case .silencer: return AnnotationColor(red: 0.7, green: 0.5, blue: 0.2)   // Brown-gold
        case .terminator: return AnnotationColor(red: 0.6, green: 0.4, blue: 0.3) // Brown
        case .polyASignal: return AnnotationColor(red: 0.8, green: 0.55, blue: 0.15) // Dark gold
        case .regulatory: return AnnotationColor(red: 0.95, green: 0.5, blue: 0.1) // Bright orange
        case .ncRNA: return AnnotationColor(red: 0.3, green: 0.7, blue: 0.5)      // Teal-green
        case .primer, .primerPair: return AnnotationColor(red: 0.2, green: 0.8, blue: 0.2)
        case .restrictionSite: return AnnotationColor(red: 0.8, green: 0.2, blue: 0.2)
        case .snp, .variation: return AnnotationColor(red: 0.8, green: 0.2, blue: 0.8)
        case .insertion: return AnnotationColor(red: 0.2, green: 0.7, blue: 0.3)  // Green
        case .deletion: return AnnotationColor(red: 0.9, green: 0.3, blue: 0.3)   // Red
        case .repeatRegion: return AnnotationColor(red: 0.6, green: 0.3, blue: 0.6) // Purple
        case .stem_loop: return AnnotationColor(red: 0.5, green: 0.6, blue: 0.4)  // Sage
        case .misc_feature: return AnnotationColor(red: 0.55, green: 0.55, blue: 0.55) // Medium gray
        case .pseudogene: return AnnotationColor(red: 0.5, green: 0.5, blue: 0.65) // Slate blue
        case .mobileElement: return AnnotationColor(red: 0.7, green: 0.4, blue: 0.7) // Orchid
        case .mat_peptide: return AnnotationColor(red: 0.7, green: 0.2, blue: 0.5) // Magenta
        case .sig_peptide: return AnnotationColor(red: 0.5, green: 0.8, blue: 0.3) // Lime green
        case .transit_peptide: return AnnotationColor(red: 0.3, green: 0.5, blue: 0.7) // Steel blue
        case .misc_binding: return AnnotationColor(red: 0.6, green: 0.4, blue: 0.8) // Lavender
        case .protein_bind: return AnnotationColor(red: 0.4, green: 0.3, blue: 0.7) // Dark lavender
        case .amplicon: return AnnotationColor(red: 0.3, green: 0.6, blue: 0.3)    // Forest green
        case .contig: return AnnotationColor(red: 0.45, green: 0.45, blue: 0.55)  // Cool gray
        case .gap: return AnnotationColor(red: 0.6, green: 0.6, blue: 0.6)        // Light gray
        case .scaffold: return AnnotationColor(red: 0.5, green: 0.45, blue: 0.4)  // Warm gray
        case .source: return AnnotationColor(red: 0.4, green: 0.4, blue: 0.4)     // Dark gray
        case .custom: return AnnotationColor(red: 0.5, green: 0.5, blue: 0.5)     // Gray
        // FASTQ read-level annotations — distinct from genomic annotation colors
        case .barcode5p: return AnnotationColor(red: 0.0, green: 0.75, blue: 0.65)   // Teal
        case .barcode3p: return AnnotationColor(red: 0.0, green: 0.6, blue: 0.55)    // Dark teal
        case .adapter5p: return AnnotationColor(red: 0.95, green: 0.45, blue: 0.0)   // Vivid orange
        case .adapter3p: return AnnotationColor(red: 0.85, green: 0.35, blue: 0.0)   // Dark orange
        case .primer5p: return AnnotationColor(red: 0.1, green: 0.7, blue: 0.1)      // Green
        case .primer3p: return AnnotationColor(red: 0.0, green: 0.55, blue: 0.05)    // Dark green
        case .trimQuality: return AnnotationColor(red: 0.75, green: 0.75, blue: 0.0)  // Yellow
        case .trimFixed: return AnnotationColor(red: 0.65, green: 0.65, blue: 0.15)   // Olive
        case .orientMarker: return AnnotationColor(red: 0.6, green: 0.2, blue: 0.8)   // Purple
        case .umiRegion: return AnnotationColor(red: 0.9, green: 0.1, blue: 0.6)      // Hot pink
        case .contaminantMatch: return AnnotationColor(red: 0.9, green: 0.1, blue: 0.1) // Bright red
        }
    }
}

extension AnnotationType {
    /// Maps a raw type string (from GenBank/GFF3/SQLite) to an AnnotationType.
    /// Handles case-insensitive matching and common GenBank feature type names.
    public static func from(rawString: String) -> AnnotationType? {
        // Try exact rawValue match first
        if let exact = AnnotationType(rawValue: rawString) { return exact }
        // Case-insensitive match for all known types
        switch rawString.lowercased() {
        case "gene": return .gene
        case "mrna": return .mRNA
        case "transcript": return .transcript
        case "exon": return .exon
        case "intron": return .intron
        case "cds", "coding_sequence": return .cds
        case "orf": return .orf
        case "translation": return .translation
        case "5'utr", "five_prime_utr": return .utr5
        case "3'utr", "three_prime_utr": return .utr3
        case "trna": return .tRNA
        case "rrna": return .rRNA
        case "promoter": return .promoter
        case "enhancer": return .enhancer
        case "silencer": return .silencer
        case "terminator": return .terminator
        case "polya_signal": return .polyASignal
        case "primer", "primer_bind": return .primer
        case "primer_pair": return .primerPair
        case "amplicon": return .amplicon
        case "restriction_site": return .restrictionSite
        case "snp": return .snp
        case "variation": return .variation
        case "insertion": return .insertion
        case "deletion": return .deletion
        case "repeat_region": return .repeatRegion
        case "stem_loop": return .stem_loop
        case "misc_feature": return .misc_feature
        case "pseudogene": return .pseudogene
        case "mobile_element", "transposon": return .mobileElement
        case "contig": return .contig
        case "gap": return .gap
        case "scaffold": return .scaffold
        case "region": return .region
        case "source": return .source
        case "mat_peptide": return .mat_peptide
        case "sig_peptide": return .sig_peptide
        case "transit_peptide": return .transit_peptide
        case "regulatory": return .regulatory
        case "ncrna": return .ncRNA
        case "misc_binding": return .misc_binding
        case "protein_bind": return .protein_bind
        // FASTQ read-level annotation types
        case "barcode_5p": return .barcode5p
        case "barcode_3p": return .barcode3p
        case "adapter_5p": return .adapter5p
        case "adapter_3p": return .adapter3p
        case "primer_5p": return .primer5p
        case "primer_3p": return .primer3p
        case "trim_quality": return .trimQuality
        case "trim_fixed": return .trimFixed
        case "orient_marker": return .orientMarker
        case "umi_region": return .umiRegion
        case "contaminant_match": return .contaminantMatch
        default: return nil
        }
    }
}

// MARK: - AnnotationQualifier

/// A qualifier value (can be single or multi-valued).
public struct AnnotationQualifier: Codable, Sendable {
    public let values: [String]

    public init(_ value: String) {
        self.values = [value]
    }

    public init(_ values: [String]) {
        self.values = values
    }

    public var firstValue: String? {
        values.first
    }

    public var isSingleValued: Bool {
        values.count == 1
    }
}

// MARK: - AnnotationColor

/// RGB color for annotation display.
public struct AnnotationColor: Codable, Sendable, Hashable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = max(0, min(1, red))
        self.green = max(0, min(1, green))
        self.blue = max(0, min(1, blue))
        self.alpha = max(0, min(1, alpha))
    }

    /// Creates a color from a hex string (e.g., "#FF5500" or "FF5500")
    public init?(hex: String) {
        var hexString = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if hexString.hasPrefix("#") {
            hexString.removeFirst()
        }

        guard hexString.count == 6,
              let value = UInt32(hexString, radix: 16) else {
            return nil
        }

        self.red = Double((value >> 16) & 0xFF) / 255.0
        self.green = Double((value >> 8) & 0xFF) / 255.0
        self.blue = Double(value & 0xFF) / 255.0
        self.alpha = 1.0
    }

    /// Returns the hex string representation
    public var hexString: String {
        let r = Int(red * 255)
        let g = Int(green * 255)
        let b = Int(blue * 255)
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}
