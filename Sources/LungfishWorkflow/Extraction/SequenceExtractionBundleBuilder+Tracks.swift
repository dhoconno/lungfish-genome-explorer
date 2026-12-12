// SequenceExtractionBundleBuilder+Tracks.swift - The region bundle that keeps the source bundle's tracks
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO
import os.log

private let trackLogger = Logger(subsystem: LogSubsystem.workflow, category: "SequenceExtraction")

/// An annotation track of the source bundle whose features in the region the extracted bundle keeps.
package struct SequenceExtractionSourceAnnotationTrack: Sendable {
    package let id: String
    package let name: String
    package let databaseURL: URL
    package let annotationType: AnnotationTrackType

    package init(id: String, name: String, databaseURL: URL, annotationType: AnnotationTrackType) {
        self.id = id
        self.name = name
        self.databaseURL = databaseURL
        self.annotationType = annotationType
    }
}

/// A variant track of the source bundle whose calls in the region the extracted bundle keeps.
package struct SequenceExtractionSourceVariantTrack: Sendable {
    package let id: String
    package let name: String
    package let databaseURL: URL
    package let variantType: VariantTrackType

    package init(id: String, name: String, databaseURL: URL, variantType: VariantTrackType) {
        self.id = id
        self.name = name
        self.databaseURL = databaseURL
        self.variantType = variantType
    }
}

extension SequenceExtractionBundleBuilder {

    /// Builds `<bundleName>.lungfishref` in `outputDirectory` from the region's FASTA at `fastaURL`
    /// with bgzip and samtools faidx, keeps the source tracks' features and calls in the region at
    /// the region's coordinates, the calls only for the samples of the filter, and writes the
    /// manifest. The caller publishes the bundle and writes its one record. Moved from the app's
    /// `SequenceExtractionPipeline` (2.11 A48 M1).
    func buildTrackBundle(
        request: SequenceExtractionBundleBuildRequest,
        fastaURL: URL,
        bundleName: String,
        outputDirectory: URL,
        tempDirectory: URL,
        progressHandler: (@Sendable (Double, String) -> Void)?
    ) async throws -> (url: URL, copyFailedTracks: [AnnotationDatabase.LeftOutTrack]) {
        let fileManager = FileManager.default
        let result = request.result

        progressHandler?(0.15, "Checking tools...")
        try await BundleBuildHelpers.validateTools(using: toolRunner)

        progressHandler?(0.30, "Compressing (bgzip)...")
        let bgzipResult = try await toolRunner.bgzipCompress(inputPath: fastaURL, keepOriginal: false)
        guard bgzipResult.isSuccess else {
            throw BundleBuildError.compressionFailed(bgzipResult.combinedOutput)
        }
        let compressedFASTA = fastaURL.appendingPathExtension("gz")

        progressHandler?(0.50, "Indexing (samtools faidx)...")
        let faiResult = try await toolRunner.indexFASTA(fastaPath: compressedFASTA)
        guard faiResult.isSuccess else {
            throw BundleBuildError.indexingFailed(faiResult.combinedOutput)
        }
        let faiURL = compressedFASTA.appendingPathExtension("fai")
        let gziURL = compressedFASTA.appendingPathExtension("gzi")
        let chromosomes = try BundleBuildHelpers.parseFai(at: faiURL)
        let totalLength = chromosomes.reduce(Int64(0)) { $0 + $1.length }

        progressHandler?(0.70, "Creating bundle...")
        let bundleURL = outputDirectory.appendingPathComponent("\(bundleName).lungfishref", isDirectory: true)
        let genomeDir = bundleURL.appendingPathComponent("genome", isDirectory: true)
        try fileManager.createDirectory(at: genomeDir, withIntermediateDirectories: true)
        try fileManager.moveItem(at: compressedFASTA, to: genomeDir.appendingPathComponent("sequence.fa.gz"))
        try fileManager.moveItem(at: faiURL, to: genomeDir.appendingPathComponent("sequence.fa.gz.fai"))
        let hasGzi = fileManager.fileExists(atPath: gziURL.path)
        if hasGzi {
            try fileManager.moveItem(at: gziURL, to: genomeDir.appendingPathComponent("sequence.fa.gz.gzi"))
        }

        let newChromName = chromosomes.first?.name ?? BundleBuildHelpers.sanitizedFilename(result.sourceName)
        var annotationTracks: [AnnotationTrackInfo] = []
        var copyFailedTracks: [AnnotationDatabase.LeftOutTrack] = []
        if !request.isConcatenated, !request.sourceAnnotationTracks.isEmpty {
            progressHandler?(0.78, "Extracting annotations...")
            (annotationTracks, copyFailedTracks) = try extractAnnotationTracks(
                request: request, newChromName: newChromName, bundleURL: bundleURL, tempDirectory: tempDirectory)
        }
        var variantTracks: [VariantTrackInfo] = []
        if !request.isConcatenated, !request.sourceVariantTracks.isEmpty {
            progressHandler?(0.82, "Extracting variants...")
            let extracted = try extractVariantTracks(request: request, newChromName: newChromName, bundleURL: bundleURL)
            variantTracks = extracted.tracks
            copyFailedTracks += extracted.copyFailed
        }

        progressHandler?(0.88, "Writing manifest...")
        let coordinateLabel = "\(result.chromosome):\(result.effectiveStart)-\(result.effectiveEnd)"
        let description: String
        if let source = request.sourceBundleName {
            description = "Extracted from \(source) at \(coordinateLabel)"
        } else {
            description = "Extracted sequence at \(coordinateLabel)"
        }
        let manifest = BundleManifest(
            name: request.desiredBundleName ?? result.sourceName,
            identifier: Self.extractedIdentifier(forBundleNamed: bundleName),
            description: description,
            source: SourceInfo(
                organism: request.sourceBundleName ?? "Unknown",
                commonName: nil,
                taxonomyId: nil,
                assembly: "Extracted",
                assemblyAccession: nil,
                database: nil,
                sourceURL: nil,
                downloadDate: Date(),
                notes: description
            ),
            genome: GenomeInfo(
                path: "genome/sequence.fa.gz",
                indexPath: "genome/sequence.fa.gz.fai",
                gzipIndexPath: hasGzi ? "genome/sequence.fa.gz.gzi" : nil,
                totalLength: totalLength,
                chromosomes: chromosomes,
                md5Checksum: nil
            ),
            annotations: annotationTracks,
            variants: variantTracks
        )
        try manifest.save(to: bundleURL)
        return (bundleURL, copyFailedTracks)
    }

