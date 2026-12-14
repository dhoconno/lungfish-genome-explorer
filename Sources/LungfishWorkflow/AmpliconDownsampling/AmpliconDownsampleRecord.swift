// AmpliconDownsampleRecord.swift - The one provenance record of a per-amplicon downsampling run
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO

/// What the record needs, gathered as the run goes.
struct AmpliconRunContext: Sendable {
    let request: AmpliconDownsampleRequest
    let route: String
    let platform: AmpliconPlatform
    let unit: FASTQAmpliconDownsampleParameters.Unit
    let startedAt: Date
    var toolSteps: [AmpliconToolStep] = []
    var notes: [String: String] = [:]
    var selectionSettings: AmpliconSelectionSettings?
    var selection: AmpliconSelection?
    var stageSeconds: [(String, Double)] = []
    var vsearchVersion: String?
    /// True when the reads' scores are one value on every base or a bundle marks them as written, so the floor was
    /// skipped.
    var qualityScoresArePlaceholders = false
    /// What the platform rule read and decided (R-PLAT-1 Q3).
    var platformDetection: AmpliconPlatformDetection?
    /// How each unit's mean quality was taken for the floor (R-BIO-3 Q4).
    var qualityFloorUnit = AmpliconQualityFloorUnit.meanPhred

    init(request: AmpliconDownsampleRequest, route: String, platform: AmpliconPlatform,
         unit: FASTQAmpliconDownsampleParameters.Unit, startedAt: Date) {
        self.request = request
        self.route = route
        self.platform = platform
        self.unit = unit
        self.startedAt = startedAt
    }
}

/// Writes the run's one record through ``ProvenanceWriter`` into the child folder, as OrientPipeline.swift:235-252 does
/// (R2-ARCH C5). It holds every flag and constant, the tool versions and the key name, the parent and member checksums,
/// the `unassigned` share and the time of each stage. Peak memory goes only in the stage-end events (R2-SWIFT C3).
enum AmpliconDownsampleRecord {

