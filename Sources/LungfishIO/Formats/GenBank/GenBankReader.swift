// GenBankReader.swift - GenBank flat file parser
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore

public struct GenBankParseWarning: Codable, Equatable, Sendable {
    public let message: String
    public let recordIdentifier: String?
    public let featureType: String?
    public let recordFieldKey: String?
    public let sourceLocation: String?
    public let lineNumber: Int?

    public init(
        message: String,
        recordIdentifier: String? = nil,
        featureType: String? = nil,
        recordFieldKey: String? = nil,
        sourceLocation: String? = nil,
        lineNumber: Int? = nil
    ) {
        self.message = message
        self.recordIdentifier = recordIdentifier
        self.featureType = featureType
        self.recordFieldKey = recordFieldKey
        self.sourceLocation = sourceLocation
        self.lineNumber = lineNumber
    }
}

public struct GenBankRecoveryResult: Sendable {
    public let records: [GenBankRecord]
    public let warnings: [GenBankParseWarning]

    public init(records: [GenBankRecord], warnings: [GenBankParseWarning]) {
        self.records = records
        self.warnings = warnings
    }
}

/// A parser for GenBank flat file format (.gb, .gbk, .genbank).
///
/// GenBankReader provides both streaming and batch access to GenBank files.
/// Each record in a GenBank file contains sequence data along with rich
/// annotations including genes, CDS features, and metadata.
///
/// ## File Format
///
/// GenBank files contain one or more records, each ending with `//`:
///
/// ```
/// LOCUS       NC_000001            1234567 bp    DNA     linear   PRI 01-JAN-2024
/// DEFINITION  Homo sapiens chromosome 1, complete sequence.
/// ACCESSION   NC_000001
/// VERSION     NC_000001.11
/// FEATURES             Location/Qualifiers
///      source          1..1234567
///                      /organism="Homo sapiens"
///      gene            1000..5000
///                      /gene="EXAMPLE"
/// ORIGIN
///         1 atgcatgcat gcatgcatgc
/// //
/// ```
///
/// ## Example
///
/// ```swift
/// let reader = try GenBankReader(url: genbankURL)
///
/// // Stream records
/// for try await record in reader.records() {
///     print("\(record.locus.name): \(record.sequence.length) bp")
///     print("Features: \(record.annotations.count)")
/// }
///
/// // Or read all at once
/// let allRecords = try await reader.readAll()
///
/// // Synchronous alternative for non-async contexts
/// let allSync = try reader.readAllSync()
/// ```
public final class GenBankReader: Sendable {
    /// Internal qualifier key used to preserve the original GenBank feature key.
    /// This allows downstream exporters to emit the exact source feature type.
    public static let rawFeatureTypeQualifierKey = "_lf_raw_feature_type"
    /// Internal qualifier key used to preserve the original GenBank location expression.
    public static let rawLocationQualifierKey = "_lf_raw_genbank_location"
    /// The file URL being read
    public let url: URL

    /// Supported file extensions
    public static let supportedExtensions: Set<String> = [
        "gb", "gbk", "genbank", "gbff"
    ]

