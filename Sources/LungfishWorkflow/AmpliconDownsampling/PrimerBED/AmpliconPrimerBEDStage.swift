// AmpliconPrimerBEDStage.swift - The primer BED binning stage: minimap2 SAM streamed into the fragment-end rule
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import Synchronization

/// One aligner run, for the record.
public struct AmpliconAlignerStep: Sendable, Equatable {
    public let argv: [String]
    public let exitStatus: Int32
    public let stderr: String
    public let version: String?

    public init(argv: [String], exitStatus: Int32, stderr: String, version: String?) {
        self.argv = argv
        self.exitStatus = exitStatus
        self.stderr = stderr
        self.version = version
    }
}

/// Aligns the relabelled reads and streams the SAM into an assigner, so no SAM file is written (plan Votes needed,
/// decided as ToolProcess `stdout: .stream`). The production aligner is ``CondaMinimap2SAMAligner``, and a test
/// passes a stand-in that feeds SAM text.
public protocol AmpliconSAMAligning: Sendable {
    func align(reference: URL, reads: [URL], preset: String, threads: Int, workingDirectory: URL,
               into assigner: AmpliconSAMAssigner) async throws -> (assigner: AmpliconSAMAssigner, step: AmpliconAlignerStep)
}

/// minimap2 from its managed environment, run as `minimap2 -ax <preset> --secondary=no -t N ref reads...` through
/// ``ToolProcess`` with a streamed stdout.
public struct CondaMinimap2SAMAligner: AmpliconSAMAligning {
    private let condaManager: CondaManager

    public init(condaManager: CondaManager = .shared) {
        self.condaManager = condaManager
    }

    public func align(reference: URL, reads: [URL], preset: String, threads: Int, workingDirectory: URL,
                      into assigner: AmpliconSAMAssigner) async throws -> (assigner: AmpliconSAMAssigner, step: AmpliconAlignerStep) {
        guard let environment = await condaManager.environmentContaining(tool: "minimap2") else {
            throw AmpliconDownsampleError.failed("minimap2 is not installed. Install it from the Plugin Manager, then run again.")
        }
        let executable = try await condaManager.toolPath(name: "minimap2", environment: environment)
        let arguments = ["-ax", preset, "--secondary=no", "-t", String(threads), reference.path] + reads.map(\.path)
        let version = Self.version(executable)
        let spec = ToolProcessSpec(
            executableURL: executable, arguments: arguments, environment: ToolProcessSpec.inheritedEnvironment(),
            workingDirectory: workingDirectory, stdout: .stream, label: "minimap2"
        )
        let run = try ToolProcess.start(spec)
        let finished: AmpliconSAMAssigner
        let ended: ToolProcessResult?
        do {
            (finished, ended) = try await withTaskCancellationHandler {
                // A waiting drain does not watch the task, so the cancel handler stops the run, which ends the stream.
                var state = await run.stdout.drain(assigner) { state, chunk in
                    state.consume(chunk)
                    return state.problem == nil
                }
                if state.problem != nil {
                    run.cancel()
                    _ = try? await run.result()
                    return (state, nil)
                }
                state.finish()
                return (state, try await run.result())
            } onCancel: {
                run.cancel()
            }
        } catch ToolProcessError.cancelled, ToolProcessError.timedOut {
            if Task.isCancelled { throw CancellationError() }
            throw AmpliconDownsampleError.failed("minimap2 stopped before it finished.")
        }
        try Task.checkCancellation()
        guard let result = ended else {
            return (finished, AmpliconAlignerStep(argv: ["minimap2"] + arguments, exitStatus: -1, stderr: "", version: version))
        }
        let exit: Int32
        if case .exited(let code) = result.termination { exit = code } else { exit = -1 }
        let step = AmpliconAlignerStep(argv: ["minimap2"] + arguments, exitStatus: exit, stderr: result.stderrText,
                                       version: version)
        if !result.isSuccess {
            let tail = result.stderrText.split(separator: "\n").suffix(3).joined(separator: " ")
            throw AmpliconDownsampleError.failed("minimap2 exited with status \(exit). \(tail)")
        }
        return (finished, step)
    }

