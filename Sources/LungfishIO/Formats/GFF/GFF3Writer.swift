// GFF3Writer.swift - Writer for GFF3 format annotation files
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore

// MARK: - GFF3Writer

/// Writer for GFF3 format annotation files.
///
/// GFF3 format has 9 tab-separated columns:
/// 1. seqid - Sequence ID (chromosome or contig)
/// 2. source - Feature source (e.g., "ENSEMBL", "GenBank")
/// 3. type - Feature type (e.g., "gene", "mRNA", "CDS")
/// 4. start - Start position (1-based, inclusive)
/// 5. end - End position (1-based, inclusive)
/// 6. score - Score or "." for no score
/// 7. strand - +, -, or . for unknown
/// 8. phase - 0, 1, 2 for CDS features, or "." for others
/// 9. attributes - Key=Value pairs separated by ";"
///
/// ## Usage
/// ```swift
/// let writer = try GFF3Writer(url: outputURL)
/// try await writer.write(features)
/// writer.close()
/// ```
///
/// ## Converting from annotations
/// ```swift
/// let writer = try GFF3Writer(url: outputURL)
/// try await writer.write(annotations)
/// writer.close()
/// ```
public final class GFF3Writer {

    // MARK: - Properties

    /// Output file URL
    public let url: URL

    /// Source field written for every annotation, since an annotation carries no source of its own (default: ".", the
    /// undefined value of GFF3). A caller that knows the source of its features passes it.
    public let defaultSource: String

    /// Whether to write the GFF3 header
    public let includeHeader: Bool

    /// File handle for writing
    private var fileHandle: FileHandle?

    /// Whether the header has been written
    private var headerWritten: Bool = false

    // MARK: - Initialization

    /// Creates a GFF3 writer for the specified file.
    ///
    /// - Parameters:
    ///   - url: Output file URL
    ///   - defaultSource: Source field for features without explicit source (default: ".", the undefined value of GFF3)
    ///   - includeHeader: Whether to write the ##gff-version 3 header (default: true)
    /// - Throws: If the file cannot be created
    public init(url: URL, defaultSource: String = ".", includeHeader: Bool = true) throws {
        self.url = url
        self.defaultSource = defaultSource
        self.includeHeader = includeHeader

        // Create the file
        FileManager.default.createFile(atPath: url.path, contents: nil)
        self.fileHandle = try FileHandle(forWritingTo: url)
    }

    // MARK: - Writing Features

    /// Writes GFF3 features to the file.
    ///
    /// - Parameter features: Array of GFF3Feature to write
    /// - Throws: GFF3WriterError if the file is not open or writing fails
    public func write(_ features: [GFF3Feature]) async throws {
        guard let handle = fileHandle else {
            throw GFF3WriterError.fileNotOpen
        }

        // Write header if needed
        if includeHeader && !headerWritten {
            try writeHeader(to: handle)
        }

        // Write each feature
        for feature in features {
            let line = formatFeature(feature)
            try handle.write(contentsOf: Data(line.utf8))
        }
    }

    /// Writes SequenceAnnotations to the file as GFF3 features.
    ///
    /// This is a convenience method that converts annotations to GFF3 features
    /// before writing. Each interval in a discontinuous annotation is written
    /// as a separate feature line.
    ///
    /// - Parameter annotations: Array of SequenceAnnotation to write
    /// - Throws: GFF3WriterError if the file is not open or writing fails
    public func write(_ annotations: [SequenceAnnotation]) async throws {
        guard let handle = fileHandle else {
            throw GFF3WriterError.fileNotOpen
        }

        // Write header if needed
        if includeHeader && !headerWritten {
            try writeHeader(to: handle)
        }

        // Plan the IDs of the whole batch before a line is written, so a child written before its parent still names it.
        // A file's database rows go in one call, since the plan is per call.
        var identifiers = GFF3ExportIdentifiers()
        identifiers.plan(annotations.compactMap(GFF3ExportIdentifiers.Row.init(annotation:)))

        // Convert and write each annotation
        for annotation in annotations {
            let features = annotationToFeatures(annotation, identifiers: identifiers)
            for feature in features {
                let line = formatFeature(feature)
                try handle.write(contentsOf: Data(line.utf8))
            }
        }
    }