    /// Copies each source annotation track's features in the region, at the region's coordinates,
    /// into `annotations/`. A `region` feature that spans the extraction is left out, and a track
    /// that keeps no feature is skipped. A track whose copy fails is skipped too and comes back by name, so the
    /// run names it among the left-out tracks as it names a track whose database could not be opened.
    private func extractAnnotationTracks(
        request: SequenceExtractionBundleBuildRequest,
        newChromName: String,
        bundleURL: URL,
        tempDirectory: URL
    ) throws -> (tracks: [AnnotationTrackInfo], copyFailed: [AnnotationDatabase.LeftOutTrack]) {
        let result = request.result
        let annotationsDir = bundleURL.appendingPathComponent("annotations", isDirectory: true)
        try FileManager.default.createDirectory(at: annotationsDir, withIntermediateDirectories: true)

        var annotationTracks: [AnnotationTrackInfo] = []
        var copyFailed: [AnnotationDatabase.LeftOutTrack] = []
        for (trackIndex, sourceTrack) in request.sourceAnnotationTracks.enumerated() {
            do {
                let sourceDB = try AnnotationDatabase(url: sourceTrack.databaseURL)
                let queryChromosomes = Self.annotationChromosomeCandidates(
                    sourceChromosome: result.chromosome,
                    sourceBundleChromosomes: request.sourceBundleChromosomes,
                    annotationChromosomes: sourceDB.allChromosomes()
                )
                // A span across the origin of a circular record is read as its two pieces on the source.
                let pieces = Self.sourcePieces(of: result)
                var queried: [AnnotationDatabaseRecord] = []
                for queryChromosome in queryChromosomes {
                    for piece in pieces {
                        // Use a large cap for extraction paths so full-region content is preserved.
                        queried += sourceDB.queryByRegion(
                            chromosome: queryChromosome, start: piece.queryStart, end: piece.queryEnd, limit: 1_000_000
                        )
                    }
                }
                let sourceRecords = Self.distinctSourceRecords(queried)
                let extractionSpan = pieces.reduce(0) { $0 + $1.queryEnd - $1.queryStart }

                let transformed = sourceRecords.compactMap { record -> AnnotationDatabaseRecord? in
                    // Skip "region" annotations that span the entire extraction. They mark
                    // chromosome or contig bounds and mean nothing in an extracted sub-sequence.
                    if record.type == "region" {
                        let span = record.end - record.start
                        if span >= Int(Double(extractionSpan) * 0.90) {
                            return nil
                        }
                    }
                    // Each piece maps its part of the record to the new sequence, and a record on both pieces, such as
                    // a gene across the origin, stays one record.
                    return Self.joinedAcrossOrigin(pieces.compactMap { piece in
                        record.transformed(
                            extractionStart: piece.extractionStart,
                            extractionEnd: piece.extractionEnd,
                            isReverseComplement: result.isReverseComplement,
                            newChromosome: newChromName
                        )
                    }, junction: result.isReverseComplement ? result.effectiveEnd : extractionSpan - result.effectiveEnd)
                }

                guard !transformed.isEmpty else { continue }

                let sanitizedTrackID = BundleBuildHelpers.sanitizedFilename(sourceTrack.id)
                let trackID = sanitizedTrackID.isEmpty ? UUID().uuidString : sanitizedTrackID
                let dbFilename = "annotations_\(trackIndex)_\(trackID).db"

                let bedURL = tempDirectory.appendingPathComponent("\(dbFilename).bed")
                let bedContent = transformed.map { $0.toBED12PlusLine() }.joined(separator: "\n")
                try bedContent.write(to: bedURL, atomically: true, encoding: .utf8)

                let dbURL = annotationsDir.appendingPathComponent(dbFilename)
                let dbRecordCount = try AnnotationDatabase.createFromBED(bedURL: bedURL, outputURL: dbURL)
                guard dbRecordCount > 0 else { continue }

                let relativePath = "annotations/\(dbFilename)"
                annotationTracks.append(AnnotationTrackInfo(
                    id: sourceTrack.id,
                    name: sourceTrack.name,
                    description: "Coordinate-transformed annotations from source bundle track '\(sourceTrack.name)'",
                    path: relativePath,
                    databasePath: relativePath,
                    annotationType: sourceTrack.annotationType,
                    featureCount: dbRecordCount
                ))
                trackLogger.info("buildBundle: Extracted \(dbRecordCount) annotations for track \(sourceTrack.id)")
            } catch {
                trackLogger.warning("buildBundle: Annotation extraction failed for track \(sourceTrack.id, privacy: .public) (non-fatal): \(error.localizedDescription)")
                copyFailed.append(AnnotationDatabase.LeftOutTrack(
                    id: sourceTrack.id, name: sourceTrack.name, copyFailure: error.localizedDescription
                ))
            }
        }
        return (annotationTracks, copyFailed)
    }

