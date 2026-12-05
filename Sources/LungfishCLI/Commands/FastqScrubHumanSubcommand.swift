// FastqScrubHumanSubcommand.swift - CLI subcommand to remove human reads from FASTQ
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow
import LungfishPortable

struct ScrubHumanProvenanceFile: Sendable {
    let url: URL
    let format: FileFormat?
    let role: FileRole
}

struct ScrubHumanInvocationRecord: Sendable {
    let tool: NativeTool
    let argv: [String]
    let inputs: [ScrubHumanProvenanceFile]
    let outputs: [ScrubHumanProvenanceFile]
    let exitCode: Int32
    let wallTime: TimeInterval
    let stderr: String
    let startedAt: Date
    let completedAt: Date
}

struct FastqScrubHumanSubcommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "scrub-human",
        abstract: "Remove human reads from FASTQ"
    )

    @Argument(help: "Input FASTQ file or .lungfishfastq bundle")
    var input: String

    @OptionGroup var output: GzipOutputOptions

    @Option(name: .customLong("database-id"), help: "Human read removal database identifier")
    var databaseID: String

    @Flag(
        name: .customLong("remove-reads"),
        help: "Deprecated compatibility flag; ignored because Deacon always removes matched reads"
    )
    var compatibilityRemoveReads: Bool = false

    @OptionGroup var pairing: FASTQPairingOptions
    @OptionGroup var timeLimit: TimeLimitOptions

    func run() async throws {
        try await timeLimit.scope { try await runUnderLimit() }
    }

    private func runUnderLimit() async throws {
        let resolvedInput = try await FASTQSubcommandInput.resolve(input, operationName: "scrub-human", output: output)
        defer { resolvedInput.cleanup() }
        let inputURL = resolvedInput.executionURL
        _ = compatibilityRemoveReads

        // Resolve pairing against the original input (bundle metadata lives
        // next to it, not next to the decompressed scratch copy). Deacon is
        // handed R1/R2 for interleaved input so it drops both mates of a
        // human fragment; run on one file it would judge each mate alone. A
        // file that mixes merged reads with pairs runs as single reads: the
        // reformat split pairs by position and would mis-pair it.
        let pairingDecision = pairing.resolvePairing(inputURL: inputURL, metadataFrom: resolvedInput.pairingMetadataURL)
        let isInterleaved = pairingDecision.pairAware

        let runner = NativeToolRunner.shared
        let resolvedDatabaseID = Self.canonicalHumanReadRemovalDatabaseID(for: databaseID)
        let dbPath = try await DatabaseRegistry.shared.requiredDatabasePath(for: resolvedDatabaseID)
        let outputURL = URL(fileURLWithPath: output.output)
        let shouldCompressOutput = output.compress || outputURL.pathExtension.lowercased() == "gz"
        let workspace = outputURL.deletingLastPathComponent()
        let threads = ProcessInfo.processInfo.activeProcessorCount
        let runClock = ProvenanceRunClock()
        var invocations: [ScrubHumanInvocationRecord] = []

        var decompressedInput: URL? = nil
        let scrubInputURL: URL
        if inputURL.pathExtension.lowercased() == "gz" {
            let tmp = workspace.appendingPathComponent("scrub-human-input-\(UUID().uuidString).fastq")
            let pigzArguments = ["-d", "-c", inputURL.path]
            let stepClock = ProvenanceRunClock()
            let pigzResult = try await runner.runWithFileOutput(
                .pigz,
                arguments: pigzArguments,
                outputFile: tmp
            )
            invocations.append(Self.invocationRecord(
                tool: .pigz,
                result: pigzResult,
                runClock: stepClock,
                inputs: [.init(url: inputURL, format: .fastq, role: .input)],
                outputs: [.init(url: tmp, format: .fastq, role: .output)]
            ))
            guard pigzResult.isSuccess else {
                throw FastqDeaconRiboSubcommand.toolFailure(
                    step: "Decompressing the input", tool: "pigz", stderr: pigzResult.stderr, exitCode: pigzResult.exitCode
                )
            }
            scrubInputURL = tmp
            decompressedInput = tmp
        } else {
            scrubInputURL = inputURL
        }
        defer {
            if let decompressedInput {
                try? FileManager.default.removeItem(at: decompressedInput)
            }
        }

        let plainOutputURL = shouldCompressOutput
            ? workspace.appendingPathComponent("scrub-human-output-\(UUID().uuidString).fastq")
            : outputURL
        var finished = false
        defer {
            if shouldCompressOutput { try? FileManager.default.removeItem(at: plainOutputURL) }
            // A run that stopped, by the time limit, Cancel or a failure, leaves no partial FASTQ at the requested path.
            if !finished { try? FileManager.default.removeItem(at: outputURL) }
        }

        if isInterleaved {
            let inputR1 = workspace.appendingPathComponent("scrub-human-input-\(UUID().uuidString)-R1.fastq")
            let inputR2 = workspace.appendingPathComponent("scrub-human-input-\(UUID().uuidString)-R2.fastq")
            let outputR1 = workspace.appendingPathComponent("scrub-human-output-\(UUID().uuidString)-R1.fastq")
            let outputR2 = workspace.appendingPathComponent("scrub-human-output-\(UUID().uuidString)-R2.fastq")
            defer {
                try? FileManager.default.removeItem(at: inputR1)
                try? FileManager.default.removeItem(at: inputR2)
                try? FileManager.default.removeItem(at: outputR1)
                try? FileManager.default.removeItem(at: outputR2)
            }

            invocations.append(try await Self.deinterleaveFASTQ(
                inputFASTQ: scrubInputURL,
                outputR1: inputR1,
                outputR2: inputR2,
                runner: runner
            ))
            invocations.append(try await Self.runDeaconFilter(
                inputR1: inputR1,
                inputR2: inputR2,
                outputR1: outputR1,
                outputR2: outputR2,
                databasePath: dbPath,
                threads: threads,
                runner: runner
            ))
            invocations.append(try await Self.interleaveFASTQ(
                inputR1: outputR1,
                inputR2: outputR2,
                outputFASTQ: plainOutputURL,
                runner: runner
            ))
        } else {
            invocations.append(try await Self.runDeaconFilter(
                inputFASTQ: scrubInputURL,
                outputFASTQ: plainOutputURL,
                databasePath: dbPath,
                threads: threads,
                runner: runner
            ))
        }

        if shouldCompressOutput {
            let pigzArguments = ["-p", "\(threads)", "-c", plainOutputURL.path]
            let stepClock = ProvenanceRunClock()
            let compressionResult = try await runner.runWithFileOutput(
                .pigz,
                arguments: pigzArguments,
                outputFile: outputURL
            )
            invocations.append(Self.invocationRecord(
                tool: .pigz,
                result: compressionResult,
                runClock: stepClock,
                inputs: [.init(url: plainOutputURL, format: .fastq, role: .input)],
                outputs: [.init(url: outputURL, format: .fastq, role: .output)]
            ))
            guard compressionResult.isSuccess else {
                throw FastqDeaconRiboSubcommand.toolFailure(
                    step: "Compressing the output", tool: "pigz", stderr: compressionResult.stderr, exitCode: compressionResult.exitCode
                )
            }
        }

        var cliArguments = ["scrub-human", resolvedInput.originalURL.path, "--output", output.output, "--database-id", databaseID]
        if compatibilityRemoveReads {
            cliArguments.append("--remove-reads")
        }
        cliArguments += pairing.cliArguments
        cliArguments += timeLimit.argumentWords
        if output.force {
            cliArguments.append("--force")
        }
        if output.compress {
            cliArguments.append("--compress")
        }
        let options = Self.provenanceOptionMaps(
            inputURL: resolvedInput.originalURL,
            outputURL: outputURL,
            databaseID: databaseID,
            resolvedDatabaseID: resolvedDatabaseID,
            databasePath: dbPath,
            removeReadsCompatibilityFlag: compatibilityRemoveReads,
            pairing: pairing.pairing.rawValue,
            resolvedInterleaved: isInterleaved,
            resolvedReadLayout: pairingDecision.layout.rawValue,
            resolvedReadLayoutReason: pairingDecision.resolution.reason,
            resolvedReadLayoutScan: pairingDecision.resolution.recordedScan(of: inputURL),
            force: output.force,
            compress: output.compress,
            resolvedCompressOutput: shouldCompressOutput,
            threads: threads,
            timeLimitMinutes: timeLimit.minutes
        )
        try await recordProvenance(
            explicitOptions: options.explicit,
            defaultOptions: options.defaults,
            resolvedOptions: options.resolved,
            command: [CLICommandIdentity.executableName, "fastq"] + cliArguments,
            inputRecords: try resolvedInput.inputRecords(),
            materializationSteps: try resolvedInput.materializationSteps(),
            outputURL: outputURL,
            dbPath: dbPath,
            startedAt: runClock.startedAt,
            endedAt: runClock.now,
            invocations: invocations
        )
        finished = true
    }

    private func recordProvenance(
        explicitOptions: [String: ParameterValue],
        defaultOptions: [String: ParameterValue],
        resolvedOptions: [String: ParameterValue],
        command: [String],
        inputRecords: [FileRecord],
        materializationSteps: [ProvenanceStep],
        outputURL: URL,
        dbPath: URL,
        startedAt: Date,
        endedAt: Date,
        invocations: [ScrubHumanInvocationRecord]
    ) async throws {
        let output = ProvenanceFileDescriptor(fileRecord: ProvenanceRecorder.fileRecord(url: outputURL, format: .fastq, role: .output))
        var files = inputRecords.map { ProvenanceFileDescriptor(fileRecord: $0) }
        files += provenanceRecords(for: dbPath, role: .reference).map { ProvenanceFileDescriptor(fileRecord: $0) }
        files.append(output)

        var steps: [ProvenanceStep] = materializationSteps
        files += materializationSteps.flatMap { $0.inputs + $0.outputs }
        for invocation in invocations {
            let inputDescriptors = Self.descriptors(for: invocation.inputs)
            let outputDescriptors = Self.descriptors(for: invocation.outputs)
            files += inputDescriptors + outputDescriptors
            let toolVersion = await NativeToolRunner.shared.getToolVersion(invocation.tool) ?? "unknown"
            steps.append(ProvenanceStep(
                toolName: invocation.tool.rawValue,
                toolVersion: toolVersion,
                argv: invocation.argv,
                inputs: inputDescriptors,
                outputs: outputDescriptors,
                exitStatus: Int(invocation.exitCode),
                wallTimeSeconds: invocation.wallTime,
                stderr: Self.normalizedStderr(invocation.stderr),
                startedAt: invocation.startedAt,
                completedAt: invocation.completedAt
            ))
        }

        let envelope = ProvenanceEnvelope(
            workflowName: "lungfish fastq scrub-human",
            workflowVersion: WorkflowRun.currentAppVersion,
            toolName: "lungfish fastq scrub-human",
            toolVersion: WorkflowRun.currentAppVersion,
            argv: command,
            options: ProvenanceOptions(
                explicit: explicitOptions,
                defaults: defaultOptions,
                resolvedDefaults: resolvedOptions
            ),
            runtimeIdentity: ProvenanceRuntimeIdentity(),
            files: Self.deduplicated(files),
            output: output,
            outputs: [output],
            steps: steps,
            wallTimeSeconds: endedAt.timeIntervalSince(startedAt),
            exitStatus: 0,
            stderr: nil
        )
        let writer = ProvenanceWriter()
        try writer.write(envelope, to: outputURL.deletingLastPathComponent())
        try writer.write(envelope.focusedOnOutput(output), toSidecar: ProvenanceRecorder.fileSidecarURL(for: outputURL))
    }
}

