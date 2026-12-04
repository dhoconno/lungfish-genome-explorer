// FastpPairedRunner.swift - Runs fastp so that interleaved mates stay together
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The four fastp trims used to hand fastp one file with -i/-o, so fastp
// judged every record on its own. A read that --cut_right trimmed to
// nothing was discarded even with --disable_length_filtering (fastp fails
// a zero-length read before any filter switch applies), its mate stayed,
// and from that record on every positional pair of the interleaved output
// was wrong. Measured with the managed fastp 1.3.6 on the HG002 chr20
// fixture (91,148 reads): 250 reads vanished (240 orphaned mates plus 5
// whole pairs), and 21,895 of 45,449 positional pairs of the output were
// mismatched. fastp's paired mode keeps or drops both mates together and
// trims adapters by overlap analysis, which single-end mode cannot do (656
// reads on the same fixture carried adapters that single-end auto-detection
// missed).
//
// The window's in-process trims (import recipes, batch derivatives) took a
// third route, `--interleaved_in` with a reformat.sh re-interleave, which
// cannot detect read 2 adapters and kept 90,622 reads where the CLI kept
// 90,556. This runner is now the one implementation behind
// `lungfish-cli fastq trim` and the window alike; it lives in
// LungfishWorkflow so both can call it.
//
// The layout is decided from the records by NAME
// (FASTQPairInterleaver.countMixed), never guessed from the first names.
// Paired input is partitioned by name into R1, R2, and unpaired reads in
// one pass (a strictly interleaved file leaves the unpaired stream empty),
// fastp runs `-i R1 -I R2 -o out1 -O out2` on the pairs (which also lets
// `--detect_adapter_for_pe` work, since fastp cannot detect read 2
// adapters from an --interleaved_in file), the unpaired reads of a mixed
// file run single-end, and the outputs are interleaved again with the
// unpaired reads appended. `--pairing single` runs every record alone.

import Foundation
import LungfishCore
import LungfishIO

/// How one fastp trim runs on its single input.
public enum FastpReadLayoutPlan: Equatable, Sendable {
    /// Every record on its own: `fastp -i in -o out`.
    case singleEnd
    /// Every record is followed by its mate: the file is split into R1/R2,
    /// fastp runs paired, and its two outputs are interleaved again.
    case interleaved(pairs: Int)
    /// Adjacent pairs mixed with unpaired reads: the pairs run as
    /// ``interleaved(pairs:)`` and the unpaired reads as ``singleEnd``, and
    /// the output holds the trimmed pairs followed by the trimmed unpaired
    /// reads.
    case splitMixed(pairs: Int, unpaired: Int)

    /// Whether fastp runs in its paired mode for any part of the input.
    public var isPaired: Bool {
        if case .singleEnd = self { return false }
        return true
    }

    /// Provenance value for the plan.
    public var provenanceValue: ParameterValue {
        switch self {
        case .singleEnd: return .string("single_end")
        case .interleaved: return .string("interleaved")
        case .splitMixed: return .string("split_mixed")
        }
    }

    /// Decides the plan for `inputURL` from a resolved pairing.
    ///
    /// A decision that is not pair-aware (an explicit `--pairing single`,
    /// or a file whose records do not alternate) runs single-end without
    /// reading the file. Otherwise every record is scanned by name, so a
    /// recorded `interleaved` over a file that has lost its pairing still
    /// runs safely.
    public static func resolve(inputURL: URL, decision: FASTQPairingDecision) throws -> FastpReadLayoutPlan {
        try resolve(inputURL: inputURL, pairAware: decision.pairAware)
    }

    /// Decides the plan for `inputURL`: single-end when the caller does not
    /// pair, otherwise from a by-name scan of every record.
    public static func resolve(inputURL: URL, pairAware: Bool) throws -> FastpReadLayoutPlan {
        guard pairAware else { return .singleEnd }
        return plan(for: try FASTQPairInterleaver.countMixed(interleaved: inputURL))
    }

