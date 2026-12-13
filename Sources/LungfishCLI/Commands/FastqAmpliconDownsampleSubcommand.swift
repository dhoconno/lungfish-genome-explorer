// FastqAmpliconDownsampleSubcommand.swift - lungfish-cli fastq amplicon-downsample
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow

extension AmpliconUnassignedPolicy: ExpressibleByArgument {}
extension AmpliconUnmergedPairMode: ExpressibleByArgument {}

/// Keeps up to a set number of reads per amplicon in a new child bundle (SCR plan.md, The command). The service writes
/// the child, its members and the one provenance record, and this leaf writes none.
struct FastqAmpliconDownsampleSubcommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "amplicon-downsample",
        abstract: "Keep up to a set number of reads in each amplicon",
        discussion: """
            Groups amplicon reads by amplicon and keeps up to --cap units in each group, with a read pair
            counted as one unit. Groups under the cap keep every read. In a group over the cap, reads under the
            quality floor go first, then a seeded uniform sample picks the rest, so the same input and seed give
            the same child. Groups come from vsearch clustering, or from a primer BED and its reference with
            --primer-bed and --reference. The child bundle holds the kept reads in the parent's layout,
            amplicons.tsv and kept-ids.txt.

            Exit codes: 0 done (no group formed is a warning), 64 a usage error, 65 input refused before any
            tool runs, 1 a tool or write failed (the child holds the failure record and no manifest), 125
            cancelled.

            Examples:
              lungfish-cli fastq amplicon-downsample sample.lungfishfastq --output sample-cap.lungfishfastq
              lungfish-cli fastq amplicon-downsample R1.fastq.gz --r2 R2.fastq.gz --cap 500 --output child.lungfishfastq
              lungfish-cli fastq amplicon-downsample reads.fastq --primer-bed primers.bed --reference ref.fasta \\
                --compare-de-novo --output child.lungfishfastq --format json
            """
    )

    static let cancelledMessage = "Downsampling cancelled. The child and its scratch files were removed."

    @Argument(help: "A .lungfishfastq bundle, or a FASTQ file (ONT, single-end, interleaved or R1), plain or gzip")
    var input: String

    @Option(name: .customLong("r2"), help: "R2 of a pair of files, with R1 as the input")
    var r2: String?

    @Option(name: [.customShort("o"), .long], help: "The child .lungfishfastq bundle to write")
    var output: String

    @Option(name: .long, help: "Units each amplicon keeps. A read pair counts as one")
    var cap: Int = AmpliconDownsamplingDefaults.cap

    @Option(name: .long, help: "auto, illumina or ont. auto reads the first 20,000 reads (ONT header fields, pairs, CASAVA names, scores over Q42, reads over 650 bases) and exits 65 when they fit neither. A given platform that the reads contradict exits 65")
    var platform: String = "auto"

    @Option(name: .customLong("platform-origin"), help: "Where the --platform value came from, for the record. cli, sra-metadata, bundle-metadata, import-sheet, tool-picker or app-detection")
    var platformOrigin: String = AmpliconPlatformOrigin.cli.rawValue

    @Option(name: .long, help: "Seed of the uniform sample in groups over the cap")
    var seed: UInt64 = AmpliconDownsamplingDefaults.seed

    @Option(name: .long, help: "quality drops reads under the platform's mean quality floor first, none skips it")
    var floor: String = "quality"

    @Option(name: .customLong("primer-bed"), help: "A primer BED (6 or 7 columns). Needs --reference")
    var primerBED: String?

    @Option(name: .long, help: "The reference FASTA the primer BED names")
    var reference: String?

    @Flag(name: .customLong("compare-de-novo"), help: "With --primer-bed, also bin de novo and write bed-vs-denovo.tsv")
    var compareDeNovo = false

    @Option(name: .long, help: "Advanced. Cluster identity, 0.90 for Illumina and 0.80 for ONT by default")
    var identity: Double?

    @Option(name: .customLong("query-coverage"), help: "Advanced. Share of a read that must align for it to join an amplicon")
    var queryCoverage: Double = AmpliconDownsamplingDefaults.queryCoverage

    @Option(name: .customLong("discovery-sample"), help: "Advanced. Units clustered to find the amplicons")
    var discoverySample: Int = AmpliconDownsamplingDefaults.discoverySampleUnits

    @Option(name: .customLong("min-centroid-size"), help: "Advanced. Fewest units an amplicon centroid needs")
    var minCentroidSize: Int = AmpliconDownsamplingDefaults.minCentroidSize

    @Option(name: .customLong("rescue-rounds"), help: "Advanced. Rescue rounds on units the first pass leaves")
    var rescueRounds: Int = AmpliconDownsamplingDefaults.rescueRounds

    @Option(name: .customLong("fold-identity"), help: "Advanced. Identity at which a rescue group folds into an earlier one, 0 is off")
    var foldIdentity: Double = AmpliconDownsamplingDefaults.rescueFoldIdentity

    @Option(name: .customLong("centroid-merge-identity"), help: "Advanced. Identity at which discovery centroids merge, 0 is off")
    var centroidMergeIdentity: Double?

    @Option(name: .customLong("min-mean-quality"), help: "Advanced. The quality floor, 20 for Illumina (mean Phred) and 10 for ONT (mean error as Phred, as Dorado) by default")
    var minMeanQuality: Double?

    @Option(name: .customLong("min-length-fraction"), help: "Advanced. Drop units shorter than this share of the group mean")
    var minLengthFraction: Double?

    @Option(name: .customLong("max-length-fraction"), help: "Advanced. Drop units longer than this share of the group mean")
    var maxLengthFraction: Double?

    @Option(name: .long, help: "Advanced. Unassigned units: cap (one capped group), keep or drop")
    var unassigned: AmpliconUnassignedPolicy = AmpliconDownsamplingDefaults.unassignedPolicy

    @Option(name: .long, help: "Advanced. A pair that does not merge clusters as join (R1, 10 N, R2 reversed) or r1")
    var unmerged: AmpliconUnmergedPairMode = AmpliconDownsamplingDefaults.unmergedPairMode

    @Option(name: .customLong("assignments-out"), help: "Advanced. Write a unit and group table here, outside the child")
    var assignmentsOut: String?

    @OptionGroup var globalOptions: GlobalOptions

    /// With `--format json` standard output holds only `CLIEvent` lines. SIGTERM, the app's Cancel, removes the child
    /// and the scratch folder and exits 125.
    func run() async throws {
        let eventsOn = globalOptions.outputFormat == .json
        let events = CLIEventEmitter(enabled: eventsOn, emit: printEventLine)
        let pendingCancel = PendingTaskCancel<Result<AmpliconDownsampleResult, any Error>>()
        let termination = SIGTERMCancellation(cancelling: pendingCancel, secondSignalEndsProcess: true)
        let command = self
        let task = Task { () -> Result<AmpliconDownsampleResult, any Error> in
            do {
                return .success(try await command.downsample(events: events, eventsOn: eventsOn))
            } catch {
                return .failure(Task.isCancelled ? CancellationError() : error)
            }
        }
        pendingCancel.attach(task)
        let outcome = await task.value
        termination.end()
        switch outcome {
        case .success(let result):
            events.emitComplete(output: result.output.path, message: result.completionMessage)
            if !globalOptions.quiet { printHumanLine(result.completionMessage, eventsOn: eventsOn) }
        case .failure(let error):
            let code = Self.exitCode(of: error)
            let words = code == CLIExitCode.cancelled.exitCode.rawValue ? Self.cancelledMessage : CLIFailureWords.describe(error)
            events.emitFailed(words)
            printHumanLine(words, eventsOn: eventsOn)
            throw ExitCode(code)
        }
    }

    /// 64 usage, 65 refused, 1 failed, 125 cancelled (plan, The command).
    static func exitCode(of error: any Error) -> Int32 {
        switch error {
        case is CancellationError: return CLIExitCode.cancelled.exitCode.rawValue
        case let error as AmpliconDownsampleError: return error.exitCode
        case is AmpliconInputRefusal: return 65
        case is ValidationError: return 64
        default: return 1
        }
    }

    /// The options the flags give, or a usage error.
    func options() throws -> AmpliconDownsampleOptions {
        var options = AmpliconDownsampleOptions()
        options.cap = cap
        switch platform.lowercased() {
        case "auto": options.platform = nil
        case "illumina": options.platform = .illumina
        case "ont": options.platform = .ont
        default: throw AmpliconDownsampleError.usage("--platform takes auto, illumina or ont, not \(platform).")
        }
        guard let origin = AmpliconPlatformOrigin(rawValue: platformOrigin.lowercased()) else {
            let names = AmpliconPlatformOrigin.allCases.map(\.rawValue)
            throw AmpliconDownsampleError.usage(
                "--platform-origin takes \(names.dropLast().joined(separator: ", ")) or \(names.last ?? ""), not \(platformOrigin)."
            )
        }
        if options.platform == nil, origin != .cli {
            throw AmpliconDownsampleError.usage("--platform-origin needs --platform illumina or --platform ont.")
        }
        options.platformOrigin = origin
        options.seed = seed
        switch floor.lowercased() {
        case "quality": options.qualityFloor = true
        case "none": options.qualityFloor = false
        default: throw AmpliconDownsampleError.usage("--floor takes quality or none, not \(floor).")
        }
        // `--threads` is GlobalOptions' own. A second one here stops every command of a debug CLI.
        options.threads = globalOptions.threads ?? AmpliconDownsamplingDefaults.threads
        options.identity = identity
        options.queryCoverage = queryCoverage
        options.discoverySampleUnits = discoverySample
        options.minCentroidSize = minCentroidSize
        options.rescueRounds = rescueRounds
        options.foldIdentity = foldIdentity
        options.centroidMergeIdentity = centroidMergeIdentity.flatMap { $0 == 0 ? nil : $0 }
        options.minMeanQuality = minMeanQuality
        options.minLengthFraction = minLengthFraction
        options.maxLengthFraction = maxLengthFraction
        options.unassigned = unassigned
        options.unmerged = unmerged
        options.assignmentsOut = assignmentsOut.map { URL(fileURLWithPath: $0) }
        if (primerBED == nil) != (reference == nil) {
            throw AmpliconDownsampleError.usage("--primer-bed and --reference go together. Give both or neither.")
        }
        if compareDeNovo, primerBED == nil {
            throw AmpliconDownsampleError.usage("--compare-de-novo needs --primer-bed and --reference.")
        }
        if let problem = options.usageProblem() { throw AmpliconDownsampleError.usage(problem) }
        return options
    }

    private func downsample(events: CLIEventEmitter, eventsOn: Bool) async throws -> AmpliconDownsampleResult {
        let options = try options()
        let outputURL = URL(fileURLWithPath: output).standardizedFileURL
        let quiet = globalOptions.quiet
        // The BED and reference are read and checked before any tool runs, so a bad scheme exits 65.
        var binning = AmpliconBinningRoute.deNovo
        var extraInputs: [URL] = []
        var extraSettings: [String: String] = [:]
        let report = AmpliconPrimerBEDReport()
        if let primerBED, let reference {
            let bedURL = URL(fileURLWithPath: primerBED)
            let referenceURL = URL(fileURLWithPath: reference)
            let scheme = try AmpliconPrimerScheme.load(bed: bedURL, reference: referenceURL)
            let stage = AmpliconPrimerBEDStage(
                scheme: scheme, reference: referenceURL, options: options,
                comparisonOutput: compareDeNovo ? outputURL.appendingPathComponent("bed-vs-denovo.tsv") : nil,
                report: report
            )
            binning = .stages(name: "primer-bed", [stage])
            extraInputs = [bedURL, referenceURL]
            extraSettings = ["primerBED.compareDeNovo": String(compareDeNovo),
                             "primerBED.tolerance": String(AmpliconDownsamplingDefaults.primerEndTolerance)]
        }
        events.emitStart("Downsampling per amplicon")
        let resolved = try await FASTQSubcommandInput.resolve(input, operationName: "amplicon-downsample", contextURL: outputURL)
        defer { resolved.cleanup() }
        let reads: AmpliconDownsampleInput.Reads = r2.map { .paired(r1: resolved.executionURL, r2: URL(fileURLWithPath: $0)) }
            ?? .single(resolved.executionURL)
        let request = AmpliconDownsampleRequest(
            input: AmpliconDownsampleInput(reads: reads, parentBundle: resolved.bundleURL),
            output: outputURL, options: options, argv: Self.observedArguments(),
            extraInputs: extraInputs, extraSettings: extraSettings
        )
        let result = try await AmpliconDownsamplingService().run(request, binning: binning) { event in
            switch event {
            case .progress(let fraction, let message): events.emitProgress(fraction, message: message)
            case .stageEnded: break
            case .info(let line):
                events.emitLog(.info, line)
                if !quiet { printHumanLine(line, eventsOn: eventsOn) }
            case .warning(let line):
                events.emitLog(.warning, line)
                printHumanLine(line, eventsOn: eventsOn)
            case .output(let url): events.emitOutput(path: url.path, role: "member")
            }
        }
        let found = report.contents
        if !found.emptyAmplicons.isEmpty {
            let line = "\(found.emptyAmplicons.count) primer scheme amplicons have no reads: "
                + found.emptyAmplicons.joined(separator: ", ") + "."
            events.emitLog(.info, line)
            if !quiet { printHumanLine(line, eventsOn: eventsOn) }
        }
        if let comparison = found.comparison {
            let line = String(format: "De novo bins against the primer BED: purity %.4f, completeness %.4f, ", comparison.purity,
                              comparison.completeness)
                + "\(comparison.sharedMainGroups) shared main groups, \(comparison.ampliconsAtZero.count) amplicons at 0."
            events.emitLog(.info, line)
            events.emitOutput(path: outputURL.appendingPathComponent("bed-vs-denovo.tsv").path, role: "member")
            if !quiet { printHumanLine(line, eventsOn: eventsOn) }
        }
        return result
    }

    /// The words the process was started with, which the record names.
    private static func observedArguments() -> [String] {
        let raw = CommandLine.arguments
        guard let executable = raw.first else { return [] }
        return [executable] + raw.dropFirst()
    }
}