    /// Writes a single GFF3 feature to the file.
    ///
    /// - Parameter feature: The GFF3Feature to write
    /// - Throws: GFF3WriterError if the file is not open or writing fails
    public func write(_ feature: GFF3Feature) async throws {
        guard let handle = fileHandle else {
            throw GFF3WriterError.fileNotOpen
        }

        // Write header if needed
        if includeHeader && !headerWritten {
            try writeHeader(to: handle)
        }

        let line = formatFeature(feature)
        try handle.write(contentsOf: Data(line.utf8))
    }

    /// Closes the file handle.
    public func close() {
        try? fileHandle?.close()
        fileHandle = nil
    }

    // MARK: - Static Convenience Methods

    /// Writes features to a file.
    ///
    /// - Parameters:
    ///   - features: Array of GFF3Feature to write
    ///   - url: Output file URL
    ///   - source: Default source field (default: ".", the undefined value of GFF3)
    /// - Throws: If writing fails
    public static func write(_ features: [GFF3Feature], to url: URL, source: String = ".") async throws {
        let writer = try GFF3Writer(url: url, defaultSource: source)
        defer { writer.close() }
        try await writer.write(features)
    }

    /// Writes annotations to a file as GFF3 format.
    ///
    /// - Parameters:
    ///   - annotations: Array of SequenceAnnotation to write
    ///   - url: Output file URL
    ///   - source: Default source field (default: ".", the undefined value of GFF3)
    /// - Throws: If writing fails
    public static func write(_ annotations: [SequenceAnnotation], to url: URL, source: String = ".") async throws {
        let writer = try GFF3Writer(url: url, defaultSource: source)
        defer { writer.close() }
        try await writer.write(annotations)
    }

    // MARK: - Private Helpers

    private func writeHeader(to handle: FileHandle) throws {
        let header = "##gff-version 3\n"
        try handle.write(contentsOf: Data(header.utf8))
        headerWritten = true
    }

    private func formatFeature(_ feature: GFF3Feature) -> String {
        var fields: [String] = []

        // Column 1: seqid
        fields.append(feature.seqid)

        // Column 2: source
        fields.append(feature.source)

        // Column 3: type
        fields.append(feature.type)

        // Column 4: start (1-based)
        fields.append(String(feature.start))

        // Column 5: end (1-based)
        fields.append(String(feature.end))

        // Column 6: score
        if let score = feature.score {
            fields.append(String(format: "%.6g", score))
        } else {
            fields.append(".")
        }

        // Column 7: strand
        fields.append(strandString(feature.strand))

        // Column 8: phase
        if let phase = feature.phase {
            fields.append(String(phase))
        } else {
            fields.append(".")
        }

        // Column 9: attributes
        fields.append(formatAttributes(feature.attributes))

        return fields.joined(separator: "\t") + "\n"
    }

    private func strandString(_ strand: Strand) -> String {
        switch strand {
        case .forward: return "+"
        case .reverse: return "-"
        case .unknown: return "."
        }
    }

    private func formatAttributes(_ attributes: [String: String]) -> String {
        if attributes.isEmpty {
            return "."
        }

        // Sort attributes with ID and Name first for readability
        var sortedKeys = attributes.keys.sorted()

        // Move ID to front if present
        if let idIndex = sortedKeys.firstIndex(of: "ID") {
            sortedKeys.remove(at: idIndex)
            sortedKeys.insert("ID", at: 0)
        }

        // Move Name after ID if present
        if let nameIndex = sortedKeys.firstIndex(of: "Name") {
            sortedKeys.remove(at: nameIndex)
            let insertIndex = sortedKeys.first == "ID" ? 1 : 0
            sortedKeys.insert("Name", at: insertIndex)
        }

        // Move Parent after Name if present
        if let parentIndex = sortedKeys.firstIndex(of: "Parent") {
            sortedKeys.remove(at: parentIndex)
            var insertIndex = 0
            if sortedKeys.first == "ID" { insertIndex += 1 }
            if sortedKeys.count > insertIndex && sortedKeys[insertIndex] == "Name" { insertIndex += 1 }
            sortedKeys.insert("Parent", at: insertIndex)
        }

        let pairs = sortedKeys.compactMap { key -> String? in
            guard let value = attributes[key] else { return nil }
            let encodedValue = Self.encodeAttributeValue(value, forKey: key)
            return "\(key)=\(encodedValue)"
        }

        return pairs.joined(separator: ";")
    }