    public static func plan(for counts: FASTQPairInterleaver.MixedCounts) -> FastpReadLayoutPlan {
        if counts.pairs == 0 { return .singleEnd }
        if counts.unpaired == 0 { return .interleaved(pairs: counts.pairs) }
        return .splitMixed(pairs: counts.pairs, unpaired: counts.unpaired)
    }

    /// The counts the by-name partition of the input must reproduce.
    public var expectedCounts: FASTQPairInterleaver.MixedCounts? {
        switch self {
        case .singleEnd: return nil
        case .interleaved(let pairs): return .init(pairs: pairs, unpaired: 0)
        case .splitMixed(let pairs, let unpaired): return .init(pairs: pairs, unpaired: unpaired)
        }
    }
}

/// What a fastp trim records after ``FastpPairedRunner/run``.
public struct FastpPairedRunOutcome: Sendable {
    public let plan: FastpReadLayoutPlan
    /// The first fastp run (the paired run when there is one).
    public let result: NativeToolResult
    /// The argv of that run, without the executable.
    public let nativeArguments: [String]
    /// Provenance step ID of that run, so the extra steps can depend on it.
    public let stepID: UUID
    /// The files that run read and wrote, when they differ from the
    /// operation's own input and output.
    public let stepInputs: [FileRecord]?
    public let stepOutputs: [FileRecord]?
    /// The second fastp run (mixed input), the interleave, and the gzip, in
    /// dependency order. The sidecar next to the output keeps only the
    /// steps that write the output itself; the run directory's envelope
    /// keeps them all.
    public let extraSteps: [ProvenanceStep]
    /// How the reads were staged ahead of fastp when it detected the adapter,
    /// nil when they reached fastp as stored (trust session R1 and R2).
    public let stagedPairOrder: SeededPairOrder.Record?
    /// The adapters a single-read run, or the unpaired step of a mixed run, named in place of fastp's guess, nil when
    /// the caller named its own or the run had no unpaired reads (ruling BIO-PROBES-E).
    public let singleReadAdapters: FastpPairedRunner.SingleReadAdapters?
    /// The adapters fastp's report names for the pairs of a mixed run, as fastp wrote them, each nil when the report
    /// holds no such key. Nil for a run that is not mixed (FASTP-MIXED-RECORD-PAIR-ADAPTER-MISSING).
    public let pairedReadAdapters: (read1: String?, read2: String?)?
}

/// A fastp run that did not finish, with the message the caller shows.
public struct FastpPairedRunError: Error, LocalizedError, Equatable, Sendable {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }

    public var errorDescription: String? { message }
}

public enum FastpPairedRunner {
    /// Runs one native tool and returns its result. The window passes a
    /// closure that also records the run for the derivative's provenance.
    public typealias Executor = @Sendable (NativeTool, [String]) async throws -> NativeToolResult

    /// The adapters a single-read trim names when the caller names none (ruling BIO-PROBES-E). fastp's single-end
    /// auto-detection guesses from the reads it sees first, so two orders of one file gave two adapters and two
    /// results. Naming TruSeq Read 1 with `-a` and the bundled known adapters with `--adapter_fasta` turns the guess
    /// off, and fastp trims every listed adapter in any order.
    public struct SingleReadAdapters: Equatable, Sendable {
        /// TruSeq Read 1, the adapter `-a` names.
        public static let truSeqRead1 = "AGATCGGAAGAGCACACGTCTGAACTCCAGTCA"
        /// Where the known-adapter FASTA lives in the workflow resources.
        public static let resourcePath = "Tools/fastp-known-adapters.fasta"

        public let adapterSequence: String
        public let fastaURL: URL
        /// The FASTA's records, name to sequence.
        public let fastaSequences: [String: String]

