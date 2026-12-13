import ArgumentParser
import Foundation
import LungfishCore
import LungfishWorkflow

struct BAMCoverageRegions: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "coverage-regions",
        abstract: "Save uncapped per-base coverage intervals and cumulative breadth.",
        discussion: CoverageRegionWorkflow.rules
    )

    @Option(help: "Reference bundle with registered indexed BAM or CRAM.") var bundle: String?
    @Option(help: "Mapping analysis directory containing the viewer bundle.") var mappingResult: String?
    @Option(help: "Source alignment track identifier.") var alignmentTrack: String
    @Option(help: "New output directory. Existing evidence is never replaced.") var output: String?
    @Flag(help: "Save independent annotation tracks in the source bundle instead of an external directory.") var register = false
    @Option(help: "Name for the saved coverage tracks.") var name = "Coverage"
    @Option(help: "One reference name. Defaults to all references.") var reference: String?
    @Option(help: "First base, 1-based and inclusive.") var start: Int?
    @Option(help: "Last base, 1-based and inclusive.") var end: Int?
    @Option(help: "Depth strictly below this value.") var low: Int?
    @Option(help: "Depth strictly above this value.") var high: Int?
    @Flag(help: "Split zero out of low before filtering by length.") var separateZero = false
    @Option(help: "Minimum consecutive low bases.") var lowLength = 1
    @Option(help: "Minimum consecutive high bases.") var highLength = 1
    @Option(help: "Minimum consecutive uncovered bases.") var zeroLength = 1
    @Option(help: "Expected alignment SHA-256 from a preview.") var sourceDigest: String?
    @OptionGroup var globalOptions: GlobalOptions

    func criteria() throws -> CoverageCriteria {
        try CoverageCriteria(low: low, high: high, separateZero: separateZero,
                             lowLength: lowLength, highLength: highLength, zeroLength: zeroLength)
    }

    func settings() throws -> SavedCoverageReport.Settings {
        try .init(criteria: criteria(), reference: reference, start: start, end: end)
    }

    func checkSource(_ digest: String) throws {
        guard sourceDigest == nil || sourceDigest == digest else {
            throw ValidationError("The alignment changed after preview. Preview again before saving.")
        }
    }

    func validate() throws {
        if let sourceDigest, sourceDigest.wholeMatch(of: /[0-9a-f]{64}/) == nil {
            throw ValidationError("Supply a lowercase SHA-256 digest.")
        }
        guard (bundle == nil) != (mappingResult == nil), !(bundle ?? mappingResult ?? "").isEmpty,
              !alignmentTrack.isEmpty, register == (output == nil), output != "", !name.isEmpty else {
            throw ValidationError("Choose one bundle or mapping result, a track and either --register or a new output directory.")
        }
        guard (start == nil) == (end == nil), start == nil || reference != nil else {
            throw ValidationError("A selected span needs --reference, --start and --end.")
        }
        _ = try settings()
    }

    func run() async throws {
        let json = globalOptions.outputFormat == .json
        let events = CLIEventEmitter(enabled: json) { printEventLine($0) }
        events.emitStart("Measuring coverage")
        let pending = PendingTaskCancel<Result<[String], Error>>()
        let termination = SIGTERMCancellation(cancelling: pending, secondSignalEndsProcess: true)
        let task = Task<Result<[String], Error>, Never> {
            do { return .success(try await publish(events: events)) }
            catch { return .failure(error) }
        }
        pending.attach(task)
        let outcome = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        termination.end()
        switch outcome {
        case .success(let paths):
            events.emitComplete(outputs: paths, message: "Saved coverage regions")
            if !json && !globalOptions.quiet { print(paths.joined(separator: "\n")) }
        case .failure(let error):
            let message = error is CancellationError ? "Coverage scan cancelled." :
                ((error as? ValidationError)?.message ?? error.localizedDescription)
            events.emitFailed(message)
            printHumanLine(message, eventsOn: true)
            throw error is CancellationError ? CLIExitCode.cancelled.exitCode : CLIExitCode.workflowError.exitCode
        }
    }

    private func publish(events: CLIEventEmitter) async throws -> [String] {
        let clock = ProvenanceRunClock()
        let source = URL(fileURLWithPath: bundle ?? mappingResult ?? "", isDirectory: true).standardizedFileURL
        let target: AlignmentFilterTarget = bundle == nil ? .mappingResult(source) : .bundle(source)
        let root = try AlignmentFilterTargetResolver.resolve(target).bundleURL
        let generation = UUID()
        let destination: URL
        let original: BundleManifest?
        if let output {
            destination = URL(fileURLWithPath: output, isDirectory: true).standardizedFileURL
            original = nil
        } else {
            destination = try BundleManifest.validatedBundleMemberURL(
                for: "annotations/coverage-\(generation.uuidString)", in: root
            )
            original = try BundleManifest.load(from: root)
        }
        let parent = destination.deletingLastPathComponent()
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw ValidationError("The output directory already exists.")
        }
        let requested = try settings()
        let result = try await CoverageRegionWorkflow.run(
            target: target, track: alignmentTrack, reference: reference, start: start, end: end, criteria: requested.criteria
        ) { fraction, name in
            events.emitProgress(fraction * 0.95, message: name)
        }
        try Task.checkCancellation()
        try checkSource(result.report.alignmentSHA256)
        if register { try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true) }
        let stage = parent.appendingPathComponent(".coverage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: stage) }
        var files = [URL]()
        func write(_ name: String, _ bytes: Data) throws {
            try Task.checkCancellation()
            _ = try DurableReplace.replace(bytes, named: name, in: stage)
            files.append(stage.appendingPathComponent(name))
        }
        let report = result.report
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try write("coverage.json", encoder.encode(report))
        try write("intervals.tsv", Data(report.table.utf8))
        try write("breadth.tsv", Data(report.breadth.utf8))
        var bed = ""
        for row in report.intervals { bed += row.bed + "\n" }
        try write("intervals.bed", Data(bed.utf8))

        var tracks = [AnnotationTrackInfo]()
        if register {
            tracks = try CoverageTrackWriter.stage(
                intervals: report.intervals, criteria: report.criteria, source: alignmentTrack,
                name: name, id: generation, in: stage
            )
            guard !tracks.isEmpty else { throw ValidationError("No regions met these criteria. No tracks were saved.") }
            for track in tracks {
                for path in [track.path, track.databasePath].compactMap({ $0 }) {
                    files.append(stage.appendingPathComponent((path as NSString).lastPathComponent))
                }
            }
            try write("tracks.json", encoder.encode(tracks))
            let summary = SavedCoverageReport(
                name: name, source: alignmentTrack, digest: report.alignmentSHA256, settings: requested
            )
            try write("summary.json", encoder.encode(summary))
        }
        let tool = CLICommandIdentity.executableName
        var command = [tool, "bam", "coverage-regions", bundle == nil ? "--mapping-result" : "--bundle",
                       source.path, "--alignment-track", alignmentTrack, "--name", name,
                       "--low-length", "\(lowLength)", "--high-length", "\(highLength)", "--zero-length", "\(zeroLength)",
                       "--format", globalOptions.outputFormat.rawValue]
        command += register ? ["--register"] : ["--output", destination.path]
        if let sourceDigest { command += ["--source-digest", sourceDigest] }
        if separateZero { command.append("--separate-zero") }
        if let low { command += ["--low", "\(low)"] }
        if let high { command += ["--high", "\(high)"] }
        if let reference { command += ["--reference", reference] }
        if let start, let end { command += ["--start", "\(start)", "--end", "\(end)"] }
        if globalOptions.quiet { command.append("--quiet") }
        let options: [String: ParameterValue] = [
            "sourceDigest": sourceDigest.map { .string($0) } ?? .null,
            "register": .boolean(register), "name": .string(name), "output": .string(destination.path),
            "alignmentTrack": .string(alignmentTrack), "source": .string(source.path),
            "low": low.map { .integer($0) } ?? .null, "high": high.map { .integer($0) } ?? .null,
            "separateZero": .boolean(separateZero), "lowLength": .integer(lowLength),
            "highLength": .integer(highLength), "zeroLength": .integer(zeroLength),
            "reference": reference.map { .string($0) } ?? .null, "start": start.map { .integer($0) } ?? .null,
            "end": end.map { .integer($0) } ?? .null
        ]
        try await CLIProvenanceSupport.recordSingleStepRun(
            name: "Coverage regions", parameters: options, defaults: ["countingRules": .string(CoverageRegionWorkflow.rules)],
            toolName: tool, toolVersion: WorkflowRun.currentAppVersion, command: command, extraSteps: result.steps,
            inputs: result.inputs.map { ProvenanceRecorder.fileRecord(url: $0, role: .input) },
            outputs: files.map { ProvenanceRecorder.fileRecord(url: $0, role: .output) },
            exitCode: 0, wallTime: clock.elapsed, stderr: nil, status: .completed,
            outputDirectory: stage, writeFileSidecars: false,
            envelopeTransform: { $0.relocated(from: stage, to: destination) }
        )
        try Task.checkCancellation()
        _ = try PortableRename.exclusive(stage, to: destination)
        if let original {
            do {
                guard try BundleManifest.load(from: root) == original else {
                    throw ValidationError("The mapping changed during the scan. Reopen it and try again.")
                }
                let updated = tracks.reduce(original) { $0.addingAnnotationTrack($1) }
                try updated.save(to: root)
            } catch {
                // A failed durable sync can be reported after publication.
                // Never remove evidence a manifest may already reference.
                if let current = try? BundleManifest.load(from: root), current == original {
                    try? FileManager.default.removeItem(at: destination)
                }
                throw error
            }
        }
        return files.map { destination.appendingPathComponent($0.lastPathComponent).path }
    }
}