    /// Copies each source variant track's calls in the region, at the region's coordinates and for
    /// the samples of the filter only, into `variants/`. It reads the variant chromosome the viewer shows on the extracted
    /// chromosome (`VariantDatabase.viewerPlacement`), so the calls the region shows are the calls the bundle keeps. A track
    /// that keeps no call is skipped, and is named with the reason when its calls lie only on chromosomes that match no
    /// chromosome of the source bundle (EXTRACT-VARIANT-ZERO-CALL-ALIAS). A track whose database cannot be opened or whose
    /// copy fails is skipped too and comes back by name (EXTRACT-VARIANT-COPY-FAIL-LOG-ONLY), so the run names it among the
    /// left-out tracks as it names an annotation track that failed.
    private func extractVariantTracks(
        request: SequenceExtractionBundleBuildRequest,
        newChromName: String,
        bundleURL: URL
    ) throws -> (tracks: [VariantTrackInfo], copyFailed: [AnnotationDatabase.LeftOutTrack]) {
        let result = request.result
        let fileManager = FileManager.default
        let variantsDir = bundleURL.appendingPathComponent("variants", isDirectory: true)
        try fileManager.createDirectory(at: variantsDir, withIntermediateDirectories: true)

        var variantTracks: [VariantTrackInfo] = []
        var copyFailed: [AnnotationDatabase.LeftOutTrack] = []
        for (trackIndex, sourceTrack) in request.sourceVariantTracks.enumerated() {
            let sanitizedTrackID = BundleBuildHelpers.sanitizedFilename(sourceTrack.id)
            let trackID = sanitizedTrackID.isEmpty ? UUID().uuidString : sanitizedTrackID
            let dbFilename = "variants_\(trackIndex)_\(trackID).db"
            // The copy creates this file before it fills it, so a copy that fails leaves it partial (EXTRACT-VARIANT-PARTIAL-DB-LISTED).
            let dbURL = variantsDir.appendingPathComponent(dbFilename)
            // A variant copy reads one range, so a span across the origin of a circular record leaves the track out with
            // words, never with the calls of one piece only (CIRCULAR-SPAN-AND-FLANKS-LINEAR-BOX).
            guard Self.sourcePieces(of: result).count == 1 else {
                copyFailed.append(AnnotationDatabase.LeftOutTrack(
                    id: sourceTrack.id, name: sourceTrack.name, isVariantTrack: true,
                    copyFailure: "the extracted span runs across the origin of a circular sequence, and a variant track is copied for one range only"
                ))
                continue
            }
            var opened = false
            do {
                let sourceDB = try VariantDatabase(url: sourceTrack.databaseURL)
                opened = true
                // The variant chromosome the viewer shows on the extracted chromosome, by the one shared placement, so the
                // calls a region shows are the calls the bundle keeps (EXTRACT-VARIANT-ZERO-CALL-ALIAS).
                let placement = sourceDB.viewerPlacement(
                    ofBundleChromosome: result.chromosome, bundleChromosomes: request.sourceBundleChromosomes
                )
                let variantCount = try sourceDB.extractRegion(
                    chromosome: result.chromosome,
                    chromosomeAliases: placement.shownChromosome.map { [$0] } ?? [],
                    start: result.effectiveStart,
                    end: result.effectiveEnd,
                    outputURL: dbURL,
                    newChromosome: newChromName,
                    sampleFilter: request.sampleFilter,
                    isReverseComplement: result.isReverseComplement
                )

                guard variantCount > 0 else {
                    try? fileManager.removeItem(at: dbURL)
                    // A track is named only when it maps no call at all, so every chromosome it holds matches no chromosome of
                    // the source bundle and the viewer shows none of its calls. A track with a chromosome the bundle holds or
                    // places keeps calls in the bundle, so a region without them is no reason to import the VCF again.
                    if placement.shownChromosome == nil, !placement.unplacedChromosomes.isEmpty,
                       placement.unplacedChromosomes.count == sourceDB.allChromosomes().count,
                       !request.sourceBundleChromosomes.isEmpty {
                        copyFailed.append(AnnotationDatabase.LeftOutTrack(
                            id: sourceTrack.id, name: sourceTrack.name, isVariantTrack: true,
                            copyFailure: Self.unplacedCallsReason(placement.unplacedChromosomes, chromosome: result.chromosome)
                        ))
                    }
                    continue
                }

                let relativePath = "variants/\(dbFilename)"
                variantTracks.append(VariantTrackInfo(
                    id: sourceTrack.id,
                    name: sourceTrack.name,
                    description: "Variants extracted from \(result.chromosome):\(result.effectiveStart)-\(result.effectiveEnd)",
                    path: relativePath,
                    indexPath: relativePath,
                    databasePath: relativePath,
                    variantType: sourceTrack.variantType,
                    variantCount: variantCount
                ))
                trackLogger.info("buildBundle: Extracted \(variantCount) variants for track \(sourceTrack.id)")
            } catch {
                trackLogger.warning("buildBundle: Variant extraction failed for track \(sourceTrack.id, privacy: .public) (non-fatal): \(error.localizedDescription)")
                try? fileManager.removeItem(at: dbURL)
                // A variant database a newer version of Lungfish made is refused by the reader, so the words say to update. A
                // database that opened and whose copy failed says it could not be copied, with the reason.
                copyFailed.append(AnnotationDatabase.LeftOutTrack(
                    id: sourceTrack.id, name: sourceTrack.name,
                    madeByNewerVersion: AnnotationDatabase.isNewerSchema(error) ? true : nil, isVariantTrack: true,
                    copyFailure: opened ? error.localizedDescription : nil
                ))
            }
        }
        return (variantTracks, copyFailed)
    }

