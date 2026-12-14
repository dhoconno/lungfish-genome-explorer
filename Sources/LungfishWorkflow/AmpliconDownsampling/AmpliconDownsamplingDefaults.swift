// AmpliconDownsamplingDefaults.swift - Named constants, options, events and errors of per-amplicon downsampling
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

/// Every named constant of the per-amplicon downsampling, one `static let` each, so a BIO ruling changes one value
/// (SCR plan.md, Named constants).
public enum AmpliconDownsamplingDefaults {
    /// Units each amplicon group keeps (owner, RULES.md:11). A pair counts once.
    public static let cap = 1000
    /// The fixed default seed, recorded (Q-U2).
    public static let seed: UInt64 = 1
    /// Quality floor of Illumina units (FINAL, P-BIO K6), against the arithmetic mean of the unit's Phred scores
    /// (``AmpliconQualityFloorUnit/meanPhred``).
    public static let minMeanQualityIllumina = 20.0
    /// Quality floor of ONT reads (R-BIO-3 Q4), against the Phred of the read's mean error probability over every base
    /// (``AmpliconQualityFloorUnit/meanErrorPhred``), the mean qscore Dorado and MinKNOW call Q10. The arithmetic mean
    /// drops almost no ONT read at 10.
    public static let minMeanQualityONT = 10.0
    /// Records at the start of the input whose quality lines are read for one score on every base, the placeholder
    /// that SRA Lite writes. Such reads skip the quality floor.
    public static let constantQualitySampleRecords = 1000

    // The platform rule (R-PLAT-1 Q1, SCR reports/R-PLAT-1.md), measured right or "unknown" on 49 inputs.

    /// Records at the start of each file that the platform rule reads.
    public static let platformSampleRecords = 20_000
    /// Step 4: scores that are no placeholder with at least this many distinct symbols can be ONT. Illumina writes Q0
    /// to Q41, at most 42 symbols, and bbmerge's Q46 merged pairs hold 13.
    public static let platformMinQualitySymbolsONT = 45
    /// Step 4: a read with a score over this Phred is past Illumina's range.
    public static let platformPhredOverIllumina = 42
    /// Step 4: the share of reads with a score over ``platformPhredOverIllumina`` that calls the reads ONT.
    public static let platformMinShareOverQ42 = 0.01
    /// Step 5: a read over this many bases is longer than a merged 2x301 pair.
    public static let platformLongReadBases = 650
    /// Step 5: the share of reads over ``platformLongReadBases`` that calls the reads ONT.
    public static let platformMinShareOfLongReads = 0.001
    /// Step 6: reads that are all at most this long are Illumina.
    public static let platformShortReadMaxBases = 320

    /// Length floor as a share of the group mean, nil while off (CLI only).
    public static let minLengthFraction: Double? = nil
    /// Length ceiling as a share of the group mean, nil while off (CLI only).
    public static let maxLengthFraction: Double? = nil
    /// What happens to the `unassigned` group (R2-BIO OB1).
    public static let unassignedPolicy = AmpliconUnassignedPolicy.cap
    /// `unassigned` stays whole while it holds at most this share of units. Off (0) since R-BIO-1 item 4: spans and
    /// switches go to `unassigned`, so it caps as one amplicon at any share.
    public static let unassignedWholeShare = 0.0
    /// Distance in bases within which an Illumina unit's end meets a BED primer, outside its outer end or inside its
    /// inner end (FINAL, L2; trimmed primers place since F3).
    public static let primerEndTolerance = 10
    /// The same for ONT reads, whose ends scatter further (F3, SCR reports/F3-ont-bed.md: at 25 every simulated ONT set
    /// places at least 0.998 of its target reads on their amplicon, and ERR10745611 places 98.5% of its reads).
    public static let primerEndToleranceONT = 25

    /// The primer end tolerance of a platform.
    public static func primerEndTolerance(for platform: AmpliconPlatform) -> Int {
        platform == .ont ? primerEndToleranceONT : primerEndTolerance
    }
    /// Threads given to minimap2 (RULES.md:33).
    public static let threads = 8

    /// The quality floor of a platform.
    public static func minMeanQuality(for platform: AmpliconPlatform) -> Double {
        platform == .ont ? minMeanQualityONT : minMeanQualityIllumina
    }
}

/// The sequencing platform, which picks the minimap2 preset, the end tolerance and the quality floor.
public enum AmpliconPlatform: String, Sendable, Codable, CaseIterable {
    case illumina
    case ont
}

