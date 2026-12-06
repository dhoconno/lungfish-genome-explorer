// SequenceExtractor.swift - Sequence extraction from annotations and regions
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

// MARK: - Extraction Request

/// Describes what sequence to extract and how.
public struct ExtractionRequest: Sendable {

    /// The source of the extraction.
    public enum Source: Sendable {
        /// A genomic region defined by coordinates.
        case region(chromosome: String, start: Int, end: Int)
        /// An annotation (may be discontiguous).
        case annotation(SequenceAnnotation)

        /// The sequence the source lies on, whose topology the extraction routes read.
        public var chromosome: String {
            switch self {
            case .region(let chromosome, _, _): return chromosome
            case .annotation(let annotation): return annotation.chromosome ?? ""
            }
        }
    }

    /// The same request on a record of the topology the route read (`BundleManifest+Topology.swift`).
    public func onRecord(circular: Bool) -> ExtractionRequest {
        ExtractionRequest(
            source: source, flank5Prime: flank5Prime, flank3Prime: flank3Prime, reverseComplement: reverseComplement,
            concatenateExons: concatenateExons, isCircular: circular
        )
    }

    /// Where to extract from.
    public let source: Source

    /// Bases of 5' flanking sequence to include.
    public let flank5Prime: Int

    /// Bases of 3' flanking sequence to include.
    public let flank3Prime: Int

    /// Whether to reverse-complement the extracted sequence.
    public let reverseComplement: Bool

    /// For discontiguous annotations: if true, concatenate exons (remove introns).
    public let concatenateExons: Bool

    /// Whether the record is circular, so an annotation's span and flanks may run across the origin. A record of
    /// unknown topology is linear (`docs/formats/genbank-locations.md`).
    public let isCircular: Bool

    public init(
        source: Source,
        flank5Prime: Int = 0,
        flank3Prime: Int = 0,
        reverseComplement: Bool = false,
        concatenateExons: Bool = false,
        isCircular: Bool = false
    ) {
        self.source = source
        self.flank5Prime = max(0, flank5Prime)
        self.flank3Prime = max(0, flank3Prime)
        self.reverseComplement = reverseComplement
        self.concatenateExons = concatenateExons
        self.isCircular = isCircular
    }

    /// Builds the default extraction request for an annotation, in feature
    /// (5'->3') orientation: reverse-complements a minus-strand
    /// feature and concatenates exons for spliced types, matching every other
    /// genome tool (UCSC, gffread, SnapGene, Geneious). Callers that need the
    /// raw plus-strand genomic span with introns intact — an explicit
    /// "genomic span as-is" — should construct `ExtractionRequest` directly
    /// with `reverseComplement: false, concatenateExons: false` instead.
    public static func defaultAnnotationRequest(
        for annotation: SequenceAnnotation,
        flank5Prime: Int = 0,
        flank3Prime: Int = 0,
        isCircular: Bool = false
    ) -> ExtractionRequest {
        let splicedTypes: Set<AnnotationType> = [.cds, .mRNA, .transcript]
        return ExtractionRequest(
            source: .annotation(annotation),
            flank5Prime: flank5Prime,
            flank3Prime: flank3Prime,
            reverseComplement: annotation.strand == .reverse,
            concatenateExons: annotation.isDiscontinuous && splicedTypes.contains(annotation.type),
            isCircular: isCircular
        )
    }
}

// MARK: - Extraction Result

/// The result of a sequence extraction.
public struct ExtractionResult: Sendable {

    /// FASTA header line (without the leading ">").
    public let fastaHeader: String

    /// The extracted nucleotide sequence.
    public let nucleotideSequence: String

    /// The translated protein sequence (CDS annotations only).
    public let proteinSequence: String?

    /// Name of the source (annotation name or region description).
    public let sourceName: String

    /// Chromosome the extraction came from.
    public let chromosome: String

    /// Effective start coordinate (including flanking, clamped).
    public let effectiveStart: Int

    /// Effective end coordinate (including flanking, clamped). On a circular record a span that runs across the
    /// origin ends at or below `effectiveStart`.
    public let effectiveEnd: Int

