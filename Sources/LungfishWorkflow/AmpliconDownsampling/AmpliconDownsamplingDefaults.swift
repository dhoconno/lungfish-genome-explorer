// AmpliconDownsamplingDefaults.swift - Named constants, options, events and errors of per-amplicon downsampling
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

/// Every named constant of the per-amplicon downsampling, one `static let` each, so a BIO ruling changes one value
/// (SCR plan.md, Named constants). PENDING values ship as the plan sets them until the ruling lands.
public enum AmpliconDownsamplingDefaults {
    /// Units each amplicon group keeps (owner, RULES.md:11). A pair counts once.
    public static let cap = 1000
    /// The fixed default seed, recorded (Q-U2).
    public static let seed: UInt64 = 1
    /// Cluster identity of Illumina units (FINAL, A1 tables:37).
    public static let identityIllumina = 0.90
    /// Cluster identity of ONT reads (not validated, R-BIO-2).
    public static let identityONT = 0.80
    /// vsearch `--iddef` (FINAL).
    public static let identityDefinition = 0
    /// vsearch `--query_cov` (FINAL).
    public static let queryCoverage = 0.5
    /// vsearch `--target_cov` (FINAL).
    public static let targetCoverage = 0.0
    /// Units clustered to discover centroids, the lowest keys (PENDING the sweep).
    public static let discoverySampleUnits = 50_000
    /// The fewest units a centroid needs to stay (PENDING the fold test).
    public static let minCentroidSize = 2
    /// Rescue rounds on units the first assignment leaves (FINAL).
    public static let rescueRounds = 2
    /// vsearch `--maxrejects` (FINAL).
    public static let maxRejects = 32
    /// vsearch `--maxaccepts` and `--maxhits` of assignment, rescue and the final reassign: every hit up to this many
    /// is read with its `ids` and `tcov`, so a unit's group never rests on vsearch's hit order (R-BIO-4 item 3, was 1).
    public static let assignMaxAccepts = 16
    /// A unit whose best hit covers less than this share of its centroid (vsearch `tcov`) is searched again against the
    /// centroids of discovery and every rescue round, after rescue (R-BIO-4 item 4).
    public static let partialHitTargetShare = 0.5
    /// A unit whose best `ids` tie on centroids that the grouping leaves in different groups goes to the capped
    /// `unassigned` group, never by length, k-mer order or group size (R-BIO-4 item 5).
    public static let tiedUnitPolicy = AmpliconTiedUnitPolicy.poolUnassigned
    /// A tied unit's candidates that the span pool sent to `unassigned` (spans and chimeras) are no group, so the groups
    /// left decide the tie (F4-6 follow-up, SCR reports/F4-memory-parity.md, Continuation 2: on SRR42166022 at seed 7,
    /// 14 of amplicon 22's units tied C74, 22's group, and C124, a span that holds C74's sequence, and 22 lost 13 full
    /// units to `unassigned`). Not in a BIO ruling yet.
    public static let tiedUnitSkipsPooledSpans = true
    /// Identity at which a rescue centroid folds into an earlier group. Off (0) in pipeline v3, whose centroid merge
    /// replaces it (run_pipeline_v3.sh `FOLD_ID`).
    public static let rescueFoldIdentity = 0.0
    /// Identity at which L1's identity merge clusters the discovery centroids, nil while off. An advanced option only:
    /// the centroid merge of A3 is ``productEndGrouping``.
    public static let centroidMergeIdentity: Double? = nil

    // Pipeline v3 grouping (A3, A4 and R-BIO-1), each with the A4 value (SCR reports/A4-span-groups.md, Parameters).
    // The ONT values are not validated, R-BIO-2: de novo bins mixed unrelated ONT amplicons, so ONT de novo is refused.