    /// Every setting and constant of the run, by name.
    static func settings(_ context: AmpliconRunContext) -> [String: ParameterValue] {
        let options = context.request.options
        let identity = options.identity ?? AmpliconDownsamplingDefaults.identity(for: context.platform)
        var values: [String: ParameterValue] = [
            "cap": .integer(options.cap),
            "unit": .string(context.unit.rawValue),
            "platform": .string(context.platform.rawValue),
            "platformRequested": .string(options.platform?.rawValue ?? "auto"),
            "platformOrigin": .string(options.platformOrigin.rawValue),
            "platformUsed": .string(context.platform.rawValue),
            "platformDetectorVersion": .string(AmpliconPlatformDetector.version),
            "seed": .string(String(options.seed)),
            "keyName": .string(AmpliconUnitKey.name),
            "route": .string(context.route),
            "floor": .string(options.qualityFloor ? "quality" : "none"),
            "minMeanQuality": context.selectionSettings?.minMeanQuality.map(ParameterValue.number) ?? .null,
            // mean-error-phred (ONT, Dorado's mean qscore) or mean-phred (Illumina), R-BIO-3 Q4.
            "qualityFloorUnit": .string(context.qualityFloorUnit.rawValue),
            "qualityScoresArePlaceholders": .boolean(context.qualityScoresArePlaceholders),
            "qualityFloorApplied": .boolean(context.selectionSettings?.minMeanQuality != nil),
            "minLengthFraction": options.minLengthFraction.map(ParameterValue.number) ?? .null,
            "maxLengthFraction": options.maxLengthFraction.map(ParameterValue.number) ?? .null,
            "threads": .integer(options.threads),
            "identity": .number(identity),
            "identityDefinition": .integer(AmpliconDownsamplingDefaults.identityDefinition),
            "queryCoverage": .number(options.queryCoverage),
            "targetCoverage": .number(AmpliconDownsamplingDefaults.targetCoverage),
            "discoverySampleUnits": .integer(options.discoverySampleUnits),
            "minCentroidSize": .integer(options.minCentroidSize),
            "rescueRounds": .integer(options.rescueRounds),
            "assignMaxAccepts": .integer(AmpliconDownsamplingDefaults.assignMaxAccepts),
            "maxRejects": .integer(AmpliconDownsamplingDefaults.maxRejects),
            // R-BIO-4 items 4 to 6, and the SEED-MIXED-BIN rule of the centroid merge.
            "partialHitTargetShare": .number(AmpliconDownsamplingDefaults.partialHitTargetShare),
            "tiedUnitPolicy": .string(AmpliconDownsamplingDefaults.tiedUnitPolicy.rawValue),
            "tiedUnitSkipsPooledSpans": .boolean(AmpliconDownsamplingDefaults.tiedUnitSkipsPooledSpans),
            "chimeraHalfShare": .number(AmpliconDownsamplingDefaults.chimeraHalfShare),
            // R-BIO-6 Q1 (b) e: the pool rescue's constants. Its per-round counts are in `notes`.
            "poolRescue": .boolean(AmpliconDownsamplingDefaults.poolRescue),
            "poolRescueEndTolerance": .integer(AmpliconDownsamplingDefaults.poolRescueEndTolerance),
            "poolRescueMaxRounds": .integer(AmpliconDownsamplingDefaults.poolRescueMaxRounds),
            "poolRescueClusterPasses": .integer(AmpliconDownsamplingDefaults.poolRescueClusterPasses),
            "poolRescueSpanPartnerPieceShare": .number(AmpliconDownsamplingDefaults.poolRescueSpanPartnerPieceShare),
            "poolRescuePieceMaxGroupRatio": .integer(AmpliconDownsamplingDefaults.poolRescuePieceMaxGroupRatio),
            "poolRescueSpanPartnerMinUnitRatio": .number(AmpliconDownsamplingDefaults.poolRescueSpanPartnerMinUnitRatio),
            "poolRescueMinCandidateLength": .integer(AmpliconDownsamplingDefaults.poolRescueMinCandidateLength),
            "rescueFoldIdentity": .number(options.foldIdentity),
            "centroidMergeIdentity": options.centroidMergeIdentity.map(ParameterValue.number) ?? .null,
            "unmergedPairMode": .string(options.unmerged.rawValue),
            "joinSpacer": .integer(AmpliconDownsamplingDefaults.joinSpacer),
            "minUnitLength": .integer(AmpliconDownsamplingDefaults.minUnitLength),
            "mergeAllowStagger": .boolean(AmpliconDownsamplingDefaults.mergeAllowStagger),
            "unassignedPolicy": .string(options.unassigned.rawValue),
            "unassignedWholeShare": .number(AmpliconDownsamplingDefaults.unassignedWholeShare),
            "primerEndTolerance": .integer(AmpliconDownsamplingDefaults.primerEndTolerance(for: context.platform)),
        ]
        if let detection = context.platformDetection {
            values["platformDetected"] = .string(detection.detectedName)
            values["platformRule"] = .string(detection.rule.rawValue)
            values["platformEvidence"] = .dictionary(detection.evidence.parameterValues)
            // A given platform that differs from a detected one: an override that only soft evidence disagreed with,
            // since hard evidence refuses it (R-PLAT-1 item 3).
            values["platformConflict"] = .boolean(
                options.platform != nil && detection.platform != nil && options.platform != detection.platform
            )
        }
        if let selection = context.selection {
            values["unassignedShare"] = .number(selection.unassignedShare)
            values["unassignedKeptWhole"] = .boolean(selection.unassignedKeptWhole)
            values["inputUnits"] = .integer(selection.kept.count)
            values["keptUnits"] = .integer(selection.keptCount)
            values["amplicons"] = .integer(selection.groups.count)
        }
        values["stageSeconds"] = .dictionary(Dictionary(context.stageSeconds.map { ($0.0, ParameterValue.number($0.1)) },
                                                        uniquingKeysWith: { first, _ in first }))
        values["toolVersions"] = .dictionary(Dictionary(
            context.toolSteps.map { ($0.toolName, ParameterValue.string(version(of: $0, context: context))) },
            uniquingKeysWith: { first, _ in first }
        ))
        values["notes"] = .dictionary(context.notes.mapValues(ParameterValue.string))
        for (key, value) in context.request.extraSettings { values[key] = .string(value) }
        return values
    }