    /// Creates a GenBank reader for the specified file.
    ///
    /// - Parameter url: The file URL to read
    /// - Throws: `GenBankError.fileNotFound` if the file doesn't exist
    public init(url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw GenBankError.fileNotFound(url)
        }
        self.url = url
    }

    /// Reads all records from the file asynchronously.
    ///
    /// - Returns: Array of GenBank records
    /// - Throws: `GenBankError` if parsing fails
    public func readAll() async throws -> [GenBankRecord] {
        // Delegate to the synchronous implementation. The caller is responsible
        // for running off the main actor when needed.
        try readAllSync()
    }

    /// Reads all records synchronously. For use in contexts where async is unavailable.
    ///
    /// This performs the same parsing as ``readAll()`` but can be called from
    /// synchronous code (e.g., AppKit callbacks, `@objc` action methods).
    ///
    /// - Returns: Array of GenBank records
    /// - Throws: `GenBankError` if parsing fails
    public func readAllSync() throws -> [GenBankRecord] {
        var records: [GenBankRecord] = []
        try parseFileSync { record in
            records.append(record)
        }
        return records
    }

    /// Reads all records while treating malformed individual features as warnings.
    /// Sequence and record parsing remain strict so callers never receive a silently
    /// fabricated reference when the biological sequence itself is invalid.
    public func readAllRecoveringAnnotations() async throws -> GenBankRecoveryResult {
        try readAllRecoveringAnnotationsSync()
    }

    /// Synchronous variant of ``readAllRecoveringAnnotations()``.
    public func readAllRecoveringAnnotationsSync() throws -> GenBankRecoveryResult {
        var records: [GenBankRecord] = []
        var warnings: [GenBankParseWarning] = []
        let scanner = try GenBankRecordScanner(url: url) { [self] lines in
            let (record, _) = try parseRecord(
                lines: lines,
                startIndex: 0,
                featureWarningHandler: { warnings.append($0) }
            )
            return record
        }
        while let record = try scanner.nextRecord() {
            records.append(record)
        }
        return GenBankRecoveryResult(records: records, warnings: warnings)
    }

    /// Returns an async stream of GenBank records.
    ///
    /// This is memory-efficient for large files as it parses one record for
    /// each iterator request instead of letting a producer task run ahead.
    ///
    /// - Returns: An async stream of records
    public func records() -> AsyncThrowingStream<GenBankRecord, Error> {
        do {
            let scanner = try makeRecordScanner()
            return AsyncThrowingStream(unfolding: {
                if Task.isCancelled {
                    scanner.close()
                    return nil
                }
                return try scanner.nextRecord()
            })
        } catch {
            return AsyncThrowingStream(unfolding: {
                throw error
            })
        }
    }

    private func makeRecordScanner() throws -> GenBankRecordScanner {
        try GenBankRecordScanner(url: url) { [self] lines in
            let (record, _) = try parseRecord(lines: lines, startIndex: 0)
            return record
        }
    }

    private final class GenBankRecordScanner: @unchecked Sendable {
        private static let lineFeed = UInt8(ascii: "\n")
        private static let carriageReturn = UInt8(ascii: "\r")
        private static let chunkSize = 64 * 1024

        private let handle: FileHandle
        private let parseRecord: ([String]) throws -> GenBankRecord?
        private var pending = Data()
        private var recordLines: [String] = []
        private var reachedEndOfFile = false
        private var closed = false
        private var previousDelimiterWasCR = false

        init(url: URL, parseRecord: @escaping ([String]) throws -> GenBankRecord?) throws {
            self.handle = try FileHandle(forReadingFrom: url)
            self.parseRecord = parseRecord
            self.recordLines.reserveCapacity(512)
        }

        deinit {
            close()
        }

        func close() {
            guard !closed else { return }
            try? handle.close()
            closed = true
        }

        func nextRecord() throws -> GenBankRecord? {
            while let line = try nextLine() {
                let trimmedLine = line.trimmingCharacters(in: .whitespaces)
                if recordLines.isEmpty && trimmedLine.isEmpty {
                    continue
                }

                recordLines.append(line)
                if trimmedLine == "//", let record = try emitCurrentRecord() {
                    return record
                }
            }

            close()
            guard !recordLines.isEmpty else {
                return nil
            }
            return try emitCurrentRecord()
        }

        private func nextLine() throws -> String? {
            while true {
                if let line = try consumePendingLine() {
                    return line
                }

                guard !reachedEndOfFile else {
                    return nil
                }

                // A plain file's read hands back an autoreleased chunk, so each pass has a pool and its chunk dies with it.
                guard let chunk = try autoreleasepool(invoking: { try handle.read(upToCount: Self.chunkSize) }), !chunk.isEmpty else {
                    reachedEndOfFile = true
                    if pending.isEmpty {
                        return nil
                    }
                    let finalLine = try decodeLine(pending)
                    pending.removeAll(keepingCapacity: true)
                    return finalLine
                }
                pending.append(chunk)
            }
        }

        private func consumePendingLine() throws -> String? {
            while let delimiterIndex = pending.firstIndex(where: { byte in
                byte == Self.lineFeed || byte == Self.carriageReturn
            }) {
                let delimiter = pending[delimiterIndex]
                let lineData = pending[..<delimiterIndex]
                if previousDelimiterWasCR, delimiter == Self.lineFeed, lineData.isEmpty {
                    previousDelimiterWasCR = false
                    pending.removeSubrange(...delimiterIndex)
                    continue
                }

                previousDelimiterWasCR = delimiter == Self.carriageReturn
                pending.removeSubrange(...delimiterIndex)
                return try decodeLine(Data(lineData))
            }
            return nil
        }

        private func decodeLine(_ data: Data) throws -> String {
            var lineData = data
            if lineData.last == Self.carriageReturn {
                lineData.removeLast()
            }
            guard let line = String(data: lineData, encoding: .utf8) else {
                throw GenBankError.invalidEncoding
            }
            return line
        }

        private func emitCurrentRecord() throws -> GenBankRecord? {
            defer {
                recordLines.removeAll(keepingCapacity: true)
            }
            return try parseRecord(recordLines)
        }
    }

    // MARK: - Private Implementation

    /// Core synchronous parsing implementation. Both ``readAll()`` and
    /// ``readAllSync()`` delegate to this method.
    private func parseFileSync(
        onRecord: (GenBankRecord) -> Void
    ) throws {
        let scanner = try makeRecordScanner()
        while let record = try scanner.nextRecord() {
            onRecord(record)
        }
    }

    private func parseRecord(
        lines: [String],
        startIndex: Int,
        featureWarningHandler: ((GenBankParseWarning) -> Void)? = nil
    ) throws -> (GenBankRecord?, Int) {
        var lineIndex = startIndex
        var locus: LocusInfo?
        var definition: String?
        var accession: String?
        var version: String?
        var features: [SequenceAnnotation] = []
        var sequenceBases = ""
        var recordFields: [GenBankRecordField] = []
        var nextFieldOrdinal = 0
        var currentFieldKey: String?
        var currentFieldStartIndex: Int?
        var currentCommentLabelKey: String?
        var currentReferenceOrdinal: Int?
        var referenceCount = 0

        func appendRecordField(key: String, value: String) {
            recordFields.append(GenBankRecordField(key: key, value: value, ordinal: nextFieldOrdinal))
            nextFieldOrdinal += 1
        }

        func appendToLastRecordField(key: String, value: String) {
            guard !value.isEmpty else { return }
            guard let index = recordFields.lastIndex(where: {
                $0.key.caseInsensitiveCompare(key) == .orderedSame
            }) else {
                appendRecordField(key: key, value: value)
                return
            }
            let existing = recordFields[index]
            recordFields[index] = GenBankRecordField(
                key: existing.key,
                value: existing.value.isEmpty ? value : existing.value + " " + value,
                ordinal: existing.ordinal
            )
        }

        func omitMalformedField(key: String, lineNumber: Int) throws {
            if let currentFieldStartIndex {
                recordFields.removeSubrange(currentFieldStartIndex...)
            }
            guard let featureWarningHandler else {
                throw GenBankError.invalidFormat("Malformed continuation for record field \(key)", line: lineNumber)
            }
            featureWarningHandler(GenBankParseWarning(
                message: "Malformed continuation for record field \(key)",
                recordIdentifier: locus?.name,
                recordFieldKey: key,
                lineNumber: lineNumber
            ))
            currentFieldKey = nil
            currentFieldStartIndex = nil
            currentCommentLabelKey = nil
        }

        func labeledCommentValue(_ value: String) -> (key: String, value: String)? {
            let delimiter: Range<String.Index>
            if let doubleColon = value.range(of: "::") {
                delimiter = doubleColon
            } else if let colon = value.firstIndex(of: ":") {
                delimiter = colon..<value.index(after: colon)
            } else {
                return nil
            }
            let label = String(value[..<delimiter.lowerBound]).trimmingCharacters(in: .whitespaces)
            let labeledValue = String(value[delimiter.upperBound...]).trimmingCharacters(in: .whitespaces)
            guard !label.isEmpty, !labeledValue.isEmpty else { return nil }
            return ("COMMENT.\(label)", labeledValue)
        }

        func isStructuredCommentBoundary(_ value: String) -> Bool {
            value.hasPrefix("##") && (value.hasSuffix("-START##") || value.hasSuffix("-END##"))
        }

        // Track current section
        enum Section {
            case header
            case features
            case origin
        }
        var currentSection: Section = .header

        while lineIndex < lines.count {
            let line = lines[lineIndex]
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)

            // End of record marker
            if trimmedLine == "//" {
                lineIndex += 1
                break
            }

            // Check for section transitions and keywords
            if line.hasPrefix("LOCUS") {
                locus = try parseLocus(line: line, lineNumber: lineIndex + 1)
                if let locus {
                    currentFieldStartIndex = recordFields.count
                    appendRecordField(key: "LOCUS", value: String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces))
                    appendRecordField(key: "LOCUS.NAME", value: locus.name)
                    appendRecordField(key: "LOCUS.LENGTH", value: String(locus.length))
                    appendRecordField(key: "LOCUS.MOLECULE_TYPE", value: locus.moleculeType.rawValue)
                    appendRecordField(key: "LOCUS.TOPOLOGY", value: locus.topology.rawValue)
                    if let division = locus.division { appendRecordField(key: "LOCUS.DIVISION", value: division) }
                    if let date = locus.date { appendRecordField(key: "LOCUS.DATE", value: date) }
                }
                currentFieldKey = "LOCUS"
                currentCommentLabelKey = nil
                currentReferenceOrdinal = nil
                currentSection = .header
            } else if line.hasPrefix("FEATURES") {
                currentSection = .features
                // Parse the features table, passing locus name for per-sequence annotation filtering
                let (parsedFeatures, nextIndex) = try parseFeatures(
                    lines: lines,
                    startIndex: lineIndex + 1,
                    locusName: locus?.name,
                    circularLength: locus?.topology == .circular ? locus?.length : nil,
                    warningHandler: featureWarningHandler
                )
                features = parsedFeatures
                lineIndex = nextIndex
                continue
            } else if line.hasPrefix("ORIGIN") {
                currentSection = .origin
            } else if currentSection == .origin {
                // Parse sequence line: "        1 atgcatgcat gcatgcatgc ..."
                sequenceBases += parseOriginLine(line: line)
            } else if currentSection == .header {
                let leadingSpaceCount = line.prefix { $0 == " " }.count
                let keywordArea = String(line.prefix(12)).trimmingCharacters(in: .whitespaces)

                if leadingSpaceCount == 0 {
                    let tokenEnd = line.firstIndex(where: { $0 == " " || $0 == "\t" }) ?? line.endIndex
                    let key = String(line[..<tokenEnd])
                    let value = String(line[tokenEnd...]).trimmingCharacters(in: .whitespaces)
                    guard !key.isEmpty, key == key.uppercased() else {
                        lineIndex += 1
                        continue
                    }

                    currentFieldStartIndex = recordFields.count
                    let storedValue = key == "COMMENT" && isStructuredCommentBoundary(value) ? "" : value
                    appendRecordField(key: key, value: storedValue)
                    currentFieldKey = key
                    currentCommentLabelKey = nil
                    if key == "REFERENCE" {
                        referenceCount += 1
                        currentReferenceOrdinal = referenceCount
                    } else {
                        currentReferenceOrdinal = nil
                    }

                    if key == "COMMENT", !isStructuredCommentBoundary(value), let labeled = labeledCommentValue(value) {
                        appendRecordField(key: labeled.key, value: labeled.value)
                        currentCommentLabelKey = labeled.key
                    }
                } else if leadingSpaceCount < 12 {
                    let subfield = keywordArea
                    let isNamedSubfield = !subfield.isEmpty && subfield == subfield.uppercased()
                    guard isNamedSubfield else {
                        if let currentFieldKey {
                            try omitMalformedField(key: currentFieldKey, lineNumber: lineIndex + 1)
                        }
                        lineIndex += 1
                        continue
                    }

                    let value = String(line.dropFirst(min(12, line.count))).trimmingCharacters(in: .whitespaces)
                    let key: String
                    if subfield == "ORGANISM" {
                        key = "ORGANISM"
                    } else if let currentReferenceOrdinal {
                        key = "REFERENCE.\(currentReferenceOrdinal).\(subfield)"
                    } else {
                        key = subfield
                    }
                    currentFieldStartIndex = recordFields.count
                    appendRecordField(key: key, value: value)
                    currentFieldKey = key
                    currentCommentLabelKey = nil
                } else if let continuationKey = currentFieldKey {
                    if continuationKey == "DBLINK" {
                        appendRecordField(key: continuationKey, value: trimmedLine)
                    } else if continuationKey == "COMMENT" {
                        if isStructuredCommentBoundary(trimmedLine) {
                            currentCommentLabelKey = nil
                        } else if let labeled = labeledCommentValue(trimmedLine) {
                            appendToLastRecordField(key: continuationKey, value: trimmedLine)
                            appendRecordField(key: labeled.key, value: labeled.value)
                            currentCommentLabelKey = labeled.key
                        } else {
                            appendToLastRecordField(key: continuationKey, value: trimmedLine)
                            if let currentCommentLabelKey {
                                appendToLastRecordField(key: currentCommentLabelKey, value: trimmedLine)
                            }
                        }
                    } else if continuationKey == "ORGANISM" || continuationKey == "TAXONOMY" {
                        appendToLastRecordField(key: "TAXONOMY", value: trimmedLine)
                        currentFieldKey = "TAXONOMY"
                    } else {
                        appendToLastRecordField(key: continuationKey, value: trimmedLine)
                    }
                }
            }

            lineIndex += 1
        }

        definition = recordFields.first(where: { $0.key.caseInsensitiveCompare("DEFINITION") == .orderedSame })?.value
        accession = recordFields.first(where: { $0.key.caseInsensitiveCompare("ACCESSION") == .orderedSame })?.value
            .split(separator: " ").first.map(String.init)
        version = recordFields.first(where: { $0.key.caseInsensitiveCompare("VERSION") == .orderedSame })?.value
            .split(separator: " ").first.map(String.init)

        // Build the record if we have minimum required data
        guard let locusInfo = locus else {
            // No valid LOCUS line found - might be empty space between records
            if startIndex == lineIndex - 1 {
                return (nil, lineIndex)
            }
            throw GenBankError.invalidFormat("Missing LOCUS line", line: startIndex + 1)
        }

        // Create the sequence
        let sequence: Sequence
        if sequenceBases.isEmpty {
            // Some GenBank files might not have sequence data
            sequence = try Sequence(
                name: locusInfo.name,
                description: definition,
                alphabet: locusInfo.moleculeType.alphabet,
                bases: String(repeating: "N", count: locusInfo.length)
            )
        } else {
            do {
                sequence = try Sequence(
                    name: locusInfo.name,
                    description: definition,
                    alphabet: locusInfo.moleculeType.alphabet,
                    bases: sequenceBases.uppercased()
                )
            } catch let error as SequenceError {
                throw GenBankError.invalidSequence(name: locusInfo.name, underlying: error)
            }
        }

        let record = GenBankRecord(
            sequence: Self.markingTopology(sequence, of: locusInfo),
            annotations: annotationsWithResolvedAlleleNames(features),
            locus: locusInfo,
            definition: definition,
            accession: accession,
            version: version,
            recordFields: recordFields
        )

        return (record, lineIndex)
    }

    /// Uses the most specific allele designation available for feature display names.
    ///
    /// IPD records commonly place the full allele only on the gene/CDS features,
    /// while sibling exons carry an abbreviated `gene` qualifier. When the record
    /// contains exactly one allele, that value unambiguously names every non-source
    /// feature in the record. Records containing multiple alleles inherit nothing,
    /// but features with their own allele qualifier still use that full value.
    private func annotationsWithResolvedAlleleNames(
        _ annotations: [SequenceAnnotation]
    ) -> [SequenceAnnotation] {
        var recordAlleles: [String] = []
        var seenAlleles: Set<String> = []

        for annotation in annotations {
            for value in annotation.qualifierValues("allele") {
                let allele = value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !allele.isEmpty, seenAlleles.insert(allele).inserted else { continue }
                recordAlleles.append(allele)
            }
        }

        let inheritedAllele = recordAlleles.count == 1 ? recordAlleles[0] : nil
        return annotations.map { annotation in
            guard annotation.type != .source else { return annotation }

            let directAllele = annotation.qualifierValues("allele")
                .lazy
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
            guard let displayName = directAllele ?? inheritedAllele else { return annotation }

            var resolved = annotation
            resolved.name = displayName
            return resolved
        }
    }

    // MARK: - LOCUS Parsing

    private func parseLocus(line: String, lineNumber: Int) throws -> LocusInfo {
        // LOCUS format:
        // LOCUS       NC_000001            1234567 bp    DNA     linear   PRI 01-JAN-2024
        // Columns are roughly: LOCUS, name, length, unit, moltype, topology, division, date

        let content = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
        let parts = content.split(separator: " ", omittingEmptySubsequences: true).map(String.init)

        guard parts.count >= 4 else {
            throw GenBankError.invalidFormat("Invalid LOCUS line format", line: lineNumber)
        }

        let name = parts[0]

        // Find the length (a number followed by "bp" or "aa")
        var length = 0
        var moleculeType: MoleculeType = .dna
        var topology: Topology = .linear
        var division: String?
        var date: String?

        var index = 1
        while index < parts.count {
            let part = parts[index]

            if let parsedLength = Int(part) {
                length = parsedLength
            } else if part == "bp" {
                // Unit indicator, length should have been parsed already
            } else if part == "aa" {
                // A GenPept line gives its length in aa and leaves the molecule columns blank, so aa marks a protein
                // (GENBANK-PROTEIN-LOCUS-AA).
                moleculeType = .protein
            } else if let molType = MoleculeType(rawValue: part.uppercased()) {
                moleculeType = molType
            } else if let molType = MoleculeType(rawValue: part) {
                moleculeType = molType
            } else if part.lowercased() == "circular" {
                topology = .circular
            } else if part.lowercased() == "linear" {
                topology = .linear
            } else if part.count == 3 && part.uppercased() == part {
                // Division code (PRI, ROD, MAM, etc.)
                division = part
            } else if part.contains("-") && part.count > 8 {
                // Date like "01-JAN-2024"
                date = part
            }

            index += 1
        }

        return LocusInfo(
            name: name,
            length: length,
            moleculeType: moleculeType,
            topology: topology,
            division: division,
            date: date
        )
    }

    // MARK: - Features Parsing

    private func parseFeatures(
        lines: [String],
        startIndex: Int,
        locusName: String?,
        circularLength: Int?,
        warningHandler: ((GenBankParseWarning) -> Void)?
    ) throws -> ([SequenceAnnotation], Int) {
        var features: [SequenceAnnotation] = []
        var lineIndex = startIndex

        // State for building current feature
        var currentFeatureType: String?
        var currentLocation: String?
        var currentQualifiers: [(String, String?)] = []
        var currentQualifierKey: String?
        var currentQualifierValue: String?
        // The 1-based line of the current feature's key, which a left-out feature's warning names.
        var currentFeatureLineNumber = 0

        func resetCurrentFeature() {
            currentFeatureType = nil
            currentLocation = nil
            currentQualifiers = []
            currentQualifierKey = nil
            currentQualifierValue = nil
        }

        func finalizeCurrentFeature() throws {
            guard let featureType = currentFeatureType,
                  let locationStr = currentLocation else {
                return
            }

            // Finalize any pending qualifier
            if let key = currentQualifierKey {
                currentQualifiers.append((key, currentQualifierValue))
            }

            let intervals: [AnnotationInterval]
            let strand: Strand
            do {
                (intervals, strand) = try Self.parseLocation(
                    locationStr, lineNumber: currentFeatureLineNumber, circularLength: circularLength
                )
            } catch {
                guard let warningHandler else { throw error }
                let words: String
                switch error as? GenBankError {
                case .reversedLocation?, .remoteLocation?:
                    words = "Left out this \(featureType). \(error.localizedDescription)"
                default:
                    words = error.localizedDescription
                }
                warningHandler(GenBankParseWarning(
                    message: words,
                    recordIdentifier: locusName,
                    featureType: featureType,
                    sourceLocation: locationStr,
                    lineNumber: currentFeatureLineNumber
                ))
                resetCurrentFeature()
                return
            }

            // Convert qualifiers to dictionary
            var qualifierDict: [String: AnnotationQualifier] = [:]
            for (key, value) in currentQualifiers {
                if let existingQualifier = qualifierDict[key] {
                    // Append to existing qualifier
                    var values = existingQualifier.values
                    if let v = value {
                        values.append(v)
                    }
                    qualifierDict[key] = AnnotationQualifier(values)
                } else {
                    qualifierDict[key] = AnnotationQualifier(value ?? "")
                }
            }

            // Preserve the exact GenBank feature key for downstream serialization, or the stored type its type note keeps.
            let storedType = Self.storedType(ofKey: featureType, qualifiers: &qualifierDict)
            qualifierDict[Self.rawFeatureTypeQualifierKey] = AnnotationQualifier(storedType)
            qualifierDict[Self.rawLocationQualifierKey] = AnnotationQualifier(locationStr)

            // Determine feature name from qualifiers
            let name = qualifierDict["gene"]?.firstValue
                ?? qualifierDict["locus_tag"]?.firstValue
                ?? qualifierDict["product"]?.firstValue
                ?? qualifierDict["label"]?.firstValue
                ?? storedType

            // Map feature type string to AnnotationType
            let annotationType = Self.mapFeatureType(storedType)

            // Carry `/codon_start` onto the 5'-most interval's phase,
            // so translation honors a partial CDS instead of always assuming
            // phase 0. `/codon_start` is 1-based (1, 2, or 3); GFF3/internal
            // phase is 0-based bases-to-skip, so subtract 1. The 5'-most
            // part is the first in reading order: the last stored part under
            // an outermost `complement(...)` and the first stored part
            // otherwise (docs/formats/genbank-locations.md).
            let intervalsWithPhase: [AnnotationInterval]
            if annotationType == .cds,
               let codonStartRaw = qualifierDict["codon_start"]?.firstValue,
               let codonStart = Int(codonStartRaw.trimmingCharacters(in: .whitespaces)),
               (1...3).contains(codonStart),
               !intervals.isEmpty {
                let phase = codonStart - 1
                let fivePrimeIndex = locationStr.trimmingCharacters(in: .whitespaces).hasPrefix("complement(")
                    ? intervals.count - 1
                    : 0
                var updated = intervals
                updated[fivePrimeIndex].phase = phase
                intervalsWithPhase = updated
            } else {
                intervalsWithPhase = intervals
            }

            // Create annotation with chromosome set to locus name for per-sequence filtering
            let annotation = SequenceAnnotation(
                type: annotationType,
                name: name,
                chromosome: locusName,
                intervals: intervalsWithPhase,
                strand: strand,
                qualifiers: qualifierDict,
                note: qualifierDict["note"]?.firstValue
            )
            features.append(annotation)

            resetCurrentFeature()
        }

        while lineIndex < lines.count {
            let line = lines[lineIndex]

            // Check for section end (ORIGIN, CONTIG, or end of file marker)
            if line.hasPrefix("ORIGIN") || line.hasPrefix("CONTIG") || line.hasPrefix("//") {
                try finalizeCurrentFeature()
                break
            }

            // Skip empty lines
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                lineIndex += 1
                continue
            }

            // Check for new feature (feature key starts at column 5, location at column 21)
            // Feature lines have format: "     feature_key     location"
            // Feature keys can start with letters (gene, CDS) or digits (5'UTR, 3'UTR)
            if line.count >= 6 && line.prefix(5) == "     " && !line.hasPrefix("                     /") {
                let featureContent = String(line.dropFirst(5))
                // Check if this looks like a new feature line:
                // - Starts with letter (gene, CDS, exon, etc.)
                // - Starts with digit followed by ' (5'UTR, 3'UTR)
                let firstChar = featureContent.first
                let isNewFeature = firstChar?.isLetter == true ||
                                   (firstChar?.isNumber == true && featureContent.contains("'"))
                if isNewFeature {
                    // This is a new feature
                    try finalizeCurrentFeature()

                    let parts = featureContent.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
                    if parts.count >= 1 {
                        currentFeatureType = String(parts[0])
                        currentLocation = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : ""
                        currentFeatureLineNumber = lineIndex + 1
                    }
                    lineIndex += 1
                    continue
                }
            }

            // Check for qualifier line (starts with 21 spaces and /)
            if line.hasPrefix("                     /") {
                // Finalize previous qualifier if any
                if let key = currentQualifierKey {
                    currentQualifiers.append((key, currentQualifierValue))
                    currentQualifierKey = nil
                    currentQualifierValue = nil
                }

                let qualifierContent = String(line.dropFirst(22)) // Remove leading spaces and /
                if let equalsIndex = qualifierContent.firstIndex(of: "=") {
                    currentQualifierKey = String(qualifierContent[..<equalsIndex])
                    var value = String(qualifierContent[qualifierContent.index(after: equalsIndex)...])
                    // Remove quotes if present
                    if value.hasPrefix("\"") {
                        value = String(value.dropFirst())
                        if value.hasSuffix("\"") {
                            value = String(value.dropLast())
                        }
                    }
                    currentQualifierValue = value
                } else {
                    // Qualifier without value (e.g., /pseudo)
                    currentQualifierKey = qualifierContent
                    currentQualifierValue = nil
                }
                lineIndex += 1
                continue
            }

            // Check for continuation line (21 spaces, no /)
            if line.hasPrefix("                     ") && !line.hasPrefix("                     /") {
                let continuation = line.trimmingCharacters(in: .whitespaces)

                if currentQualifierKey != nil {
                    // Continuation of qualifier value
                    if var value = currentQualifierValue {
                        var contValue = continuation
                        // Handle quoted continuation
                        if contValue.hasSuffix("\"") {
                            contValue = String(contValue.dropLast())
                        }
                        value += contValue
                        currentQualifierValue = value
                    }
                } else if currentLocation != nil {
                    // Continuation of location
                    currentLocation! += continuation
                }
                lineIndex += 1
                continue
            }

            lineIndex += 1
        }

        return (features, lineIndex)
    }

    // MARK: - Location Parsing

    private struct LocationParseResult {
        let intervals: [AnnotationInterval]

        var featureStrand: Strand {
            let intervalStrands = Set(intervals.compactMap(\.strand))
            if intervalStrands.count == 1, let strand = intervalStrands.first {
                return strand
            }
            return .unknown
        }
    }

    /// `circularLength` is the record's length when its LOCUS line says circular, so a span that ends before it
    /// starts reads across the origin. It is nil for a linear record, which refuses such a span.
    static func parseLocation(
        _ locationStr: String, lineNumber: Int, circularLength: Int? = nil
    ) throws -> ([AnnotationInterval], Strand) {
        let location = locationStr.trimmingCharacters(in: .whitespaces)

        let parsedLocation = try parseLocationExpression(
            location, lineNumber: lineNumber, strand: .forward, nested: false, circularLength: circularLength
        )

        return (parsedLocation.intervals, parsedLocation.featureStrand)
    }

    /// Parses `expr` into stored parts (`docs/formats/genbank-locations.md`). `complement(X)` reverses the parts of X
    /// and turns each one. Only an outermost `complement(...)` (`nested` false) keeps the order in which the plus
    /// strand meets its parts, so every other part is stored in reading order.
    private static func parseLocationExpression(
        _ expr: String, lineNumber: Int, strand: Strand, nested: Bool, circularLength: Int?
    ) throws -> LocationParseResult {
        var expression = expr.trimmingCharacters(in: .whitespaces)

        // Handle complement()
        if expression.hasPrefix("complement(") && expression.hasSuffix(")") {
            expression = String(expression.dropFirst(11).dropLast(1))
            let inner = try parseLocationExpression(
                expression, lineNumber: lineNumber, strand: complemented(strand), nested: true,
                circularLength: circularLength
            )
            return nested ? LocationParseResult(intervals: inner.intervals.reversed()) : inner
        }

        // Handle join()
        if expression.hasPrefix("join(") && expression.hasSuffix(")") {
            let inner = String(expression.dropFirst(5).dropLast(1))
            let parts = splitLocationParts(inner)
            var intervals: [AnnotationInterval] = []
            for part in parts {
                let parsedPart = try parseLocationExpression(
                    part, lineNumber: lineNumber, strand: strand, nested: true, circularLength: circularLength
                )
                intervals.append(contentsOf: parsedPart.intervals)
            }
            return LocationParseResult(intervals: intervals)
        }

        // Handle order(), whose parts read as the parts of join() do
        if expression.hasPrefix("order(") && expression.hasSuffix(")") {
            let inner = String(expression.dropFirst(6).dropLast(1))
            let parts = splitLocationParts(inner)
            var intervals: [AnnotationInterval] = []
            for part in parts {
                let parsedPart = try parseLocationExpression(
                    part, lineNumber: lineNumber, strand: strand, nested: true, circularLength: circularLength
                )
                intervals.append(contentsOf: parsedPart.intervals)
            }
            return LocationParseResult(intervals: intervals)
        }

        // Parse simple range: start..end or start^end or single position
        let intervals = try parseSimpleLocation(
            expression, lineNumber: lineNumber, strand: strand, circularLength: circularLength
        )
        return LocationParseResult(intervals: intervals)
    }

    private static func complemented(_ strand: Strand) -> Strand {
        switch strand {
        case .forward:
            return .reverse
        case .reverse:
            return .forward
        case .unknown:
            return .unknown
        }
    }

    private static func splitLocationParts(_ inner: String) -> [String] {
        // Split on commas, but respect nested parentheses
        var parts: [String] = []
        var current = ""
        var depth = 0

        for char in inner {
            if char == "(" {
                depth += 1
                current.append(char)
            } else if char == ")" {
                depth -= 1
                current.append(char)
            } else if char == "," && depth == 0 {
                parts.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(char)
            }
        }
        if !current.isEmpty {
            parts.append(current.trimmingCharacters(in: .whitespaces))
        }
        return parts
    }

    private static func parseSimpleLocation(
        _ expr: String, lineNumber: Int, strand: Strand, circularLength: Int?
    ) throws -> [AnnotationInterval] {
        var expression = expr

        // Handle complement() if still present (nested complement)
        if expression.hasPrefix("complement(") && expression.hasSuffix(")") {
            expression = String(expression.dropFirst(11).dropLast(1))
        }

        // A part in another record, such as `AB123456.1:1..50`, is refused, never read as local bases
        if let colon = expression.firstIndex(of: ":") {
            let accession = String(expression[..<colon]).trimmingCharacters(in: .whitespaces)
            throw GenBankError.remoteLocation(expression, accession: accession)
        }

        // Remove position modifiers like < and >
        expression = expression.replacingOccurrences(of: "<", with: "")
        expression = expression.replacingOccurrences(of: ">", with: "")

        // Handle range: start..end
        if expression.contains("..") {
            let parts = expression.components(separatedBy: "..")
            guard parts.count == 2,
                  let start = parsePosition(parts[0]),
                  let end = parsePosition(parts[1]) else {
                throw GenBankError.invalidLocation(expression)
            }
            return try spanParts(start, end, of: expression, strand: strand, circularLength: circularLength)
        }

        // Handle insertion point: start^end
        if expression.contains("^") {
            let parts = expression.components(separatedBy: "^")
            guard parts.count == 2,
                  let start = parsePosition(parts[0]),
                  let end = parsePosition(parts[1]) else {
                throw GenBankError.invalidLocation(expression)
            }
            // For insertion points, the feature is between the two positions
            return try spanParts(start, end, of: expression, strand: strand, circularLength: circularLength)
        }

        // Single position
        if let pos = parsePosition(expression) {
            // Single position becomes a 1-bp interval
            guard pos >= 1 else { throw GenBankError.invalidLocation(expression) }
            return [AnnotationInterval(start: pos - 1, end: pos, strand: strand)]
        }

        throw GenBankError.invalidLocation(expression)
    }

    /// The 1-based span `start..end` as 0-based stored parts. A span that ends before it starts is the join across
    /// the origin of a circular record, `join(start..length,1..end)`, and is refused on a linear record
    /// (`docs/formats/genbank-locations.md`).
    private static func spanParts(
        _ start: Int, _ end: Int, of expression: String, strand: Strand, circularLength: Int?
    ) throws -> [AnnotationInterval] {
        guard start >= 1, end >= 1 else { throw GenBankError.invalidLocation(expression) }
        if start <= end {
            return [AnnotationInterval(start: start - 1, end: end, strand: strand)]
        }
        guard let length = circularLength else { throw GenBankError.reversedLocation(expression) }
        guard start <= length, end >= 1 else { throw GenBankError.invalidLocation(expression) }
        return [
            AnnotationInterval(start: start - 1, end: length, strand: strand),
            AnnotationInterval(start: 0, end: end, strand: strand),
        ]
    }

    private static func parsePosition(_ str: String) -> Int? {
        // A position with an accession prefix, such as "NC_000001.11:1000", was refused above
        Int(str.trimmingCharacters(in: .whitespaces))
    }

    // MARK: - Origin Parsing

    private func parseOriginLine(line: String) -> String {
        // ORIGIN lines look like: "        1 atgcatgcat gcatgcatgc ..."
        // We need to extract just the sequence characters
        var sequence = ""
        for char in line {
            if char.isLetter {
                sequence.append(char)
            }
        }
        return sequence
    }

    // MARK: - Feature Type Mapping

    /// Maps a GenBank feature type string to an ``AnnotationType`` using the
    /// centralized ``AnnotationType.from(rawString:)`` factory method. This
    /// automatically handles all known types including mat_peptide, sig_peptide,
    /// transit_peptide, regulatory, ncRNA, misc_binding, and protein_bind.
    static func mapFeatureType(_ typeString: String) -> AnnotationType {
        return AnnotationType.from(rawString: typeString) ?? .misc_feature
    }
}