    /// The centroid merge of A3, shared-end grouping of every centroid after rescue (`GROUP`): on.
    public static let productEndGrouping = true
    /// The read passes before and after rescue (`RELAX`): on.
    public static let relaxedReadPasses = true
    /// One end shared: the least share of a centroid or unit covered from it (`GF`).
    public static let groupOneEndShare = 0.65
    /// Both ends shared: the least share covered from them (`GF2`).
    public static let groupBothEndsShare = 0.4
    /// Both ends shared and both shares at least this make same-length products (`SAME`).
    public static let groupSameShare = 0.9
    /// A second group within this share of the best makes a tie, which is a span (`MARGIN`).
    public static let groupTieMargin = 0.1
    /// Stretch penalty per mismatch or gap run of Illumina, about 90% identity (`PEN`).
    public static let groupStretchPenaltyIllumina = 9.0
    /// Stretch penalty of ONT, about 80% identity (`PEN`, not validated, R-BIO-2).
    public static let groupStretchPenaltyONT = 4.0
    /// A terminal gap of at most this many columns still counts as a shared end, Illumina (`ENDTOL`). 40 holds the
    /// longest common primers (V4.1 39 bp, V5.3.2 34 bp) when SRA reads are primer-trimmed and stays under the closest
    /// distinct amplicon ends, 59 bp (R-BIO-4 item 1, was 10).
    public static let groupEndToleranceIllumina = 40
    /// The same for ONT, never under Illumina (`ENDTOL`, not validated, R-BIO-2, R-BIO-4 item 2, was 30).
    public static let groupEndToleranceONT = 40
    /// A run of at least this many N splits a joined pair into its two halves (`--min-spacer`).
    public static let segmentMinSpacer = 5
    /// Read passes: one half of a joined unit covered this far from its product end relates it (`HALF`).
    public static let readHalfShare = 0.9
    /// The R1-half fallback: share of a joined target's R1 half covered from a shared end, 0 off (`HALF_TARGET`).
    public static let joinedTargetR1HalfShare = 0.9
    /// Two end stretches from two groups covering this share of a centroid make a span, 0 off (`SPAN_COVER`).
    public static let spanMinCoveredShare = 0.6
    /// The least stretch in bases at each end of a span (`SPAN_END`).
    public static let spanMinEndStretch = 20
    /// Span centroids go to the capped `unassigned` group and never cap alone (`POOL_SPANS`, R-BIO-1 item 1).
    public static let poolSpansIntoUnassigned = true
    /// The empty-root recheck, a second pass for roots with no member (`REVISIT`).
    public static let revisitMemberlessRoots = true
    /// A joined centroid whose start half and end half are each covered at least this far, from their product ends, by
    /// two whole centroids that share no product end is a template switch or a span, whichever order the centroids come
    /// in. It goes to the capped `unassigned` group and is never a target or a span partner. 0 is off (SEED-MIXED-BIN,
    /// SCR reports/F4-memory-parity.md, Continuation: on SRR42166022 a 21-to-11 switch, 81 times as common as
    /// amplicon 11, took 11's product at seed 1 and 21's centroid at seed 42).
    /// A chimera is never a span partner, so amplicon 11's whole product, which the span rule once pooled through a
    /// 47-base fragment and a 21-to-11 switch (seed 42), stays its own group. A whole centroid can still be a span: a
    /// 2 x 251 pair merges a switch whose two parts are short (F4-6, C50 at seed 1: 49's last 161 bases and 21's first
    /// 308 in 478).
    public static let chimeraHalfShare = 0.9

    // The pool rescue (R-BIO-6 Q1 (b), S1 DENOVO-AMP11-SEED): after the tied units, the units in `unassigned` are clustered
    // and a pooled product of its own forms its group (``AmpliconPoolRescueStage``).

    /// The pool rescue: on.
    public static let poolRescue = true
    /// Each of a pool rescue member's four terminal gaps is at most this many columns (R-BIO-6 (b) b, the value of
    /// ``groupEndToleranceIllumina``).
    public static let poolRescueEndTolerance = 40
    /// Rounds of the span and chimera rules on the real groups plus the candidates; a candidate still changing after
    /// them stays pooled, with words (R-BIO-6 (b) d).
    public static let poolRescueMaxRounds = 3
    /// Clusterings of the members that fell off a centroid's ends, so a whole product that a shorter piece of it took
    /// first is clustered again with its own kind. Not in R-BIO-6: with `--iddef 0` a piece wholly inside a product is
    /// 100% identical to it (F6 report).
    public static let poolRescueClusterPasses = 3
    /// A real centroid that a candidate covers at least this share of, from its product ends, is a piece of the candidate
    /// (its start or end partial); above 1 is off. Not in R-BIO-6: without it a whole product whose start and end
    /// partials are real groups stays pooled as a span of its own pieces (F6 report). R-BIO-7 item 1 (b): a candidate
    /// escapes the span rule only when every start and end pair that makes a span is two pieces, so a span with one
    /// partner that is no piece stays a span.
    public static let poolRescueSpanPartnerPieceShare = 0.9
    /// A real centroid is a piece of a candidate only when its group holds at most this many times the candidate's units
    /// (R-BIO-7 item 1 (c)). Partials come from their own product and are rarer than it (118,180 partial against
    /// 6,785,377 full units on SRR42166022, amplicon 11 at worst 1.47 times), so a far larger group is a second product
    /// that the candidate joins, never a piece of it.
    public static let poolRescuePieceMaxGroupRatio = 10
    /// A real group is a span partner of a candidate only when it holds at least this many times the candidate's units;
    /// 0 is off (option A of the F7 report, F8). A template switch joins two products and is rarer than both, so a group
    /// smaller than the candidate is no second product the candidate joins. At 7 M pairs, seed 1, amplicon 11's whole
    /// product (281 units) stayed pooled as a span of a 406-unit group and a merged 21-to-11 switch group of 25 units.
    public static let poolRescueSpanPartnerMinUnitRatio = 1.0
    /// A pool rescue cluster whose centroid is shorter than this many bases is no candidate and stays pooled (R-BIO-8
    /// item 6). No tiled-scheme amplicon is under 80 bases. Under the span partner bound a primer dimer whose start
    /// partner holds fewer units than it would otherwise form its own group (PC7 at 7 M pairs, seed 1: 47 bases,
    /// 1,052 units).
    public static let poolRescueMinCandidateLength = 80