extension FastqScrubHumanSubcommand {
    struct ProvenanceOptionMaps {
        let explicit: [String: ParameterValue]
        let defaults: [String: ParameterValue]
        let resolved: [String: ParameterValue]
    }

    static func canonicalHumanReadRemovalDatabaseID(for requestedID: String) -> String {
        let canonical = DatabaseRegistry.canonicalDatabaseID(for: requestedID)
        if canonical == HumanScrubberDatabaseInstaller.databaseID {
            return DeaconPanhumanDatabaseInstaller.databaseID
        }
        return canonical
    }

    static func provenanceOptionMaps(
        inputURL: URL,
        outputURL: URL,
        databaseID: String,
        resolvedDatabaseID: String,
        databasePath: URL,
        removeReadsCompatibilityFlag: Bool,
        pairing: String = "auto",
        resolvedInterleaved: Bool = false,
        resolvedReadLayout: String = FASTQInputLayout.singleEnd.rawValue,
        resolvedReadLayoutReason: String? = nil,
        resolvedReadLayoutScan: FASTQReadLayoutClassification? = nil,
        force: Bool,
        compress: Bool,
        resolvedCompressOutput: Bool,
        threads: Int,
        timeLimitMinutes: Int? = nil
    ) -> ProvenanceOptionMaps {
        var explicit: [String: ParameterValue] = [
            "input": .file(inputURL),
            "output": .file(outputURL),
            "databaseID": .string(databaseID)
        ]
        if removeReadsCompatibilityFlag {
            explicit["removeReadsCompatibilityFlag"] = .boolean(true)
        }
        if pairing != "auto" {
            explicit["pairing"] = .string(pairing)
        }
        if force {
            explicit["force"] = .boolean(true)
        }
        if compress {
            explicit["compress"] = .boolean(true)
        }
        if let timeLimitMinutes {
            explicit[AnalysisTimeLimit.recordKey] = .integer(timeLimitMinutes)
        }

        let defaults: [String: ParameterValue] = [
            "removeReadsCompatibilityFlag": .boolean(false),
            "pairing": .string("auto"),
            "force": .boolean(false),
            "compress": .boolean(false)
        ]
        var effective: [String: ParameterValue] = [
            "input": .file(inputURL),
            "output": .file(outputURL),
            "databaseID": .string(databaseID),
            "resolvedDatabaseID": .string(resolvedDatabaseID),
            "databasePath": .file(databasePath),
            "removeReadsCompatibilityFlag": .boolean(removeReadsCompatibilityFlag),
            "pairing": .string(pairing),
            "interleaved": .boolean(resolvedInterleaved),
            "readLayout": .string(resolvedReadLayout),
            "readLayoutReason": resolvedReadLayoutReason.map(ParameterValue.string) ?? .null,
            "force": .boolean(force),
            "compress": .boolean(compress),
            "resolvedCompressOutput": .boolean(resolvedCompressOutput),
            "threads": .integer(threads)
        ]
        effective.merge(FASTQReadLayoutClassification.scanProvenanceParameters(of: resolvedReadLayoutScan)) { current, _ in current }
        if let timeLimitMinutes {
            effective[AnalysisTimeLimit.recordKey] = .integer(timeLimitMinutes)
        }

        return ProvenanceOptionMaps(
            explicit: explicit,
            defaults: defaults,
            resolved: CLIProvenanceSupport.resolvedOptions(
                explicit: explicit,
                defaults: defaults,
                resolved: effective
            )
        )
    }
}