        /// The adapters bundled with LGE.
        ///
        /// - Parameter locate: finds a workflow resource; defaults to the app's resources. A `lungfish-cli` run from
        ///   the build folder sits in no app, so the locator finds nothing there, and a debug build then reads the
        ///   list from the source tree as the tool manifest and the conda locks do (SE-NAMED-ADAPTERS-d). A release
        ///   build reads it only from the app.
        public static func bundled(
            locate: (String) -> URL? = { RuntimeResourceLocator.path($0, in: .workflow) }
        ) throws -> SingleReadAdapters {
            guard let url = locate(resourcePath) ?? debugSourceURL() else {
                throw FastpPairedRunError(
                    "The list of known adapters that Lungfish trims from single reads is missing from this copy of Lungfish (\(resourcePath)). Install Lungfish again."
                )
            }
            return try SingleReadAdapters(fastaURL: url)
        }

        private static func debugSourceURL() -> URL? {
            #if DEBUG
            let sourceURL = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Resources")
                .appendingPathComponent(resourcePath)
            return FileManager.default.fileExists(atPath: sourceURL.path) ? sourceURL : nil
            #else
            return nil
            #endif
        }

        public init(adapterSequence: String = truSeqRead1, fastaURL: URL) throws {
            guard let text = try? String(contentsOf: fastaURL, encoding: .utf8) else {
                throw FastpPairedRunError(
                    "Lungfish could not read its list of known adapters at \(fastaURL.path). Install Lungfish again."
                )
            }
            var sequences: [String: String] = [:]
            var name: String?
            for line in text.split(whereSeparator: \.isNewline) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix(">") {
                    name = String(trimmed.dropFirst())
                } else if let name, !trimmed.isEmpty {
                    sequences[name, default: ""] += trimmed
                }
            }
            guard !sequences.isEmpty else {
                throw FastpPairedRunError(
                    "Lungfish's list of known adapters at \(fastaURL.path) holds no adapters. Install Lungfish again."
                )
            }
            self.adapterSequence = adapterSequence
            self.fastaURL = fastaURL
            self.fastaSequences = sequences
        }

        /// The fastp flags that name the adapters.
        public var arguments: [String] {
            ["-a", adapterSequence, "--adapter_fasta", fastaURL.path]
        }

