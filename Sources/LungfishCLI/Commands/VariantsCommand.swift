import ArgumentParser
import CryptoKit
import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow

struct VariantsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "variants",
        abstract: "Call viral variants from a bundle-owned alignment track",
        subcommands: [CallSubcommand.self, PhaseSubcommand.self, ExtractSampleSubcommand.self, QuerySubcommand.self, DeleteSubcommand.self, ImportSampleMetadataSubcommand.self, ExportSubcommand.self]
    )

    struct Runtime {
        typealias Preflight = (BundleVariantCallingRequest) async throws -> BAMVariantCallingPreflightResult
        typealias PipelineRunner = (
            BundleVariantCallingRequest,
            BAMVariantCallingPreflightResult,
            CallContext
        ) async throws -> ViralVariantCallingPipelineResult
        typealias SQLiteImporter = (
            VariantSQLiteImportRequest,
            CallContext
        ) async throws -> VariantSQLiteImportResult
        typealias TrackAttacher = (
            BundleVariantTrackAttachmentRequest
        ) async throws -> BundleVariantTrackAttachmentResult

        let preflight: Preflight
        let runPipeline: PipelineRunner
        let importSQLite: SQLiteImporter
        let attachTrack: TrackAttacher

        static func live() -> Runtime {
            Runtime(
                preflight: { request in
                    for tool in requiredTools(for: request.caller) {
                        do {
                            _ = try await NativeToolRunner.shared.findTool(tool)
                        } catch {
                            throw CLIError.workflowFailed(reason: "Required managed tool is not available: \(tool.executableName)")
                        }
                    }
                    return try await BAMVariantCallingPreflight().validate(request)
                },
                runPipeline: { request, preflight, context in
                    let pipeline = ViralVariantCallingPipeline(
                        request: request,
                        preflight: preflight,
                        stagingRoot: context.stagingRoot
                    )
                    return try await pipeline.run(progress: context.emitStageProgress)
                },
                importSQLite: { request, context in
                    try await VariantSQLiteImportCoordinator().importNormalizedVCF(
                        request: request,
                        progressHandler: context.emitStageProgress,
                        shouldCancel: context.shouldCancel
                    )
                },
                attachTrack: { request in
                    try await BundleVariantTrackAttachmentService().attach(request: request)
                }
            )
        }
    }

    struct PhaseToolResult {
        let stdout: String
        let stderr: String
        let exitCode: Int32
    }

    struct PhaseRuntime {
        typealias RunTool = (PhasedVariantCommand) async throws -> PhaseToolResult

        let runTool: RunTool

        init(_ runTool: @escaping RunTool) {
            self.runTool = runTool
        }

        static func live() -> PhaseRuntime {
            PhaseRuntime { command in
                let result = try await CondaManager.shared.runTool(
                    name: command.executable,
                    arguments: command.arguments,
                    environment: command.environment,
                    workingDirectory: nil,
                    timeout: AnalysisTimeLimit.launchTimeout
                )
                return PhaseToolResult(
                    stdout: result.stdout,
                    stderr: result.stderr,
                    exitCode: result.exitCode
                )
            }
        }
    }

    struct CallContext {
        let stagingRoot: URL
        let emitStageProgress: @Sendable (Double, String) -> Void
        let shouldCancel: @Sendable () -> Bool
    }

    struct VariantCallingEvent: Codable, Sendable {
        let event: String
        let progress: Double?
        let message: String
        let bundlePath: String?
        let variantTrackID: String?
        let variantTrackName: String?
        let caller: String?
        let vcfPath: String?
        let tbiPath: String?
        let databasePath: String?
        let importedVariantCount: Int?
        var provenancePath: String? = nil
        var notes: [String]? = nil
    }

    private static func requiredTools(for caller: ViralVariantCaller) -> [NativeTool] {
        [
            .samtools,
            .bcftools,
            .bgzip,
            .tabix,
            nativeTool(for: caller),
        ]
    }

    private static func nativeTool(for caller: ViralVariantCaller) -> NativeTool {
        switch caller {
        case .lofreq:
            return .lofreq
        case .ivar:
            return .ivar
        case .medaka:
            return .medaka
        case .bcftools:
            return .bcftools
        case .clair3:
            return .clair3
        }
    }
}

extension VariantsCommand {
    fileprivate struct OpenedVariantDatabase {
        let manifest: BundleManifest
        let track: VariantTrackInfo
        let databaseURL: URL
        let db: VariantDatabase
    }

    fileprivate static func openDefaultVariantDatabase(bundleURL: URL) throws -> OpenedVariantDatabase {
        let manifestURL = bundleURL.appendingPathComponent(BundleManifest.filename)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(BundleManifest.self, from: Data(contentsOf: manifestURL))
        guard let track = manifest.variants.first(where: { $0.databasePath != nil }),
              let databasePath = track.databasePath else {
            throw ValidationError("Bundle does not contain a variant track with a SQLite database.")
        }
        let databaseURL = bundleURL.appendingPathComponent(databasePath)
        return OpenedVariantDatabase(
            manifest: manifest,
            track: track,
            databaseURL: databaseURL,
            db: try VariantDatabase(url: databaseURL)
        )
    }

    fileprivate static func writeProvenance(
        workflowName: String,
        command: [String],
        bundleURL: URL,
        databaseURL: URL,
        outputURL: URL,
        outputRecord: FileRecord? = nil,
        parameters: [String: ParameterValue],
        startedAt: Date,
        completedAt: Date
    ) throws {
        let step = StepExecution(
            toolName: workflowName,
            toolVersion: LungfishCLI.configuration.version,
            command: command,
            inputs: [
                ProvenanceRecorder.fileRecord(url: bundleURL, role: .input),
                ProvenanceRecorder.fileRecord(url: databaseURL, role: .input),
            ],
            outputs: [
                outputRecord ?? ProvenanceRecorder.fileRecord(url: outputURL, format: .vcf, role: .output),
            ],
            exitCode: 0,
            wallTime: completedAt.timeIntervalSince(startedAt),
            stderr: nil,
            startTime: startedAt,
            endTime: completedAt
        )
        let run = WorkflowRun(
            name: workflowName,
            startTime: startedAt,
            endTime: completedAt,
            status: .completed,
            appVersion: "lungfish-cli \(LungfishCLI.configuration.version)",
            hostOS: WorkflowRun.currentHostOS,
            steps: [step],
            parameters: parameters
        )
        let provenanceURL = ProvenanceRecorder.fileSidecarURL(for: outputURL)
        try ProvenanceWriter().write(run.canonicalEnvelope(), toSidecar: provenanceURL)
    }

    fileprivate static func provenanceURL(forOutputURL outputURL: URL) -> URL {
        ProvenanceRecorder.fileSidecarURL(for: outputURL)
    }

    fileprivate static func stagedOutputURL(for outputURL: URL) -> URL {
        outputURL.deletingLastPathComponent()
            .appendingPathComponent(".\(outputURL.lastPathComponent).\(UUID().uuidString).staged")
    }

    fileprivate static func fileRecord(
        finalURL: URL,
        dataURL: URL,
        format: FileFormat,
        role: FileRole
    ) throws -> FileRecord {
        let data = try Data(contentsOf: dataURL)
        let checksum = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return FileRecord(
            path: finalURL.path,
            sha256: checksum,
            sizeBytes: UInt64(data.count),
            format: format,
            role: role
        )
    }