    /// Encodes one value, or one item of a list, for column 9, every comma included. A caller that knows the key of
    /// the attribute calls `encodeAttributeValue(_:forKey:)`, which keeps the separators of a list attribute.
    public static func encodeAttributeValue(_ value: String) -> String {
        // Encode special characters that have meaning in GFF3 attributes
        // Order matters: encode % first to avoid double-encoding
        value
            .replacingOccurrences(of: "%", with: "%25")
            .replacingOccurrences(of: ";", with: "%3B")
            .replacingOccurrences(of: "=", with: "%3D")
            .replacingOccurrences(of: "&", with: "%26")
            .replacingOccurrences(of: ",", with: "%2C")
            .replacingOccurrences(of: "\t", with: "%09")
            .replacingOccurrences(of: "\n", with: "%0A")
    }

    /// The attributes whose value is a list, in which an unescaped comma separates the items (BIO ruling on
    /// GFF3-MULTIVALUE). `Note` is free text and holds commas, so it is not one, and no other attribute is.
    public static let listAttributeKeys: Set<String> = ["Parent", "Alias", "Dbxref", "Ontology_term", "Derives_from"]

    /// Encodes the value of attribute `key` for column 9. Both writers go through this function, the writer for every
    /// attribute it writes and the leaf (`AnnotationDatabaseGFFExporter`) for the `Name=` of a row with no attributes
    /// and for each stored list pair. The value of a list attribute (`listAttributeKeys`) is split on `,`, each item is
    /// encoded by `encodeAttributeValue(_:)` and the items are joined with a bare comma, so a `Parent` of two IDs and
    /// a `Dbxref` list keep their items. The reader merges a separator and an escaped comma into one comma, so every
    /// comma in the value of these keys reads as a separator, and no ID or cross-reference is expected to hold one.
    /// The value of every other key goes through `encodeAttributeValue(_:)` whole, so its commas stay `%2C`.
    public static func encodeAttributeValue(_ value: String, forKey key: String) -> String {
        guard listAttributeKeys.contains(key) else { return encodeAttributeValue(value) }
        return value.split(separator: ",", omittingEmptySubsequences: false)
            .map { encodeAttributeValue(String($0)) }
            .joined(separator: ",")
    }

    /// The range attributes that one part line of a feature written on several lines leaves out, so each range stays on
    /// the line of the coordinate it names, as NCBI writes a partial feature of several lines
    /// (GENBANK-EXPORT-GFF3-MULTILINE-PARTIAL-MARKS-LOST): `start_range` on a line that holds the feature's lowest start
    /// and `end_range` on a line that holds its highest end. A reader that reads each line alone then marks no inner
    /// end, and the import keeps each range from the line of its coordinate (`AnnotationDatabase.mergedRangeAttributes`).
    /// A feature on one line keeps both. Both writers call it, each with its own coordinates for part and feature.
    public static func rangeKeysLeftOut(partStart: Int, partEnd: Int, featureStart: Int, featureEnd: Int) -> Set<String> {
        var leftOut: Set<String> = []
        if partStart != featureStart { leftOut.insert("start_range") }
        if partEnd != featureEnd { leftOut.insert("end_range") }
        return leftOut
    }

