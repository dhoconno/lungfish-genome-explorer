// AmpliconPlatformDetector.swift - The platform rule of R-PLAT-1, read from the first records of the input
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

/// The step of the platform rule that decided the platform (R-PLAT-1 Q1). The first step that matches wins.
public enum AmpliconPlatformRule: String, Sendable, Codable, CaseIterable {
    /// 1. A header holds an ONT field: `runid=`, `start_time=`, ` ch=`, `basecall_model` or `parent_read_id=`.
    case headerTag = "header-tag"
    /// 2. The reads are pairs, in two files or interleaved.
    case paired
    /// 3. A read name is CASAVA's `instrument:run:flowcell:lane:tile:x:y`.
    case casavaHeader = "casava-header"
    /// 4. The scores are no placeholder, hold 45 or more symbols, and 1% or more of reads have one over Q42. Illumina
    /// writes Q0 to Q41, so at most 42 symbols.
    case qualityAlphabet = "quality-alphabet"
    /// 5. 0.1% or more of reads are over 650 bases. A merged 2x301 pair stays under about 600.
    case longReads = "long-reads"
    /// 6. No read is over 320 bases.
    case shortReads = "short-reads"
    /// No step matched, so the platform is unknown and every route is refused.
    case none
}

/// Where a given `--platform` came from (R-PLAT-1 Q3). The record names it.
public enum AmpliconPlatformOrigin: String, Sendable, Codable, CaseIterable {
    /// Typed on the command line, or `auto`.
    case cli
    /// The run's SRA or ENA record, at import.
    case sraMetadata = "sra-metadata"
    /// The platform the input bundle records.
    case bundleMetadata = "bundle-metadata"
    /// The platform chosen in the import sheet.
    case importSheet = "import-sheet"
    /// The Platform picker of the Downsample per Amplicon tool.
    case toolPicker = "tool-picker"
    /// The app's own reading of the read headers, for a bundle that records no platform.
    case appDetection = "app-detection"
}

/// What the platform rule measured in the first records.
public struct AmpliconPlatformEvidence: Sendable, Equatable {
    public var recordsRead = 0
    public var layout = AmpliconReadLayout.single
    /// True when the first two records of an interleaved file share one header byte for byte. A repeated read ID gives
    /// the same, so such a layout is no hard evidence of pairs.
    public var matesShareHeader = false
    public var hasONTHeaderTag = false
    public var hasCASAVAHeader = false
    public var distinctQualitySymbols = 0
    public var maxPhred = 0
    /// Records with a score over ``AmpliconDownsamplingDefaults/platformPhredOverIllumina``.
    public var readsOverQ42 = 0
    /// Records over ``AmpliconDownsamplingDefaults/platformLongReadBases``.
    public var longReads = 0
    public var longestRead = 0
    /// Every base of the first records carries one score, the placeholder SRA Lite writes.
    public var placeholderScores = false

    public init() {}

    public var shareOverQ42: Double { recordsRead == 0 ? 0 : Double(readsOverQ42) / Double(recordsRead) }
    public var shareOfLongReads: Double { recordsRead == 0 ? 0 : Double(longReads) / Double(recordsRead) }

    /// Step 4's test, which also contradicts a given Illumina.
    public var qualityAlphabetIsONT: Bool {
        !placeholderScores && distinctQualitySymbols >= AmpliconDownsamplingDefaults.platformMinQualitySymbolsONT
            && shareOverQ42 >= AmpliconDownsamplingDefaults.platformMinShareOverQ42
    }

    /// Step 5's test, which also contradicts a given Illumina.
    public var longReadsAreONT: Bool {
        longReads > 0 && shareOfLongReads >= AmpliconDownsamplingDefaults.platformMinShareOfLongReads
    }

    /// Hard evidence of pairs, which contradicts a given ONT: two files, or interleaved mates whose headers differ.
    public var pairsAreCertain: Bool { layout == .splitPaired || (layout == .interleaved && !matesShareHeader) }

    /// The record's `platformEvidence`.
    var parameterValues: [String: ParameterValue] {
        [
            "recordsRead": .integer(recordsRead),
            "layout": .string(layout.rawValue),
            "distinctQualitySymbols": .integer(distinctQualitySymbols),
            "maxPhred": .integer(maxPhred),
            "shareOverQ42": .number(shareOverQ42),
            "shareOver650": .number(shareOfLongReads),
            "longestRead": .integer(longestRead),
            "placeholderScores": .boolean(placeholderScores),
            "ontHeaderTag": .boolean(hasONTHeaderTag),
            "casavaHeader": .boolean(hasCASAVAHeader),
        ]
    }
}