// MARK: - GenBankRecord

public struct GenBankRecordField: Sendable, Equatable {
    public let key: String
    public let value: String
    public let ordinal: Int

    public init(key: String, value: String, ordinal: Int) {
        self.key = key
        self.value = value
        self.ordinal = ordinal
    }
}

/// A complete GenBank record containing sequence data and annotations.
public struct GenBankRecord: Sendable {
    /// The biological sequence
    public let sequence: Sequence

    /// Feature annotations from the FEATURES table
    public let annotations: [SequenceAnnotation]

    /// LOCUS line information
    public let locus: LocusInfo

    /// DEFINITION line (sequence description)
    public let definition: String?

    /// ACCESSION number
    public let accession: String?

    /// VERSION string (accession.version format)
    public let version: String?

    /// Ordered record-level fields from the GenBank header.
    public let recordFields: [GenBankRecordField]

    public init(
        sequence: Sequence,
        annotations: [SequenceAnnotation],
        locus: LocusInfo,
        definition: String? = nil,
        accession: String? = nil,
        version: String? = nil,
        recordFields: [GenBankRecordField] = []
    ) {
        self.sequence = sequence
        self.annotations = annotations
        self.locus = locus
        self.definition = definition
        self.accession = accession
        self.version = version
        self.recordFields = recordFields
    }