    private func annotationToFeatures(_ annotation: SequenceAnnotation, identifiers: GFF3ExportIdentifiers) -> [GFF3Feature] {
        var features: [GFF3Feature] = []

        // Build base attributes. A database row (it carries `annotation_db_row_id`) takes the ID its batch planned, so
        // two exports of one bundle are one file, and an open document's annotation keeps its UUID.
        let row = GFF3ExportIdentifiers.Row(annotation: annotation)
        var attributes: [String: String] = [:]
        attributes["ID"] = row.map { identifiers.exportedID(of: $0) } ?? annotation.id.uuidString
        if Self.exportsName(of: annotation, row: row, exportedID: attributes["ID"]) {
            attributes["Name"] = annotation.name
        }

        // Add the note. An annotation read from an annotation database keeps its stored `Note=` pair as the qualifier
        // `Note` and leaves `note` nil (`AnnotationDatabaseRecord.toAnnotation`), so the qualifier is the note then.
        // `note` wins when both are set, so a note is written once, and the qualifier loop below skips `Note`.
        if let note = annotation.note {
            attributes["Note"] = note
        } else if let stored = annotation.qualifiers["Note"] {
            attributes["Note"] = stored.values.joined(separator: ",")
        }

        // A type the enum does not list is column 3 as it was stored, and then the raw type qualifier that holds it is no attribute.
        // Nor is it when a blank type or one with a tab or newline falls back to misc_feature (STORED-TYPE-ODD-CHARACTERS-UNPINNED).
        let storedType = Self.storedTypeColumn(of: annotation)

        // Add qualifiers
        for (key, qualifier) in annotation.qualifiers {
            // Skip if already set by standard fields, and Lungfish's own keys, which no file leaves the app with
            if key == "ID" || key == "Name" || key == "Note" || GFF3ExportIdentifiers.internalKeys.contains(key)
                || key == GenBankReader.rawFeatureTypeQualifierKey || key == GenBankReader.rawLocationQualifierKey {
                continue
            }
            var value = qualifier.values.joined(separator: ",")
            if key == "Parent", let row {
                value = identifiers.parentValue(value, trackID: row.trackID)
            }
            attributes[key] = value
        }

        // Map annotation type to GFF3 type string
        let gff3Type = storedType ?? annotationTypeToGFF3Type(annotation.type)

        // Determine seqid
        let seqid = annotation.chromosome ?? "unknown"

        // Determine phase for CDS features. Per-segment phase is
        // computed from the shared helper (also used by the iVar GFF exporter),
        // which accounts for cumulative CDS length in transcription
        // order rather than writing phase 0 on every segment.
        let isCDS = annotation.type == .cds
        let phaseBySegmentStart: [Int: Int]
        if isCDS {
            // The phases follow the reading order (`SequenceAnnotation.readingOrderIntervals`,
            // docs/formats/genbank-locations.md), so a CDS across the origin is phased from its 5' part. The 5' part keeps
            // the phase the record was read with (BIO ruling on lane 13.65 R5), and each later part gets that phase less
            // the coding bases before it, mod 3, as `CDSSegmentPhases.compute` gives a CDS that does not cross the origin.
            // A repeated segment takes the phase of its last copy in reading order, as there.
            let readingOrder = annotation.readingOrderIntervals
            let fivePrimePhase = readingOrder.first?.phase.flatMap { (0...2).contains($0) ? $0 : nil } ?? 0
            var phases: [Int: Int] = [:]
            var cumulative = 0
            for part in readingOrder {
                phases[part.start] = ((fivePrimePhase - cumulative) % 3 + 3) % 3
                cumulative += part.end - part.start
            }
            phaseBySegmentStart = phases
        } else {
            phaseBySegmentStart = [:]
        }

        // Create a feature for each interval. Multi-interval features
        // (spliced CDS/mRNA) share the SAME ID across every line, which is the
        // standard GFF3 idiom for a single multi-line feature and needs no
        // `Parent` attribute (previously each segment got a distinct
        // `_N`-suffixed ID and a `Parent` pointing at an ID that this writer
        // never emits, producing a dangling reference and splitting one CDS
        // into unrelated features on re-import).
        let featureStart = annotation.intervals.map(\.start).min() ?? 0
        let featureEnd = annotation.intervals.map(\.end).max() ?? 0
        for interval in annotation.intervals {
            var intervalAttributes = attributes
            for key in Self.rangeKeysLeftOut(
                partStart: interval.start, partEnd: interval.end, featureStart: featureStart, featureEnd: featureEnd
            ) {
                intervalAttributes[key] = nil
            }

            // Convert from 0-based to 1-based coordinates
            // An empty interval is a zero-length site, which GFF3 writes as start = end, the site to the right of that base.
            // A row an older import stored ending before it starts reads as one (GFF3-EXPORT-SWAPPED-LEGACY-ROW).
            let start = interval.end > interval.start ? interval.start + 1 : interval.start
            let end = interval.end

            // Get phase for CDS features; fall back to the interval's own
            // stored phase (e.g. read from an imported GFF3/GenBank record)
            // only if the shared computation has no entry for it.
            let phase: Int? = isCDS ? (phaseBySegmentStart[interval.start] ?? interval.phase ?? 0) : nil

            let feature = GFF3Feature(
                seqid: seqid,
                source: defaultSource,
                type: gff3Type,
                start: start,
                end: end,
                score: nil,
                strand: interval.strand ?? annotation.strand,
                phase: phase,
                attributes: intervalAttributes
            )

            features.append(feature)
        }

        return features
    }

