// CLIVariantCallingRunner.swift — Runs `lungfish-cli variants call` through CLISubprocessTransport.
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishKit
import LungfishWorkflow

/// Result of a successful `lungfish-cli variants call` run, decoded from the
/// shared `CLIEvent` schema instead of the private `runStart`/`stageProgress`/
/// `runComplete`/… JSON shape this runner used to hand-parse.
/// `VariantsCommand` folds its rich completion fields
/// (`variantTrackID`, `vcfPath`, `tbiPath`, `databasePath`) into
/// `CLIEvent.complete`'s `outputs` (`[databasePath, vcfPath, tbiPath]`) and a
/// `"trackID=… trackName=…"` message, and from version 2 on types each file as
/// an artifact with a role; this type holds them read back out. The record of
/// the run is known only from a version 2 CLI, which names it on each artifact.
struct CLIVariantCallingResult: Sendable, Equatable {
    let trackID: String?
    let trackName: String?
    let databasePath: String?
    let vcfPath: String?
    let tbiPath: String?
    let provenancePath: String?
    /// Words the run reports about itself, such as codon merging being off because an annotation database could not
    /// be read, which the row's completion shows (ANNOT-EXPORT-MISSING-TRACK).
    var notes: [String] = []
}

enum CLIVariantCallingRunnerError: Error, LocalizedError, Equatable {
    case cliBinaryNotFound
    case processLaunchFailed(String)
    case processExited(status: Int32, stderr: String)
    case runFailed(message: String)
    case missingCompletion

    var errorDescription: String? {
        switch self {
        case .cliBinaryNotFound:
            return "LGE could not find its command-line tool, lungfish-cli, so no variants were called. "
                + "Reinstall LGE, then call variants again."
        case .processLaunchFailed(let detail):
            return "Failed to launch lungfish-cli: \(detail)"
        case .processExited(let status, let stderr):
            guard !stderr.isEmpty else {
                return "lungfish-cli exited with status \(status)"
            }
            return "lungfish-cli exited with status \(status): \(stderr)"
        case .runFailed(let message):
            return message
        case .missingCompletion:
            return "lungfish-cli finished without reporting variant-calling completion."
        }
    }
}

/// A plain struct, not an actor: `CLISubprocessTransport` (its only mutable
/// state) is itself an actor that owns all the concurrency here, so wrapping
/// it in another actor would only add a second isolation domain with nothing
/// to protect. That second domain was a real bug (caught by the P6-A/B
/// integration gate): `cancel()` used to be an actor-isolated method, so a
/// caller's `runner.cancel()` queued behind the in-flight `run()` call on the
/// same actor instance and never executed until `run()` returned -- but
/// `run()` awaits the subprocess exiting, which only `cancel()` was
/// supposed to trigger. `transport.cancel()` is already `nonisolated` and
/// thread-safe (`NativeProcessCancellationHandle`), so this wrapper just
/// forwards to it directly, matching `CLITreeRunner`'s struct-based pattern.
struct CLIVariantCallingRunner {
    private let transport: CLISubprocessTransport
    private let cancellationRequested = LockedBool()

    init(cliURLOverride: URL? = nil) {
        self.transport = CLISubprocessTransport(cliURLOverride: cliURLOverride)
    }

    /// Retained for source compatibility with call sites that supply a custom
    /// binary lookup rather than a fixed override URL.
    init(cliBinaryPathProvider: @escaping @Sendable () -> URL?) {
        self.transport = CLISubprocessTransport(cliURLOverride: cliBinaryPathProvider())
    }

