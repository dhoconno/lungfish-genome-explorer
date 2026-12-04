// FastpTrimOptions.swift - The one fastp argv for a trim, shared by the CLI and the window
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// `lungfish-cli fastq trim` (which the Reads menu launches) and the
// in-process trims the window runs for import recipes and batch
// derivatives used to build their fastp arguments separately: the window
// added `-w <cores>` and disabled adapter trimming for a FASTA adapter
// list, the CLI did neither. The four operations are described once here
// and rendered by one function, so the same request gives the same argv
// on both paths, which the parity tests assert.

import Foundation
import LungfishIO

/// One of the four fastp trims, with the settings that reach fastp.
public enum FastpTrimOperation: Equatable, Sendable {
    /// Adapter and sliding-window quality trimming in one pass
    /// (`lungfish-cli fastq trim`, the window's fastpTrim).
    case combined(threshold: Int, window: Int, mode: FASTQQualityTrimMode, adapterTrimming: Bool, adapterSequence: String?)
    /// Sliding-window quality trimming only.
    case quality(threshold: Int, window: Int, mode: FASTQQualityTrimMode)
    /// Adapter trimming only: auto-detected when every field is nil.
    case adapter(sequence: String?, sequenceR2: String?, adapterFastaPath: String?)
    /// A fixed number of bases off each end.
    case fixed(front: Int, tail: Int)

    /// Whether a paired run should add `--detect_adapter_for_pe`, so paired
    /// input gets the adapter auto-detection single-end input gets by
    /// default, on top of overlap analysis.
    public var detectsPairedAdapters: Bool {
        switch self {
        case .combined(_, _, _, let adapterTrimming, let adapterSequence):
            return adapterTrimming && adapterSequence == nil
        case .adapter(let sequence, _, let adapterFastaPath):
            // A trim that names only a read 2 adapter runs as the unnamed trim (ruling BIO-a, FASTP-FASTA-ONLY-TRIM-GUESSES):
            // single reads get TruSeq Read 1 and the bundled list, since they have no read 2, and pairs get fastp's
            // detection of the read 1 adapter in the seeded pair order beside the named read 2 adapter (review W9-5, F1).
            return sequence == nil && adapterFastaPath == nil
        case .quality, .fixed:
            return false
        }
    }

    /// The label the failure message and provenance steps carry.
    public var failureLabel: String {
        switch self {
        case .combined: return "fastp combined trim"
        case .quality: return "fastp quality trim"
        case .adapter: return "fastp adapter trim"
        case .fixed: return "fastp fixed trim"
        }
    }

    /// The `lungfish fastq` subcommand that runs this operation.
    public var subcommandName: String {
        switch self {
        case .combined: return "trim"
        case .quality: return "quality-trim"
        case .adapter: return "adapter-trim"
        case .fixed: return "fixed-trim"
        }
    }
}

public enum FastpTrimOptions {
    /// fastp worker threads: every core, capped at fastp's own maximum of 16.
    public static let defaultThreadCount = min(max(1, ProcessInfo.processInfo.activeProcessorCount), 16)

    /// The fastp arguments other than the input and output flags, in the
    /// order both the CLI and the window pass them.
    public static func options(
        for operation: FastpTrimOperation,
        threads: Int = defaultThreadCount,
        extraArguments: [String] = []
    ) -> [String] {
        var args = ["-w", String(threads)]
        switch operation {
        case .combined(let threshold, let window, let mode, let adapterTrimming, let adapterSequence):
            args += ["-W", String(window), "-M", String(threshold)]
            args += reportSuppression
            if !adapterTrimming {
                args.append("--disable_adapter_trimming")
            } else if let adapterSequence {
                args += ["--adapter_sequence", adapterSequence]
            }
            args += cutFlags(for: mode)
        case .quality(let threshold, let window, let mode):
            args += ["-W", String(window), "-M", String(threshold), "--disable_adapter_trimming"]
            args += reportSuppression
            args += cutFlags(for: mode)
        case .adapter(let sequence, let sequenceR2, let adapterFastaPath):
            args += reportSuppression
            // fastp guesses a single-read adapter unless -a names one, so a trim that names a FASTA and no read 1 adapter
            // names the FASTA's first sequence (ruling BIO-a, FASTP-FASTA-ONLY-TRIM-GUESSES).
            if let named = sequence ?? adapterFastaPath.flatMap({ firstSequence(inFASTA: $0) }) {
                args += ["--adapter_sequence", named]
            }
            if let sequenceR2 {
                args += ["--adapter_sequence_r2", sequenceR2]
            }
            if let adapterFastaPath {
                args += ["--adapter_fasta", adapterFastaPath]
            }
        case .fixed(let front, let tail):
            args.append("--disable_adapter_trimming")
            args += reportSuppression
            if front > 0 { args += ["--trim_front1", String(front)] }
            if tail > 0 { args += ["--trim_tail1", String(tail)] }
        }
        return args + extraArguments
    }

    /// `options` with fastp's JSON report written to `path` in place of /dev/null, for a run whose report the caller
    /// reads (the pair run of a mixed file, FASTP-MIXED-RECORD-PAIR-ADAPTER-MISSING). Options that send no report to
    /// /dev/null get `--json path` added.
    public static func options(_ options: [String], writingJSONReportTo path: String) -> [String] {
        var options = options
        if let flag = options.indices.dropLast().first(where: { options[$0] == "--json" && options[$0 + 1] == "/dev/null" }) {
            options[flag + 1] = path
        } else {
            options += ["--json", path]
        }
        return options
    }

    /// Quality and length filtering stay off (a trim changes bases, never
    /// drops reads by its own rules) and the reports go nowhere.
    private static let reportSuppression = [
        "--disable_quality_filtering",
        "--disable_length_filtering",
        "--json", "/dev/null",
        "--html", "/dev/null",
    ]

    /// The first record of a FASTA that fastp takes with `-a`, with its lines joined and in upper case: only A, C, G and T,
    /// and at least 6 bases (fastp drops shorter records from an adapter FASTA). fastp refuses any other letter in `-a`,
    /// though it reads the same record from the FASTA, so a soft-masked or N-holding record is passed over for the next
    /// one (review W9-5, B1). Nil when the file cannot be read or no record qualifies.
    private static func firstSequence(inFASTA path: String) -> String? {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        var records: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix(">") {
                records.append("")
            } else if !records.isEmpty {
                records[records.count - 1] += trimmed.uppercased()
            }
        }
        return records.first { $0.count >= 6 && $0.allSatisfy { "ACGT".contains($0) } }
    }

    private static func cutFlags(for mode: FASTQQualityTrimMode) -> [String] {
        switch mode {
        case .cutRight: return ["--cut_right"]
        case .cutFront: return ["--cut_front"]
        case .cutTail: return ["--cut_tail"]
        case .cutBoth: return ["--cut_front", "--cut_right"]
        }
    }
}

extension FASTQQualityTrimMode {
    /// The `--mode` spelling of the CLI (`cut-right`, `cut-front`,
    /// `cut-tail`, `cut-both`).
    public var cliToken: String {
        switch self {
        case .cutRight: return "cut-right"
        case .cutFront: return "cut-front"
        case .cutTail: return "cut-tail"
        case .cutBoth: return "cut-both"
        }
    }

    public init?(cliToken: String) {
        guard let mode = Self.allCases.first(where: { $0.cliToken == cliToken }) else { return nil }
        self = mode
    }

    public static var cliTokens: [String] {
        allCases.map(\.cliToken)
    }
}