    /// The defaults the record names beside the explicit settings.
    static func defaults() -> [String: ParameterValue] {
        [
            "cap": .integer(AmpliconDownsamplingDefaults.cap),
            "seed": .string(String(AmpliconDownsamplingDefaults.seed)),
            "threads": .integer(AmpliconDownsamplingDefaults.threads),
            "identityIllumina": .number(AmpliconDownsamplingDefaults.identityIllumina),
            "identityONT": .number(AmpliconDownsamplingDefaults.identityONT),
            "minMeanQualityIllumina": .number(AmpliconDownsamplingDefaults.minMeanQualityIllumina),
            "minMeanQualityONT": .number(AmpliconDownsamplingDefaults.minMeanQualityONT),
            "discoverySampleUnits": .integer(AmpliconDownsamplingDefaults.discoverySampleUnits),
            "unassignedPolicy": .string(AmpliconDownsamplingDefaults.unassignedPolicy.rawValue),
        ]
    }

    /// The version of one step: its own, else the runner's vsearch version for a vsearch step.
    private static func version(of step: AmpliconToolStep, context: AmpliconRunContext) -> String {
        step.toolVersion ?? (step.toolName == NativeTool.vsearch.executableName ? context.vsearchVersion : nil) ?? "unknown"
    }

    /// Writes the record into `child` and returns its URL. A failed run passes its words in `failure`.
    @discardableResult
    static func write(context: AmpliconRunContext, members: [URL], child: URL, exitStatus: Int, failure: String?) throws -> URL {
        let argv = context.request.argv.isEmpty ? ["lungfish-cli", "fastq", "amplicon-downsample"] : context.request.argv
        let command = argv.map(shellQuoted).joined(separator: " ")
        let settings = settings(context)
        var builder = ProvenanceRunBuilder(
            workflowName: "lungfish fastq amplicon-downsample",
            workflowVersion: WorkflowRun.currentAppVersion,
            toolName: context.toolSteps.first?.toolName ?? NativeTool.vsearch.executableName,
            toolVersion: context.toolSteps.first.map { version(of: $0, context: context) } ?? context.vsearchVersion ?? "unknown"
        )
        .argv(argv)
        .durableReplayArgv(argv)
        .reproducibleCommand(command)
        .options(explicit: settings, defaults: defaults(), resolved: settings)
        .runtime(ProvenanceRuntimeIdentity(executablePath: argv[0], condaEnvironment: context.toolSteps.first?.toolName ?? "vsearch"))
        for file in context.request.input.reads.files {
            builder = try builder.input(file, format: .fastq, role: .input)
        }
        for file in context.request.extraInputs {
            builder = try builder.input(file, format: nil, role: .reference)
        }
        for member in members {
            let format: FileFormat = member.lastPathComponent.contains(".fastq") || member.lastPathComponent.contains(".fq")
                ? .fastq : .text
            builder = try builder.output(member, format: format, role: .output)
        }
        for step in context.toolSteps {
            builder = builder.step(ProvenanceStep(
                toolName: step.toolName,
                toolVersion: version(of: step, context: context),
                argv: step.argv,
                durableReplayArgv: step.argv,
                reproducibleCommand: step.argv.map(shellQuoted).joined(separator: " "),
                exitStatus: Int(step.exitStatus),
                wallTimeSeconds: step.completedAt.timeIntervalSince(step.startedAt),
                stderr: step.stderr.isEmpty ? nil : step.stderr,
                startedAt: step.startedAt,
                completedAt: step.completedAt
            ))
        }
        let envelope = try builder.complete(
            exitStatus: exitStatus,
            stderr: failure,
            startedAt: context.startedAt,
            endedAt: max(Date(), context.startedAt)
        )
        return try ProvenanceWriter().write(envelope, to: child)
    }

    private static func shellQuoted(_ argument: String) -> String {
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_./=:,+@%"))
        if !argument.isEmpty, argument.unicodeScalars.allSatisfy({ safe.contains($0) }) { return argument }
        return "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