// The steps are internal so that a test can run each with a stand-in for the tool (FASTQ-SCRUB-RIBO-STDERR-WORDS).
extension FastqScrubHumanSubcommand {
    static func deinterleaveFASTQ(
        inputFASTQ: URL,
        outputR1: URL,
        outputR2: URL,
        runner: NativeToolRunner
    ) async throws -> ScrubHumanInvocationRecord {
        let env = await bbToolsEnvironment(runner: runner)
        let stepClock = ProvenanceRunClock()
        let result = try await BBToolsPairArguments.runDeinterleave(
            input: inputFASTQ.path, out1: outputR1.path, out2: outputR2.path,
            run: { try await runner.run(.reformat, arguments: $0, environment: env, timeout: AnalysisTimeLimit.launchTimeout) },
            failureWords: { $0.isSuccess ? nil : $0.stderr }
        ).outcome
        let record = invocationRecord(
            tool: .reformat,
            result: result,
            runClock: stepClock,
            inputs: [.init(url: inputFASTQ, format: .fastq, role: .input)],
            outputs: [
                .init(url: outputR1, format: .fastq, role: .output),
                .init(url: outputR2, format: .fastq, role: .output),
            ]
        )
        guard result.isSuccess else {
            throw FastqDeaconRiboSubcommand.toolFailure(
                step: "Splitting the interleaved reads into R1 and R2", tool: "BBTools reformat", stderr: result.stderr,
                exitCode: result.exitCode
            )
        }
        return record
    }