    /// Why a variant track keeps no call when its calls lie only on `unplaced`, chromosomes that match no chromosome of the
    /// source bundle. The list names three chromosomes at most and counts the rest.
    static func unplacedCallsReason(_ unplaced: [String], chromosome: String) -> String {
        let named = Array(unplaced.prefix(3))
        let rest = unplaced.count - named.count
        let list: String
        if rest > 0 {
            list = named.joined(separator: ", ") + " and \(rest) more"
        } else if named.count > 1 {
            list = named.dropLast().joined(separator: ", ") + " and " + (named.last ?? "")
        } else {
            list = named.first ?? ""
        }
        let verb = unplaced.count == 1 ? "matches" : "match"
        return "its calls are on \(list), which \(verb) no chromosome of the source bundle by name or by length, so the viewer "
            + "does not show them on \(chromosome) either. Name its chromosomes as the bundle does, or give each a ##contig line "
            + "with its length, and import the VCF again"
    }

    /// The chromosome candidates the extraction tried before EXTRACT-VARIANT-ZERO-CALL-ALIAS, after the source chromosome
    /// itself. It mapped a VCF chromosome by name and fell back on the furthest call within 20% of the length (5% above
    /// 1 Mb) only when no name matched, so a track whose calls lay in the first part of the sequence copied none. The
    /// extraction no longer calls it. The Affected results matcher does, to find the bundles that rule left without calls.
    static func legacyVariantChromosomeAliases(
        sourceChromosome: String,
        sourceBundleChromosomes: [ChromosomeInfo],
        variantChromosomes: [String],
        variantChromosomeMaxPositions: [String: Int]
    ) -> [String] {
        guard !sourceBundleChromosomes.isEmpty, !variantChromosomes.isEmpty else { return [] }

        // Build VCF -> bundle mapping using the same logic used elsewhere in the app.
        let vcfToBundle = mapVCFChromosomes(variantChromosomes, toBundleChromosomes: sourceBundleChromosomes)

        // Resolve requested source chromosome to canonical bundle chromosome name.
        let canonicalBundleChromosome = sourceBundleChromosomes.first {
            $0.name == sourceChromosome || $0.aliases.contains(sourceChromosome)
        }?.name ?? sourceChromosome

        var ordered: [String] = []
        var seen = Set<String>()

        func appendUnique(_ value: String) {
            guard seen.insert(value).inserted else { return }
            ordered.append(value)
        }

        // Include explicit aliases attached to this bundle chromosome.
        if let chromInfo = sourceBundleChromosomes.first(where: { $0.name == canonicalBundleChromosome }) {
            for alias in chromInfo.aliases {
                appendUnique(alias)
            }
        }

        // Include VCF chromosome names that map to the target bundle chromosome.
        for (vcfChromosome, bundleChromosome) in vcfToBundle where bundleChromosome == canonicalBundleChromosome {
            appendUnique(vcfChromosome)
        }

        // Length-based fallback for bundles where aliases were not populated in manifest.
        if ordered.isEmpty,
           let targetChrom = sourceBundleChromosomes.first(where: { $0.name == canonicalBundleChromosome }) {
            var bestChromosome: String?
            var bestDelta = Int64.max
            for (variantChromosome, maxPos) in variantChromosomeMaxPositions {
                let maxPos64 = Int64(maxPos)
                guard maxPos64 <= targetChrom.length else { continue }
                let delta = targetChrom.length - maxPos64
                let tolerance = targetChrom.length > 1_000_000
                    ? targetChrom.length / 20   // 5%
                    : targetChrom.length / 5    // 20%
                guard delta < tolerance else { continue }
                if delta < bestDelta {
                    bestDelta = delta
                    bestChromosome = variantChromosome
                }
            }
            if let bestChromosome {
                appendUnique(bestChromosome)
            }
        }

        return ordered.filter { $0 != sourceChromosome }
    }

