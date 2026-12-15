// AmpliconDownsamplingService.swift - Runs one per-amplicon downsampling from the reads to the child and its record
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO

/// The binning of a run: a name the record keeps as `route` and the stages that place the units. The product has one
/// route, ``primerBED(_:)``. A test passes its own stages.
public struct AmpliconBinningRoute: Sendable {
    public let name: String
    public let stages: [any AmpliconBinningStage]

    /// Stages a caller gives, under a route name.
    public static func stages(name: String, _ stages: [any AmpliconBinningStage]) -> AmpliconBinningRoute {
        AmpliconBinningRoute(name: name, stages: stages)
    }

    /// The primer BED route, the one the product runs.
    public static func primerBED(_ stage: AmpliconPrimerBEDStage) -> AmpliconBinningRoute {
        AmpliconBinningRoute(name: routeName, stages: [stage])
    }

    /// The name the record and the child's manifest give the primer BED route.
    public static let routeName = "primer-bed"
}

/// Runs `fastq amplicon-downsample` (plan, The command). It refuses bad input before any tool runs, places the units
/// on the primer scheme's amplicons, keeps up to the cap in each group, writes the child with its members, and writes
/// the one record through ``ProvenanceWriter``. The leaf writes no record of its own (R2-ARCH C5).
public struct AmpliconDownsamplingService: Sendable {
    public init() {}

    public func run(
        _ request: AmpliconDownsampleRequest,
        binning: AmpliconBinningRoute,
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
        // The platform rule reads only the first records (R-PLAT-1).
        let detection: AmpliconPlatformDetection
        do {
            detection = try AmpliconPlatformDetector.detect(request.input.reads)
        } catch let refusal as AmpliconInputRefusal {
            throw AmpliconDownsampleError.refused(refusal)
        }
        let folder = output.deletingLastPathComponent()
        // The space stale scratch holds counts toward the free-space check, so the sweep comes first.
        AmpliconScratch.sweepStale(in: folder)
        do {
            try StagingScratchNeed.require(route: .ampliconDownsample, inputFiles: files, folder: folder)
        } catch let refusal as StagingScratchNeed.Refusal {
            throw AmpliconDownsampleError.failed(refusal.localizedDescription)
        }
        let clock = ProvenanceRunClock()
        let claimed = try AmpliconScratch.claim(in: folder)
        defer { claimed.release() }
        let scratch = claimed.url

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
        // The platform is settled after the unit pass, so a bad record is named first. An unknown platform and a given
        // one that hard evidence contradicts are still refused before any tool runs and before the child folder exists.
        let platform = try Self.resolvePlatform(options.platform, detection: detection)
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
                table: table, seed: options.seed, platform: platform, relabelledReads: scan.relabelledReads
            )
            if table.count == 0 {
                events(.info("The input holds no reads, so the child is empty."))
            } else {
                let stages = binning.stages
                let stageContext = AmpliconStageContext(scratch: scratch, threads: options.threads)
                for (offset, stage) in stages.enumerated() where stage.isEnabled {
                    try Task.checkCancellation()
                    events(.progress(fraction: 0.05 + 0.75 * Double(offset) / Double(max(1, stages.count)),
                                     message: "\(stage.name.prefix(1).uppercased() + stage.name.dropFirst())..."))
                    let before = state.assignedCount
                    let started = Date()
                    try await stage.run(&state, context: stageContext)
                    timings.end(stage.name, unitsIn: before, unitsOut: state.assignedCount, started: started, events: events)
                }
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
            let record = try AmpliconDownsampleRecord.write(context: context, members: members, child: output,
                                                            exitStatus: 0, failure: nil)
            if let parent = request.input.parentBundle {
                // The tool that placed the units (review L2, B1): the aligner's step, which the BED stage appends last,
                // and minimap2 with no version when no stage ran a tool (an empty input).
                let binner: (name: String, version: String?) = context.toolSteps.last.map { ($0.toolName, $0.toolVersion) }
                    ?? (AmpliconDownsampleRecord.binnerName, nil)
                let operation = FASTQDerivativeOperation.ampliconDownsample(
                    parameters, seed: options.seed, toolUsed: binner.name, toolVersion: binner.version,
                    toolCommand: request.argv.isEmpty ? nil : request.argv.joined(separator: " ")
                )
                try AmpliconChildWriter.writeManifest(child: output, parent: parent, layout: table.layout,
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

/// A run's hidden scratch folder, `.amplicon-downsample-<UUID>` beside the child, and the lock its run holds in it.
///
/// The run creates and locks `.amplicon-downsample.lock` in one `open` (`O_EXLOCK`) and holds it until its folder is
/// gone. The kernel drops the lock when the run's process ends, however it ends. At the start of a run, a folder of
/// that prefix in the output's folder is removed only when its lock can be taken, so its run has ended. A folder with
/// no lock file, a link, a file, any other name, and every folder on a volume that refuses the lock stay.
struct AmpliconScratch {
    static let prefix = ".amplicon-downsample-"
    static let lockName = ".amplicon-downsample.lock"

    let url: URL
    private let lock: Int32

    /// Creates the run's scratch folder in `folder` and takes its lock. A volume that refuses the lock for any reason
    /// runs unlocked, and its scratch is then never swept. A lock another process took first makes the run take a new
    /// folder.
    static func claim(in folder: URL) throws -> AmpliconScratch {
        let fm = FileManager.default
        for _ in 0..<3 {
            let url = folder.appendingPathComponent(prefix + UUID().uuidString, isDirectory: true)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            let lockURL = url.appendingPathComponent(lockName)
            let lock = open(lockURL.path, O_CREAT | O_EXCL | O_RDWR | O_EXLOCK | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC, 0o644)
            if lock >= 0 { return AmpliconScratch(url: url, lock: lock) }
            if errno == EWOULDBLOCK {
                // A sweeper took the lock of the folder this run had just made, and removes it. Make another.
                try? fm.removeItem(at: url)
                continue
            }
            // Any other refusal means this volume does not lock (ENOTSUP, EOPNOTSUPP, ENOLCK, EINVAL, ...). Run without
            // a lock, and remove a lock file the refused open may have created, so no later sweep takes a lock this run
            // never held.
            try? fm.removeItem(at: lockURL)
            return AmpliconScratch(url: url, lock: -1)
        }
        throw AmpliconDownsampleError.failed(
            "Could not make a scratch folder in \(folder.lastPathComponent). Check that the folder is writable, then run it again.")
    }

    /// Removes the scratch folder, then lets go of its lock.
    func release() {
        try? FileManager.default.removeItem(at: url)
        if lock >= 0 { close(lock) }
    }

    /// Removes each `.amplicon-downsample-*` folder in `folder` whose lock no run holds. Only a real folder holding a
    /// lock file this tool made is removed. A link is never followed.
    static func sweepStale(in folder: URL) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { return }
        for name in names where name.hasPrefix(prefix) {
            let candidate = folder.appendingPathComponent(name, isDirectory: true)
            var info = stat()
            guard lstat(candidate.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { continue }
            let held = open(candidate.appendingPathComponent(lockName).path,
                            O_RDONLY | O_EXLOCK | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
            guard held >= 0 else { continue }
            try? fm.removeItem(at: candidate)
            close(held)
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

/// The final groups: empty groups gone, and the rest numbered by size (largest first, then name).
struct AmpliconGroupCompaction: Sendable {
    let groupOfUnit: [Int32]
    let names: [String]

    init(state: AmpliconBinningState) {
        let resolved = state.groupOfUnit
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