    static func buildCLIArguments(request: BundleVariantCallingRequest) -> [String] {
        var arguments = [
            "variants",
            "call",
            "--bundle", request.bundleURL.path,
            "--alignment-track", request.alignmentTrackID,
            "--caller", request.caller.rawValue,
            "--name", request.outputTrackName,
            "--format", "json",
            "--threads", String(max(1, request.threads)),
            "--no-progress",
        ]

        if let minimumAlleleFrequency = request.minimumAlleleFrequency {
            arguments += ["--min-af", String(minimumAlleleFrequency)]
        }

        if let minimumDepth = request.minimumDepth {
            arguments += ["--min-depth", String(minimumDepth)]
        }

        if request.ivarPrimerTrimConfirmed {
            arguments.append("--ivar-primer-trimmed")
        }

        if request.caller == .ivar {
            arguments += ["--ivar-consensus-af", String(request.ivarConsensusAF)]
            arguments += ["--ivar-merge-af-threshold", String(request.ivarMergeAFThreshold)]
            arguments += ["--ivar-bad-quality-threshold", String(request.ivarBadQualityThreshold)]
            if !request.ivarIgnoreStrandBias {
                arguments.append("--ivar-no-ignore-strand-bias")
            }
        }

        let medakaModel = request.medakaModel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !medakaModel.isEmpty {
            arguments += ["--medaka-model", medakaModel]
        }

        if request.caller == .bcftools, let ploidy = request.ploidy {
            arguments += ["--ploidy", ploidy.commandLineValue]
        }

        if request.caller == .medaka || request.caller == .clair3, let platform = request.platform {
            arguments += ["--platform", platform.rawValue]
        }

        if !request.advancedArguments.isEmpty {
            arguments += ["--extra-args", AdvancedCommandLineOptions.join(request.advancedArguments)]
        }

        return arguments
    }

    /// The `variants call --caller gatk` argv of the Call Variants dialog's GATK row, built from the
    /// dialog's request (Phase 2.11 lane A50 M3). Each value of the request is an option of its own, and
    /// only the free text of the Extra arguments field rides in `--extra-args` (BIO objections 2 and 3 of
    /// Phase 2.10), so the command runs the dialog's call.
    static func buildGATKCLIArguments(
        request: GATKPipelineExecutionRequest,
        bundleURL: URL,
        alignmentTrackID: String,
        outputTrackName: String
    ) -> [String] {
        var arguments = [
            "variants",
            "call",
            "--bundle", bundleURL.path,
            "--alignment-track", alignmentTrackID,
            "--caller", "gatk",
            "--name", outputTrackName,
            "--format", "json",
            "--no-progress",
        ]
        let options: [(flag: String, key: String)] = [
            ("--ploidy", "ploidy"),
            ("--emit-ref-confidence", "emitReferenceConfidence"),
            ("--pcr-indel-model", "pcrIndelModel"),
            ("--stand-call-conf", "standardMinConfidenceThresholdForCalling"),
            ("--max-alternate-alleles", "maxAlternateAlleles"),
            ("--pair-hmm-threads", "nativePairHMMThreads"),
        ]
        for option in options {
            if let value = request.options[option.key] {
                arguments += [option.flag, value]
            }
        }
        let extra = request.options["extraArguments"]
            .flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? []
        // The builder appends the free text last, so only the arguments before it can hold the intervals
        // file of the request. A -L typed in Extra arguments stays in --extra-args, as on the in-process route.
        let ownArguments = Array(request.command.arguments.dropLast(extra.count))
        if let flag = ownArguments.firstIndex(of: "-L"), ownArguments.indices.contains(flag + 1) {
            arguments += ["--intervals", ownArguments[flag + 1]]
        }
        if !extra.isEmpty {
            arguments += ["--extra-args", AdvancedCommandLineOptions.join(extra)]
        }
        return arguments
    }