    /// The pieces of the source an extraction read, each with the range to query and the extraction range that maps it to
    /// the new sequence through `AnnotationDatabaseRecord.transformed`. A span across the origin of a circular record ends
    /// at or below its start (`ExtractionResult.effectiveEnd`) and is two pieces: from its start to the record's end, at the
    /// new sequence's start, and from the record's start to its end, after it. Mapping the low piece through the range that
    /// ends at its end and starts the sequence's length before it puts it after the high piece, turned or not.
    static func sourcePieces(of result: LungfishCore.ExtractionResult) -> [(queryStart: Int, queryEnd: Int, extractionStart: Int, extractionEnd: Int)] {
        let start = result.effectiveStart, end = result.effectiveEnd, total = result.nucleotideSequence.count
        guard end <= start, total > 0 else { return [(start, end, start, end)] }
        let recordLength = total + start - end
        return [(start, recordLength, start, start + total), (0, end, end - total, end)]
    }

    /// One record from the parts of one source record that each piece kept, at the new sequence's coordinates, with a
    /// block that ends at `junction`, where the pieces meet, joined to the block that starts there. Nil when no piece kept
    /// a part.
    static func joinedAcrossOrigin(_ parts: [AnnotationDatabaseRecord], junction: Int) -> AnnotationDatabaseRecord? {
        guard let first = parts.first else { return nil }
        guard parts.count > 1 else { return first }
        func blocks(_ record: AnnotationDatabaseRecord) -> [(start: Int, end: Int)] {
            guard let count = record.blockCount, count > 1, let sizes = record.blockSizes, let starts = record.blockStarts
            else { return [(record.start, record.end)] }
            return zip(starts.split(separator: ",").compactMap { Int($0) }, sizes.split(separator: ",").compactMap { Int($0) })
                .prefix(count).map { (record.start + $0.0, record.start + $0.0 + $0.1) }
        }
        var joined: [(start: Int, end: Int)] = []
        for block in parts.flatMap(blocks).sorted(by: { $0.start < $1.start }) {
            if let last = joined.last, last.end == junction, block.start == junction {
                joined[joined.count - 1].end = block.end
            } else {
                joined.append(block)
            }
        }
        let start = joined[0].start, end = joined.map(\.end).max() ?? joined[0].end
        return AnnotationDatabaseRecord(
            name: first.name, type: first.type, chromosome: first.chromosome, start: start, end: end, strand: first.strand,
            attributes: first.attributes,
            blockCount: joined.count > 1 ? joined.count : nil,
            blockSizes: joined.count > 1 ? joined.map { "\($0.end - $0.start)" }.joined(separator: ",") + "," : nil,
            blockStarts: joined.count > 1 ? joined.map { "\($0.start - start)" }.joined(separator: ",") + "," : nil,
            geneName: first.geneName
        )
    }

