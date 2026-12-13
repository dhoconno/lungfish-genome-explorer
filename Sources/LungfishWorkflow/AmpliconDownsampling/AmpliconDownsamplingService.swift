// AmpliconDownsamplingService.swift - Runs one per-amplicon downsampling from the reads to the child and its record
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO

/// Which binning a run uses.
public enum AmpliconBinningRoute: Sendable {
    /// The de novo stages of ``AmpliconDeNovoStages``.
    case deNovo
    /// Stages a caller gives, such as L2's primer BED stage. A route named `primer-bed` asks for twice the scratch.
    case stages(name: String, [any AmpliconBinningStage])

    var name: String {
        switch self {
        case .deNovo: return "de-novo"
        case .stages(let name, _): return name
        }
    }
}

/// Runs `fastq amplicon-downsample` (plan, The command). It refuses bad input before any tool runs, bins the units,
/// keeps up to the cap in each group, writes the child with its members, and writes the one record through
/// ``ProvenanceWriter``. The leaf writes no record of its own (R2-ARCH C5).
public struct AmpliconDownsamplingService: Sendable {
    private let toolRunner: any AmpliconToolRunning

    public init(toolRunner: any AmpliconToolRunning = NativeAmpliconToolRunner()) {
        self.toolRunner = toolRunner
    }