    static func interleaveFASTQ(
        inputR1: URL,
        inputR2: URL,
        outputFASTQ: URL,
        runner: NativeToolRunner
    ) async throws -> ScrubHumanInvocationRecord {
        let env = await bbToolsEnvironment(runner: runner)
        let arguments = BBToolsPairArguments.interleave(
            r1: inputR1.path, r2: inputR2.path, output: outputFASTQ.path)
        let stepClock = ProvenanceRunClock()
        let result = try await runner.run(
            .reformat,
            arguments: arguments,
            environment: env,
            timeout: AnalysisTimeLimit.launchTimeout
        )
        let record = invocationRecord(
            tool: .reformat,
            result: result,
            runClock: stepClock,
            inputs: [
                .init(url: inputR1, format: .fastq, role: .input),
                .init(url: inputR2, format: .fastq, role: .input),
            ],
            outputs: [.init(url: outputFASTQ, format: .fastq, role: .output)]
        )
        guard result.isSuccess else {
            throw FastqDeaconRiboSubcommand.toolFailure(
                step: "Joining the filtered mates into one file", tool: "BBTools reformat", stderr: result.stderr,
                exitCode: result.exitCode
            )
        }
        return record
    }

    static func runDeaconFilter(
        inputFASTQ: URL,
        outputFASTQ: URL,
        databasePath: URL,
        threads: Int,
        runner: NativeToolRunner
    ) async throws -> ScrubHumanInvocationRecord {
        let arguments = [
            "filter",
            "-d", databasePath.path,
            inputFASTQ.path,
            "-o", outputFASTQ.path,
            "-t", "\(threads)",
        ]
        let stepClock = ProvenanceRunClock()
        let result = try await runner.run(
            .deacon,
            arguments: arguments,
            timeout: AnalysisTimeLimit.launchTimeout
        )
        let record = invocationRecord(
            tool: .deacon,
            result: result,
            runClock: stepClock,
            inputs: [
                .init(url: inputFASTQ, format: .fastq, role: .input),
                .init(url: databasePath, format: nil, role: .reference),
            ],
            outputs: [.init(url: outputFASTQ, format: .fastq, role: .output)]
        )
        guard result.isSuccess else {
            throw FastqDeaconRiboSubcommand.toolFailure(
                step: "The human read filter", tool: "Deacon", stderr: result.stderr, exitCode: result.exitCode
            )
        }
        return record
    }