        /// What the run records: the adapters named and the FASTA's records, by file name so the record does not
        /// carry the install path.
        public var provenanceValue: ParameterValue {
            .dictionary([
                "step": .string("adapters named for single reads, so fastp guesses none"),
                "adapterSequence": .string(adapterSequence),
                "adapterFasta": .string(fastaURL.lastPathComponent),
                "adapterFastaSequences": .dictionary(fastaSequences.mapValues(ParameterValue.string)),
            ])
        }
    }

    /// The fastp argv for one run, without the executable: the input and
    /// output flags, then the caller's options.
    ///
    /// - Parameter detectPairedAdapters: add `--detect_adapter_for_pe` to
    ///   a paired run, so paired input gets the adapter auto-detection that
    ///   single-end input gets by default, on top of overlap analysis.
    public static func fastpArguments(
        inputPath: String,
        mateInputPath: String? = nil,
        outputPath: String,
        mateOutputPath: String? = nil,
        options: [String],
        detectPairedAdapters: Bool
    ) -> [String] {
        var args = ["-i", inputPath]
        if let mateInputPath {
            args += ["-I", mateInputPath]
        }
        args += ["-o", outputPath]
        if let mateOutputPath {
            args += ["-O", mateOutputPath]
        }
        if mateInputPath != nil, detectPairedAdapters {
            args.append("--detect_adapter_for_pe")
        }
        return args + options
    }

    /// Runs fastp on `inputURL` according to `plan` and leaves the result
    /// at `outputPath` (gzip-compressed when the path ends in `.gz`, as
    /// fastp itself does for a single-end run).
    ///
    /// - Parameters:
    ///   - options: fastp arguments other than the input and output flags
    ///     (``FastpTrimOptions/options(for:threads:extraArguments:)``).
    ///   - detectPairedAdapters: see ``fastpArguments(inputPath:mateInputPath:outputPath:mateOutputPath:options:detectPairedAdapters:)``.
    ///   - failureLabel: names the operation in the error thrown when fastp
    ///     fails ("fastp combined trim").
    ///   - stepNamePrefix: names the bookkeeping steps in provenance
    ///     ("lungfish fastq trim").
    ///   - runner: the tool runner that reports fastp's version.
    ///   - execute: runs fastp; defaults to `runner`. The window passes its
    ///     provenance-collecting wrapper.
    public static func run(
        inputURL: URL,
        outputPath: String,
        plan: FastpReadLayoutPlan,
        options: [String],
        detectPairedAdapters: Bool,
        failureLabel: String,
        stepNamePrefix: String,
        runner: NativeToolRunner = .shared,
        execute: Executor? = nil
    ) async throws -> FastpPairedRunOutcome {
        let execute: Executor = execute ?? { tool, arguments in
            try await runner.run(tool, arguments: arguments)
        }
        let stepID = UUID()

        // A trim that stops after it began to write the person's output leaves nothing there that looks like a result
        // (FASTP-FAILED-TRIM-PARTIAL-OUTPUT). A run that fails before it writes the output removes nothing of it.
        // A file the person already had at this path (the CLI's --force) is removed only when its size or date changed,
        // since --force chose to replace it and what is there now is this run's part (FASTP-FORCED-RERUN-PARTIAL-OVER-OLD).
        let outputExistedBefore = FileManager.default.fileExists(atPath: outputPath)
        let earlierOutput = try? FileManager.default.attributesOfItem(atPath: outputPath)
        var outputBegun = false
        var finished = false
        defer {
            if outputBegun && !finished && (!outputExistedBefore || Self.fileChanged(atPath: outputPath, since: earlierOutput)) {
                try? FileManager.default.removeItem(atPath: outputPath)
            }
        }

        guard let expectedCounts = plan.expectedCounts else {
            // fastp guesses a single-end adapter from the reads it sees first, and two orders of one file gave two
            // guesses even when the reads were staged in a seeded order (ruling BIO-PROBES-E). So a trim that names no
            // adapter names TruSeq Read 1 and the bundled known adapters, fastp guesses nothing, and the reads reach it
            // as stored.
            let adapters = try detectPairedAdapters ? SingleReadAdapters.bundled() : nil
            let args = fastpArguments(
                inputPath: inputURL.path,
                outputPath: outputPath,
                options: options + (adapters?.arguments ?? []),
                detectPairedAdapters: false
            )
            outputBegun = true
            let result = try await execute(.fastp, args)
            guard result.isSuccess else {
                let failure = "\(failureLabel) failed: \(result.stderr)"
                guard outputExistedBefore, Self.fileChanged(atPath: outputPath, since: earlierOutput) else {
                    throw FastpPairedRunError(failure)
                }
                throw FastpPairedRunError(
                    failure.trimmingCharacters(in: .whitespacesAndNewlines) + "\n" + Self.overwrittenWords(outputPath: outputPath)
                )
            }
            finished = true
            return FastpPairedRunOutcome(
                plan: plan, result: result, nativeArguments: args, stepID: stepID,
                stepInputs: nil,
                stepOutputs: nil, extraSteps: [], stagedPairOrder: nil, singleReadAdapters: adapters,
                pairedReadAdapters: nil
            )
        }

        let fm = FileManager.default
        let outputURL = URL(fileURLWithPath: outputPath)
        // The work files sit beside the output and peak near three copies of the reads' text (D1b, FASTP-STAGING-MEMORY), so
        // the disk is checked before the scratch folder is made, and a refusal writes nothing.
        do {
            try StagingScratchNeed.require(
                route: .fastpTrim, inputFiles: [inputURL], folder: outputURL.deletingLastPathComponent()
            )
        } catch let refusal as StagingScratchNeed.Refusal {
            throw FastpPairedRunError(refusal.localizedDescription)
        }
        let scratch = outputURL.deletingLastPathComponent().appendingPathComponent(
            ".fastp-pairs-\(UUID().uuidString)",
            isDirectory: true
        )
        try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: scratch) }

        // Partition by name, so fastp's positional pairing only ever sees
        // records that are mates. A strictly interleaved file leaves the
        // unpaired stream empty.
        let r1 = scratch.appendingPathComponent("in_R1.fastq")
        let r2 = scratch.appendingPathComponent("in_R2.fastq")
        let unpaired = scratch.appendingPathComponent("in_unpaired.fastq")
        try await Task.detached(priority: .utility) {
            for url in [r1, r2, unpaired] {
                FileManager.default.createFile(atPath: url.path, contents: nil)
            }
            let r1Handle = try FileHandle(forWritingTo: r1)
            defer { try? r1Handle.close() }
            let r2Handle = try FileHandle(forWritingTo: r2)
            defer { try? r2Handle.close() }
            let unpairedHandle = try FileHandle(forWritingTo: unpaired)
            defer { try? unpairedHandle.close() }
            let split = try FASTQPairInterleaver.partitionMixed(
                interleaved: inputURL, r1: r1Handle, r2: r2Handle, unpaired: unpairedHandle
            )
            guard split == expectedCounts else {
                throw FastpPairedRunError(
                    "the pair scan found \(expectedCounts.pairs) pairs and \(expectedCounts.unpaired) unpaired reads, but the split wrote \(split.pairs) and \(split.unpaired)"
                )
            }
        }.value

        // fastp guesses the adapter from the head of its input, so when it detects the adapter the pairs go in the
        // fixed-seed order of SeededPairOrder, mates together, never in the stored (clumped) order (trust session R1).
        var fastpR1 = r1
        var fastpR2 = r2
        var stagedPairOrder: SeededPairOrder.Record?
        if detectPairedAdapters {
            let seeded1 = scratch.appendingPathComponent("in_seeded_R1.fastq")
            let seeded2 = scratch.appendingPathComponent("in_seeded_R2.fastq")
            let staged = try await Self.stagePairs(
                r1: r1, r2: r2, to: seeded1, seeded2, scratch: scratch.appendingPathComponent("order", isDirectory: true)
            )
            guard staged == expectedCounts.pairs else {
                throw FastpPairedRunError("the pair staging wrote \(staged) pairs where \(expectedCounts.pairs) were expected")
            }
            try? fm.removeItem(at: r1)
            try? fm.removeItem(at: r2)
            fastpR1 = seeded1
            fastpR2 = seeded2
            stagedPairOrder = SeededPairOrder.Record()
        }

        // fastp on the pairs: both mates kept or dropped together.
        let out1 = scratch.appendingPathComponent("out_R1.fastq")
        let out2 = scratch.appendingPathComponent("out_R2.fastq")
        // A mixed file's record keeps the adapters fastp found for the pairs beside those named for the unpaired reads,
        // so its pair run writes fastp's report where it can be read before the scratch folder goes
        // (FASTP-MIXED-RECORD-PAIR-ADAPTER-MISSING).
        let pairReport = expectedCounts.unpaired > 0 ? scratch.appendingPathComponent("fastp-pairs.json") : nil
        let pairedArgs = fastpArguments(
            inputPath: fastpR1.path,
            mateInputPath: fastpR2.path,
            outputPath: out1.path,
            mateOutputPath: out2.path,
            options: pairReport.map { FastpTrimOptions.options(options, writingJSONReportTo: $0.path) } ?? options,
            detectPairedAdapters: detectPairedAdapters
        )
        let pairedResult = try await execute(.fastp, pairedArgs)
        guard pairedResult.isSuccess else {
            throw FastpPairedRunError("\(failureLabel) failed on the mate pairs: \(pairedResult.stderr)")
        }
        let pairedReadAdapters = pairReport.map(Self.adapters(inReport:))
        let stepInputs = [fastpR1, fastpR2].map { ProvenanceRecorder.fileRecord(url: $0, format: .fastq, role: .input) }
        let stepOutputs = [out1, out2].map { ProvenanceRecorder.fileRecord(url: $0, format: .fastq, role: .output) }

        var extraSteps: [ProvenanceStep] = []
        var dependencies = [stepID]
        let toolVersion = await runner.getToolVersion(.fastp) ?? "unknown"

        // fastp on the unpaired reads of a mixed file, each on its own.
        var unpairedTrimmed: URL?
        var unpairedAdapters: SingleReadAdapters?
        if expectedCounts.unpaired > 0 {
            let trimmed = scratch.appendingPathComponent("out_unpaired.fastq")
            // These reads run single-end, where fastp guesses the adapter from the reads it sees first, so a run that
            // detects the adapter names the adapters here as a single-read trim does (FASTP-UNPAIRED-STREAM-NO-ADAPTERS).
            // The outcome keeps them, so the record holds their sequences as a single-read record does
            // (FASTP-MIXED-RECORD-NO-ADAPTER-SEQUENCES).
            let adapters = try detectPairedAdapters ? SingleReadAdapters.bundled() : nil
            unpairedAdapters = adapters
            let singleArgs = fastpArguments(
                inputPath: unpaired.path,
                outputPath: trimmed.path,
                options: options + (adapters?.arguments ?? []),
                detectPairedAdapters: false
            )
            let singleClock = ProvenanceRunClock()
            let singleResult = try await execute(.fastp, singleArgs)
            let singleCompleted = singleClock.now
            guard singleResult.isSuccess else {
                throw FastpPairedRunError("\(failureLabel) failed on the unpaired reads: \(singleResult.stderr)")
            }
            let singleStep = ProvenanceStep(
                toolName: NativeTool.fastp.rawValue,
                toolVersion: toolVersion,
                argv: singleResult.arguments.isEmpty ? [NativeTool.fastp.executableName] + singleArgs : singleResult.arguments,
                inputs: [ProvenanceFileDescriptor(fileRecord: ProvenanceRecorder.fileRecord(url: unpaired, format: .fastq, role: .input))],
                outputs: [ProvenanceFileDescriptor(fileRecord: ProvenanceRecorder.fileRecord(url: trimmed, format: .fastq, role: .output))],
                exitStatus: Int(singleResult.exitCode),
                wallTimeSeconds: singleCompleted.timeIntervalSince(singleClock.startedAt),
                stderr: singleResult.stderr.isEmpty ? nil : singleResult.stderr,
                startedAt: singleClock.startedAt,
                completedAt: singleCompleted
            )
            extraSteps.append(singleStep)
            dependencies.append(singleStep.id)
            unpairedTrimmed = trimmed
        }

        // Interleave out1/out2 again (and append the unpaired reads) into
        // the plain output, or into a scratch file that gzip then writes.
        // fastp has finished and the work from here on writes the output (or its gzip), so a failure removes it.
        outputBegun = true
        let compress = outputPath.lowercased().hasSuffix(".gz")
        let plainTarget = compress ? scratch.appendingPathComponent("interleaved.fastq") : outputURL
        let interleaveClock = ProvenanceRunClock()
        let appended = unpairedTrimmed
        let expectedRecords = try await Task.detached(priority: .utility) {
            try Self.writeInterleaved(r1: out1, r2: out2, appending: appended, to: plainTarget)
        }.value
        let interleaveCompleted = interleaveClock.now
        let written = try await Task.detached(priority: .utility) {
            try FASTQPairInterleaver.countRecords(in: plainTarget)
        }.value
        guard written == expectedRecords else {
            throw FastpPairedRunError(
                "\(failureLabel) wrote \(written) reads where \(expectedRecords) were expected after re-interleaving"
            )
        }
        var interleaveArgv = [CLICommandIdentity.executableName, "fastq", "interleave", "--in1", out1.path, "--in2", out2.path, "-o", plainTarget.path]
        if let unpairedTrimmed {
            interleaveArgv = ["/bin/sh", "-lc", interleaveArgv.map(shellEscape).joined(separator: " ") + " && cat \(shellEscape(unpairedTrimmed.path)) >> \(shellEscape(plainTarget.path))"]
        }
        let interleaveStep = ProvenanceStep(
            toolName: "\(stepNamePrefix) interleave",
            toolVersion: WorkflowRun.currentAppVersion,
            argv: interleaveArgv,
            inputs: ([out1, out2] + (unpairedTrimmed.map { [$0] } ?? [])).map {
                ProvenanceFileDescriptor(fileRecord: ProvenanceRecorder.fileRecord(url: $0, format: .fastq, role: .input))
            },
            outputs: [ProvenanceFileDescriptor(fileRecord: ProvenanceRecorder.fileRecord(url: plainTarget, format: .fastq, role: .output))],
            exitStatus: 0,
            wallTimeSeconds: interleaveCompleted.timeIntervalSince(interleaveClock.startedAt),
            dependsOn: dependencies,
            startedAt: interleaveClock.startedAt,
            completedAt: interleaveCompleted
        )
        extraSteps.append(interleaveStep)

        if compress {
            let gzip = try gzipCompressFASTQ(
                sourceURL: plainTarget,
                outputURL: outputURL,
                failureDescription: "the re-interleaved reads of"
            )
            let gzipCompleted = Date()
            extraSteps.append(ProvenanceStep(
                toolName: gzip.command.first ?? "/usr/bin/gzip",
                toolVersion: "system",
                argv: gzip.command,
                inputs: [ProvenanceFileDescriptor(fileRecord: ProvenanceRecorder.fileRecord(url: plainTarget, format: .fastq, role: .input))],
                outputs: [ProvenanceFileDescriptor(fileRecord: ProvenanceRecorder.fileRecord(url: outputURL, format: .fastq, role: .output))],
                exitStatus: Int(gzip.exitCode),
                wallTimeSeconds: gzip.wallTime,
                stderr: gzip.stderr?.isEmpty == false ? gzip.stderr : nil,
                dependsOn: [interleaveStep.id],
                startedAt: gzipCompleted.addingTimeInterval(-gzip.wallTime),
                completedAt: gzipCompleted
            ))
        }

        finished = true
        return FastpPairedRunOutcome(
            plan: plan,
            result: pairedResult,
            nativeArguments: pairedArgs,
            stepID: stepID,
            stepInputs: stepInputs,
            stepOutputs: stepOutputs,
            extraSteps: extraSteps,
            stagedPairOrder: stagedPairOrder,
            singleReadAdapters: unpairedAdapters,
            pairedReadAdapters: pairedReadAdapters
        )
    }

    /// The two adapter keys of the fastp JSON report at `url` (`adapter_cutting.read1_adapter_sequence` and
    /// `read2_adapter_sequence`), as fastp wrote them, each nil when the report or the key is absent.
    static func adapters(inReport url: URL) -> (read1: String?, read2: String?) {
        let report = (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        let cutting = report?["adapter_cutting"] as? [String: Any]
        return (cutting?["read1_adapter_sequence"] as? String, cutting?["read2_adapter_sequence"] as? String)
    }

    /// Whether a file is at `path` and its size or modification date differs from `earlier`.
    private static func fileChanged(atPath path: String, since earlier: [FileAttributeKey: Any]?) -> Bool {
        guard let now = try? FileManager.default.attributesOfItem(atPath: path) else { return false }
        return (now[.size] as? NSNumber) != (earlier?[.size] as? NSNumber)
            || (now[.modificationDate] as? Date) != (earlier?[.modificationDate] as? Date)
    }

    /// What a failed forced re-run adds when fastp began writing over the file the person already had at the output.
    static func overwrittenWords(outputPath: String) -> String {
        "fastp stopped after it began writing over \(URL(fileURLWithPath: outputPath).lastPathComponent), so the "
            + "earlier file there is gone, and LGE removed the part fastp wrote. Run the trim again."
    }

    /// Writes the pairs of `r1` and `r2` to `out1` and `out2` in the seeded order and returns the pairs written.
    private static func stagePairs(r1: URL, r2: URL, to out1: URL, _ out2: URL, scratch: URL) async throws -> Int {
        let worker = Task.detached(priority: .utility) { () throws -> Int in
            FileManager.default.createFile(atPath: out1.path, contents: nil)
            FileManager.default.createFile(atPath: out2.path, contents: nil)
            let handle1 = try FileHandle(forWritingTo: out1)
            defer { try? handle1.close() }
            let handle2 = try FileHandle(forWritingTo: out2)
            defer { try? handle2.close() }
            return try SeededPairOrder.write(.separate(r1: r1, r2: r2), r1: handle1, r2: handle2, scratch: scratch)
        }
        return try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
    }

    /// Interleaves `r1` and `r2` into `target`, then appends every record of
    /// `unpaired`, and returns the record count the target must hold.
    static func writeInterleaved(r1: URL, r2: URL, appending unpaired: URL?, to target: URL) throws -> Int {
        let fm = FileManager.default
        if fm.fileExists(atPath: target.path) {
            try fm.removeItem(at: target)
        }
        fm.createFile(atPath: target.path, contents: nil)
        let handle = try FileHandle(forWritingTo: target)
        defer { try? handle.close() }
        let counts = try FASTQPairInterleaver.interleave(r1: r1, r2: r2, to: handle)
        var expected = counts.writtenRecords
        if let unpaired {
            expected += try FASTQPairInterleaver.countRecords(in: unpaired)
            let source = try FileHandle(forReadingFrom: unpaired)
            defer { try? source.close() }
            // A plain file's read hands back an autoreleased chunk, so each pass has a pool and its chunk dies with it.
            while try autoreleasepool(invoking: { () throws -> Bool in
                guard let chunk = try source.read(upToCount: 1 << 20), !chunk.isEmpty else { return false }
                try handle.write(contentsOf: chunk)
                return true
            }) {}
        }
        return expected
    }
}