    /// Runs `arguments`, invoking `onEvent` for every progress/log line and
    /// returning the parsed completion fields on success.
    func run(
        arguments: [String],
        onEvent: @escaping @Sendable (CLIEvent) -> Void = { _ in }
    ) async throws -> CLIVariantCallingResult {
        do {
            // The command converts SIGTERM into a cancel (Phase 2.11 lane A50), so it gets the grace the
            // other CLI routes give, and its record is written before the transport ends the tree.
            let result = try await transport.run(
                arguments: arguments,
                terminationGracePeriod: CLIProcessLauncher.operationGrace,
                drainGracePeriod: CLIProcessLauncher.operationDrain,
                isCancelled: { [cancellationRequested] in cancellationRequested.value },
                onEvent: onEvent
            )
            return Self.parseCompletion(outputs: result.outputs, message: result.message, artifacts: result.artifacts)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as CLISubprocessTransport.RunError {
            switch error {
            case .nonZeroExit(let status, let stderr):
                throw CLIVariantCallingRunnerError.processExited(status: status, stderr: stderr)
            case .launchFailed(let message):
                throw CLIVariantCallingRunnerError.processLaunchFailed(message)
            case .cliNotFound:
                throw CLIVariantCallingRunnerError.cliBinaryNotFound
            case .missingCompletion:
                throw CLIVariantCallingRunnerError.missingCompletion
            case .failedEvent(let message, _):
                throw CLIVariantCallingRunnerError.runFailed(message: message)
            }
        }
    }

    /// A plain struct method, not actor-isolated: returns immediately, never
    /// queuing behind an in-flight `run()` call (see the type's doc comment).
    func cancel() {
        cancellationRequested.value = true
        transport.cancel()
    }

    /// Parses the `"trackID=… trackName=…"` message and the three files
    /// `VariantsCommand` reports in `CLIEvent.complete` for a successful run.
    ///
    /// A version 2 CLI types each file as an artifact, and the runner reads it
    /// by role. A version 1 CLI writes no artifacts, so each file falls back to
    /// its place in `outputs`, `[databasePath, vcfPath, tbiPath]`, which a
    /// version 2 CLI keeps too, as `docs/formats/cli-events.md` requires.
    static func parseCompletion(
        outputs: [String],
        message: String?,
        artifacts: [CLIEventArtifact]
    ) -> CLIVariantCallingResult {
        var trackID: String?
        var trackName: String?
        var notes: [String] = []
        if let message {
            let split = ViralVariantCallingPipelineResult.splitNotes(fromCompletionMessage: message)
            notes = split.notes
            for token in Self.tokenize(split.message) {
                let parts = token.split(separator: "=", maxSplits: 1)
                guard parts.count == 2 else { continue }
                let value = String(parts[1])
                switch parts[0] {
                case "trackID": trackID = value.isEmpty ? nil : value
                case "trackName": trackName = value.isEmpty ? nil : value
                default: break
                }
            }
        }
        func typed(_ role: String) -> CLIEventArtifact? {
            artifacts.first { $0.role == role }
        }
        func positional(_ index: Int) -> String? {
            outputs.indices.contains(index) ? outputs[index] : nil
        }
        return CLIVariantCallingResult(
            trackID: trackID,
            trackName: trackName,
            databasePath: typed(CLIEventArtifact.Role.variantsDatabase)?.path ?? positional(0),
            vcfPath: typed(CLIEventArtifact.Role.variants)?.path ?? positional(1),
            tbiPath: typed(CLIEventArtifact.Role.variantsIndex)?.path ?? positional(2),
            provenancePath: typed(CLIEventArtifact.Role.variants)?.provenancePath,
            notes: notes
        )
    }

    /// Splits `"trackID=a trackName=Sample 1 • LoFreq"` back into
    /// `["trackID=a", "trackName=Sample 1 • LoFreq"]`: `trackName`'s value can
    /// itself contain spaces, so this only splits at the boundary before a
    /// recognized key, not on every space.
    private static func tokenize(_ message: String) -> [String] {
        let keys = ["trackID=", "trackName="]
        var results: [String] = []
        var remaining = Substring(message)
        while let keyRange = keys.compactMap({ remaining.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound }) {
            let afterKey = remaining[keyRange.upperBound...]
            let nextKeyStart = keys.compactMap { afterKey.range(of: $0)?.lowerBound }.min()
            let valueEnd = nextKeyStart ?? afterKey.endIndex
            results.append(String(remaining[keyRange.lowerBound..<valueEnd]).trimmingCharacters(in: .whitespaces))
            remaining = remaining[valueEnd...]
        }
        return results
    }
}

/// A thread-safe boolean flag, cheaper than an actor when the only operation
/// needed is "set from any thread, read from any thread" -- exactly
/// `CLIVariantCallingRunner.cancel()`'s requirement, mirroring
/// `NativeProcessCancellationHandle`'s own locking.
private final class LockedBool: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = false

    var value: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
        set {
            lock.lock()
            storage = newValue
            lock.unlock()
        }
    }
}