    public func run(
        _ request: AmpliconDownsampleRequest,
        binning: AmpliconBinningRoute = .deNovo,
        events: @escaping @Sendable (AmpliconDownsampleEvent) -> Void = { _ in }
    ) async throws -> AmpliconDownsampleResult {
        let options = request.options
        if let problem = options.usageProblem() { throw AmpliconDownsampleError.usage(problem) }
        let fm = FileManager.default
        let output = request.output
        guard !fm.fileExists(atPath: output.path) else {
            throw AmpliconDownsampleError.usage("\(output.lastPathComponent) already exists. Choose another output name.")
        }
        let files = request.input.reads.files
        if let missing = files.first(where: { !fm.fileExists(atPath: $0.path) }) {
            throw AmpliconDownsampleError.usage("\(missing.path) does not exist.")
        }
        if let problem = Self.assignmentsOutProblem(options.assignmentsOut, child: output) {
            throw AmpliconDownsampleError.usage(problem)
        }
        if let platform = options.platform { try Self.refuseUnvalidatedDeNovo(binning, platform: platform) }
        // The platform rule reads only the first records (R-PLAT-1).
        let detection: AmpliconPlatformDetection
        do {
            detection = try AmpliconPlatformDetector.detect(request.input.reads)
        } catch let refusal as AmpliconInputRefusal {
            throw AmpliconDownsampleError.refused(refusal)
        }
        let folder = output.deletingLastPathComponent()
        do {
            try StagingScratchNeed.require(route: .ampliconDownsample(primerBED: binning.name == "primer-bed"),
                                           inputFiles: files, folder: folder)
        } catch let refusal as StagingScratchNeed.Refusal {
            throw AmpliconDownsampleError.failed(refusal.localizedDescription)
        }
        let clock = ProvenanceRunClock()
        let scratch = folder.appendingPathComponent(".amplicon-downsample-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: scratch) }

        var timings = AmpliconStageTimings()
        events(.progress(fraction: 0.02, message: "Reading the reads..."))
        // The floor's unit follows the platform (R-BIO-3 Q4). The platform is settled below, after the unit pass, from
        // the same given value and detection, and a run it refuses never uses the unit read here.
        let qualityUnit = AmpliconQualityFloorUnit.of(
            (try? Self.resolvePlatform(options.platform, detection: detection)) ?? .illumina
        )
        let scan: AmpliconUnitScan
        do {
            scan = try timings.measure("read units", unitsIn: 0, events: events) {
                let scan = try AmpliconUnitReader(reads: request.input.reads)
                    .scan(copiesTo: scratch, qualityUnit: qualityUnit)
                return (scan, scan.table.count)
            }
        } catch let refusal as AmpliconInputRefusal {
            throw AmpliconDownsampleError.refused(refusal)
        }
        let table = scan.table
        // The platform is settled after the unit pass, so a bad record is named first. An unknown platform, a given one
        // that hard evidence contradicts and ONT de novo are still refused before any tool runs and before the child
        // folder exists.
        let platform = try Self.resolvePlatform(options.platform, detection: detection)
        try Self.refuseUnvalidatedDeNovo(binning, platform: platform)
        let unit: FASTQAmpliconDownsampleParameters.Unit = table.layout.isPaired ? .pair : .read
        var context = AmpliconRunContext(request: request, route: binning.name, platform: platform, unit: unit,
                                         startedAt: clock.startedAt)
        context.platformDetection = detection
        context.qualityFloorUnit = table.qualityUnit
        // One score on every base (SRA Lite), or a bundle whose scores LGE wrote, measures nothing, so the floor is
        // skipped for Illumina and ONT alike, and the record and one info line say so.
        context.qualityScoresArePlaceholders = scan.qualityScoresAreConstant
            || FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: request.input.parentBundle ?? files[0])
        let applyFloor = options.qualityFloor && !context.qualityScoresArePlaceholders
        if options.qualityFloor, context.qualityScoresArePlaceholders {
            events(.info(AmpliconDownsampleMessages.placeholderQualityInfo))
        }

        try Task.checkCancellation()
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        do {
            var state = AmpliconBinningState(
                table: table, seed: options.seed, platform: platform, relabelledReads: scan.relabelledReads,
                clusteringCopy: table.layout.isPaired ? nil : scan.relabelledReads.first
            )
            if table.count == 0 {
                events(.info("The input holds no reads, so the child is empty."))
            } else {
                let stages: [any AmpliconBinningStage]
                switch binning {
                case .deNovo: stages = AmpliconDeNovoStages.make(options: options, platform: platform)
                case .stages(_, let given): stages = given
                }
                let stageContext = AmpliconStageContext(scratch: scratch, threads: options.threads, toolRunner: toolRunner)
                for (offset, stage) in stages.enumerated() where stage.isEnabled {
                    try Task.checkCancellation()
                    events(.progress(fraction: 0.05 + 0.75 * Double(offset) / Double(max(1, stages.count)),
                                     message: "\(stage.name.prefix(1).uppercased() + stage.name.dropFirst())..."))
                    let before = state.assignedCount
                    let started = Date()
                    try await stage.run(&state, context: stageContext)
                    timings.end(stage.name, unitsIn: before, unitsOut: state.assignedCount, started: started, events: events)
                }
                for line in state.messages { events(.info(line)) }
            }
            context.toolSteps = state.toolSteps
            context.notes = state.notes
            let groups = AmpliconGroupCompaction(state: state)
            let settings = AmpliconSelectionSettings(
                cap: options.cap, seed: options.seed,
                minMeanQuality: applyFloor ? (options.minMeanQuality ?? AmpliconDownsamplingDefaults.minMeanQuality(for: platform)) : nil,
                minLengthFraction: options.minLengthFraction, maxLengthFraction: options.maxLengthFraction,
                unassigned: options.unassigned, unassignedWholeShare: AmpliconDownsamplingDefaults.unassignedWholeShare
            )
            context.selectionSettings = settings
            events(.progress(fraction: 0.85, message: "Selecting reads..."))
            let selection = timings.measureValue("select", unitsIn: table.count, events: events) {
                let selection = AmpliconSelector.select(table: table, groupOfUnit: groups.groupOfUnit,
                                                        groupCount: groups.names.count, settings: settings)
                return (selection, selection.keptCount)
            }
            context.selection = selection
            let rows = groups.rows(selection, policy: options.unassigned)

            events(.progress(fraction: 0.9, message: "Writing the child..."))
            let written = try timings.measure("write", unitsIn: selection.keptCount, events: events) {
                let written = try AmpliconChildWriter.writeReads(
                    reads: request.input.reads, layout: table.layout, kept: selection.kept, gzip: table.inputIsGzip,
                    child: output, assignments: options.assignmentsOut, groupLabel: { groups.label(ofUnit: $0) }
                )
                return (written, written.keptIDs.count)
            }
            let tableURL = output.appendingPathComponent("amplicons.tsv")
            let keptURL = output.appendingPathComponent("kept-ids.txt")
            try AmpliconChildWriter.writeAmpliconsTable(rows, unit: unit, to: tableURL)
            try AmpliconChildWriter.writeKeptIDs(written.keptIDs, to: keptURL)
            let members = written.members + [tableURL, keptURL]

            let amplicons = groups.names.count
            let underCap = selection.groups.filter { $0.unitsIn < options.cap }.count
            let parameters = FASTQAmpliconDownsampleParameters(
                cap: options.cap, unit: unit, platform: platform.rawValue, route: binning.name,
                floor: options.qualityFloor ? "quality" : "none", minMeanQuality: settings.minMeanQuality,
                keyName: AmpliconUnitKey.name, inputUnits: table.count, keptUnits: selection.keptCount,
                amplicons: amplicons, ampliconsUnderCap: underCap
            )
            context.stageSeconds = timings.seconds
            let vsearchVersion = await toolRunner.version(of: .vsearch)
            context.vsearchVersion = vsearchVersion
            let record = try AmpliconDownsampleRecord.write(context: context, members: members, child: output,
                                                            exitStatus: 0, failure: nil)
            if let parent = request.input.parentBundle {
                // The tool that placed the units (review L2, B1): on the primer BED route the aligner's step, which the
                // BED stage appends last (after any comparison steps), else vsearch.
                let aligner = binning.name == "primer-bed" ? context.toolSteps.last : nil
                let binner: (name: String, version: String?) = aligner.map { ($0.toolName, $0.toolVersion) }
                    ?? (NativeTool.vsearch.executableName, vsearchVersion)
                let operation = FASTQDerivativeOperation.ampliconDownsample(
                    parameters, seed: options.seed, toolUsed: binner.name, toolVersion: binner.version,
                    toolCommand: request.argv.isEmpty ? nil : request.argv.joined(separator: " ")
                )
                try AmpliconChildWriter.writeManifest(child: output, parent: parent, reads: request.input.reads,
                                                      layout: table.layout, members: written.members,
                                                      operation: operation, written: written)
            }
            for member in members { events(.output(member)) }
            let warning = amplicons == 0 && table.count > 0 ? AmpliconDownsampleMessages.noGroupsWarning : nil
            if let warning { events(.warning(warning)) }
            // True only when `unassigned` was capped: under its own policy and with more units than the cap.
            let unassignedUnits = groups.groupOfUnit.reduce(0) { $0 + ($1 < 0 ? 1 : 0) }
            if options.unassigned == .cap, unassignedUnits > options.cap,
               selection.unassignedShare > AmpliconDownsamplingDefaults.unassignedWholeShare {
                events(.info("Unassigned reads are \(String(format: "%.1f", selection.unassignedShare * 100))% of the input, "
                             + "so they were capped as one amplicon."))
            }
            return AmpliconDownsampleResult(
                output: output, unit: unit, platform: platform, inputUnits: table.count, keptUnits: selection.keptCount,
                amplicons: amplicons, ampliconsUnderCap: underCap, unassignedShare: selection.unassignedShare,
                members: members, recordURL: record, warning: warning,
                completionMessage: AmpliconDownsampleMessages.completion(
                    kept: selection.keptCount, total: table.count, amplicons: amplicons, underCap: underCap,
                    cap: options.cap, unit: unit
                )
            )
        } catch is CancellationError {
            try? fm.removeItem(at: output)
            throw CancellationError()
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            Self.clearFolder(output)
            context.stageSeconds = timings.seconds
            _ = try? AmpliconDownsampleRecord.write(context: context, members: [], child: output, exitStatus: 1,
                                                    failure: message)
            throw AmpliconDownsampleError.failed(message)
        }
    }