    /// The source rows of one track that the region holds, each once and in the order the queries gave them. A row that
    /// more than one query chromosome returns (a chromosome and its alias) is one feature and is copied once. Rows that
    /// only look alike are different features and are all copied: two modification sites on one codon share their name,
    /// type, site and strand and differ in their attributes (BIO-EXTRACT-DROPS-17). The source's own row id names a
    /// row. A record with none is told apart by every column it has.
    static func distinctSourceRecords(_ records: [AnnotationDatabaseRecord]) -> [AnnotationDatabaseRecord] {
        var seen = Set<String>()
        return records.filter { record in
            let identity: String
            if let rowID = record.rowID {
                identity = "row\u{1F}\(rowID)"
            } else {
                identity = [
                    record.name, record.type, record.chromosome, String(record.start), String(record.end), record.strand,
                    record.attributes ?? "", record.blockCount.map { String($0) } ?? "", record.blockSizes ?? "",
                    record.blockStarts ?? "", record.geneName ?? "",
                ].joined(separator: "\u{1F}")
            }
            return seen.insert(identity).inserted
        }
    }

    /// Resolves annotation-track chromosome candidates for extraction queries.
    private static func annotationChromosomeCandidates(
        sourceChromosome: String,
        sourceBundleChromosomes: [ChromosomeInfo],
        annotationChromosomes: [String]
    ) -> [String] {
        guard !annotationChromosomes.isEmpty else { return [sourceChromosome] }
        let available = Set(annotationChromosomes)
        var ordered: [String] = []
        var seen = Set<String>()

        func appendIfAvailable(_ value: String) {
            guard available.contains(value) else { return }
            guard seen.insert(value).inserted else { return }
            ordered.append(value)
        }

        appendIfAvailable(sourceChromosome)

        // Bundle alias + VCF/bundle mapping helpers.
        let vcfToBundle = mapVCFChromosomes(annotationChromosomes, toBundleChromosomes: sourceBundleChromosomes)
        let bundleChromosome = sourceBundleChromosomes.first {
            $0.name == sourceChromosome || $0.aliases.contains(sourceChromosome)
        }
        if let bundleChromosome {
            for alias in bundleChromosome.aliases {
                appendIfAvailable(alias)
            }
            for (annotationChromosome, mappedBundleChromosome) in vcfToBundle where mappedBundleChromosome == bundleChromosome.name {
                appendIfAvailable(annotationChromosome)
            }
        }

        // Basic normalization fallbacks.
        if sourceChromosome.hasPrefix("chr") {
            appendIfAvailable(String(sourceChromosome.dropFirst(3)))
        } else {
            appendIfAvailable("chr" + sourceChromosome)
        }
        if let dot = sourceChromosome.firstIndex(of: ".") {
            appendIfAvailable(String(sourceChromosome[..<dot]))
        }

        return ordered.isEmpty ? [sourceChromosome] : ordered
    }
}