    public func values(forRecordField key: String) -> [String] {
        recordFields
            .filter { $0.key.caseInsensitiveCompare(key) == .orderedSame }
            .sorted { $0.ordinal < $1.ordinal }
            .map(\.value)
    }
}

// MARK: - LocusInfo

/// Information from the GenBank LOCUS line.
public struct LocusInfo: Sendable {
    /// Sequence name/identifier
    public let name: String

    /// Sequence length in base pairs (or amino acids for protein)
    public let length: Int

    /// Molecule type (DNA, RNA, mRNA, etc.)
    public let moleculeType: MoleculeType

    /// Topology (linear or circular)
    public let topology: Topology

    /// GenBank division code (PRI, ROD, VRT, etc.)
    public let division: String?

    /// Modification date
    public let date: String?

    public init(
        name: String,
        length: Int,
        moleculeType: MoleculeType,
        topology: Topology,
        division: String? = nil,
        date: String? = nil
    ) {
        self.name = name
        self.length = length
        self.moleculeType = moleculeType
        self.topology = topology
        self.division = division
        self.date = date
    }
}

// MARK: - MoleculeType

/// GenBank molecule types
public enum MoleculeType: String, Sendable, CaseIterable {
    case dna = "DNA"
    case rna = "RNA"
    case mrna = "mRNA"
    case trna = "tRNA"
    case rrna = "rRNA"
    case genomicDNA = "genomic DNA"
    case genomicRNA = "genomic RNA"
    case protein = "AA"