    fileprivate static func publishOutputWithProvenance(
        outputURL: URL,
        format: FileFormat,
        writeOutputToStaging: (URL) throws -> Void,
        writeProvenanceForOutput: (FileRecord) throws -> Void
    ) throws {
        let stagedOutputURL = stagedOutputURL(for: outputURL)
        let provenanceURL = provenanceURL(forOutputURL: outputURL)
        // The record and, with a signing key set, `<record>.signature.json` and `<record>.pub` are one unit.
        let provenanceSnapshot = try ProvenancePublicationSnapshot(
            urls: ProvenancePublicationArtifacts.sidecarArtifacts(for: provenanceURL),
            backupNamePrefix: "lungfish-variants-record"
        )
        defer { provenanceSnapshot.discard() }
        var provenanceWriteStarted = false
        do {
            try writeOutputToStaging(stagedOutputURL)
            let outputRecord = try fileRecord(
                finalURL: outputURL,
                dataURL: stagedOutputURL,
                format: format,
                role: .output
            )
            provenanceWriteStarted = true
            try writeProvenanceForOutput(outputRecord)
            try publish(stagedURL: stagedOutputURL, to: outputURL)
        } catch {
            try? FileManager.default.removeItem(at: stagedOutputURL)
            if provenanceWriteStarted {
                try? provenanceSnapshot.restore()
            }
            throw error
        }
    }

    fileprivate static func publish(stagedURL: URL, to finalURL: URL) throws {
        if FileManager.default.fileExists(atPath: finalURL.path) {
            _ = try FileManager.default.replaceItemAt(
                finalURL,
                withItemAt: stagedURL,
                backupItemName: nil,
                options: []
            )
        } else {
            try FileManager.default.moveItem(at: stagedURL, to: finalURL)
        }
    }

    static func writeCommandPlanProvenance(
        workflowName: String,
        workflowVersion: String,
        command: [String],
        inputs: [FileRecord],
        outputs: [FileRecord],
        parameters: [String: ParameterValue],
        outputDirectory: URL,
        startedAt: Date,
        completedAt: Date,
        exitCode: Int32 = 0,
        stderr: String? = nil,
        additionalSteps: [StepExecution] = []
    ) throws {
        let step = StepExecution(
            toolName: workflowName,
            toolVersion: workflowVersion,
            command: command,
            inputs: inputs,
            outputs: outputs,
            exitCode: exitCode,
            wallTime: completedAt.timeIntervalSince(startedAt),
            stderr: stderr,
            startTime: startedAt,
            endTime: completedAt
        )
        let run = WorkflowRun(
            name: workflowName,
            startTime: startedAt,
            endTime: completedAt,
            status: exitCode == 0 ? .completed : .failed,
            appVersion: workflowVersion,
            hostOS: WorkflowRun.currentHostOS,
            steps: additionalSteps + [step],
            parameters: AnalysisTimeLimit.recording(parameters)
        )
        try ProvenanceWriter().write(run.canonicalEnvelope(), toSidecar: outputDirectory.appendingPathComponent(ProvenanceRecorder.provenanceFilename))
    }