    /// The type string that column 3 keeps for an annotation of a type the enum does not list, or nil. Such an
    /// annotation is `.misc_feature` with the stored string in `GenBankReader.rawFeatureTypeQualifierKey`, as
    /// `AnnotationDatabaseRecord.toAnnotation` and `GenBankReader` make it. A type edited after the read no longer reads
    /// the string, as in `GenBankFeatureLine`. Column 3 never holds a tab or a newline (MISC-RNA-AS-GENE).
    private static func storedTypeColumn(of annotation: SequenceAnnotation) -> String? {
        guard annotation.type == .misc_feature,
              let raw = annotation.qualifiers[GenBankReader.rawFeatureTypeQualifierKey]?.values.first,
              AnnotationType.from(rawString: raw) == nil,
              !raw.trimmingCharacters(in: .whitespaces).isEmpty,
              raw.rangeOfCharacter(from: CharacterSet(charactersIn: "\t\r\n")) == nil else { return nil }
        return raw
    }

    /// Whether an annotation exports `Name=<its name>` (walk GFF3-b, UX ruling). It does, except for a database row whose
    /// stored attributes hold no `Name` and whose name is only its stored `ID`, the display name the import falls back
    /// to (`AnnotationDatabase.displayName`). The file had no Name there, so the export adds none. The writer cannot tell
    /// a feature that Lungfish made from one that a file brought, since an annotation carries no origin and a primer
    /// (`Primer3DesignPipeline.bed14`) or a manual annotation (`ReferenceBundleManualAnnotationService`) is a database row
    /// like an imported one, with stored attributes and no `Name`. So a name that says more than the ID is kept for every
    /// annotation, and so is the name of an annotation that is not a database row. A row whose ID the export renamed
    /// (`GFF3ExportIdentifiers`) writes its name, the stored ID, so it reopens with it (EXPORT-UNNAMED-EXON-GETS-TRACK-PREFIX).
    private static func exportsName(
        of annotation: SequenceAnnotation, row: GFF3ExportIdentifiers.Row?, exportedID: String?
    ) -> Bool {
        guard let storedID = row?.storedID, annotation.qualifiers["Name"] == nil, exportedID == storedID else { return true }
        return annotation.name != storedID
    }