/// The platform the rule gives, the step that gave it and what it read.
public struct AmpliconPlatformDetection: Sendable, Equatable {
    /// Nil when no step matched (unknown).
    public let platform: AmpliconPlatform?
    public let rule: AmpliconPlatformRule
    public let evidence: AmpliconPlatformEvidence

    public init(evidence: AmpliconPlatformEvidence) {
        self.evidence = evidence
        (platform, rule) = Self.decide(evidence)
    }

    /// R-PLAT-1 Q1 in its order, first match wins.
    public static func decide(_ evidence: AmpliconPlatformEvidence) -> (AmpliconPlatform?, AmpliconPlatformRule) {
        if evidence.hasONTHeaderTag { return (.ont, .headerTag) }
        if evidence.layout.isPaired { return (.illumina, .paired) }
        if evidence.hasCASAVAHeader { return (.illumina, .casavaHeader) }
        if evidence.qualityAlphabetIsONT { return (.ont, .qualityAlphabet) }
        if evidence.longReadsAreONT { return (.ont, .longReads) }
        if evidence.longestRead <= AmpliconDownsamplingDefaults.platformShortReadMaxBases { return (.illumina, .shortReads) }
        return (nil, .none)
    }

    /// `illumina`, `ont` or `unknown`, as the record names it.
    public var detectedName: String { platform?.rawValue ?? "unknown" }

    private static func grouped(_ value: Int) -> String { FASTQAmpliconDownsampleParameters.grouped(value) }

    /// The refusal of a given platform that hard evidence contradicts (R-PLAT-1 item 3), naming both, or nil.
    public func contradiction(of given: AmpliconPlatform) -> String? {
        let first = "the first \(Self.grouped(evidence.recordsRead))"
        switch given {
        case .ont:
            guard evidence.pairsAreCertain else { return nil }
            return "The reads were given as Oxford Nanopore (--platform ont), but they are read pairs, which Oxford "
                + "Nanopore does not write. Run again with --platform illumina."
        case .illumina:
            if evidence.qualityAlphabetIsONT {
                let count = evidence.readsOverQ42
                return "The reads were given as Illumina (--platform illumina), but \(Self.grouped(count)) of \(first) "
                    + "\(count == 1 ? "has" : "have") a quality score over Q\(AmpliconDownsamplingDefaults.platformPhredOverIllumina), "
                    + "with \(evidence.distinctQualitySymbols) distinct scores, and Illumina writes "
                    + "Q\(AmpliconDownsamplingDefaults.platformPhredOverIllumina - 1) at most. Run again with --platform ont."
            }
            if evidence.longReadsAreONT {
                let count = evidence.longReads
                return "The reads were given as Illumina (--platform illumina), but \(Self.grouped(count)) of \(first) "
                    + "\(count == 1 ? "is" : "are") over \(AmpliconDownsamplingDefaults.platformLongReadBases) bases, longer "
                    + "than an Illumina read or merged pair. Run again with --platform ont."
            }
            return nil
        }
    }

    /// The refusal of reads no step can place, which asks for `--platform`.
    public var unknownRefusal: String {
        "Lungfish cannot tell Illumina from Oxford Nanopore in the first \(Self.grouped(evidence.recordsRead)) reads "
            + "(longest read \(Self.grouped(evidence.longestRead)) bases, \(evidence.distinctQualitySymbols) distinct "
            + "quality scores, highest Q\(evidence.maxPhred)). Run again with --platform illumina or --platform ont."
    }
}

/// Reads the first records of the input and applies R-PLAT-1's rule. It replaces the length rule that called SRA ONT
/// runs of 400 bases Illumina (review F2, ruling R1).
public enum AmpliconPlatformDetector {
    /// The rule's name in the record. A change to a step or a constant takes a new version.
    public static let version = "amplicon-platform-v2"