    /// Maps to SequenceAlphabet
    public var alphabet: SequenceAlphabet {
        switch self {
        case .protein:
            return .protein
        case .rna, .mrna, .trna, .rrna, .genomicRNA:
            return .rna
        default:
            return .dna
        }
    }

    /// Initialize from various string formats found in GenBank files
    public init?(rawValue: String) {
        switch rawValue.uppercased() {
        case "DNA", "DS-DNA", "SS-DNA": self = .dna
        case "RNA", "DS-RNA", "SS-RNA": self = .rna
        case "MRNA": self = .mrna
        case "TRNA": self = .trna
        case "RRNA": self = .rrna
        case "AA": self = .protein
        default:
            if rawValue.lowercased().contains("dna") {
                self = .dna
            } else if rawValue.lowercased().contains("rna") {
                self = .rna
            } else {
                return nil
            }
        }
    }
}

// MARK: - Topology

/// Sequence topology
public enum Topology: String, Sendable {
    case linear
    case circular
}

// MARK: - GenBankError

/// Errors that can occur during GenBank parsing.
public enum GenBankError: Error, LocalizedError {
    case fileNotFound(URL)
    case invalidEncoding
    case invalidFormat(String, line: Int)
    case invalidLocation(String)
    /// A span or site that ends before it starts, such as `16..5`, on a record that is not circular.
    case reversedLocation(String)
    /// A location part in another record, such as `AB123456.1:1..50`, which LGE does not read.
    case remoteLocation(String, accession: String)
    case invalidSequence(name: String, underlying: SequenceError)

