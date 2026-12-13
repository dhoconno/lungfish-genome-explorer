import ArgumentParser
import Foundation
import LungfishCore
import LungfishWorkflow

struct BundleExportReport: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "export-report", abstract: "Export existing tables or a named collection of reports."
    )

    @Option(help: "Named artifact selection as JSON. Paths are relative to the input folder.") var collectionJson: String?
    @Flag(help: "Compare archived descriptions and reviews across project FASTQ bundles.") var archiveSamples = false
    @Option(help: "Source CSV/TSV table, collection folder, or Imports folder with --archive-samples.") var input = ""
    @Option(help: "Project folder to scan with --archive-samples instead of --input.") var project: String?
    @Option(help: "New report directory.") var output: String
    @Option(help: "JSON definition for a named preset copy.") var layoutJson: String?
    @Option(help: "Ordered JSON array of column and ascending keys.") var orderJson: String?
    @Option(help: "original, ryan-variant or a custom layout UUID.") var preset = "original"
    @Option(help: "xlsx, tsv or csv.") var fileType = "xlsx"
    @Option(help: "JSON with matchAny and rules. Each rule has column, comparison and value. Comparisons include equals, contains, atLeast, atMost, greaterThan, lessThan, isEmpty and isNotEmpty.") var filtersJson: String?
    @Option(help: "Match every search word.") var query = ""
    @Option(help: "Sort by a source column, numerically when possible.") var sort: String?
    @Flag(help: "Descending sort.") var descending = false
    @Option(help: "Source rows starting at 1 after the header. Use numbers or inclusive ranges such as 1-20,25.") var rows: String?
    @Option(help: "Expected SHA-256 of the source at selection time.") var sourceDigest: String?
    @OptionGroup var globalOptions: GlobalOptions

    func validate() throws {
        if let project {
            guard archiveSamples, input.isEmpty, !project.isEmpty else {
                throw ValidationError("Use --project with --archive-samples and omit --input.")
            }
        }
        if let collectionJson {
            guard !archiveSamples, !input.isEmpty, !output.isEmpty, preset == "original", layoutJson == nil, orderJson == nil,
                  sort == nil, query.isEmpty, filtersJson == nil, rows == nil, sourceDigest == nil, !descending, fileType == "xlsx" else {
                throw ValidationError("Set each table's format and layout inside the collection.")
            }
            _ = try JSONDecoder().decode(ReportCollection.self, from: Data(collectionJson.utf8))
            return
        }
        guard ["xlsx", "tsv", "csv"].contains(fileType),
              orderJson == nil || sort == nil,
              layoutJson == nil ? [ReportPreset.original.id, ReportPreset.ryan.id].contains(preset) : UUID(uuidString: preset) != nil,
              (!input.isEmpty || project != nil), archiveSamples || ["csv", "tsv"].contains(URL(fileURLWithPath: input).pathExtension.lowercased()),
              !output.isEmpty, !descending || sort != nil else {
            throw ValidationError("Check the source table, output, format, sort and preset.")
        }
    }

    func run() async throws {
        let json = globalOptions.outputFormat == .json
        let events = CLIEventEmitter(enabled: json) { printEventLine($0) }
        events.emitStart(collectionJson == nil ? "Exporting table" : "Exporting report collection")
        let pending = PendingTaskCancel<Result<URL, Error>>()
        let termination = SIGTERMCancellation(cancelling: pending, secondSignalEndsProcess: true)
        let task = Task<Result<URL, Error>, Never> {
            do { return .success(try await publish(events)) } catch { return .failure(error) }
        }
        pending.attach(task)
        let result = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        termination.end()
        switch result {
        case .success(let url):
            events.emitComplete(output: url.path, message: "Saved report")
            if !json && !globalOptions.quiet { print(url.path) }
        case .failure(let error):
            let cancelled = error is CancellationError || (error as? ScientificTableWriterError) == .cancelled
            events.emitFailed(error.localizedDescription)
            printHumanLine(error.localizedDescription, eventsOn: true)
            throw cancelled ? CLIExitCode.cancelled.exitCode : CLIExitCode.workflowError.exitCode
        }
    }

    private struct Presentation: Encodable {
        let version: Int
        let preset: ReportPreset
        let layout: [ReportPreset.Column]
        let query: String
        let order: [ReportTable.Sort]
        let filters: ReportTable.Filters
        let sourceRows: [Int]
        let sourceSHA256: String
    }

    private func publish(_ events: CLIEventEmitter) async throws -> URL {
        let clock = ProvenanceRunClock()
        let source = URL(fileURLWithPath: project ?? input).standardizedFileURL
        let final = URL(fileURLWithPath: output, isDirectory: true).standardizedFileURL
        if let collectionJson {
            return try await publishCollection(collectionJson, source: source, final: final, events: events)
        }
        let layout: ReportPreset
        if let layoutJson {
            layout = try JSONDecoder().decode(ReportPreset.self, from: Data(layoutJson.utf8))
            guard layout.id == preset, !layout.columns.isEmpty else { throw ReportTableError.invalidPreset }
        } else {
            layout = preset == ReportPreset.ryan.id ? .ryan : .original
        }
        guard !FileManager.default.fileExists(atPath: final.path), let format = ScientificTableFormat(rawValue: fileType) else {
            throw ValidationError("Choose a new report directory.")
        }
        func archiveTable() throws -> ArchiveSampleTable {
            if project != nil { return try ArchiveSampleTable.load(project: source) }
            return try ArchiveSampleTable.load(imports: source)
        }
        let samples = archiveSamples ? try archiveTable() : nil
        let digest = try samples?.digest ?? ProvenanceFileHasher.sha256(of: source)
        guard sourceDigest == nil || sourceDigest == digest else {
            throw ValidationError("The source changed. Reopen the table before exporting.")
        }
        let table = try samples?.table ?? ReportTable(contentsOf: source)
        var order = sort.map { [ReportTable.Sort(column: $0, ascending: !descending)] } ?? []
        if let orderJson {
            order = try JSONDecoder().decode([ReportTable.Sort].self, from: Data(orderJson.utf8))
        }
        let filters = try filtersJson.map {
            try JSONDecoder().decode(ReportTable.Filters.self, from: Data($0.utf8))
        } ?? ReportTable.Filters()
        var ids = try table.rowIDs(query: query, order: order, filters: filters)
        if let rows { ids = try table.selectedRows(rows, in: ids) }
        let resolved = try layout.project(table, rows: ids, forWorkbook: format == .xlsx)
        let presentation = try Presentation(version: 1, preset: layout, layout: layout.resolved(for: table),
                                            query: query, order: order, filters: filters, sourceRows: ids.map { $0 + 1 }, sourceSHA256: digest)
        let stage = final.deletingLastPathComponent().appendingPathComponent(".report-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: stage) }
        let name = (rows != nil || !query.isEmpty || !filters.rules.isEmpty ? "subset." : "report.") + fileType
        let file = stage.appendingPathComponent(name)
        events.emitProgress(0.4, message: "Writing \(ids.count) rows")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        _ = try DurableReplace.replace(encoder.encode(presentation), named: "presentation.json", in: stage)
        let writeClock = ProvenanceRunClock()
        let report = try ScientificTableWriter.writeWithReport(resolved, format: format, to: file, shouldCancel: { Task.isCancelled })
        var steps = [ProvenanceStep]()
        if let argv = report.archiveArgv {
            guard let version = report.archiveToolVersion else { throw ValidationError("Cannot verify zip version.") }
            steps.append(ProvenanceStep(
                toolName: "zip", toolVersion: version, argv: argv, runtimeIdentity: ProvenanceRuntimeIdentity(),
                outputs: [try .file(url: file, role: .output)], exitStatus: 0, wallTimeSeconds: writeClock.elapsed,
                startedAt: writeClock.startedAt, completedAt: writeClock.now
            ))
        }
        try Task.checkCancellation()
        let current = archiveSamples ? try archiveTable().digest : try ProvenanceFileHasher.sha256(of: source)
        guard current == digest else {
            throw ValidationError("The source changed during export.")
        }
        let tool = CLICommandIdentity.executableName
        var command = [tool, "bundle", "export-report", project == nil ? "--input" : "--project", source.path, "--output", final.path,
                       "--file-type", fileType, "--preset", preset, "--source-digest", digest,
                       "--format", globalOptions.outputFormat.rawValue]
        if archiveSamples { command.append("--archive-samples") }
        if let layoutJson { command += ["--layout-json", layoutJson] }
        if let orderJson { command += ["--order-json", orderJson] }
        if let filtersJson { command += ["--filters-json", filtersJson] }
        if !query.isEmpty { command += ["--query", query] }
        if let rows { command += ["--rows", rows] }
        if let sort { command += ["--sort", sort] }
        if descending { command.append("--descending") }
        if globalOptions.quiet { command.append("--quiet") }
        try await CLIProvenanceSupport.recordSingleStepRun(
            name: "Export report", parameters: [
                "preset": .string(preset), "presetVersion": .integer(layout.version), "format": .string(fileType),
                "query": .string(query), "sort": .string(sort ?? ""), "descending": .boolean(descending),
                "filters": .string(filtersJson ?? ""),
                "order": .string(orderJson ?? ""), "formulaTextPolicy": .string(ScientificTableWriter.reportTextPolicy),
                "archiveSamples": .boolean(archiveSamples), "sourceSHA256": .string(digest),
                "sourceRows": .string("presentation.json"), "rowCount": .integer(ids.count)
            ], defaults: ["preset": .string("original"), "format": .string("xlsx")],
            toolName: tool, toolVersion: WorkflowRun.currentAppVersion, command: command, extraSteps: steps,
            inputs: (samples?.inputs ?? [source]).map { ProvenanceRecorder.fileRecord(url: $0) },
            outputs: [file, stage.appendingPathComponent("presentation.json")].map {
                ProvenanceRecorder.fileRecord(url: $0, role: .output)
            }, exitCode: 0, wallTime: clock.elapsed, stderr: nil, status: .completed,
            outputDirectory: stage, writeFileSidecars: false, envelopeTransform: { $0.relocated(from: stage, to: final) }
        )
        try Task.checkCancellation()
        _ = try PortableRename.exclusive(stage, to: final)
        return final.appendingPathComponent(name)
    }

    private func publishCollection(_ json: String, source: URL, final: URL, events: CLIEventEmitter) async throws -> URL {
        let clock = ProvenanceRunClock()
        let collection = try JSONDecoder().decode(ReportCollection.self, from: Data(json.utf8))
        guard !FileManager.default.fileExists(atPath: final.path) else {
            throw ValidationError("Choose a new collection directory.")
        }
        let stage = final.deletingLastPathComponent().appendingPathComponent(".report-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: stage) }
        let result = try collection.write(from: source, into: stage) { fraction, message in
            events.emitProgress(fraction * 0.95, message: message)
        }
        let tool = CLICommandIdentity.executableName
        var argv = [tool, "bundle", "export-report", "--input", source.path, "--output", final.path,
                    "--collection-json", json, "--format", globalOptions.outputFormat.rawValue]
        if globalOptions.quiet { argv.append("--quiet") }
        try Task.checkCancellation()
        try await CLIProvenanceSupport.recordSingleStepRun(
            name: "Export report collection",
            parameters: ["formulaTextPolicy": .string(ScientificTableWriter.reportTextPolicy),
                         "selection": .string(collection.name), "id": .string(collection.id.uuidString),
                         "version": .integer(collection.version), "artifacts": .string(json)],
            defaults: ["layout": .string("original"), "format": .string("original")],
            toolName: tool, toolVersion: WorkflowRun.currentAppVersion, command: argv, extraSteps: result.steps,
            inputs: result.sources.map { ProvenanceRecorder.fileRecord(url: $0) },
            outputs: result.outputs.map { ProvenanceRecorder.fileRecord(url: $0, role: .output) },
            exitCode: 0, wallTime: clock.elapsed, stderr: nil, status: .completed,
            outputDirectory: stage, writeFileSidecars: false,
            envelopeTransform: { $0.relocated(from: stage, to: final) }
        )
        try Task.checkCancellation()
        _ = try PortableRename.exclusive(stage, to: final)
        return final.appendingPathComponent("collection.json")
    }
}