    /// Whether the sequence was reverse-complemented.
    public let isReverseComplement: Bool

    /// For a protein, the coding bases its translation was read from. When this is below `proteinBasesAnnotated`
    /// the sequence end clipped the CDS and the protein is built from the bases that were read (Phase 3.2 row
    /// FASTA-CLAMPED-TRUNCATED). Nil when there is no protein.
    public let proteinBasesRead: Int?

    /// For a protein, the coding bases the annotation names. Nil when there is no protein.
    public let proteinBasesAnnotated: Int?

    /// For a protein, the header of the feature's own span with no flank, which the protein header starts from, since
    /// the protein never holds a flank (TRANSLATION-HEADER-NUCLEOTIDE-TAGS). Nil when there is no protein.
    public let featureHeader: String?

    /// The coordinate convention used by `fastaHeader` and `headerRegion` ("1-based").
    /// `effectiveStart`/`effectiveEnd` themselves stay 0-based half-open.
    public static let headerCoordinateSystem = GenomicRegion.displayCoordinateSystem

    /// The effective span in the 1-based inclusive form written into `fastaHeader`.
    /// A span across the origin of a circular record ends below its start, as `chr:4990-10`.
    public var headerRegion: String {
        guard effectiveEnd <= effectiveStart, !nucleotideSequence.isEmpty else {
            return GenomicRegion.plainDisplayString(chromosome: chromosome, start: effectiveStart, end: effectiveEnd)
        }
        return "\(chromosome):\(effectiveStart + 1)-\(effectiveEnd)"
    }

    public init(
        fastaHeader: String,
        nucleotideSequence: String,
        proteinSequence: String?,
        sourceName: String,
        chromosome: String,
        effectiveStart: Int,
        effectiveEnd: Int,
        isReverseComplement: Bool,
        proteinBasesRead: Int? = nil,
        proteinBasesAnnotated: Int? = nil,
        featureHeader: String? = nil
    ) {
        self.fastaHeader = fastaHeader
        self.nucleotideSequence = nucleotideSequence
        self.proteinSequence = proteinSequence
        self.sourceName = sourceName
        self.chromosome = chromosome
        self.effectiveStart = effectiveStart
        self.effectiveEnd = effectiveEnd
        self.isReverseComplement = isReverseComplement
        self.proteinBasesRead = proteinBasesRead
        self.proteinBasesAnnotated = proteinBasesAnnotated
        self.featureHeader = featureHeader
    }
}

// MARK: - Extraction Errors

public enum ExtractionError: Error, LocalizedError {
    case emptyRegion
    case sequenceNotAvailable(String)
    case chromosomeLengthUnknown(String)
    /// A flank was asked for on a feature whose parts lie on both strands (EXTRACT-MIXED-STRAND-FLANKS-PLUS).
    case mixedStrandFlanks
    /// With Concatenate Exons off, a feature whose parts lie on both strands or go back along its strand has no span
    /// (EXTRACT-NO-SPAN-REFUSAL). The app and the CLI each add the control that joins its parts.
    case noSingleSpan(feature: String)
    /// A flank was asked for on a one-strand feature whose parts go back along its strand, other than one crossing of
    /// the origin (EXTRACT-OUT-OF-ORDER-FLANKS-BOX).
    case outOfOrderFlanks
    /// On a circular record, a one-strand feature of three or more ascending parts with no location text, which reach
    /// the record's first and last bases, keeps no order of its parts across the origin (R-BIO item 2).
    case originOrderNotStored(feature: String)

    /// Why a feature of `originOrderNotStored` is refused, without the next step.
    public static func originOrderNotStoredReason(feature: String) -> String {
        "The feature \(feature) has parts at both ends of a circular sequence, and the order of its parts across the "
            + "origin is not stored, so its bases cannot be read without a guess."
    }
    /// The next step of the origin-order refusal.
    public static let originOrderNotStoredNextStep =
        "Extract each part as its own region, or import the feature from a GenBank file whose location gives the order."