/// How the quality floor takes a unit's mean quality (R-BIO-3 Q4). The record names it as `qualityFloorUnit`.
public enum AmpliconQualityFloorUnit: String, Sendable, Codable, CaseIterable {
    /// The arithmetic mean of the Phred scores over every base of the unit (Illumina, P-BIO K6).
    case meanPhred = "mean-phred"
    /// -10 log10 of the mean error probability 10^(-Q/10) over every base, Dorado's mean qscore (ONT). A read of half
    /// Q40 and half Q2 is 5.0 here and 21 as ``meanPhred``.
    case meanErrorPhred = "mean-error-phred"

    /// The unit of a platform.
    public static func of(_ platform: AmpliconPlatform) -> AmpliconQualityFloorUnit {
        platform == .ont ? .meanErrorPhred : .meanPhred
    }

    /// The error probability of each Phred score from 0 to 93, the 94 FASTQ symbols `!` to `~`.
    static let errorProbabilities: [Double] = (0...93).map { pow(10, -Double($0) / 10) }

    /// What one Phred+33 score adds to a unit's sum: its Phred, or its error probability with the score held to 0...93.
    @inline(__always)
    func term(ofScore byte: UInt8) -> Double {
        switch self {
        case .meanPhred: return Double(Int(byte) - 33)
        case .meanErrorPhred: return Self.errorProbabilities[Int(min(max(byte, 33), 126)) - 33]
        }
    }

    /// The mean quality of a unit from the sum of its terms over `bases` bases, 0 for no base.
    func mean(ofSum sum: Double, bases: Int) -> Double {
        guard bases > 0 else { return 0 }
        switch self {
        case .meanPhred: return sum / Double(bases)
        case .meanErrorPhred: return -10 * log10(sum / Double(bases))
        }
    }

    /// The mean quality of Phred+33 scores, 0 for none.
    public func meanQuality<Scores: Swift.Sequence>(ofScores scores: Scores) -> Double where Scores.Element == UInt8 {
        var sum = 0.0
        var bases = 0
        for byte in scores {
            sum += term(ofScore: byte)
            bases += 1
        }
        return mean(ofSum: sum, bases: bases)
    }
}

/// What happens to units no amplicon group holds.
public enum AmpliconUnassignedPolicy: String, Sendable, Codable, CaseIterable {
    /// One group, kept whole at up to ``AmpliconDownsamplingDefaults/unassignedWholeShare`` of units, capped above.
    case cap
    /// Every unassigned unit is kept.
    case keep
    /// No unassigned unit is kept.
    case drop
}

/// Every setting of a run. Nil means the platform's default where a platform default exists.
public struct AmpliconDownsampleOptions: Sendable, Equatable {
    public var cap = AmpliconDownsamplingDefaults.cap
    /// Nil detects the platform from the reads (R-PLAT-1). A given one that hard evidence contradicts is refused.
    public var platform: AmpliconPlatform?
    /// Where a given platform came from, which the record names (`--platform-origin`).
    public var platformOrigin = AmpliconPlatformOrigin.cli
    public var seed = AmpliconDownsamplingDefaults.seed
    /// False is `--floor none`.
    public var qualityFloor = true
    public var threads = AmpliconDownsamplingDefaults.threads
    public var minMeanQuality: Double?
    public var minLengthFraction = AmpliconDownsamplingDefaults.minLengthFraction
    public var maxLengthFraction = AmpliconDownsamplingDefaults.maxLengthFraction
    public var unassigned = AmpliconDownsamplingDefaults.unassignedPolicy
    /// A unit and group table for `score.py`, written outside the child and not a member.
    public var assignmentsOut: URL?

    public init() {}

    /// The usage error of the first setting out of range, nil when every setting is usable.
    public func usageProblem() -> String? {
        if cap < 1 { return "The cap must be 1 or more reads per amplicon, and it was \(cap)." }
        if threads < 1 { return "Threads must be 1 or more, and it was \(threads)." }
        return nil
    }
}

/// The reads of a run.
public struct AmpliconDownsampleInput: Sendable, Equatable {
    public enum Reads: Sendable, Equatable {
        /// One file: ONT, single-end or interleaved pairs.
        case single(URL)
        /// R1 and R2 files.
        case paired(r1: URL, r2: URL)

        public var files: [URL] {
            switch self {
            case .single(let url): return [url]
            case .paired(let r1, let r2): return [r1, r2]
            }
        }
    }

    public var reads: Reads
    /// The `.lungfishfastq` bundle the reads come from, so the child records its parent. Nil for loose FASTQ.
    public var parentBundle: URL?

    public init(reads: Reads, parentBundle: URL? = nil) {
        self.reads = reads
        self.parentBundle = parentBundle
    }
}