    private func annotationTypeToGFF3Type(_ type: AnnotationType) -> String {
        switch type {
        case .gene: return "gene"
        case .mRNA: return "mRNA"
        case .transcript: return "transcript"
        case .exon: return "exon"
        case .intron: return "intron"
        case .cds: return "CDS"
        case .orf: return "ORF"
        case .translation: return "translation"
        case .utr5: return "five_prime_UTR"
        case .utr3: return "three_prime_UTR"
        case .promoter: return "promoter"
        case .enhancer: return "enhancer"
        case .silencer: return "silencer"
        case .terminator: return "terminator"
        case .polyASignal: return "polyA_signal"
        case .regulatory: return "regulatory"
        case .ncRNA: return "ncRNA"
        case .tRNA: return "tRNA"
        case .rRNA: return "rRNA"
        case .primer: return "primer"
        case .primerPair: return "primer_pair"
        case .amplicon: return "amplicon"
        case .restrictionSite: return "restriction_site"
        case .snp: return "SNP"
        case .variation: return "variation"
        case .insertion: return "insertion"
        case .deletion: return "deletion"
        case .repeatRegion: return "repeat_region"
        case .stem_loop: return "stem_loop"
        case .misc_feature: return "misc_feature"
        case .pseudogene: return "pseudogene"
        case .mobileElement: return "mobile_element"
        case .mat_peptide: return "mat_peptide"
        case .sig_peptide: return "sig_peptide"
        case .transit_peptide: return "transit_peptide"
        case .misc_binding: return "misc_binding"
        case .protein_bind: return "protein_bind"
        case .contig: return "contig"
        case .gap: return "gap"
        case .scaffold: return "scaffold"
        case .region: return "region"
        case .source: return "source"
        case .custom: return "region"
        // FASTQ read-level annotations use their rawValue as GFF3 type
        case .barcode5p: return "barcode_5p"
        case .barcode3p: return "barcode_3p"
        case .adapter5p: return "adapter_5p"
        case .adapter3p: return "adapter_3p"
        case .primer5p: return "primer_5p"
        case .primer3p: return "primer_3p"
        case .trimQuality: return "trim_quality"
        case .trimFixed: return "trim_fixed"
        case .orientMarker: return "orient_marker"
        case .umiRegion: return "umi_region"
        case .contaminantMatch: return "contaminant_match"
        }
    }
}

// MARK: - GFF3ExportIdentifiers

/// The IDs a GFF3 export of annotation database rows writes (BIO ruling on Phase 2.13 lane 13.20, M848 GFF3-STABLE-ID).
///
/// The exported ID of a database row is its stored GFF3 `ID`, written as the import kept it, and a row whose stored
/// attributes hold none gets `lungfish-row-<rowID>` from its row key. Both are stable, so two exports of one bundle
/// are one file. The export claims IDs in two passes over its rows in write order, the stored IDs first and the
/// row-key IDs second, so a row-key ID never takes an ID that a source stored. Rows of one database (its track id,
/// empty for a row without one) that share a stored ID are one feature and share one exported ID. A candidate that
/// another database already claimed, or a row-key ID that another row claimed, becomes the first unclaimed of
/// `<trackID>:<id>`, `<trackID>:<id>-2`, `<trackID>:<id>-3` and so on, or with no track id the first unclaimed of
/// `<id>-2`, `<id>-3` and so on. A `Parent` part is mapped through the claims of its own database.
public struct GFF3ExportIdentifiers: Sendable {
    /// The qualifier that carries a database row's key (`AnnotationDatabaseRecord.toAnnotation` sets it).
    public static let rowIDKey = "annotation_db_row_id"
    /// The qualifier that carries the id of the manifest track whose database holds the row.
    public static let trackIDKey = "annotation_db_track_id"
    /// The attribute the import stores on a CDS row to remember the phase of its column 8.
    public static let phaseKey = "lungfish_gff_phase"
    /// The attribute the GFF3 import stores on a CDS row for the phase of its first stored base in transcription order,
    /// which a merged or cut CDS cannot take from `phaseKey` (BIO ruling on lane 13.65 R1 and R2).
    public static let cdsPhaseKey = "lungfish_cds_phase"
    /// The blocks of a row of several that is not a CDS and keeps no GenBank location text. The leaf export
    /// (`AnnotationDatabaseGFFExporter`) writes them in column 9 as `join(101..200%2C301..400)`, 1-based and ascending,
    /// with the strand in column 7, so a bundle merge, which imports that file, keeps them
    /// (`AnnotationDatabase.blocksNamed(by:line:)`). Only that import reads the pair, and it does not store it. It is not
    /// the GenBank key, since a row with that text reads its parts in the text's order and Extract then skips its own
    /// reading of two parts at both ends of a circular record (BIO review GFF3EXPORT-3, Blockers 1 and 2).
    public static let blocksKey = "lungfish_blocks"
    /// Lungfish's own bookkeeping, which no GFF3 file leaves the app with. Both writers read this list, so a key added
    /// later is added here once. The `_lf_raw_*` keys of `GenBankReader` are not on it: `annotationToFeatures` leaves
    /// them out of a GFF3 export (GFF3-WRITER-LF-RAW-ATTRIBUTES), and the leaf keeps them, so a bundle merge keeps each
    /// feature's location text.
    public static let internalKeys = [rowIDKey, trackIDKey, phaseKey, cdsPhaseKey, blocksKey]
    /// The start of the ID of a row whose stored attributes hold no `ID`.
    public static let rowKeyPrefix = "lungfish-row-"