    static func runDeaconFilter(
        inputR1: URL,
        inputR2: URL,
        outputR1: URL,
        outputR2: URL,
        databasePath: URL,
        threads: Int,
        runner: NativeToolRunner
    ) async throws -> ScrubHumanInvocationRecord {
        let arguments = [
            "filter",
            "-d", databasePath.path,
            inputR1.path,
            inputR2.path,
            "-o", outputR1.path,
            "-O", outputR2.path,
            "-t", "\(threads)",
        ]
        let stepClock = ProvenanceRunClock()
        let result = try await runner.run(
            .deacon,
            arguments: arguments,
            timeout: AnalysisTimeLimit.launchTimeout
        )
        let record = invocationRecord(
            tool: .deacon,
            result: result,
            runClock: stepClock,
            inputs: [
                .init(url: inputR1, format: .fastq, role: .input),
                .init(url: inputR2, format: .fastq, role: .input),
                .init(url: databasePath, format: nil, role: .reference),
            ],
            outputs: [
                .init(url: outputR1, format: .fastq, role: .output),
                .init(url: outputR2, format: .fastq, role: .output),
            ]
        )
        guard result.isSuccess else {
            throw FastqDeaconRiboSubcommand.toolFailure(
                step: "The human read filter", tool: "Deacon", stderr: result.stderr, exitCode: result.exitCode
            )
        }
        return record
    }

    static func invocationRecord(
        tool: NativeTool,
        result: NativeToolResult,
        runClock: ProvenanceRunClock,
        inputs: [ScrubHumanProvenanceFile],
        outputs: [ScrubHumanProvenanceFile]
    ) -> ScrubHumanInvocationRecord {
        ScrubHumanInvocationRecord(
            tool: tool,
            argv: result.arguments,
            inputs: inputs,
            outputs: outputs,
            exitCode: result.exitCode,
            wallTime: runClock.elapsed,
            stderr: result.stderr,
            startedAt: runClock.startedAt,
            completedAt: runClock.now
        )
    }

    static func descriptors(for files: [ScrubHumanProvenanceFile]) -> [ProvenanceFileDescriptor] {
        files.flatMap { file in
            provenanceRecords(for: file.url, format: file.format, role: file.role)
                .map { ProvenanceFileDescriptor(fileRecord: $0) }
        }
    }

    static func deduplicated(_ files: [ProvenanceFileDescriptor]) -> [ProvenanceFileDescriptor] {
        var seen = Set<String>()
        var result: [ProvenanceFileDescriptor] = []
        for file in files {
            let key = "\(file.role.rawValue)\u{0}\(file.path)"
            if seen.insert(key).inserted {
                result.append(file)
            }
        }
        return result
    }
}

extension FastqScrubHumanSubcommand {
    /// A scrubber call's stderr as its provenance step keeps it. Surrounding
    /// whitespace goes, a blank stderr is dropped, and a long one keeps the whole
    /// lines within its first 2,048 and last 8,192 characters through
    /// ``ProvenanceStderr``.
    static func normalizedStderr(_ stderr: String) -> String? {
        let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return ProvenanceStderr.truncated(trimmed)
    }
}