    /// Why a mixed-strand feature takes no flank, and what to do, which the app shows as two parts of one alert.
    public static let mixedStrandFlanksReason =
        "This feature's parts are on both strands, so it has no single upstream or downstream side for a flank."
    /// The next step of both flank refusals.
    public static let mixedStrandFlanksNextStep =
        "Set both flanks to 0 to extract its parts, or extract each part with its own flanks."
    public static let outOfOrderFlanksReason =
        "This feature's parts go back along its strand, so its flanks would not sit at its 5' and 3' ends."

    public var errorDescription: String? {
        switch self {
        case .emptyRegion:
            return "The extraction region is empty."
        case .sequenceNotAvailable(let detail):
            return "Sequence not available: \(detail)"
        case .chromosomeLengthUnknown(let chrom):
            return "Chromosome length unknown for '\(chrom)'."
        case .mixedStrandFlanks:
            return Self.mixedStrandFlanksReason + " " + Self.mixedStrandFlanksNextStep
        case .outOfOrderFlanks:
            return Self.outOfOrderFlanksReason + " " + Self.mixedStrandFlanksNextStep
        case .noSingleSpan(let feature):
            return "The feature \(feature) has parts on both strands or out of order, so it has no single span."
        case .originOrderNotStored(let feature):
            return Self.originOrderNotStoredReason(feature: feature) + " " + Self.originOrderNotStoredNextStep
        }
    }
}

// MARK: - Sequence Extractor

/// Pure extraction logic — no AppKit, testable, reusable by CLI.
public enum SequenceExtractor {

    /// A closure that provides nucleotide sequence for a genomic region.
    /// Parameters: chromosome, start (0-based inclusive), end (0-based exclusive).
    /// Returns the sequence string or nil if unavailable.
    public typealias SequenceProvider = (String, Int, Int) -> String?

    /// Extracts sequence according to the request.
    ///
    /// - Parameters:
    ///   - request: What to extract and how.
    ///   - sequenceProvider: Provides raw nucleotide sequence for a region.
    ///   - chromosomeLength: Length of the chromosome (for clamping flanking).
    /// - Returns: The extraction result.
    /// - Throws: `ExtractionError` if extraction fails.
    public static func extract(
        request: ExtractionRequest,
        sequenceProvider: SequenceProvider,
        chromosomeLength: Int
    ) throws -> ExtractionResult {
        switch request.source {
        case .region(let chromosome, let start, let end):
            return try extractRegion(
                chromosome: chromosome,
                start: start,
                end: end,
                flank5Prime: request.flank5Prime,
                flank3Prime: request.flank3Prime,
                reverseComplement: request.reverseComplement,
                isCircular: request.isCircular,
                sequenceProvider: sequenceProvider,
                chromosomeLength: chromosomeLength,
                sourceName: GenomicRegion.plainDisplayString(chromosome: chromosome, start: start, end: end)
            )

        case .annotation(let annotation):
            return try extractAnnotation(
                annotation: annotation,
                flank5Prime: request.flank5Prime,
                flank3Prime: request.flank3Prime,
                reverseComplement: request.reverseComplement,
                concatenateExons: request.concatenateExons,
                isCircular: request.isCircular,
                sequenceProvider: sequenceProvider,
                chromosomeLength: chromosomeLength
            )
        }
    }

    /// Formats an extraction result as a FASTA string (nucleotide).
    public static func formatFASTA(_ result: ExtractionResult, lineWidth: Int = 70) -> String {
        var fasta = ">\(result.fastaHeader)\n"
        fasta += wrapSequence(result.nucleotideSequence, lineWidth: lineWidth)
        return fasta
    }