    /// Centroid segments against each other: vsearch `--id`, `--query_cov`, `--maxaccepts` and `--maxrejects`.
    public static let centroidSearchIdentity = 0.6
    public static let centroidSearchQueryCoverage = 0.1
    public static let centroidSearchMaxAccepts = 64
    public static let centroidSearchMaxRejects = 512
    /// Leftover unit segments against centroid segments: the same four settings.
    public static let unitSearchIdentity = 0.5
    public static let unitSearchQueryCoverage = 0.3
    public static let unitSearchMaxAccepts = 8
    public static let unitSearchMaxRejects = 64

    /// The grouping stretch penalty of a platform.
    public static func groupStretchPenalty(for platform: AmpliconPlatform) -> Double {
        platform == .ont ? groupStretchPenaltyONT : groupStretchPenaltyIllumina
    }

    /// The grouping end tolerance of a platform.
    public static func groupEndTolerance(for platform: AmpliconPlatform) -> Int {
        platform == .ont ? groupEndToleranceONT : groupEndToleranceIllumina
    }
    /// What a pair that does not merge clusters as (FINAL).
    public static let unmergedPairMode = AmpliconUnmergedPairMode.join
    /// Ns between R1 and the reverse complement of R2 in a joined pair (FINAL).
    public static let joinSpacer = 10
    /// Clustering copies shorter than this go to `unassigned` (FINAL).
    public static let minUnitLength = 32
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

    // De novo validation by accuracy mode (R-BIO-2 item 1, SCR reports/R-BIO-2-v3.md). A mode whose de novo bins are
    // not validated is refused (exit 65) unless a primer BED is given. A super-accuracy ONT mode (SCR
    // briefs/A5-ont-sup.md) allows de novo by changing `deNovoONTSuperAccuracy` and its test.

    /// De novo bins of Illumina reads passed R-BIO-1 lines A to D on SRR42166022.
    public static let deNovoIllumina = AmpliconDeNovoValidation.validated
    /// De novo bins of ONT reads of unknown basecaller accuracy, every ONT run today (not validated, R-BIO-2): set3
    /// purity 0.74 to 0.80, with chimeric centroids taking two amplicons into one cap.
    public static let deNovoONT = AmpliconDeNovoValidation.notValidated
    /// De novo bins of ONT reads basecalled with super accuracy (not validated, R-BIO-2 and R-BIO-3). No real SUP run
    /// passed R-BIO-1 lines A to C (SCR reports/R-BIO-3-ont-modes.md Q1), so ONT stays on the primer BED route. No
    /// accuracy estimate, mode switch or band picks this mode in this Preview (R-BIO-3 Q2).
    public static let deNovoONTSuperAccuracy = AmpliconDeNovoValidation.notValidated

    /// Whether de novo bins are validated for an accuracy mode.
    public static func deNovoValidation(for mode: AmpliconAccuracyMode) -> AmpliconDeNovoValidation {
        switch mode {
        case .illumina: return deNovoIllumina
        case .ont: return deNovoONT
        case .ontSuperAccuracy: return deNovoONTSuperAccuracy
        }
    }
    /// Length floor as a share of the group mean, nil while off (CLI only).
    public static let minLengthFraction: Double? = nil
    /// Length ceiling as a share of the group mean, nil while off (CLI only).
    public static let maxLengthFraction: Double? = nil
    /// What happens to the `unassigned` group (R2-BIO OB1).
    public static let unassignedPolicy = AmpliconUnassignedPolicy.cap
    /// `unassigned` stays whole while it holds at most this share of units. Off (0) since R-BIO-1 item 4: the reason of
    /// R2-BIO OB1 lapsed once span groups pool into `unassigned`, so it caps as one amplicon at any share.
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
    /// vsearch `--fastq_allowmergestagger` (P-BIO §8).
    public static let mergeAllowStagger = true
    /// Threads given to each tool (RULES.md:33).
    public static let threads = 8

    /// The cluster identity of a platform.
    public static func identity(for platform: AmpliconPlatform) -> Double {
        platform == .ont ? identityONT : identityIllumina
    }