    struct PhaseSubcommand: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "phase",
            abstract: "Construct a phase-aware GATK HaplotypeCaller plus WhatsHap command plan",
            discussion: "The GATK PairHMM thread count comes from --threads. The default is 1."
        )
        @Flag(name: .customLong("execute"), help: "Run GATK and WhatsHap through managed tool packs.")
        var execute: Bool = false

        @Flag(name: .customLong("dry-run"), help: "Write and print the command plan without running tools.")
        var dryRun: Bool = false

        @Option(name: .customLong("reference"), help: "Reference FASTA path")
        var reference: String

        @Option(name: .customLong("bam"), help: "Input BAM path")
        var bam: String

        @Option(name: .customLong("output-vcf"), help: "Final phased VCF path")
        var outputVCF: String

        @Option(name: .customLong("output-dir"), help: "Command-plan/provenance output directory")
        var outputDirectory: String?

        @Option(name: .customLong("sample"), help: "Optional sample name passed to WhatsHap")
        var sampleName: String?

        @OptionGroup var timeLimit: TimeLimitOptions
        @OptionGroup(visibility: .hidden) var globalOptions: GlobalOptions
        var threads: Int { globalOptions.threads ?? 1 }
        @Option(name: .customLong("extra-gatk-args"), parsing: .unconditional, help: "Additional GATK HaplotypeCaller arguments")
        var extraGATKArgs: String = ""

        @Option(name: .customLong("extra-whatshap-args"), parsing: .unconditional, help: "Additional WhatsHap phase arguments")
        var extraWhatsHapArgs: String = ""

        static func parse(_ arguments: [String]) throws -> Self {
            let trimmed = arguments.first == configuration.commandName
                ? Array(arguments.dropFirst())
                : arguments
            guard let parsed = try Self.parseAsRoot(trimmed) as? Self else {
                throw ValidationError("Failed to parse variants phase arguments.")
            }
            return parsed
        }

        func run() async throws {
            try await timeLimit.scope { try await executeForTesting(runtime: .live()) { print($0) } }
        }

        func executeForTesting(
            runtime: VariantsCommand.PhaseRuntime = .live(),
            emit: @escaping (String) -> Void
        ) async throws {
            let runClock = ProvenanceRunClock()
            let outputVCFURL = URL(fileURLWithPath: outputVCF)
            let outputDirURL = URL(fileURLWithPath: outputDirectory ?? outputVCFURL.deletingLastPathComponent().path)
            try FileManager.default.createDirectory(at: outputDirURL, withIntermediateDirectories: true)
            let plan = try buildPlan(outputDirURL: outputDirURL, outputVCFURL: outputVCFURL)
            let planURL = outputDirURL.appendingPathComponent("phased-variant-command-plan.json")
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(plan).write(to: planURL, options: .atomic)

            for command in plan.commands {
                emit(command.shellCommand)
            }

            var toolSteps: [VariantCallingProvenanceStep] = []
            if execute && !dryRun {
                toolSteps = try await runPlan(plan, runtime: runtime)
                emit("Phased variant calling complete.")
            } else {
                emit("Command plan: \(planURL.path)")
            }

            let completedAt = runClock.now
            try VariantsCommand.writeCommandPlanProvenance(
                workflowName: plan.workflowName,
                workflowVersion: plan.workflowVersion,
                command: [CLICommandIdentity.executableName, "variants", "phase"] + originalArguments(outputDirURL: outputDirURL, outputVCFURL: outputVCFURL),
                inputs: plan.inputs,
                outputs: [ProvenanceRecorder.fileRecord(url: planURL, format: .json, role: .output)] + phaseOutputRecords(for: plan),
                parameters: [
                    "packIDs": .string(plan.packIDs.joined(separator: ",")),
                    "execute": .string(String(execute && !dryRun)),
                    "threads": .string(String(max(1, threads))),
                    "containerRuntime": .string("none"),
                    "gatkRuntime": .string(plan.runtimeIdentity.gatkCondaEnvironment),
                    "whatsHapRuntime": .string(plan.runtimeIdentity.whatsHapCondaEnvironment),
                    "options": .dictionary(plan.options.mapValues { .string($0) }),
                    "resolvedDefaults": .dictionary(plan.resolvedDefaults.mapValues { .string($0) }),
                ],
                outputDirectory: outputDirURL,
                startedAt: runClock.startedAt,
                completedAt: completedAt,
                additionalSteps: toolSteps.map { $0.stepExecution() }
            )
        }

        private func buildPlan(outputDirURL: URL, outputVCFURL: URL) throws -> PhasedVariantCallingPlan {
            PhasedVariantCallingPlan(
                configuration: PhasedVariantCallingConfiguration(
                    referenceFASTAURL: URL(fileURLWithPath: reference),
                    inputBAMURL: URL(fileURLWithPath: bam),
                    outputVCFURL: outputVCFURL,
                    outputDirectory: outputDirURL,
                    threads: threads,
                    sampleName: sampleName,
                    extraGATKArguments: try GATKCLICommand.parseExtraArgs(extraGATKArgs),
                    extraWhatsHapArguments: try GATKCLICommand.parseExtraArgs(extraWhatsHapArgs)
                ),
                gatkVersion: GATKCLICommand.defaultToolVersion(),
                whatsHapVersion: PluginPack.builtInPack(id: "phasing")?
                    .toolRequirements.first(where: { $0.id == "whatshap" })?.version ?? "unknown",
                runtimeIdentity: PhasedVariantRuntimeIdentity(
                    gatkCondaEnvironment: CondaManager.shared.rootPrefix
                        .appendingPathComponent("envs/gatk-core", isDirectory: true).path,
                    whatsHapCondaEnvironment: CondaManager.shared.rootPrefix
                        .appendingPathComponent("envs/phasing", isDirectory: true).path
                ),
                workflowVersion: "lungfish-cli \(LungfishCLI.configuration.version)"
            )
        }

        private func runPlan(
            _ plan: PhasedVariantCallingPlan,
            runtime: VariantsCommand.PhaseRuntime
        ) async throws -> [VariantCallingProvenanceStep] {
            var steps: [VariantCallingProvenanceStep] = []
            for command in plan.commands {
                let stepClock = ProvenanceRunClock()
                let result = try await runtime.runTool(command)
                let completedAt = stepClock.now
                steps.append(
                    phaseToolStep(
                        for: command,
                        plan: plan,
                        result: result,
                        startedAt: stepClock.startedAt,
                        completedAt: completedAt
                    )
                )
                guard result.exitCode == 0 else {
                    throw CLIError.workflowFailed(reason: result.stderr.isEmpty ? result.stdout : result.stderr)
                }
            }
            return steps
        }

        private func phaseOutputRecords(for plan: PhasedVariantCallingPlan) -> [FileRecord] {
            plan.outputs.map { record in
                ProvenanceRecorder.fileRecord(
                    url: URL(fileURLWithPath: record.path),
                    format: record.format,
                    role: record.role
                )
            }
        }

        private func phaseToolStep(
            for command: PhasedVariantCommand,
            plan: PhasedVariantCallingPlan,
            result: VariantsCommand.PhaseToolResult,
            startedAt: Date,
            completedAt: Date
        ) -> VariantCallingProvenanceStep {
            let outputs = phaseToolOutputs(for: command)
            return VariantCallingProvenanceStep(
                toolName: command.executable,
                toolVersion: plan.toolVersions[command.executable] ?? "unknown",
                command: reproducibleCondaCommand(for: command),
                inputs: phaseToolInputs(for: command, plan: plan),
                outputs: outputs,
                exitCode: result.exitCode,
                wallTime: completedAt.timeIntervalSince(startedAt),
                stderr: provenanceStderr(result.stderr),
                startedAt: startedAt,
                completedAt: completedAt
            )
        }

        private func phaseToolInputs(for command: PhasedVariantCommand, plan: PhasedVariantCallingPlan) -> [FileRecord] {
            guard command.executable == "whatshap",
                  let unphasedPath = command.arguments.dropLast().last else {
                return plan.inputs
            }
            return plan.inputs + [
                ProvenanceRecorder.fileRecord(url: URL(fileURLWithPath: unphasedPath), format: .vcf, role: .input),
            ]
        }

        private func phaseToolOutputs(for command: PhasedVariantCommand) -> [FileRecord] {
            let outputFlag: String
            switch command.executable {
            case "gatk":
                outputFlag = "-O"
            case "whatshap":
                outputFlag = "-o"
            default:
                return []
            }
            guard let outputPath = argument(after: outputFlag, in: command.arguments) else {
                return []
            }
            return [
                ProvenanceRecorder.fileRecord(url: URL(fileURLWithPath: outputPath), format: .vcf, role: .output),
            ]
        }

        private func argument(after flag: String, in arguments: [String]) -> String? {
            guard let index = arguments.firstIndex(of: flag) else {
                return nil
            }
            let nextIndex = arguments.index(after: index)
            guard arguments.indices.contains(nextIndex) else {
                return nil
            }
            return arguments[nextIndex]
        }

        private func reproducibleCondaCommand(for command: PhasedVariantCommand) -> [String] {
            let micromambaPath = CondaManager.shared.rootPrefix
                .appendingPathComponent("bin/micromamba")
                .path
            return [micromambaPath, "run", "-n", command.environment, command.executable] + command.arguments
        }

        private func provenanceStderr(_ stderr: String) -> String? {
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : stderr
        }

        private func originalArguments(outputDirURL: URL, outputVCFURL: URL) -> [String] {
            var args = [
                "--reference", reference,
                "--bam", bam,
                "--output-vcf", outputVCFURL.path,
                "--output-dir", outputDirURL.path,
                "--threads", String(max(1, threads)),
            ]
            if let sampleName {
                args += ["--sample", sampleName]
            }
            if !extraGATKArgs.isEmpty {
                args += ["--extra-gatk-args", extraGATKArgs]
            }
            if !extraWhatsHapArgs.isEmpty {
                args += ["--extra-whatshap-args", extraWhatsHapArgs]
            }
            if execute {
                args.append("--execute")
            }
            if dryRun {
                args.append("--dry-run")
            }
            return args
        }
    }

    struct ExtractSampleSubcommand: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "extract-sample",
            abstract: "Extract one sample's variant calls from a bundle variant database"
        )

        @Argument(help: "Path to a .lungfishref bundle with a variant database")
        var bundlePath: String

        @Option(name: .customLong("sample"), help: "Sample name to extract")
        var sampleName: String

        @Option(name: [.short, .customLong("output")], help: "Output VCF path")
        var outputPath: String

        @OptionGroup(visibility: .hidden) var globalOptions: GlobalOptions

        static func parse(_ arguments: [String]) throws -> Self {
            let trimmed = arguments.first == configuration.commandName
                ? Array(arguments.dropFirst())
                : arguments
            guard let parsed = try Self.parseAsRoot(trimmed) as? Self else {
                throw ValidationError("Failed to parse variants extract-sample arguments.")
            }
            return parsed
        }

        func run() async throws {
            try await executeForTesting()
            if !globalOptions.quiet {
                print("Wrote sample VCF: \(outputPath)")
            }
        }

        func executeForTesting() async throws {
            let runClock = ProvenanceRunClock()
            let bundleURL = URL(fileURLWithPath: bundlePath).standardizedFileURL
            let outputURL = URL(fileURLWithPath: outputPath).standardizedFileURL
            try FileManager.default.createDirectory(
                at: outputURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let opened = try VariantsCommand.openDefaultVariantDatabase(bundleURL: bundleURL)
            guard opened.db.sampleNames().contains(sampleName) else {
                throw ValidationError("Sample '\(sampleName)' was not found in \(bundleURL.path).")
            }
            let records = opened.db.queryForTable(sampleNames: [sampleName], limit: Int.max)
            try VariantsCommand.publishOutputWithProvenance(
                outputURL: outputURL,
                format: .vcf,
                writeOutputToStaging: { stagedOutputURL in
                    try opened.db.writeVCF(records: records, sampleNames: [sampleName], to: stagedOutputURL)
                },
                writeProvenanceForOutput: { outputRecord in
                    let completedAt = runClock.now
                    try VariantsCommand.writeProvenance(
                        workflowName: "lungfish variants extract-sample",
                        command: commandArgv(bundlePath: bundlePath, sampleName: sampleName, outputPath: outputPath),
                        bundleURL: bundleURL,
                        databaseURL: opened.databaseURL,
                        outputURL: outputURL,
                        outputRecord: outputRecord,
                        parameters: [
                            "bundlePath": .string(bundleURL.path),
                            "variantTrackID": .string(opened.track.id),
                            "databasePath": .string(opened.databaseURL.path),
                            "sample": .string(sampleName),
                            "outputPath": .string(outputURL.path),
                            "quiet": .boolean(globalOptions.quiet),
                            "outputFormat": .string(globalOptions.outputFormat.rawValue),
                            "containerRuntime": .string("none"),
                            "condaEnvironment": .string("none"),
                        ],
                        startedAt: runClock.startedAt,
                        completedAt: completedAt
                    )
                }
            )
        }

        private func commandArgv(bundlePath: String, sampleName: String, outputPath: String) -> [String] {
            var argv = [
                CLICommandIdentity.executableName, "variants", "extract-sample",
                bundlePath,
                "--sample", sampleName,
                "--output", outputPath,
                "--format", globalOptions.outputFormat.rawValue,
            ]
            if globalOptions.quiet { argv.append("--quiet") }
            return argv
        }
    }

    struct QuerySubcommand: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "query",
            abstract: "Query bundle variants with a per-sample smart filter"
        )

        @Argument(help: "Path to a .lungfishref bundle with a variant database")
        var bundlePath: String

        @Option(name: .customLong("filter"), help: "Smart filter, e.g. Sample[NA12878].GT=1/1")
        var filterText: String

        @Option(name: [.short, .customLong("output")], help: "Output VCF path")
        var outputPath: String

        @Option(name: .customLong("limit"), help: "Maximum variants to export")
        var limit: Int = 5000

        @OptionGroup(visibility: .hidden) var globalOptions: GlobalOptions

        static func parse(_ arguments: [String]) throws -> Self {
            let trimmed = arguments.first == configuration.commandName
                ? Array(arguments.dropFirst())
                : arguments
            guard let parsed = try Self.parseAsRoot(trimmed) as? Self else {
                throw ValidationError("Failed to parse variants query arguments.")
            }
            return parsed
        }

        func run() async throws {
            try await executeForTesting()
            if !globalOptions.quiet {
                print("Wrote filtered VCF: \(outputPath)")
            }
        }

        func executeForTesting() async throws {
            let runClock = ProvenanceRunClock()
            let bundleURL = URL(fileURLWithPath: bundlePath).standardizedFileURL
            let outputURL = URL(fileURLWithPath: outputPath).standardizedFileURL
            try FileManager.default.createDirectory(
                at: outputURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let opened = try VariantsCommand.openDefaultVariantDatabase(bundleURL: bundleURL)
            let records = try opened.db.query(smartFilter: filterText, limit: limit)
            try VariantsCommand.publishOutputWithProvenance(
                outputURL: outputURL,
                format: .vcf,
                writeOutputToStaging: { stagedOutputURL in
                    try opened.db.writeVCF(records: records, sampleNames: [], to: stagedOutputURL)
                },
                writeProvenanceForOutput: { outputRecord in
                    let completedAt = runClock.now
                    try VariantsCommand.writeProvenance(
                        workflowName: "lungfish variants query",
                        command: commandArgv(bundlePath: bundlePath, filterText: filterText, outputPath: outputPath),
                        bundleURL: bundleURL,
                        databaseURL: opened.databaseURL,
                        outputURL: outputURL,
                        outputRecord: outputRecord,
                        parameters: [
                            "bundlePath": .string(bundleURL.path),
                            "variantTrackID": .string(opened.track.id),
                            "databasePath": .string(opened.databaseURL.path),
                            "filter": .string(filterText),
                            "limit": .integer(limit),
                            "outputPath": .string(outputURL.path),
                            "quiet": .boolean(globalOptions.quiet),
                            "outputFormat": .string(globalOptions.outputFormat.rawValue),
                            "containerRuntime": .string("none"),
                            "condaEnvironment": .string("none"),
                        ],
                        startedAt: runClock.startedAt,
                        completedAt: completedAt
                    )
                }
            )
        }

        private func commandArgv(bundlePath: String, filterText: String, outputPath: String) -> [String] {
            var argv = [
                CLICommandIdentity.executableName, "variants", "query",
                bundlePath,
                "--filter", filterText,
                "--output", outputPath,
                "--limit", String(limit),
                "--format", globalOptions.outputFormat.rawValue,
            ]
            if globalOptions.quiet { argv.append("--quiet") }
            return argv
        }
    }

    struct CallSubcommand: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "call",
            abstract: "Call viral variants from a bundle-owned alignment track"
        )

        @Option(name: .customLong("bundle"), help: "Path to the reference bundle directory")
        var bundlePath: String

        @Option(name: .customLong("alignment-track"), help: "Bundle alignment track identifier, or its display name when only one track has that name")
        var alignmentTrackID: String

        @Option(name: .customLong("caller"), help: "Variant caller: lofreq, ivar, medaka, bcftools, clair3, gatk (GATK HaplotypeCaller, attached under variants/gatk)")
        var caller: String

        @Option(name: [.customLong("name"), .customLong("output-track-name")], help: "Display name for the created variant track")
        var outputTrackName: String?

        @Option(name: .customLong("min-af"), help: "Minimum allele frequency threshold")
        var minimumAlleleFrequency: Double?

        @Option(name: .customLong("min-depth"), help: "Minimum depth threshold")
        var minimumDepth: Int?

        @Flag(
            name: .customLong("ivar-primer-trimmed"),
            help: "Confirm the BAM was primer-trimmed before iVar calling. Not needed for a track Lungfish primer-trimmed itself: its primer-trim record is read automatically, as the Call Variants dialog does."
        )
        var ivarPrimerTrimConfirmed: Bool = false

        @Option(name: .customLong("medaka-model"), help: "Medaka: the variant model name, required (for example r941_prom_sup_variant_g507). Clair3: a model shipped with Clair3 by name (for example r941_prom_sup_g5014) or a model folder path; omit it to use the model matched to the platform.")
        var medakaModel: String?

        @Option(name: .customLong("platform"), help: "Sequencing platform for Medaka and Clair3: ont, hifi or ilmn. Defaults to the platform recorded in the alignment's read groups (@RG PL).")
        var platform: String?

        // The three iVar values are optional so that a value typed for a caller that never reads it is told from the default.
        // The defaults are in the help text and in the computed properties below.
        @Option(
            name: .customLong("ivar-consensus-af"),
            help: ArgumentHelp("Allele frequency threshold above which an iVar haplotype counts as consensus (default: 0.75)", valueName: "ivar-consensus-af")
        )
        var ivarConsensusAFOption: Double?
        var ivarConsensusAF: Double { ivarConsensusAFOption ?? 0.75 }

        @Option(
            name: .customLong("ivar-merge-af-threshold"),
            help: ArgumentHelp("Not used since the codon merge rule changed. Kept so older scripts still run. (default: 0.25)", valueName: "ivar-merge-af-threshold")
        )
        var ivarMergeAFThresholdOption: Double?
        var ivarMergeAFThreshold: Double { ivarMergeAFThresholdOption ?? 0.25 }

        @Option(
            name: .customLong("ivar-bad-quality-threshold"),
            help: ArgumentHelp("iVar ALT_QUAL below this fails the bq filter (default: 20)", valueName: "ivar-bad-quality-threshold")
        )
        var ivarBadQualityThresholdOption: Int?
        var ivarBadQualityThreshold: Int { ivarBadQualityThresholdOption ?? 20 }

        @Flag(name: .customLong("ivar-no-ignore-strand-bias"), help: "Apply iVar strand-bias filter (off by default for amplicon data)")
        var ivarApplyStrandBias: Bool = false

        @Option(
            name: .customLong("ploidy"),
            help: "bcftools genotype ploidy: 1 (haploid, for viral and bacterial references) or 2 (diploid, for human and other eukaryotic references). Defaults to a value derived from the bundle's organism metadata, falling back to 1. For --caller gatk it is the GATK sample ploidy, a positive number that defaults to 2."
        )
        var ploidy: Int?

        @Option(
            name: [.customLong("extra-args"), .customLong("advanced-options")],
            parsing: .unconditional,
            help: "Additional caller arguments, written exactly as they should be passed to the underlying tool"
        )
        var advancedOptions: String = ""

        @OptionGroup var callOptions: VariantsCallOptions

        static func parse(_ arguments: [String]) throws -> Self {
            let trimmed = arguments.first == configuration.commandName
                ? Array(arguments.dropFirst())
                : arguments
            guard let parsed = try Self.parseAsRoot(trimmed) as? Self else {
                throw ValidationError("Failed to parse variants call arguments.")
            }
            return parsed
        }

        func run() async throws {
            let emitter: @Sendable (VariantsCommand.VariantCallingEvent) -> Void
            if globalOptions.outputFormat == .json {
                let events = CLIEventEmitter(enabled: true) { printEventLine($0) }
                emitter = { events.emit(Self.cliEvent(from: $0), artifacts: Self.artifacts(from: $0)) }
            } else {
                emitter = { event in
                    guard !globalOptions.quiet else { return }
                    print(event.message)
                }
            }

            try await callOptions.timeLimit.scope { try await runCall(emitEvent: emitter) }
        }

        /// Resolves `--alignment-track` against the bundle manifest.
        ///
        /// An unknown bundle or track is an input error (documented exit
        /// status 3, `CLIError.inputFileNotFound` / `.validationFailed`), not
        /// the generic failure the preflight used to surface. A display name
        /// is accepted in place of the identifier when exactly one track
        /// carries it.
        static func resolveAlignmentTrackID(_ requested: String, bundleURL: URL) throws -> String {
            guard FileManager.default.fileExists(atPath: bundleURL.path) else {
                throw CLIError.inputFileNotFound(path: bundleURL.path)
            }
            let manifest: BundleManifest
            do {
                manifest = try BundleManifest.load(from: bundleURL)
            } catch {
                throw CLIError.validationFailed(errors: [
                    "Could not read the bundle manifest at \(bundleURL.path): \(error.localizedDescription)",
                ])
            }
            return try resolveAlignmentTrackID(requested, in: manifest)
        }

        static func resolveAlignmentTrackID(_ requested: String, in manifest: BundleManifest) throws -> String {
            let trimmed = requested.trimmingCharacters(in: .whitespacesAndNewlines)
            if manifest.alignments.contains(where: { $0.id == trimmed }) {
                return trimmed
            }
            let exactNameMatches = manifest.alignments.filter { $0.name == trimmed }
            let nameMatches = exactNameMatches.isEmpty
                ? manifest.alignments.filter { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }
                : exactNameMatches
            if nameMatches.count == 1, let match = nameMatches.first {
                return match.id
            }
            let available = manifest.alignments.map { "\($0.id) (\($0.name))" }
            if nameMatches.count > 1 {
                throw CLIError.validationFailed(errors: [
                    "Alignment track name '\(trimmed)' matches \(nameMatches.count) tracks; use the identifier: "
                        + nameMatches.map(\.id).joined(separator: ", "),
                ])
            }
            throw CLIError.validationFailed(errors: [
                available.isEmpty
                    ? "Alignment track '\(trimmed)' not found: the bundle has no alignment tracks."
                    : "Alignment track '\(trimmed)' not found. Available tracks: " + available.joined(separator: ", "),
            ])
        }

        func executeForTesting(
            runtime: VariantsCommand.Runtime = .live(),
            emit: @escaping (String) -> Void
        ) async throws -> BundleVariantTrackAttachmentResult {
            let events = CLIEventEmitter(enabled: true, emit: emit)
            return try await execute(runtime: runtime) { events.emit(Self.cliEvent(from: $0), artifacts: Self.artifacts(from: $0)) }
        }

        func execute(
            runtime: VariantsCommand.Runtime,
            emitEvent: @escaping (VariantsCommand.VariantCallingEvent) -> Void
        ) async throws -> BundleVariantTrackAttachmentResult {
            let workflowClock = ProvenanceRunClock()
            let bundleURL = URL(fileURLWithPath: bundlePath)
            let resolvedCaller = try parseCaller()
            let advancedArguments = try parseAdvancedOptions()
            let resolvedPloidy = try parsePloidy(caller: resolvedCaller, advancedArguments: advancedArguments)
            let resolvedPlatform = try parsePlatform(caller: resolvedCaller)
            try refuseIvarOptions(caller: resolvedCaller)
            let resolvedAlignmentTrackID = try Self.resolveAlignmentTrackID(alignmentTrackID, bundleURL: bundleURL)
            let initialTrackName = normalizedOutputTrackName(fallback: resolvedCaller.displayName)
            let primerTrimAttestation = Self.resolveIvarPrimerTrimAttestation(
                bundleURL: bundleURL,
                alignmentTrackID: resolvedAlignmentTrackID,
                caller: resolvedCaller,
                explicitlyConfirmed: ivarPrimerTrimConfirmed
            )
            let effectiveIvarPrimerTrimConfirmed = primerTrimAttestation.confirmed
            let initialRequest = BundleVariantCallingRequest(
                bundleURL: bundleURL,
                alignmentTrackID: resolvedAlignmentTrackID,
                caller: resolvedCaller,
                outputTrackName: initialTrackName,
                threads: globalOptions.effectiveThreads,
                minimumAlleleFrequency: minimumAlleleFrequency,
                minimumDepth: minimumDepth,
                ivarPrimerTrimConfirmed: effectiveIvarPrimerTrimConfirmed,
                medakaModel: medakaModel,
                advancedArguments: advancedArguments,
                ivarConsensusAF: ivarConsensusAF,
                ivarMergeAFThreshold: ivarMergeAFThreshold,
                ivarBadQualityThreshold: ivarBadQualityThreshold,
                ivarIgnoreStrandBias: !ivarApplyStrandBias,
                ploidy: resolvedPloidy,
                platform: resolvedPlatform
            )

            emitSimpleEvent(event: "runStart", progress: 0.0, message: "Starting \(resolvedCaller.displayName) variant calling", caller: resolvedCaller.rawValue, emit: emitEvent)
            if let attestationMessage = primerTrimAttestation.message {
                emitSimpleEvent(event: "primerTrimAttested", progress: 0.01, message: attestationMessage, caller: resolvedCaller.rawValue, emit: emitEvent)
            }
            emitSimpleEvent(event: "preflightStart", progress: 0.02, message: "Checking bundle and alignment inputs", caller: resolvedCaller.rawValue, emit: emitEvent)

            do {
                let preflight = try await runtime.preflight(initialRequest)
                let finalTrackName = normalizedOutputTrackName(
                    fallback: "\(preflight.alignmentTrack.name) • \(resolvedCaller.displayName)"
                )
                let request = BundleVariantCallingRequest(
                    bundleURL: bundleURL,
                    alignmentTrackID: resolvedAlignmentTrackID,
                    caller: resolvedCaller,
                    outputTrackName: finalTrackName,
                    threads: globalOptions.effectiveThreads,
                    minimumAlleleFrequency: minimumAlleleFrequency,
                    minimumDepth: minimumDepth,
                    ivarPrimerTrimConfirmed: effectiveIvarPrimerTrimConfirmed,
                    medakaModel: medakaModel,
                    advancedArguments: advancedArguments,
                    ivarConsensusAF: ivarConsensusAF,
                    ivarMergeAFThreshold: ivarMergeAFThreshold,
                    ivarBadQualityThreshold: ivarBadQualityThreshold,
                    ivarIgnoreStrandBias: !ivarApplyStrandBias,
                    ploidy: resolvedPloidy,
                    platform: resolvedPlatform
                )
                emitSimpleEvent(event: "preflightComplete", progress: 0.08, message: "Preflight checks passed", caller: resolvedCaller.rawValue, emit: emitEvent)

                let stagingRoot = try ProjectTempDirectory.create(
                    prefix: "variants-",
                    contextURL: bundleURL,
                    policy: .systemOnly
                )
                defer { try? FileManager.default.removeItem(at: stagingRoot) }
                let emitterBox = VariantCallingEventEmitter(emitEvent)

                let context = VariantsCommand.CallContext(
                    stagingRoot: stagingRoot,
                    emitStageProgress: { progress, message in
                        emitterBox.emit(
                            VariantsCommand.VariantCallingEvent(
                                event: "stageProgress",
                                progress: progress,
                                message: message,
                                bundlePath: bundleURL.path,
                                variantTrackID: nil,
                                variantTrackName: nil,
                                caller: resolvedCaller.rawValue,
                                vcfPath: nil,
                                tbiPath: nil,
                                databasePath: nil,
                                importedVariantCount: nil
                            )
                        )
                    },
                    shouldCancel: { Task.isCancelled }
                )

                if resolvedCaller == .lofreq, globalOptions.effectiveThreads > 1 {
                    FileHandle.standardError.write(Data(
                        ("Note: LoFreq calls variants on one thread, whatever --threads says, because lofreq call has no "
                            + "thread option. The record names one thread.\n").utf8
                    ))
                }
                emitSimpleEvent(event: "stageStart", progress: 0.10, message: "Running caller workflow", caller: resolvedCaller.rawValue, emit: emitEvent)
                let pipelineResult = try await runtime.runPipeline(request, preflight, context).writingNotesToStandardError()
                emitSimpleEvent(event: "stageComplete", progress: 0.70, message: "Caller workflow completed", caller: resolvedCaller.rawValue, emit: emitEvent)

                emitSimpleEvent(event: "importStart", progress: 0.74, message: "Importing normalized variants into SQLite", caller: resolvedCaller.rawValue, emit: emitEvent)
                let importClock = ProvenanceRunClock()
                let importRequest = VariantSQLiteImportRequest(
                    normalizedVCFURL: pipelineResult.normalizedVCFURL,
                    outputDatabaseURL: stagingRoot.appendingPathComponent("variants.sqlite.db"),
                    sourceFile: pipelineResult.stagedVCFGZURL.lastPathComponent,
                    importProfile: .ultraLowMemory,
                    importSemantics: .viralFrequency,
                    materializeVariantInfo: true
                )
                let importResult = try await runtime.importSQLite(importRequest, context)
                let importCompletedAt = importClock.now
                emitEvent(
                    VariantsCommand.VariantCallingEvent(
                        event: "importComplete",
                        progress: 0.88,
                        message: "Imported \(importResult.variantCount) variants into SQLite",
                        bundlePath: bundleURL.path,
                        variantTrackID: nil,
                        variantTrackName: finalTrackName,
                        caller: resolvedCaller.rawValue,
                        vcfPath: pipelineResult.stagedVCFGZURL.path,
                        tbiPath: pipelineResult.stagedTabixURL.path,
                        databasePath: nil,
                        importedVariantCount: importResult.variantCount
                    )
                )

                emitSimpleEvent(event: "attachStart", progress: 0.90, message: "Attaching variant track to bundle", caller: resolvedCaller.rawValue, emit: emitEvent)
                let workflowCompletedAt = workflowClock.now
                let workflowCommand = variantCallCommand(
                    finalTrackName: finalTrackName,
                    ivarPrimerTrimConfirmed: effectiveIvarPrimerTrimConfirmed,
                    resolvedCaller: resolvedCaller
                )
                let workflowProvenance = VariantCallingWorkflowProvenance(
                    workflowName: "lungfish variants call",
                    workflowVersion: "lungfish-cli \(LungfishCLI.configuration.version)",
                    command: workflowCommand,
                    startedAt: workflowClock.startedAt,
                    completedAt: workflowCompletedAt,
                    parameters: variantCallParameters(
                        caller: resolvedCaller,
                        finalTrackName: finalTrackName,
                        advancedArguments: advancedArguments,
                        ivarPrimerTrimConfirmed: effectiveIvarPrimerTrimConfirmed
                    ),
                    steps: pipelineResult.provenanceSteps + [
                        VariantCallingProvenanceStep(
                            toolName: "lungfish variant-sqlite-import",
                            toolVersion: LungfishCLI.configuration.version,
                            command: [
                                "lungfish-internal",
                                "variant-sqlite-import",
                                "--normalized-vcf", importRequest.normalizedVCFURL.path,
                                "--output-database", importRequest.outputDatabaseURL.path,
                                "--source-file", importRequest.sourceFile ?? "",
                                "--import-profile", "ultraLowMemory",
                                "--import-semantics", "viralFrequency",
                                "--materialize-variant-info", String(importRequest.materializeVariantInfo),
                            ],
                            inputs: [ProvenanceRecorder.fileRecord(url: importRequest.normalizedVCFURL, format: .vcf, role: .input)],
                            outputs: [ProvenanceRecorder.fileRecord(url: importResult.databaseURL, role: .output)],
                            exitCode: 0,
                            wallTime: importCompletedAt.timeIntervalSince(importClock.startedAt),
                            stderr: nil,
                            startedAt: importClock.startedAt,
                            completedAt: importCompletedAt
                        )
                    ]
                )
                let attachmentRequest = BundleVariantTrackAttachmentRequest(
                    bundleURL: bundleURL,
                    alignmentTrackID: resolvedAlignmentTrackID,
                    caller: resolvedCaller,
                    outputTrackID: Self.makeTrackID(),
                    outputTrackName: finalTrackName,
                    stagedVCFGZURL: pipelineResult.stagedVCFGZURL,
                    stagedTabixURL: pipelineResult.stagedTabixURL,
                    stagedDatabaseURL: importResult.databaseURL,
                    variantCount: importResult.variantCount,
                    variantCallerVersion: pipelineResult.callerVersion,
                    variantCallerParametersJSON: pipelineResult.callerParametersJSON,
                    variantCallerCommandLine: pipelineResult.commandLine,
                    referenceStagedFASTASHA256: pipelineResult.referenceFASTASHA256,
                    workflowProvenance: workflowProvenance, workflowClock: workflowClock
                )
                let attachmentResult = try await runtime.attachTrack(attachmentRequest)
                emitEvent(
                    VariantsCommand.VariantCallingEvent(
                        event: "attachComplete",
                        progress: 0.97,
                        message: "Attached variant track \(attachmentResult.trackInfo.name)",
                        bundlePath: bundleURL.path,
                        variantTrackID: attachmentResult.trackInfo.id,
                        variantTrackName: attachmentResult.trackInfo.name,
                        caller: resolvedCaller.rawValue,
                        vcfPath: attachmentResult.finalVCFGZURL.path,
                        tbiPath: attachmentResult.finalTabixURL.path,
                        databasePath: attachmentResult.finalDatabaseURL.path,
                        importedVariantCount: attachmentResult.trackInfo.variantCount
                    )
                )
                emitEvent(
                    VariantsCommand.VariantCallingEvent(
                        event: "runComplete",
                        progress: 1.0,
                        message: "Variant calling complete",
                        bundlePath: bundleURL.path,
                        variantTrackID: attachmentResult.trackInfo.id,
                        variantTrackName: attachmentResult.trackInfo.name,
                        caller: resolvedCaller.rawValue,
                        vcfPath: attachmentResult.finalVCFGZURL.path,
                        tbiPath: attachmentResult.finalTabixURL.path,
                        databasePath: attachmentResult.finalDatabaseURL.path,
                        importedVariantCount: attachmentResult.trackInfo.variantCount,
                        provenancePath: attachmentResult.provenanceURL?.path,
                        notes: pipelineResult.notes.isEmpty ? nil : pipelineResult.notes
                    )
                )
                return attachmentResult
            } catch {
                emitEvent(
                    VariantsCommand.VariantCallingEvent(
                        event: "runFailed",
                        progress: nil,
                        message: error.localizedDescription,
                        bundlePath: bundleURL.path,
                        variantTrackID: nil,
                        variantTrackName: nil,
                        caller: resolvedCaller.rawValue,
                        vcfPath: nil,
                        tbiPath: nil,
                        databasePath: nil,
                        importedVariantCount: nil
                    )
                )
                throw error
            }
        }

        private static func makeTrackID() -> String {
            "vc-\(UUID().uuidString.lowercased())"
        }

        private func parseCaller() throws -> ViralVariantCaller {
            guard let value = ViralVariantCaller(rawValue: caller.lowercased()) else {
                throw ValidationError("Unknown caller: \(caller)")
            }
            return value
        }

        private func parseAdvancedOptions() throws -> [String] {
            do {
                return try AdvancedCommandLineOptions.parse(advancedOptions)
            } catch {
                throw ValidationError(error.localizedDescription)
            }
        }

        /// `--platform` applies to the long-read callers, which choose a
        /// model by it; the others infer nothing from it and would silently
        /// ignore it, so it is refused there.
        private func parsePlatform(caller: ViralVariantCaller) throws -> VariantCallingPlatform? {
            guard let platform else { return nil }
            guard caller == .medaka || caller == .clair3 else {
                throw ValidationError("--platform applies only to --caller medaka or clair3; \(caller.displayName) does not choose a model by platform.")
            }
            guard let resolved = VariantCallingPlatform(cliValue: platform) else {
                throw ValidationError("--platform must be one of ont, hifi, ilmn (or nanopore, pacbio, illumina), not '\(platform)'.")
            }
            return resolved
        }

        /// The four iVar options belong to `--caller ivar`. LoFreq, bcftools, Medaka and Clair3 never read them, so a value
        /// typed for one of them did nothing and said nothing. Each is refused there, as `--ploidy` and `--platform` are.
        private func refuseIvarOptions(caller: ViralVariantCaller) throws {
            guard caller != .ivar else { return }
            let typed: [String] = [
                (ivarConsensusAFOption != nil, "--ivar-consensus-af"),
                (ivarMergeAFThresholdOption != nil, "--ivar-merge-af-threshold"),
                (ivarBadQualityThresholdOption != nil, "--ivar-bad-quality-threshold"),
                (ivarApplyStrandBias, "--ivar-no-ignore-strand-bias"),
            ].filter { $0.0 }.map { $0.1 }
            guard !typed.isEmpty else { return }
            throw ValidationError(
                "Only --caller ivar reads \(typed.joined(separator: ", ")). "
                    + "\(caller.displayName) does not, so remove \(typed.count == 1 ? "it" : "them") or choose --caller ivar.")
        }

        /// `--ploidy` applies to bcftools alone and must not also arrive
        /// through `--extra-args`, where it would compete with the dedicated
        /// flag (the dialog's Ploidy setting reaches here as `--ploidy`).
        private func parsePloidy(
            caller: ViralVariantCaller,
            advancedArguments: [String]
        ) throws -> VariantCallingPloidy? {
            if caller == .bcftools, VariantCallingPloidy.extraArgumentsSetPloidy(advancedArguments) {
                throw ValidationError(VariantCallingPloidy.reservedExtraArgumentMessage)
            }
            guard let ploidy else { return nil }
            guard caller == .bcftools else {
                throw ValidationError("--ploidy applies only to --caller bcftools; \(caller.displayName) reports allele fractions rather than genotypes.")
            }
            guard let value = VariantCallingPloidy(rawValue: ploidy) else {
                throw ValidationError("--ploidy must be 1 (haploid) or 2 (diploid), not \(ploidy).")
            }
            return value
        }

        private func normalizedOutputTrackName(fallback: String) -> String {
            let trimmed = outputTrackName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? fallback : trimmed
        }

        /// iVar's primer-trim attestation: the `--ivar-primer-trimmed` flag
        /// when given, else the primer-trim provenance sidecar Lungfish
        /// writes next to a track it trimmed (`PrimerTrimProvenanceLoader`),
        /// which is what ticks the Call Variants dialog's box automatically.
        /// Returns the effective confirmation and, when the sidecar supplied
        /// it, the same sentence the dialog shows. Other callers pass the
        /// flag through untouched.
        static func resolveIvarPrimerTrimAttestation(
            bundleURL: URL,
            alignmentTrackID: String,
            caller: ViralVariantCaller,
            explicitlyConfirmed: Bool
        ) -> (confirmed: Bool, message: String?) {
            guard caller == .ivar, !explicitlyConfirmed else {
                return (explicitlyConfirmed, nil)
            }
            guard let manifest = try? BundleManifest.load(from: bundleURL),
                  let track = manifest.alignments.first(where: { $0.id == alignmentTrackID }),
                  let bamPath = try? ReferenceBundle(url: bundleURL, manifest: manifest).resolveAlignmentPath(track) else {
                return (false, nil)
            }
            guard let provenance = PrimerTrimProvenanceLoader.load(forBAMAt: URL(fileURLWithPath: bamPath)) else {
                return (false, nil)
            }
            return (true, provenance.autoConfirmationMessage)
        }

        /// The command line the record names. The iVar options are written only for an iVar
        /// run, because LoFreq, bcftools, Medaka and Clair3 never read them.
        private func variantCallCommand(
            finalTrackName: String,
            ivarPrimerTrimConfirmed: Bool,
            resolvedCaller: ViralVariantCaller
        ) -> [String] {
            var command = [
                CLICommandIdentity.executableName,
                "variants",
                "call",
                "--bundle", bundlePath,
                "--alignment-track", alignmentTrackID,
                "--caller", caller,
                "--name", finalTrackName,
                "--threads", String(globalOptions.effectiveThreads)
            ]
            if resolvedCaller == .ivar {
                command.append(contentsOf: [
                    "--ivar-consensus-af", String(ivarConsensusAF),
                    "--ivar-merge-af-threshold", String(ivarMergeAFThreshold),
                    "--ivar-bad-quality-threshold", String(ivarBadQualityThreshold)
                ])
            }
            command.append(contentsOf: ["--format", globalOptions.outputFormat.rawValue])
            if let minimumAlleleFrequency {
                command.append(contentsOf: ["--min-af", String(minimumAlleleFrequency)])
            }
            if let minimumDepth {
                command.append(contentsOf: ["--min-depth", String(minimumDepth)])
            }
            if ivarPrimerTrimConfirmed {
                command.append("--ivar-primer-trimmed")
            }
            if let medakaModel {
                command.append(contentsOf: ["--medaka-model", medakaModel])
            }
            if resolvedCaller == .ivar, ivarApplyStrandBias {
                command.append("--ivar-no-ignore-strand-bias")
            }
            if let ploidy {
                command.append(contentsOf: ["--ploidy", String(ploidy)])
            }
            if let platform {
                command.append(contentsOf: ["--platform", platform])
            }
            if !advancedOptions.isEmpty {
                command.append(contentsOf: ["--extra-args", advancedOptions])
            }
            if globalOptions.quiet {
                command.append("--quiet")
            }
            return command
        }

        private func variantCallParameters(
            caller: ViralVariantCaller,
            finalTrackName: String,
            advancedArguments: [String],
            ivarPrimerTrimConfirmed: Bool
        ) -> [String: String] {
            // The iVar settings are entries of an iVar run's record only, as ploidy is of a bcftools run's.
            func ivarOnly(_ value: String) -> String {
                caller == .ivar ? value : "not-applicable"
            }
            return [
                "bundlePath": URL(fileURLWithPath: bundlePath).standardizedFileURL.path,
                "alignmentTrackID": alignmentTrackID,
                "caller": caller.rawValue,
                "outputTrackName": finalTrackName,
                "threads": caller == .lofreq ? "1" : String(globalOptions.effectiveThreads),
                "minimumAlleleFrequency": minimumAlleleFrequency.map { String($0) } ?? "caller-default",
                "minimumDepth": minimumDepth.map { String($0) } ?? "caller-default",
                "ivarPrimerTrimConfirmed": String(ivarPrimerTrimConfirmed),
                "medakaModel": medakaModel ?? "",
                "advancedArguments": advancedArguments.joined(separator: " "),
                "extraArgs": AdvancedCommandLineOptions.join(advancedArguments),
                "ivarConsensusAF": ivarOnly(String(ivarConsensusAF)),
                "ivarMergeAFThreshold": ivarOnly(String(ivarMergeAFThreshold)),
                "ivarBadQualityThreshold": ivarOnly(String(ivarBadQualityThreshold)),
                "ivarIgnoreStrandBias": ivarOnly(String(!ivarApplyStrandBias)),
                "ploidy": caller == .bcftools ? (ploidy.map { String($0) } ?? "derived-from-bundle") : "not-applicable",
                "platform": (caller == .medaka || caller == .clair3) ? (platform ?? "derived-from-read-groups") : "not-applicable",
                "outputFormat": globalOptions.outputFormat.rawValue,
                "quiet": String(globalOptions.quiet),
                "containerRuntime": "none"
            ]
        }

        private func emitSimpleEvent(
            event: String,
            progress: Double?,
            message: String,
            caller: String,
            emit: (VariantsCommand.VariantCallingEvent) -> Void
        ) {
            emit(
                VariantsCommand.VariantCallingEvent(
                    event: event,
                    progress: progress,
                    message: message,
                    bundlePath: bundlePath,
                    variantTrackID: nil,
                    variantTrackName: nil,
                    caller: caller,
                    vcfPath: nil,
                    tbiPath: nil,
                    databasePath: nil,
                    importedVariantCount: nil
                )
            )
        }

        /// Maps a step onto the shared `CLIEvent` schema. The completion folds the files into `outputs`
        /// in the fixed order `[databasePath, vcfPath, tbiPath]`, which a version 1 runner reads by
        /// place, and the track into a `"trackID=… trackName=…"` message.
        private static func cliEvent(from event: VariantsCommand.VariantCallingEvent) -> CLIEvent {
            switch event.event {
            case "runStart":
                return .start(message: event.message)
            case "stageProgress":
                return .progress(fraction: event.progress ?? 0, message: event.message)
            case "importComplete":
                return .log(level: .info, message: event.message)
            case "attachComplete":
                let trackID = event.variantTrackID ?? ""
                let trackName = event.variantTrackName ?? ""
                return .log(level: .info, message: "trackID=\(trackID) trackName=\(trackName): \(event.message)")
            case "runComplete":
                let outputs = [event.databasePath, event.vcfPath, event.tbiPath].compactMap { $0 }
                let trackID = event.variantTrackID ?? ""
                let trackName = event.variantTrackName ?? ""
                return .complete(outputs: outputs, message: "trackID=\(trackID) trackName=\(trackName)" + ViralVariantCallingPipelineResult.completionSuffix(notes: event.notes ?? []))
            case "runFailed":
                return .failed(message: event.message, detail: nil)
            default:
                // runStart handled above; every other named step (preflightStart,
                // preflightComplete, stageStart, stageComplete, importStart,
                // attachStart) is a plain progress narration line.
                return .log(level: .info, message: event.message)
            }
        }

        /// The typed artifacts of the completion, in the order of `outputs`, which a version 2 runner reads
        /// by role. Each names the record of the run. Every other step carries none.
        private static func artifacts(from event: VariantsCommand.VariantCallingEvent) -> [CLIEventArtifact] {
            guard event.event == "runComplete",
                  let database = event.databasePath, let vcf = event.vcfPath, let tbi = event.tbiPath else {
                return []
            }
            let record = event.provenancePath
            return [
                CLIEventArtifact(kind: "variant-database", path: database, role: CLIEventArtifact.Role.variantsDatabase, provenancePath: record),
                CLIEventArtifact(kind: FormatIdentifier.vcf.id, path: vcf, role: CLIEventArtifact.Role.variants, provenancePath: record),
                CLIEventArtifact(kind: FormatIdentifier.tbi.id, path: tbi, role: CLIEventArtifact.Role.variantsIndex, provenancePath: record),
            ]
        }
    }
}

private final class VariantCallingEventEmitter: @unchecked Sendable {
    let emit: (VariantsCommand.VariantCallingEvent) -> Void

    init(_ emit: @escaping (VariantsCommand.VariantCallingEvent) -> Void) {
        self.emit = emit
    }
}