// MARK: - gzip

/// What `gzipCompressFASTQ` records for provenance.
public struct FASTQGzipProvenanceResult: Sendable {
    public let command: [String]
    public let inputURL: URL
    public let outputURL: URL
    public let exitCode: Int32
    public let wallTime: TimeInterval
    public let stderr: String?
}

/// Writes `sourceURL` gzip-compressed to `outputURL` with the system gzip,
/// replacing any file there.
public func gzipCompressFASTQ(
    sourceURL: URL,
    outputURL: URL,
    failureDescription: String
) throws -> FASTQGzipProvenanceResult {
    if FileManager.default.fileExists(atPath: outputURL.path) {
        try FileManager.default.removeItem(at: outputURL)
    }
    let command = ["/usr/bin/gzip", "-c", sourceURL.path]
    let gzipClock = ProvenanceRunClock()
    let result: ToolProcessResult
    do {
        result = try ToolProcess.runBlocking(ToolProcessSpec(
            executableURL: URL(fileURLWithPath: "/usr/bin/gzip"),
            arguments: Array(command.dropFirst()),
            environment: ["PATH": "/usr/bin:/bin"],
            stdout: .file(outputURL),
            label: "gzip -c"
        ))
    } catch {
        throw FastpPairedRunError(
            "gzip failed while compressing \(failureDescription) \(outputURL.path): \(error.localizedDescription)"
        )
    }
    let stderr = result.stderrText
    let wallTime = gzipClock.elapsed
    guard result.isSuccess else {
        var detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if detail.isEmpty, let reason = result.incompleteOutputReason { detail = reason }
        let suffix = detail.isEmpty ? "" : ": \(detail)"
        throw FastpPairedRunError("gzip failed while compressing \(failureDescription) \(outputURL.path)\(suffix)")
    }
    return FASTQGzipProvenanceResult(
        command: command,
        inputURL: sourceURL,
        outputURL: outputURL,
        exitCode: result.status,
        wallTime: wallTime,
        stderr: stderr
    )
}