    /// The platform the run uses (R-PLAT-1 items 2 and 3): a given one unless hard evidence contradicts it, else the
    /// detected one. An unknown platform with none given is refused (exit 65) on every route and asks for one.
    static func resolvePlatform(_ given: AmpliconPlatform?, detection: AmpliconPlatformDetection) throws -> AmpliconPlatform {
        if let given {
            if let words = detection.contradiction(of: given) {
                throw AmpliconDownsampleError.refused(AmpliconInputRefusal(words, recordNumber: 0))
            }
            return given
        }
        guard let detected = detection.platform else {
            throw AmpliconDownsampleError.refused(AmpliconInputRefusal(detection.unknownRefusal, recordNumber: 0))
        }
        return detected
    }

    /// Refuses the de novo route (exit 65) for an accuracy mode whose de novo bins are not validated, which is ONT
    /// today (R-BIO-2 item 1). A primer BED route, the comparison of `--compare-de-novo` included, goes on.
    static func refuseUnvalidatedDeNovo(_ binning: AmpliconBinningRoute, platform: AmpliconPlatform) throws {
        guard case .deNovo = binning,
              AmpliconDownsamplingDefaults.deNovoValidation(for: .of(platform)) == .notValidated else { return }
        throw AmpliconDownsampleError.refused(
            AmpliconInputRefusal(AmpliconDownsampleMessages.ontDeNovoNotValidated, recordNumber: 0)
        )
    }