    public var errorDescription: String? {
        switch self {
        case .fileNotFound(let url):
            return "GenBank file not found: \(url.path)"
        case .invalidEncoding:
            return "GenBank file has invalid encoding (expected UTF-8)"
        case .invalidFormat(let message, let line):
            return "Invalid GenBank format at line \(line): \(message)"
        case .invalidLocation(let location):
            return "Invalid GenBank location: \(location)"
        case .reversedLocation(let location):
            return "The location \(location) ends before it starts, which only a circular record allows. "
                + "If the molecule is circular, mark its LOCUS line circular."
        case .remoteLocation(let location, let accession):
            return "The location \(location) names bases in another record (\(accession)), which LGE does not read."
        case .invalidSequence(let name, let underlying):
            return "Invalid sequence '\(name)': \(underlying.localizedDescription)"
        }
    }
}

// MARK: - GenBankWriter

/// A writer for GenBank format files.
public final class GenBankWriter: Sendable {
    /// The file URL to write to
    public let url: URL

    /// Whether a dated LOCUS line takes NCBI's columns. The MHC writers pass false, so their bytes are held (D6).
    public let ncbiLocusColumns: Bool

    /// Creates a GenBank writer for the specified file.
    ///
    /// - Parameters:
    ///   - url: The file URL to write
    ///   - ncbiLocusColumns: Whether a dated LOCUS line takes NCBI's columns
    public init(url: URL, ncbiLocusColumns: Bool = true) {
        self.url = url
        self.ncbiLocusColumns = ncbiLocusColumns
    }