/// One run: the reads, the child bundle to write, the settings and the argv the record names.
public struct AmpliconDownsampleRequest: Sendable {
    public var input: AmpliconDownsampleInput
    public var output: URL
    public var options: AmpliconDownsampleOptions
    public var argv: [String]
    /// Extra inputs the record names with their checksums, the primer BED and the reference (L2).
    public var extraInputs: [URL]
    /// Extra settings the record holds, such as the primer scheme's name.
    public var extraSettings: [String: String]

    public init(input: AmpliconDownsampleInput, output: URL, options: AmpliconDownsampleOptions,
                argv: [String] = [], extraInputs: [URL] = [], extraSettings: [String: String] = [:]) {
        self.input = input
        self.output = output
        self.options = options
        self.argv = argv
        self.extraInputs = extraInputs
        self.extraSettings = extraSettings
    }
}

/// The end of one stage, which a `log` info event reports. Peak RSS goes only here, never in the record.
public struct AmpliconStageEnd: Sendable, Equatable {
    public let name: String
    public let unitsIn: Int
    public let unitsOut: Int
    public let peakRSSBytes: Int64
    public let seconds: Double

    public var logLine: String {
        let megabytes = Double(peakRSSBytes) / 1_048_576
        return "\(name): \(unitsIn) units in, \(unitsOut) out, peak memory \(String(format: "%.0f", megabytes)) MB."
    }
}

/// What a run tells its caller as it goes, mapped to `.events` kinds by the leaf (Q-A9).
public enum AmpliconDownsampleEvent: Sendable {
    case progress(fraction: Double, message: String)
    case stageEnded(AmpliconStageEnd)
    case info(String)
    case warning(String)
    case output(URL)
}

/// A finished run.
public struct AmpliconDownsampleResult: Sendable {
    public let output: URL
    public let unit: FASTQAmpliconDownsampleParameters.Unit
    public let platform: AmpliconPlatform
    public let inputUnits: Int
    public let keptUnits: Int
    /// Groups formed, not counting `unassigned`.
    public let amplicons: Int
    /// Groups with fewer units than the cap, which kept every unit.
    public let ampliconsUnderCap: Int
    public let unassignedShare: Double
    public let members: [URL]
    public let recordURL: URL?
    /// The one warning (Q-U5), nil when groups formed.
    public let warning: String?
    public let completionMessage: String
}

/// Why a run stopped, with the exit code the leaf returns.
public enum AmpliconDownsampleError: Error, LocalizedError, Sendable {
    /// A setting out of range (64).
    case usage(String)
    /// Input refused before any tool ran (65).
    case refused(AmpliconInputRefusal)
    /// A tool or a write failed (1). The child folder holds the failure record and no manifest.
    case failed(String)

    public var exitCode: Int32 {
        switch self {
        case .usage: return 64
        case .refused: return 65
        case .failed: return 1
        }
    }

    public var errorDescription: String? {
        switch self {
        case .usage(let message), .failed(let message): return message
        case .refused(let refusal): return refusal.message
        }
    }
}

/// The words of a run (plan, Events; Q-U5).
public enum AmpliconDownsampleMessages {
    public static let noGroupsWarning =
        "No reads matched an amplicon of the primer scheme. Check that the scheme and its reference fit these reads."

    /// The info line of reads whose quality scores are placeholders, so the floor is skipped.
    public static let placeholderQualityInfo =
        "These reads carry placeholder quality scores, one value on every base as SRA Lite writes them, "
        + "so the quality floor was not applied."

    /// "Kept K of N reads in G amplicons. U amplicons had fewer than C and kept every read." A paired child says "read
    /// pairs", 1 takes the singular, and the second sentence goes when U is 0.
    public static func completion(kept: Int, total: Int, amplicons: Int, underCap: Int, cap: Int,
                                  unit: FASTQAmpliconDownsampleParameters.Unit) -> String {
        let singular = unit == .pair ? "read pair" : "read"
        let plural = unit == .pair ? "read pairs" : "reads"
        let grouped = FASTQAmpliconDownsampleParameters.grouped
        var text = "Kept \(grouped(kept)) of \(grouped(total)) \(total == 1 ? singular : plural) in "
            + "\(grouped(amplicons)) \(amplicons == 1 ? "amplicon" : "amplicons")."
        if underCap > 0 {
            text += " \(grouped(underCap)) \(underCap == 1 ? "amplicon had" : "amplicons had") fewer than \(grouped(cap)) "
                + "and kept every \(singular)."
        }
        return text
    }
}