    /// The usage error of an `--assignments-out` path, nil when it is a new file in a folder that exists outside the
    /// child. The table is written after the whole run, so a bad path is refused before a read is read, and an existing
    /// file is never replaced, which keeps a mistyped input path whole (review L2, SF2).
    static func assignmentsOutProblem(_ assignments: URL?, child: URL) -> String? {
        guard let file = assignments?.standardizedFileURL else { return nil }
        let fm = FileManager.default
        if file.path.hasPrefix(child.standardizedFileURL.path + "/") {
            return "--assignments-out goes outside the child folder."
        }
        if fm.fileExists(atPath: file.path) {
            return "\(file.lastPathComponent) already exists. Give --assignments-out a new file name."
        }
        let folder = file.deletingLastPathComponent()
        var isFolder: ObjCBool = false
        if !fm.fileExists(atPath: folder.path, isDirectory: &isFolder) || !isFolder.boolValue {
            return "The folder \(folder.path) for --assignments-out does not exist."
        }
        return nil
    }

    private static func clearFolder(_ folder: URL) {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] {
            try? fm.removeItem(at: folder.appendingPathComponent(name))
        }
    }
}

/// Stage times for the record and stage-end events for the caller.
struct AmpliconStageTimings {
    private(set) var seconds: [(String, Double)] = []

    mutating func end(_ name: String, unitsIn: Int, unitsOut: Int, started: Date,
                      events: (AmpliconDownsampleEvent) -> Void) {
        let elapsed = Date().timeIntervalSince(started)
        seconds.append((name, elapsed))
        let end = AmpliconStageEnd(name: name, unitsIn: unitsIn, unitsOut: unitsOut,
                                   peakRSSBytes: AmpliconResourceUsage.peakRSSBytes(), seconds: elapsed)
        events(.stageEnded(end))
        events(.info(end.logLine))
    }

    mutating func measure<T>(_ name: String, unitsIn: Int, events: (AmpliconDownsampleEvent) -> Void,
                             _ body: () throws -> (T, Int)) throws -> T {
        let started = Date()
        let (value, out) = try body()
        end(name, unitsIn: unitsIn, unitsOut: out, started: started, events: events)
        return value
    }

    mutating func measureValue<T>(_ name: String, unitsIn: Int, events: (AmpliconDownsampleEvent) -> Void,
                                  _ body: () -> (T, Int)) -> T {
        let started = Date()
        let (value, out) = body()
        end(name, unitsIn: unitsIn, unitsOut: out, started: started, events: events)
        return value
    }
}

/// The final groups: folds followed, empty groups gone, and the rest numbered by size (largest first, then name).
struct AmpliconGroupCompaction: Sendable {
    let groupOfUnit: [Int32]
    let names: [String]

    init(state: AmpliconBinningState) {
        let resolved = state.groupOfUnit.map { $0 < 0 ? $0 : AmpliconFoldStage.resolve($0, in: state.foldedInto) }
        var sizes = [Int](repeating: 0, count: state.groupNames.count)
        for group in resolved where group >= 0 { sizes[Int(group)] += 1 }
        let order = sizes.indices.filter { sizes[$0] > 0 }
            .sorted { (sizes[$0], state.groupNames[$1]) > (sizes[$1], state.groupNames[$0]) }
        var remap = [Int32](repeating: -1, count: sizes.count)
        for (new, old) in order.enumerated() { remap[old] = Int32(new) }
        groupOfUnit = resolved.map { $0 < 0 ? -1 : remap[Int($0)] }
        names = order.map { state.groupNames[$0] }
    }

    func label(ofUnit unit: Int) -> String {
        let group = groupOfUnit[unit]
        return group < 0 ? "unassigned" : names[Int(group)]
    }

    func rows(_ selection: AmpliconSelection, policy: AmpliconUnassignedPolicy) -> [AmpliconGroupRow] {
        var rows = selection.groups.enumerated().map { offset, counts in
            AmpliconGroupRow(group: String(offset + 1), name: names[offset], counts: counts,
                             result: counts.isCapped ? "Capped" : "All kept")
        }
        if selection.unassigned.unitsIn > 0 {
            let counts = selection.unassigned
            let result = policy == .drop ? "Left out" : (counts.isCapped ? "Capped" : "All kept")
            rows.append(AmpliconGroupRow(group: "unassigned", name: "unassigned", counts: counts, result: result))
        }
        return rows
    }
}