    /// Formats an extraction result as a protein FASTA string.
    /// Returns nil if no protein sequence is available. When the sequence end clipped the CDS, the header says
    /// how many of its coding bases the protein was translated from. The letters never change, and one CDS gives one
    /// protein header whatever its flanks, Concatenate Exons and Reverse complement.
    public static func formatProteinFASTA(_ result: ExtractionResult, lineWidth: Int = 70) -> String? {
        guard let protein = result.proteinSequence else { return nil }
        // The protein follows the CDS strand whatever the bases do, so it drops every tag of their orientation
        // (Codex item 3, docs/formats/genbank-locations.md X1-3) and one CDS gives one protein header. It names the
        // feature's span and drops the joining and the nucleotide length, flanks and introns included, so Concatenate
        // Exons and a flank leave it as it is (TRANSLATION-HEADER-NUCLEOTIDE-TAGS).
        let header = (result.featureHeader ?? result.fastaHeader)
            .replacingOccurrences(of: " [plus-strand bases]", with: "")
            .replacingOccurrences(of: " [minus-strand bases]", with: "")
            .replacingOccurrences(of: " [reverse complement]", with: "")
            .replacingOccurrences(of: " [feature orientation]", with: "")
            .replacingOccurrences(of: " [exons concatenated]", with: "")
            .replacingOccurrences(of: #" \[\d+ bp\]"#, with: "", options: .regularExpression)
            // Nor a flank's tag, since the protein never holds a flank (EXTRACT-SHORT-FLANK-NOT-NAMED).
            .replacingOccurrences(of: #" \[[53]' flank \d+ of \d+ bp\]"#, with: "", options: .regularExpression)
        var fasta = ">\(header) [protein]"
        if let read = result.proteinBasesRead, let annotated = result.proteinBasesAnnotated, read < annotated {
            fasta += " [partial: translated from \(read) of \(annotated) coding bases, the sequence ends inside this annotation]"
        }
        fasta += "\n"
        fasta += wrapSequence(protein, lineWidth: lineWidth)
        return fasta
    }

    // MARK: - Private Helpers

    private static func extractRegion(
        chromosome: String,
        start: Int,
        end: Int,
        flank5Prime: Int,
        flank3Prime: Int,
        reverseComplement: Bool,
        isCircular: Bool,
        sequenceProvider: SequenceProvider,
        chromosomeLength: Int,
        sourceName: String
    ) throws -> ExtractionResult {
        guard end > start else { throw ExtractionError.emptyRegion }
        let circular = isCircular && chromosomeLength > 0

        // A flank stops at a linear record's ends, and on a circular one runs across the origin until it would reach
        // the region itself.
        let room = max(0, chromosomeLength - (end - start))
        let flankBefore = min(flank5Prime, circular ? room : start)
        let flankAfter = min(flank3Prime, circular ? room - flankBefore : chromosomeLength - end)
        let (effectiveStart, effectiveEnd) = onRecord(
            start - flankBefore, end + flankAfter, circular: circular, length: chromosomeLength
        )
        let rawSequence = try readAcrossOrigin(
            chromosome, start - flankBefore, end + flankAfter, circular: circular, length: chromosomeLength, sequenceProvider
        )

        let nucleotideSequence: String
        if reverseComplement {
            nucleotideSequence = TranslationEngine.reverseComplement(rawSequence)
        } else {
            nucleotideSequence = rawSequence
        }

        let header = buildHeader(
            name: sourceName,
            chromosome: chromosome,
            start: effectiveStart,
            end: effectiveEnd,
            length: nucleotideSequence.count,
            reverseComplement: reverseComplement,
            concatenated: false,
            circularLength: circular ? chromosomeLength : nil
        )

        return ExtractionResult(
            fastaHeader: header,
            nucleotideSequence: nucleotideSequence,
            proteinSequence: nil,
            sourceName: sourceName,
            chromosome: chromosome,
            effectiveStart: effectiveStart,
            effectiveEnd: effectiveEnd,
            isReverseComplement: reverseComplement
        )
    }

    private static func extractAnnotation(
        annotation: SequenceAnnotation,
        flank5Prime: Int,
        flank3Prime: Int,
        reverseComplement: Bool,
        concatenateExons: Bool,
        isCircular: Bool,
        sequenceProvider: SequenceProvider,
        chromosomeLength: Int
    ) throws -> ExtractionResult {
        let chromosome = annotation.chromosome ?? ""
        guard !annotation.intervals.isEmpty else { throw ExtractionError.emptyRegion }
        let circular = isCircular && chromosomeLength > 0
        // Ascending parts with no location text at both ends of a circular record (R-BIO items 1 and 2).
        if circular, let joined = try originJoinOfAscendingParts(annotation, length: chromosomeLength) {
            return try extractAnnotation(
                annotation: joined, flank5Prime: flank5Prime, flank3Prime: flank3Prime, reverseComplement: reverseComplement,
                concatenateExons: concatenateExons, isCircular: isCircular, sequenceProvider: sequenceProvider,
                chromosomeLength: chromosomeLength
            )
        }

        let genomicOrderIntervals = annotation.intervals.sorted { $0.start < $1.start }
        var spanStart = genomicOrderIntervals.first!.start
        // The farthest end, since a part that starts earlier can reach past the part that starts last.
        var spanEnd = genomicOrderIntervals.map(\.end).max()!
        // The parts from the feature's 5' end to its 3' end (docs/formats/genbank-locations.md, Extraction).
        let readingOrder = annotation.readingOrderIntervals
        // On a circular record a feature whose parts cross the origin spans from its high part, across the origin,
        // to its low part. Its end is lifted by the record's length, so the span still runs from start to end.
        let partStrands = Set(readingOrder.map { $0.strand ?? annotation.strand })
        let bothStrands = partsLieOnBothStrands(annotation)
        // Along its strand, a part that goes back has passed the origin, or the parts are out of order.
        let minus = partStrands.contains(.reverse)
        let goesBack = readingOrder.indices.dropFirst().contains {
            minus ? readingOrder[$0].start > readingOrder[$0 - 1].start : readingOrder[$0].start < readingOrder[$0 - 1].start
        }
        let crossing = circular ? originCrossing(readingOrder, of: annotation) : nil
        if let wrap = crossing {
            (spanStart, spanEnd) = (wrap.start, wrap.end + chromosomeLength)
        } else if !(annotation.isDiscontinuous && concatenateExons), bothStrands || goesBack {
            // Any other span runs from the first part to the last only when the parts keep to one strand and never go
            // back along it. Otherwise the box from the lowest to the highest coordinate is not the feature's bases.
            throw ExtractionError.noSingleSpan(feature: annotation.name)
        }
        let flanked = flank5Prime > 0 || flank3Prime > 0
        // Parts on both strands give no one upstream or downstream side, so a flank would be the wrong bases.
        if bothStrands, flanked { throw ExtractionError.mixedStrandFlanks }
        // Parts that go back on one strand, other than one crossing of the origin, leave the 5' and 3' ends away from the
        // box's edges, where the flanks are read (EXTRACT-OUT-OF-ORDER-FLANKS-BOX).
        if goesBack, crossing == nil, flanked { throw ExtractionError.outOfOrderFlanks }

        // Flanks are specified in feature orientation (5' flank is
        // upstream of the gene, 3' flank is downstream), not by coordinate. For
        // a minus-strand feature, "upstream" is the higher genomic coordinate,
        // so the flank amounts are swapped before being applied to the genomic
        // bounding box.
        let isReverseStrand = annotation.strand == .reverse
        let genomicFlank5 = isReverseStrand ? flank3Prime : flank5Prime
        let genomicFlank3 = isReverseStrand ? flank5Prime : flank3Prime
        // A flank stops at a linear record's ends, and on a circular one where it would reach the feature's own span.
        let room = max(0, chromosomeLength - (spanEnd - spanStart))
        let flankBefore = min(genomicFlank5, circular ? room : spanStart)
        let flankAfter = min(genomicFlank3, circular ? room - flankBefore : chromosomeLength - spanEnd)
        // A flank shortened either way is named in the header, in feature orientation (genbank-locations.md, Flanks).
        // A feature that runs past a linear record's end leaves `flankAfter` below 0, which takes no flank bases.
        let (taken5, taken3) = isReverseStrand
            ? (max(0, flankAfter), max(0, flankBefore)) : (max(0, flankBefore), max(0, flankAfter))
        let shortFlanks = [("5'", taken5, flank5Prime), ("3'", taken3, flank3Prime)]
            .filter { $0.1 < $0.2 }.map { "[\($0.0) flank \($0.1) of \($0.2) bp]" }
        let regionStart = spanStart - flankBefore
        let regionEnd = spanEnd + flankAfter
        // Plus-strand bases, read across the origin of a circular record.
        func read(_ start: Int, _ end: Int) throws -> String {
            try readAcrossOrigin(chromosome, start, end, circular: circular, length: chromosomeLength, sequenceProvider)
        }

        let finalSequence: String
        let isConcatenated: Bool
        // A span or flank across the origin ends below its start (`ExtractionResult.effectiveEnd`).
        func onRecord(_ start: Int, _ end: Int) -> (start: Int, end: Int) {
            Self.onRecord(start, end, circular: circular, length: chromosomeLength)
        }
        let (effectiveStart, effectiveEnd) = onRecord(regionStart, regionEnd)

        if annotation.isDiscontinuous && concatenateExons {
            // Fetch the two flanking segments once, in genomic order.
            // A flank that was asked for and cannot be read is a failed read, as an exon is. Leaving it
            // out would hand back a shorter sequence with no word.
            let lowFlankSeq: String? = try flankBefore > 0 ? read(regionStart, spanStart) : nil
            let highFlankSeq: String? = try flankAfter > 0 ? read(spanEnd, regionEnd) : nil

            // F, the feature's bases 5' to 3': its parts in reading order, each minus part turned. A turned minus
            // feature and any other feature left unturned give F, and the other choice gives the reverse
            // complement of F, so the two outputs of one feature are always each other's reverse complement.
            var featureBases = ""
            for interval in readingOrder {
                guard let exonSeq = sequenceProvider(chromosome, interval.start, interval.end) else {
                    throw ExtractionError.sequenceNotAvailable(
                        "\(chromosome):\(interval.start)-\(interval.end)"
                    )
                }
                let partStrand = interval.strand ?? annotation.strand
                featureBases += partStrand == .reverse ? TranslationEngine.reverseComplement(exonSeq) : exonSeq
            }
            let exonsInOrder = isReverseStrand == reverseComplement
                ? featureBases : TranslationEngine.reverseComplement(featureBases)

            if reverseComplement {
                // Feature 5' end is the genomic-high-coordinate side on the
                // reverse strand, so the (already individually RC'd) high-side
                // flank comes first, then the exons, then the low-side flank.
                let rcHighFlank = highFlankSeq.map { TranslationEngine.reverseComplement($0) } ?? ""
                let rcLowFlank = lowFlankSeq.map { TranslationEngine.reverseComplement($0) } ?? ""
                finalSequence = rcHighFlank + exonsInOrder + rcLowFlank
            } else {
                finalSequence = (lowFlankSeq ?? "") + exonsInOrder + (highFlankSeq ?? "")
            }
            isConcatenated = true
        } else {
            // Contiguous: fetch the span + flanking
            let rawSequence = try read(regionStart, regionEnd)
            finalSequence = reverseComplement ? TranslationEngine.reverseComplement(rawSequence) : rawSequence
            isConcatenated = false
        }

        // CDS translation
        let proteinSequence: String?
        let proteinBasesRead: Int?
        let proteinBasesAnnotated: Int?
        if annotation.type == .cds {
            // Ask only for the bases the chromosome holds. A segment that runs past the end comes back
            // short, and the engine moves the frame of a reverse-strand CDS by the bases that are missing,
            // whatever the provider does with a range it cannot serve in full.
            let result = TranslationEngine.translateCDS(
                annotation: annotation,
                sequenceProvider: { start, end in
                    let clampedEnd = min(end, chromosomeLength)
                    guard start < clampedEnd else { return nil }
                    return sequenceProvider(chromosome, start, clampedEnd)
                }
            )
            proteinSequence = result?.protein
            // The figures travel with the protein so the record can say when a clip made it shorter.
            proteinBasesRead = result?.codingBasesRead
            proteinBasesAnnotated = result?.annotatedCodingLength
        } else {
            proteinSequence = nil
            proteinBasesRead = nil
            proteinBasesAnnotated = nil
        }

        func header(_ start: Int, _ end: Int, shortFlanks: [String]) -> String {
            buildHeader(
                name: annotation.name,
                chromosome: chromosome,
                start: start,
                end: end,
                length: finalSequence.count,
                reverseComplement: reverseComplement,
                concatenated: isConcatenated,
                strand: annotation.strand,
                annotationType: annotation.type,
                // The bases read 5' to 3' on the feature's strand: a minus feature turned, or another joined and not.
                featureOrientation: annotation.strand == .reverse ? reverseComplement : (isConcatenated && !reverseComplement),
                circularLength: circular ? chromosomeLength : nil,
                shortFlanks: shortFlanks
            )
        }
        // The protein is read from the CDS alone, so its header starts from the feature's own span, never a flank.
        let featureSpan = onRecord(spanStart, spanEnd)

        return ExtractionResult(
            fastaHeader: header(effectiveStart, effectiveEnd, shortFlanks: shortFlanks),
            nucleotideSequence: finalSequence,
            proteinSequence: proteinSequence,
            sourceName: annotation.name,
            chromosome: chromosome,
            effectiveStart: effectiveStart,
            effectiveEnd: effectiveEnd,
            isReverseComplement: reverseComplement,
            proteinBasesRead: proteinBasesRead,
            proteinBasesAnnotated: proteinBasesAnnotated,
            featureHeader: proteinSequence == nil ? nil : header(featureSpan.start, featureSpan.end, shortFlanks: [])
        )
    }

    /// Plus-strand bases from `start` to `end`, read across the origin of a circular record.
    private static func readAcrossOrigin(
        _ chromosome: String, _ start: Int, _ end: Int, circular: Bool, length: Int, _ sequenceProvider: SequenceProvider
    ) throws -> String {
        var pieces = [(start, end)]
        if circular {
            let first = (start % length + length) % length
            let last = first + end - start
            pieces = last <= length ? [(first, last)] : [(first, length), (0, last - length)]
        }
        return try pieces.map { piece in
            guard let bases = sequenceProvider(chromosome, piece.0, piece.1) else {
                throw ExtractionError.sequenceNotAvailable("\(chromosome):\(piece.0)-\(piece.1)")
            }
            return bases
        }.joined()
    }

    /// A span on the record. Across the origin of a circular record it ends at or below its start.
    private static func onRecord(_ start: Int, _ end: Int, circular: Bool, length: Int) -> (start: Int, end: Int) {
        guard circular else { return (start, end) }
        return ((start % length + length) % length, ((end - 1) % length + length) % length + 1)
    }

    /// Whether a feature's parts lie on both strands, each part read on its own strand or else on the feature's. Such a
    /// feature takes no flank (EXTRACT-MIXED-STRAND-FLANKS-PLUS), and New Bundle refuses it, since the bundle's command
    /// cannot carry each part's strand (NEW-BUNDLE-MIXED-STRAND-PARTS-ONE-STRAND).
    public static func partsLieOnBothStrands(_ annotation: SequenceAnnotation) -> Bool {
        Set(annotation.intervals.map { $0.strand ?? annotation.strand }).isSuperset(of: [.forward, .reverse])
    }

    /// R-BIO items 1 and 2 (CIRCULAR-SPAN-AND-FLANKS-LINEAR-BOX). A GFF3 or BED import keeps a feature across the origin
    /// of a circular record as ascending parts with no location text, one at the record's first base and one at its last,
    /// so the order of its parts is lost and they read as the box. Two parts of one strand have one reading across the
    /// origin, the INSDC `join(high..len,1..low)`, which comes back as the feature with that location text, so every
    /// reader of the reading order, the translation's too, takes it. Three or more are refused with words, since a guess
    /// would give wrong bases. Nil for any other feature.
    private static func originJoinOfAscendingParts(_ annotation: SequenceAnnotation, length: Int) throws -> SequenceAnnotation? {
        let parts = annotation.intervals
        let strands = Set(parts.map { $0.strand ?? annotation.strand })
        guard parts.count > 1, strands.count == 1,
              annotation.qualifier(SequenceAnnotation.rawGenBankLocationQualifierKey) == nil,
              zip(parts, parts.dropFirst()).allSatisfy({ $0.start <= $1.start }),
              parts[0].start == 0, parts.contains(where: { $0.end == length }) else { return nil }
        guard parts.count == 2 else { throw ExtractionError.originOrderNotStored(feature: annotation.name) }
        let (low, high) = (parts[0], parts[1])
        guard low.end <= high.start, high.end == length else { return nil }
        let location = "join(\(high.start + 1)..\(high.end),\(low.start + 1)..\(low.end))"
        var joined = annotation
        joined.intervals = [high, low]
        joined.qualifiers[SequenceAnnotation.rawGenBankLocationQualifierKey] =
            AnnotationQualifier(strands.first == .reverse ? "complement(\(location))" : location)
        return joined
    }

    /// The span of a one-strand feature whose parts, in reading order, cross the origin once: from the start of its
    /// parts past the origin's high side to the end of its parts on the low side. Nil for any other feature.
    private static func originCrossing(
        _ parts: [AnnotationInterval], of annotation: SequenceAnnotation
    ) -> (start: Int, end: Int)? {
        let strands = Set(parts.map { $0.strand ?? annotation.strand })
        guard parts.count > 1, strands.count == 1 else { return nil }
        let minus = strands.first == .reverse
        // Along its strand, a part that goes back has passed the origin.
        let backs = parts.indices.dropFirst().filter {
            minus ? parts[$0].start > parts[$0 - 1].start : parts[$0].start < parts[$0 - 1].start
        }
        guard backs.count == 1, let back = backs.first else { return nil }
        let (low, high) = minus ? (parts[..<back], parts[back...]) : (parts[back...], parts[..<back])
        let start = high.map(\.start).min()!, end = low.map(\.end).max()!
        return end <= start ? (start, end) : nil
    }

    private static func buildHeader(
        name: String,
        chromosome: String,
        start: Int,
        end: Int,
        length: Int,
        reverseComplement: Bool,
        concatenated: Bool,
        strand: Strand? = nil,
        annotationType: AnnotationType? = nil,
        featureOrientation: Bool = false,
        circularLength: Int? = nil,
        shortFlanks: [String] = []
    ) -> String {
        // Coordinates are written 1-based inclusive (the convention the ruler, the
        // annotation drawer, Go to Location and the CLI region argument all use) and the
        // bracket says so, so a reader can paste the span straight back into Go to Location.
        // Internal storage stays 0-based half-open; see `GenomicRegion.displayString`.
        var parts = [name]
        let region: String
        if let length = circularLength, end <= start {
            // A span across the origin of a circular record names its two pieces.
            region = GenomicRegion.plainDisplayString(chromosome: chromosome, start: start, end: length) + " and "
                + GenomicRegion.plainDisplayString(chromosome: chromosome, start: 0, end: end) + " across the origin"
        } else {
            region = GenomicRegion.plainDisplayString(chromosome: chromosome, start: start, end: end)
        }
        parts.append("[\(region), \(GenomicRegion.displayCoordinateSystem)]")

        if let type = annotationType {
            parts.append("[\(type.rawValue)]")
        }

        if let strand = strand, strand != .unknown {
            parts.append("[strand: \(strand.rawValue)]")
            // Bases that read on the other strand than the feature's say so (PROBE-S1 item 2, Codex item 2).
            if strand == .reverse && !reverseComplement {
                parts.append("[plus-strand bases]")
            } else if strand == .forward && reverseComplement {
                parts.append("[minus-strand bases]")
            }
        }

        if reverseComplement {
            parts.append("[reverse complement]")
        }

        if concatenated {
            parts.append("[exons concatenated]")
        }

        // Label output that has been reoriented to feature (5'->3')
        // orientation, as distinct from the raw plus-strand genomic span, so a
        // reader is not misled about which convention the header coordinates
        // and sequence follow.
        if featureOrientation {
            parts.append("[feature orientation]")
        }

        parts.append(contentsOf: shortFlanks)
        parts.append("[\(length) bp]")

        return parts.joined(separator: " ")
    }

    private static func wrapSequence(_ sequence: String, lineWidth: Int) -> String {
        guard lineWidth > 0 else { return sequence + "\n" }
        var result = ""
        var index = sequence.startIndex
        while index < sequence.endIndex {
            let end = sequence.index(index, offsetBy: lineWidth, limitedBy: sequence.endIndex) ?? sequence.endIndex
            result += sequence[index..<end]
            result += "\n"
            index = end
        }
        return result
    }
}