    private static func version(_ executable: URL) -> String? {
        let spec = ToolProcessSpec(executableURL: executable, arguments: ["--version"],
                                   environment: ToolProcessSpec.inheritedEnvironment(), label: "minimap2 --version")
        guard let result = try? ToolProcess.runBlocking(spec), result.isSuccess else { return nil }
        let text = result.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

/// What the primer BED stage found, for the leaf's info lines after the run.
public final class AmpliconPrimerBEDReport: Sendable {
    public struct Contents: Sendable, Equatable {
        /// Scheme amplicons no unit landed in, in scheme order.
        public var emptyAmplicons: [String] = []
        /// Units per fragment class.
        public var classCounts: [AmpliconFragmentClass: Int] = [:]
        public var comparison: AmpliconRouteComparison?
    }

    private let storage = Mutex(Contents())

    public init() {}

    public var contents: Contents { storage.withLock { $0 } }

    func update(_ body: (inout Contents) -> Void) {
        storage.withLock { body(&$0) }
    }
}

/// The one stage of the primer BED route, in place of discover through centroid merge (plan Primer BED mode). Each
/// unit joins the amplicon the fragment-end rule names, and span and unmapped units go to `unassigned`, where they are
/// capped as one group like any other unassigned unit (R-BIO-1 item 1). With `compareDeNovo` it first runs the de
/// novo stages on a copy of the state and writes `bed-vs-denovo.tsv` to `comparisonOutput`. The kept set follows the
/// BED.
public struct AmpliconPrimerBEDStage: AmpliconBinningStage {
    public let name = "primer-bed"
    public var isEnabled: Bool { true }
    public let scheme: AmpliconPrimerScheme
    public let reference: URL
    /// The end tolerance asked for, nil for the platform's (``AmpliconDownsamplingDefaults/primerEndTolerance(for:)``).
    public let tolerance: Int?
    public let options: AmpliconDownsampleOptions
    public let comparisonOutput: URL?
    public let aligner: any AmpliconSAMAligning
    public let report: AmpliconPrimerBEDReport

    public init(scheme: AmpliconPrimerScheme, reference: URL, options: AmpliconDownsampleOptions,
                tolerance: Int? = nil, comparisonOutput: URL? = nil,
                aligner: any AmpliconSAMAligning = CondaMinimap2SAMAligner(), report: AmpliconPrimerBEDReport = AmpliconPrimerBEDReport()) {
        self.scheme = scheme
        self.reference = reference
        self.options = options
        self.tolerance = tolerance
        self.comparisonOutput = comparisonOutput
        self.aligner = aligner
        self.report = report
    }

    /// minimap2's preset: `map-ont` for ONT reads, `sr` for Illumina pairs and single reads.
    public static func preset(for platform: AmpliconPlatform) -> String { platform == .ont ? "map-ont" : "sr" }

    public func run(_ state: inout AmpliconBinningState, context: AmpliconStageContext) async throws {
        var deNovo: AmpliconBinningState?
        if comparisonOutput != nil {
            var copy = state
            for stage in AmpliconDeNovoStages.make(options: options, platform: state.platform) where stage.isEnabled {
                try Task.checkCancellation()
                try await stage.run(&copy, context: context)
            }
            state.toolSteps = copy.toolSteps
            deNovo = copy
        }
        try Task.checkCancellation()
        let preset = Self.preset(for: state.platform)
        let tolerance = self.tolerance ?? AmpliconDownsamplingDefaults.primerEndTolerance(for: state.platform)
        let assigner = AmpliconSAMAssigner(scheme: scheme, unitCount: state.table.count, tolerance: tolerance)
        let started = Date()
        let (done, step) = try await aligner.align(reference: reference, reads: state.relabelledReads, preset: preset,
                                                   threads: context.threads, workingDirectory: context.scratch, into: assigner)
        state.toolSteps.append(AmpliconToolStep(toolName: "minimap2", toolVersion: step.version, argv: step.argv,
                                                exitStatus: step.exitStatus, stderr: step.stderr, startedAt: started,
                                                completedAt: Date()))
        if let problem = done.problem { throw AmpliconDownsampleError.failed(problem) }

        let base = Int32(state.groupNames.count)
        for amplicon in scheme.amplicons { _ = state.addGroup(named: amplicon.name) }
        var sizes = [Int](repeating: 0, count: scheme.amplicons.count)
        for unit in 0..<state.table.count {
            let amplicon = done.amplicons[unit]
            guard amplicon >= 0 else { continue }
            state.groupOfUnit[unit] = base + amplicon
            sizes[Int(amplicon)] += 1
        }
        let empty = scheme.amplicons.indices.filter { sizes[$0] == 0 }.map { scheme.amplicons[$0].name }
        state.notes["primerBED.tolerance"] = String(tolerance)
        state.notes["primerBED.amplicons"] = String(scheme.amplicons.count)
        for fragmentClass in AmpliconFragmentClass.allCases {
            state.notes["primerBED.\(fragmentClass.rawValue)Units"] = String(done.classCounts[fragmentClass] ?? 0)
        }
        if !empty.isEmpty { state.notes["primerBED.emptyAmplicons"] = empty.joined(separator: ",") }

        var comparison: AmpliconRouteComparison?
        if let deNovo, let output = comparisonOutput {
            let made = AmpliconRouteComparison(bed: state, bedAmplicons: done.amplicons, deNovo: deNovo, scheme: scheme,
                                               options: options)
            try made.tsv().write(to: output, atomically: true, encoding: .utf8)
            for (key, value) in made.notes { state.notes["compareDeNovo.\(key)"] = value }
            comparison = made
        }
        report.update {
            $0.emptyAmplicons = empty
            $0.classCounts = done.classCounts
            $0.comparison = comparison
        }
    }
}