    /// The quality floor of a platform.
    public static func minMeanQuality(for platform: AmpliconPlatform) -> Double {
        platform == .ont ? minMeanQualityONT : minMeanQualityIllumina
    }
}

/// The sequencing platform, which picks the identity and the quality floor.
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

/// Whether de novo amplicon bins are validated for an accuracy mode (R-BIO-2 item 1).
public enum AmpliconDeNovoValidation: String, Sendable, Codable {
    case validated
    /// De novo bins are refused before any tool runs, and a primer BED is needed.
    case notValidated
}

/// The read accuracy mode of a run, which decides whether de novo bins are allowed.
public enum AmpliconAccuracyMode: String, Sendable, Codable, CaseIterable {
    case illumina
    /// ONT reads of unknown basecaller accuracy, every ONT run today.
    case ont
    /// ONT reads basecalled with super accuracy (SUP). Nothing picks it until A5's accuracy estimate lands.
    case ontSuperAccuracy

    /// The mode of a platform. Every ONT run is ``ont`` until an accuracy estimate can tell SUP reads apart.
    public static func of(_ platform: AmpliconPlatform) -> AmpliconAccuracyMode {
        platform == .ont ? .ont : .illumina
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

/// Where a unit goes whose best hits tie on centroids of different groups (R-BIO-4 item 5).
public enum AmpliconTiedUnitPolicy: String, Sendable, Codable, CaseIterable {
    /// The capped `unassigned` group. A tied unit adds no coverage that either group lacks.
    case poolUnassigned = "pool-unassigned"
}

/// What a pair that vsearch cannot merge clusters as.
public enum AmpliconUnmergedPairMode: String, Sendable, Codable, CaseIterable {
    /// R1, ``AmpliconDownsamplingDefaults/joinSpacer`` Ns, then the reverse complement of R2.
    case join
    /// R1 alone.
    case r1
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
    public var identity: Double?
    public var queryCoverage = AmpliconDownsamplingDefaults.queryCoverage
    public var discoverySampleUnits = AmpliconDownsamplingDefaults.discoverySampleUnits
    public var minCentroidSize = AmpliconDownsamplingDefaults.minCentroidSize
    public var rescueRounds = AmpliconDownsamplingDefaults.rescueRounds
    /// Zero turns the fold off.
    public var foldIdentity = AmpliconDownsamplingDefaults.rescueFoldIdentity
    /// Nil or zero is off.
    public var centroidMergeIdentity = AmpliconDownsamplingDefaults.centroidMergeIdentity
    public var minMeanQuality: Double?
    public var minLengthFraction = AmpliconDownsamplingDefaults.minLengthFraction
    public var maxLengthFraction = AmpliconDownsamplingDefaults.maxLengthFraction
    public var unassigned = AmpliconDownsamplingDefaults.unassignedPolicy
    public var unmerged = AmpliconDownsamplingDefaults.unmergedPairMode
    /// A unit and group table for `score.py`, written outside the child and not a member.
    public var assignmentsOut: URL?

    public init() {}

    /// The usage error of the first setting out of range, nil when every setting is usable.
    public func usageProblem() -> String? {
        if cap < 1 { return "The cap must be 1 or more reads per amplicon, and it was \(cap)." }
        if threads < 1 { return "Threads must be 1 or more, and it was \(threads)." }
        if let identity, !(identity > 0 && identity <= 1) { return "The identity must be above 0 and at most 1." }
        if !(queryCoverage > 0 && queryCoverage <= 1) { return "The query coverage must be above 0 and at most 1." }
        if discoverySampleUnits < 1 { return "The discovery sample must be 1 or more units." }
        if minCentroidSize < 1 { return "The minimum centroid size must be 1 or more." }
        if rescueRounds < 0 { return "Rescue rounds cannot be negative." }
        if !(foldIdentity >= 0 && foldIdentity <= 1) { return "The fold identity must be from 0 to 1." }
        if let value = centroidMergeIdentity, !(value >= 0 && value <= 1) {
            return "The centroid merge identity must be from 0 to 1."
        }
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
    /// Extra inputs the record names with their checksums, such as `--primer-bed` and `--reference` (L2).
    public var extraInputs: [URL]
    /// Extra settings the record holds, such as the BED route's own (L2).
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
        "No amplicon groups formed. Check that these reads are amplicons, or choose a primer scheme."

    /// The refusal of ONT reads with no primer BED, in the words of R-BIO-2 item 1.
    public static let ontDeNovoNotValidated =
        "De novo amplicon bins are not validated for Oxford Nanopore reads: in tests they mixed unrelated amplicons. "
        + "Give the primer scheme (--primer-bed and the reference) to downsample ONT reads."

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