    /// Reads up to `sampleRecords` records of each file. A record that is not FASTQ ends the sample, and the unit pass
    /// that follows refuses it with its number, so the words of a bad input stay the unit pass's own.
    public static func detect(
        _ reads: AmpliconDownsampleInput.Reads,
        sampleRecords: Int = AmpliconDownsamplingDefaults.platformSampleRecords
    ) throws -> AmpliconPlatformDetection {
        var measure = AmpliconPlatformMeasure()
        switch reads {
        case .paired(let r1, let r2):
            measure.evidence.layout = .splitPaired
            for url in [r1, r2] {
                let reader = try AmpliconFASTQRecordReader(url: url)
                for _ in 0..<sampleRecords {
                    guard let record = try? reader.next() else { break }
                    measure.add(record)
                }
            }
        case .single(let url):
            let reader = try AmpliconFASTQRecordReader(url: url)
            var first: AmpliconFASTQRecord?
            for index in 0..<sampleRecords {
                guard let record = try? reader.next() else { break }
                if index == 0 { first = record }
                // The unit pass takes the same two records as mates (AmpliconUnitReader.scan).
                if index == 1, let first, AmpliconUnitID.pairUnitID(first.headerString, record.headerString) != nil {
                    measure.evidence.layout = .interleaved
                    measure.evidence.matesShareHeader = first.header == record.header
                }
                measure.add(record)
            }
        }
        return AmpliconPlatformDetection(evidence: measure.finished())
    }

    /// Whether a header (without its `@`) holds an ONT run field.
    static func hasONTTag(_ header: String) -> Bool {
        ["runid=", "start_time=", " ch=", "basecall_model", "parent_read_id="].contains { header.contains($0) }
    }

    /// Whether a header (without its `@`) starts with a CASAVA name, `instrument:run:flowcell:lane:tile:x:y` followed
    /// by a space, a `/` or the end.
    static func isCASAVA(_ header: String) -> Bool {
        let name = header.prefix { $0 != " " && $0 != "\t" }
        let fields = name.split(separator: ":", maxSplits: 6, omittingEmptySubsequences: false)
        guard fields.count == 7, !fields[0].isEmpty, !fields[2].isEmpty else { return false }
        func digits(_ text: Substring) -> Bool { !text.isEmpty && text.allSatisfy { $0.isASCII && $0.isNumber } }
        guard digits(fields[1]), digits(fields[3]), digits(fields[4]), digits(fields[5]) else { return false }
        let y = fields[6].prefix { $0.isASCII && $0.isNumber }
        guard !y.isEmpty else { return false }
        let rest = fields[6].dropFirst(y.count)
        return rest.isEmpty || rest.first == "/"
    }
}

/// The running counts of one detection.
private struct AmpliconPlatformMeasure {
    var evidence = AmpliconPlatformEvidence()
    private var seenScores = [Bool](repeating: false, count: 256)
    private var sampledRecords = 0
    private var firstScore: UInt8?
    private var scoresVary = false

    mutating func add(_ record: AmpliconFASTQRecord) {
        evidence.recordsRead += 1
        if !evidence.hasONTHeaderTag || !evidence.hasCASAVAHeader {
            let header = record.headerString
            if !evidence.hasONTHeaderTag, AmpliconPlatformDetector.hasONTTag(header) { evidence.hasONTHeaderTag = true }
            if !evidence.hasCASAVAHeader, AmpliconPlatformDetector.isCASAVA(header) { evidence.hasCASAVAHeader = true }
        }
        var highest: UInt8 = 0
        for byte in record.quality {
            seenScores[Int(byte)] = true
            if byte > highest { highest = byte }
        }
        if !record.quality.isEmpty {
            let phred = Int(highest) - 33
            evidence.maxPhred = max(evidence.maxPhred, phred)
            if phred > AmpliconDownsamplingDefaults.platformPhredOverIllumina { evidence.readsOverQ42 += 1 }
        }
        let length = record.sequence.count
        if length > AmpliconDownsamplingDefaults.platformLongReadBases { evidence.longReads += 1 }
        evidence.longestRead = max(evidence.longestRead, length)
        if !scoresVary, sampledRecords < AmpliconDownsamplingDefaults.constantQualitySampleRecords {
            sampledRecords += 1
            if firstScore == nil { firstScore = record.quality.first }
            if let firstScore, record.quality.contains(where: { $0 != firstScore }) { scoresVary = true }
        }
    }

    func finished() -> AmpliconPlatformEvidence {
        var evidence = evidence
        evidence.distinctQualitySymbols = seenScores.reduce(0) { $0 + ($1 ? 1 : 0) }
        evidence.placeholderScores = firstScore != nil && !scoresVary
        return evidence
    }
}