    /// Writes records to the file.
    ///
    /// - Parameter records: The records to write
    /// - Throws: If writing fails
    public func write(_ records: [GenBankRecord]) throws {
        var content = ""

        for record in records {
            content += format(record)
        }

        try content.write(to: url, atomically: true, encoding: .utf8)
    }

    /// Writes a single record, appending to the file when it already exists.
    ///
    /// - Parameter record: The record to write
    /// - Throws: If writing fails
    public func append(_ record: GenBankRecord) throws {
        let content = format(record)
        if FileManager.default.fileExists(atPath: url.path) {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            handle.seekToEndOfFile()
            guard let data = content.data(using: .utf8) else {
                throw GenBankError.invalidEncoding
            }
            handle.write(data)
        } else {
            try content.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    /// Deterministically formats one record without writing it to disk.
    public func format(_ record: GenBankRecord) -> String {
        var lines: [String] = []

        // LOCUS line
        let locusLine = formatLocusLine(record.locus)
        lines.append(locusLine)

        // DEFINITION
        if let definition = record.definition {
            lines.append("DEFINITION  \(definition)")
        }

        // ACCESSION
        if let accession = record.accession {
            lines.append("ACCESSION   \(accession)")
        }

        // VERSION
        if let version = record.version {
            lines.append("VERSION     \(version)")
        }

        // Preserve the remaining ordered GenBank header fields. DEFINITION,
        // ACCESSION, and VERSION are emitted from their structured properties
        // above; LOCUS is emitted from `LocusInfo`. Parser-derived COMMENT.*
        // values are conveniences for metadata columns and would duplicate the
        // original COMMENT text if written here.
        for field in record.recordFields.sorted(by: { $0.ordinal < $1.ordinal }) {
            if let line = formatRecordField(field) {
                lines.append(line)
            }
        }

        // FEATURES
        if !record.annotations.isEmpty {
            lines.append("FEATURES             Location/Qualifiers")
            for annotation in record.annotations {
                lines.append(contentsOf: formatFeature(annotation, circularLength: Self.circularLength(of: record.locus)))
            }
        }

        // ORIGIN
        lines.append("ORIGIN      ")
        lines.append(contentsOf: formatOrigin(record.sequence.asString()))

        // Record terminator
        lines.append("//")
        lines.append("")

        return lines.joined(separator: "\n")
    }

    private func formatRecordField(_ field: GenBankRecordField) -> String? {
        let key = field.key.uppercased()
        guard !field.value.isEmpty else { return nil }
        guard key != "DEFINITION", key != "ACCESSION", key != "VERSION" else { return nil }
        guard key != "LOCUS", !key.hasPrefix("LOCUS.") else { return nil }
        guard !key.hasPrefix("COMMENT.") else { return nil }

        if key == "TAXONOMY" {
            return String(repeating: " ", count: 12) + field.value
        }
        if key == "ORGANISM" {
            return "  ORGANISM".padding(toLength: 12, withPad: " ", startingAt: 0) + field.value
        }
        if key.hasPrefix("REFERENCE."),
           let subfield = key.split(separator: ".", maxSplits: 2).last,
           !subfield.isEmpty {
            return "  \(subfield)".padding(toLength: 12, withPad: " ", startingAt: 0) + field.value
        }

        return key.padding(toLength: 12, withPad: " ", startingAt: 0) + field.value
    }

    private func formatLocusLine(_ locus: LocusInfo) -> String {
        let length = String(locus.length)
        // A protein line gives its length in aa and leaves the molecule columns blank, as a GenPept line does. Biopython
        // refuses bp with the molecule type AA (GENBANK-PROTEIN-LOCUS-AA). DNA and RNA lines keep every byte.
        let unit = locus.moleculeType == .protein ? "aa" : "bp"
        let molecule = locus.moleculeType == .protein ? "" : locus.moleculeType.rawValue
        // A line with a date has the columns of the GenBank release notes (GENBANK-LOCUS-LENGTH-COLUMN). The name and
        // the right-aligned length share columns 13 to 40, the molecule type starts in 48, the topology in 56, the
        // division in 65 and the date in 69, and a division that is not stored leaves its columns blank. A longer name
        // is written whole with one space before the length. A line with no date keeps the layout below, and so does
        // every line of a writer made with `ncbiLocusColumns: false`, the date after the division, so that the MHC files
        // keep their bytes (D6, owner row 2).
        if ncbiLocusColumns, let date = locus.date {
            let gap = String(repeating: " ", count: max(1, 28 - locus.name.count - length.count))
            let fields = [(molecule, 6), (locus.topology.rawValue, 8), (locus.division ?? "", 3)]
                .map { $0.0 + String(repeating: " ", count: max(0, $0.1 - $0.0.count)) }
            return "LOCUS       \(locus.name)\(gap)\(length) \(unit)    \(fields[0])  \(fields[1]) \(fields[2]) \(date)"
        }
        // The name and the right-aligned length share 27 columns. A longer name is written whole with one space before
        // the length, as Biopython writes it. Cutting it at 16 would give two names that share 16 characters one name.
        let gap = String(repeating: " ", count: max(1, 27 - locus.name.count - length.count))
        var line = "LOCUS       \(locus.name)\(gap)\(length) \(unit)    \(molecule)  \(locus.topology.rawValue)"
        if let division = locus.division {
            line += " \(division)"
        }
        if let date = locus.date {
            line += " \(date)"
        }
        return line
    }

    private func formatFeature(_ annotation: SequenceAnnotation, circularLength: Int?) -> [String] {
        var lines: [String] = []
        // Feature key and location. A key longer than the 15 character column prints whole, which padding would cut.
        let feature = Self.featureLine(of: annotation)
        let featureType = feature.key
        let location = Self.featureLocation(of: annotation, rebuilt: formatLocation(annotation), circularLength: circularLength)
        let paddedType = featureType.count < 15 ? featureType.padding(toLength: 15, withPad: " ", startingAt: 0) : featureType
        lines.append("     \(paddedType) \(location)")

        // Qualifiers, with those the key adds after the annotation's own values of their key, without the internal `_lf_`
        // keys (the reader sets them again) and `GFF3ExportIdentifiers.internalKeys`.
        var qualifiers = annotation.qualifiers
        for (key, value) in feature.qualifiers {
            qualifiers[key] = AnnotationQualifier((qualifiers[key]?.values ?? []) + [value])
        }
        // A CDS with a phase and no `codon_start` of its own prints its frame in key order, a bare number as INSDC
        // writes it (`codonStart(of:)`).
        var codonStart = Self.codonStart(of: annotation).map { "                     /codon_start=\($0)" }
        for (key, qualifier) in qualifiers.sorted(by: { $0.key < $1.key })
            where !key.hasPrefix("_lf_") && !GFF3ExportIdentifiers.internalKeys.contains(key) {
            if key > "codon_start", let line = codonStart {
                lines.append(line)
                codonStart = nil
            }
            for value in qualifier.values {
                if value.isEmpty {
                    lines.append("                     /\(key)")
                } else {
                    lines.append("                     /\(key)=\"\(value)\"")
                }
            }
        }
        if let codonStart { lines.append(codonStart) }

        return lines
    }

    private func formatLocation(_ annotation: SequenceAnnotation) -> String {
        let intervals = annotation.intervals
        // A GFF3 partial feature marks its lowest start with `<` and its highest end with `>` (`partialMarks(of:)`).
        let marks = Self.partialMarks(of: annotation)
        let lowIndex = marks.low ? intervals.indices.min(by: { intervals[$0].start < intervals[$1].start }) : nil
        let highIndex = marks.high ? intervals.indices.max(by: { intervals[$0].end < intervals[$1].end }) : nil

        // Format intervals (convert from 0-based to 1-based)
        let formatInterval: (Int) -> String = { index in
            let start = intervals[index].start + 1
            let end = intervals[index].end
            let low = index == lowIndex ? "<" : "", high = index == highIndex ? ">" : ""
            if start == end && low.isEmpty && high.isEmpty {
                return "\(start)"
            }
            return "\(low)\(start)..\(high)\(end)"
        }

        var location: String
        if intervals.count == 1 {
            location = formatInterval(0)
        } else {
            let parts = intervals.indices.map(formatInterval)
            location = "join(\(parts.joined(separator: ",")))"
        }

        if annotation.strand == .reverse {
            location = "complement(\(location))"
        }

        return location
    }

    private func formatOrigin(_ sequence: String) -> [String] {
        var lines: [String] = []
        var bases = Array(sequence.utf8)
        bases.withUnsafeMutableBufferPointer { buffer in
            for index in buffer.indices where buffer[index] >= 65 && buffer[index] <= 90 {
                buffer[index] += 32
            }
        }
        lines.reserveCapacity((bases.count / 60) + 1)

        var position = 0
        while position < bases.count {
            let lineStart = position
            let lineEnd = min(position + 60, bases.count)
            let positionStr = String(format: "%9d", lineStart + 1)
            var line = positionStr + " "

            while position < lineEnd {
                let groupEnd = min(position + 10, lineEnd)
                if position > lineStart {
                    line += " "
                }
                line += String(decoding: bases[position..<groupEnd], as: UTF8.self)
                position = groupEnd
            }

            lines.append(line)
        }
        return lines
    }
}