    /// One database row as the export meets it, in write order.
    public struct Row: Sendable, Equatable {
        /// The id of the row's database, empty for a row without one.
        public var trackID: String
        public var rowID: Int64
        /// The row's stored `ID`, nil when its stored attributes hold none.
        public var storedID: String?

        public init(trackID: String = "", rowID: Int64, storedID: String?) {
            self.trackID = trackID
            self.rowID = rowID
            self.storedID = storedID
        }

        /// The row an annotation stands for, nil for an annotation without `annotation_db_row_id` (an open document's).
        /// A row's database is its `annotation_db_track_id`.
        public init?(annotation: SequenceAnnotation) {
            guard let rowID = annotation.qualifiers[GFF3ExportIdentifiers.rowIDKey]?.values.first.flatMap({ Int64($0) }) else {
                return nil
            }
            let stored = annotation.qualifiers["ID"]?.values.first
            self.init(
                trackID: annotation.qualifiers[GFF3ExportIdentifiers.trackIDKey]?.values.first ?? "",
                rowID: rowID,
                storedID: stored.flatMap { $0.isEmpty ? nil : $0 }
            )
        }
    }

    private struct StoredKey: Hashable {
        let trackID: String
        let id: String
    }

    private struct RowKey: Hashable {
        let trackID: String
        let rowID: Int64
    }

    private var claimed: Set<String> = []
    private var storedClaims: [StoredKey: String] = [:]
    private var rowKeyClaims: [RowKey: String] = [:]

    public init() {}

    /// Claims the IDs of `rows`, which are in write order, in two passes.
    public mutating func plan(_ rows: [Row]) {
        for row in rows {
            guard let stored = row.storedID else { continue }
            let key = StoredKey(trackID: row.trackID, id: stored)
            if storedClaims[key] == nil {
                storedClaims[key] = claim(stored, trackID: row.trackID)
            }
        }
        for row in rows where row.storedID == nil {
            let key = RowKey(trackID: row.trackID, rowID: row.rowID)
            if rowKeyClaims[key] == nil {
                rowKeyClaims[key] = claim("\(Self.rowKeyPrefix)\(row.rowID)", trackID: row.trackID)
            }
        }
    }

    /// The ID `row` exports. A row `plan(_:)` never saw exports its unclaimed candidate.
    public func exportedID(of row: Row) -> String {
        if let stored = row.storedID {
            return storedClaims[StoredKey(trackID: row.trackID, id: stored)] ?? stored
        }
        return rowKeyID(trackID: row.trackID, rowID: row.rowID)
    }

    /// The row-key ID of a row of database `trackID` (empty for a row without one).
    public func rowKeyID(trackID: String = "", rowID: Int64) -> String {
        rowKeyClaims[RowKey(trackID: trackID, rowID: rowID)] ?? "\(Self.rowKeyPrefix)\(rowID)"
    }

    /// A `Parent` value of a row of database `trackID` with each part, split on commas as the import and the leaf read
    /// it, mapped through the claims of that database. A part whose ID was renamed names the new form and every other
    /// part stays as recorded.
    public func parentValue(_ value: String, trackID: String) -> String {
        value.split(separator: ",", omittingEmptySubsequences: false)
            .map { storedClaims[StoredKey(trackID: trackID, id: String($0))] ?? String($0) }
            .joined(separator: ",")
    }

    private mutating func claim(_ candidate: String, trackID: String) -> String {
        if claimed.insert(candidate).inserted { return candidate }
        let base = trackID.isEmpty ? candidate : "\(trackID):\(candidate)"
        var suffix = trackID.isEmpty ? 2 : 1
        while true {
            let next = suffix == 1 ? base : "\(base)-\(suffix)"
            if claimed.insert(next).inserted { return next }
            suffix += 1
        }
    }
}
