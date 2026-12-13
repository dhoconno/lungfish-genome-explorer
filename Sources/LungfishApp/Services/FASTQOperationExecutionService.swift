import Foundation
import LungfishCore
import LungfishKit
import LungfishIO
import LungfishOperations
import LungfishWorkflow
import Synchronization

struct FASTQCLIInvocation: Sendable, Equatable {
    let subcommand: String
    let arguments: [String]

    /// The words after `lungfish-cli`, the subcommand's words and then the arguments. The runner
    /// launches exactly these, and the row's command spells them
    /// (`FASTQOperationCLIInvocationBuilder.commandLine(for:)`), so a subcommand of several words
    /// reaches the CLI as several words (2.8 D1).
    var argv: [String] {
        subcommand.split(whereSeparator: \.isWhitespace).map(String.init) + arguments
    }

    /// The leaf command this runs, the shortest run of the first words of ``argv`` that is a row of
    /// `CLIEventContractTable`, or nil. A leaf has no subcommands, so no row's path starts another's.
    var leaf: String? {
        var path = ""
        for word in argv.prefix(Self.deepestLeaf) {
            path = path.isEmpty ? word : path + " " + word
            if CLIEventContractTable.entries[path] != nil { return path }
        }
        return nil
    }

    /// The stream that carries the leaf's `CLIEvent` lines, the channel its row names (2.8 D3), or
    /// nil when the row names no events.
    var eventChannel: CLIEventContract.Channel? {
        guard let leaf, case let .events(_, channel)? = CLIEventContractTable.entries[leaf] else { return nil }
        return channel
    }

    /// The most words in a leaf's path.
    private static let deepestLeaf = CLIEventContractTable.entries.keys.map { $0.split(separator: " ").count }.max() ?? 0
}

struct FASTQCLIExecutionResult: Sendable, Equatable {
    let outputURLs: [URL]
}

typealias FASTQOperationProgressHandler = @Sendable (Double, String) -> Void
typealias FASTQOperationLogHandler = @Sendable (OperationLogLevel, String) -> Void

struct FASTQCLIProgressEvent: Sendable, Equatable {
    let progress: Double
    let message: String

    static func parse(_ line: String) throws -> FASTQCLIProgressEvent? {
        guard let event = try? CLIEventLineDecoder().decode(line: line) else { return nil }
        switch event {
        case let .progress(fraction, message):
            return FASTQCLIProgressEvent(progress: fraction, message: message)
        case let .start(message), let .log(_, message):
            // Activity is useful even when the tool has no measurable denominator.
            // The legacy callback's fraction is unspecified, not measured progress.
            return FASTQCLIProgressEvent(progress: 0, message: message)
        case .output, .complete, .failed, .waiting:
            return nil
        }
    }
}

/// Reads the lines of one dialog run of `lungfish-cli`. It decodes `CLIEvent` lines on the stream
/// the leaf's row names and on no other, and keeps the CLI's `failed` event for the failure summary.
/// Any other line that is not blank is the CLI's own words, such as the summary of a demultiplex, and goes to
/// `deliverPlain` as it stands (DEMUX-LOG-DROPS-CLI-PLAIN-LINES).
private final class FASTQCLIRunReader: Sendable {
    private let eventChannel: CLIEventContract.Channel?
    private let deliver: @Sendable (CLIEvent) -> Void
    private let deliverPlain: @Sendable (String) -> Void
    private let decoder = CLIEventLineDecoder()
    private let failure = Mutex<String?>(nil)

    init(
        eventChannel: CLIEventContract.Channel?,
        deliver: @escaping @Sendable (CLIEvent) -> Void,
        deliverPlain: @escaping @Sendable (String) -> Void
    ) {
        self.eventChannel = eventChannel
        self.deliver = deliver
        self.deliverPlain = deliverPlain
    }

    /// Reads one line the CLI wrote on `channel`.
    func read(_ line: String, on channel: CLIEventContract.Channel) {
        guard channel == eventChannel, let event = try? decoder.decode(line: line) else {
            if !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { deliverPlain(line) }
            return
        }
        if case let .failed(message, detail) = event {
            failure.withLock { $0 = detail.map { $0.isEmpty ? message : "\(message): \($0)" } ?? message }
        }
        deliver(event)
    }

    /// The text a failed run reports, the CLI's own `failed` event when it sent one, else the lines
    /// of standard error that are not events, else all of standard error.
    func failureSummary(standardError: String) -> String {
        if let failure = failure.withLock({ $0 }) { return failure }
        let lines = standardError.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        let plain = (eventChannel == .standardError ? lines.filter { (try? decoder.decode(line: $0)) == nil } : lines)
            .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return plain.isEmpty ? standardError : plain
    }
}

struct FASTQOperationExecutionResult: Sendable, Equatable {
    let resolvedRequest: FASTQOperationLaunchRequest
    let executedInvocations: [FASTQCLIInvocation]
    let importedURLs: [URL]
    let groupedContainerURL: URL?
}

protocol FASTQOperationInputResolving: Sendable {
    func resolve(
        request: FASTQOperationLaunchRequest,
        tempDirectory: URL
    ) async throws -> FASTQOperationLaunchRequest
}

protocol FASTQOperationCommandRunning: Sendable {
    func run(
        invocation: FASTQCLIInvocation,
        outputDirectory: URL,
        progress: @escaping FASTQOperationProgressHandler
    ) async throws -> FASTQCLIExecutionResult

    func run(
        invocation: FASTQCLIInvocation,
        outputDirectory: URL,
        logHandler: FASTQOperationLogHandler?,
        progress: @escaping FASTQOperationProgressHandler
    ) async throws -> FASTQCLIExecutionResult
}

extension FASTQOperationCommandRunning {
    /// Existing runners may supply progress only. The concrete CLI runner implements
    /// the separate log channel; preserving this default keeps older adapters usable.
    func run(
        invocation: FASTQCLIInvocation,
        outputDirectory: URL,
        logHandler: FASTQOperationLogHandler?,
        progress: @escaping FASTQOperationProgressHandler
    ) async throws -> FASTQCLIExecutionResult {
        try await run(invocation: invocation, outputDirectory: outputDirectory, progress: progress)
    }
}

/// Reports a named phase of the post-execution import so the Operations
/// panel can show live progress instead of a stale "Launching lungfish-cli...".
/// `fraction` is the overall operation progress in `0...1`.
typealias FASTQOperationImportProgressHandler = @Sendable (Double, String) -> Void

protocol FASTQOperationDirectImporting: Sendable {
    func importOutputs(
        at outputURLs: [URL],
        forResolvedRequest request: FASTQOperationLaunchRequest,
        originalRequest: FASTQOperationLaunchRequest,
        outputDirectory: URL,
        progress: FASTQOperationImportProgressHandler?
    ) async throws -> [URL]
}

extension FASTQOperationDirectImporting {
    /// Convenience overload for callers that do not report progress.
    func importOutputs(
        at outputURLs: [URL],
        forResolvedRequest request: FASTQOperationLaunchRequest,
        originalRequest: FASTQOperationLaunchRequest,
        outputDirectory: URL
    ) async throws -> [URL] {
        try await importOutputs(
            at: outputURLs,
            forResolvedRequest: request,
            originalRequest: originalRequest,
            outputDirectory: outputDirectory,
            progress: nil
        )
    }
}

protocol FASTQOperationSavontRollbackRemoving: Sendable {
    func removeItem(at url: URL) throws
}

struct FileManagerFASTQOperationSavontRollbackRemover: FASTQOperationSavontRollbackRemoving {
    func removeItem(at url: URL) throws {
        try FileManager.default.removeItem(at: url)
    }
}

struct FASTQOperationRollbackRemovalFailure: Sendable, Equatable {
    let path: URL
    let message: String
}

struct FASTQOperationRollbackCleanupError: Error, LocalizedError {
    let originalError: any Error
    let retainedPaths: [URL]
    let removalFailures: [FASTQOperationRollbackRemovalFailure]

    var errorDescription: String? {
        let retained = retainedPaths.map(\.path).joined(separator: ", ")
        let failures = removalFailures.map { "\($0.path.path): \($0.message)" }.joined(separator: "; ")
        return "Savont rollback cleanup failed after \(originalError.localizedDescription). "
            + "Retained paths: \(retained). Removal failures: \(failures)"
    }
}

protocol ReferenceBundleWrapping: Sendable {
    func importReferenceBundle(
        sourceURL: URL,
        outputDirectory: URL,
        preferredBundleName: String?
    ) async throws -> URL
}

protocol FASTQOutputIngesting: Sendable {
    func ingest(
        config: FASTQIngestionConfig,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> FASTQIngestionResult
}

protocol FASTQOutputBundleWriting: Sendable {
    func importFASTQOutput(
        sourceURL: URL,
        bundleURL: URL,
        originalRequest: FASTQOperationLaunchRequest,
        sourceInputURL: URL?,
        progress: FASTQOperationImportProgressHandler?
    ) async throws -> URL
}

extension FASTQOutputBundleWriting {
    /// Convenience overload for callers that do not report progress.
    func importFASTQOutput(
        sourceURL: URL,
        bundleURL: URL,
        originalRequest: FASTQOperationLaunchRequest,
        sourceInputURL: URL?
    ) async throws -> URL {
        try await importFASTQOutput(
            sourceURL: sourceURL,
            bundleURL: bundleURL,
            originalRequest: originalRequest,
            sourceInputURL: sourceInputURL,
            progress: nil
        )
    }
}

enum FASTQOperationExecutionError: Error, LocalizedError {
    case unsupportedAdapterTrim(String)
    case unsupportedPrimerRemoval(String)
    case unsupportedDemultiplex(String)
    case unsupportedOrient(String)
    case unsupportedAssembly(String)
    case invalidSavontOutputName(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedAdapterTrim(let reason):
            return "FASTQ adapter trimming request is not supported by the CLI builder: \(reason)"
        case .unsupportedPrimerRemoval(let reason):
            return "FASTQ primer trimming request is not supported by the CLI builder: \(reason)"
        case .unsupportedDemultiplex(let reason):
            return "FASTQ demultiplex request is not supported by the CLI builder: \(reason)"
        case .unsupportedOrient(let reason):
            return "FASTQ orient request is not supported by the CLI builder: \(reason)"
        case .unsupportedAssembly(let reason):
            return "FASTQ assembly request is not supported by the CLI builder: \(reason)"
        case .invalidSavontOutputName(let reason):
            return "Savont output name is invalid: \(reason)"
        }
    }
}

struct FASTQOperationExecutionService {
    private let inputResolver: any FASTQOperationInputResolving
    private let commandRunner: any FASTQOperationCommandRunning
    private let directImporter: any FASTQOperationDirectImporting
    private let planner: FASTQOperationPlanner
    private let invocationBuilder: FASTQOperationCLIInvocationBuilder
    private let stagingCleanup: FASTQOperationStagingCleanup
    private let savontRollbackRemover: any FASTQOperationSavontRollbackRemoving

    init(
        inputResolver: any FASTQOperationInputResolving = FASTQSourceResolverAdapter(),
        commandRunner: any FASTQOperationCommandRunning = LungfishCLIProcessRunner(),
        directImporter: any FASTQOperationDirectImporting = IdentityFASTQOperationImporter(),
        planner: FASTQOperationPlanner = FASTQOperationPlanner(),
        invocationBuilder: FASTQOperationCLIInvocationBuilder = FASTQOperationCLIInvocationBuilder(),
        stagingCleanup: FASTQOperationStagingCleanup = FASTQOperationStagingCleanup(),
        savontRollbackRemover: any FASTQOperationSavontRollbackRemoving =
            FileManagerFASTQOperationSavontRollbackRemover()
    ) {
        self.inputResolver = inputResolver
        self.commandRunner = commandRunner
        self.directImporter = directImporter
        self.planner = planner
        self.invocationBuilder = invocationBuilder
        self.stagingCleanup = stagingCleanup
        self.savontRollbackRemover = savontRollbackRemover
    }

    func execute(
        request: FASTQOperationLaunchRequest,
        workingDirectory: URL,
        progress: @escaping FASTQOperationProgressHandler = { _, _ in }
    ) async throws -> FASTQOperationExecutionResult {
        try await execute(request: request, workingDirectory: workingDirectory,
                          logHandler: nil, progress: progress)
    }

    func execute(
        request: FASTQOperationLaunchRequest,
        workingDirectory: URL,
        logHandler: FASTQOperationLogHandler?,
        progress: @escaping FASTQOperationProgressHandler = { _, _ in }
    ) async throws -> FASTQOperationExecutionResult {
        try validatePreResolutionTopologyIfNeeded(for: request)

        let fileManager = FileManager.default
        var failureCleanupCandidates: [URL] = []
        var freshSavontRollbackCandidates: [URL] = []
        func trackFreshCleanupCandidate(_ url: URL) {
            let standardizedURL = url.standardizedFileURL
            if !fileManager.fileExists(atPath: standardizedURL.path) {
                failureCleanupCandidates.append(standardizedURL)
            }
        }

        // A demultiplex stages nothing (`resolvesInputsBeforeCLI`). `lungfish-cli fastq demultiplex` is handed the
        // bundle the person picked, resolves it and keeps it as the lineage source (DEMUX-STAGED-INPUT).
        let materializationDirectory = request.resolvesInputsBeforeCLI
            ? workingDirectory.appendingPathComponent("materialized-inputs-\(UUID().uuidString)", isDirectory: true)
            : nil
        let outputDirectory = planner.executionOutputDirectory(for: request, workingDirectory: workingDirectory)

        do {
            if let materializationDirectory {
                trackFreshCleanupCandidate(materializationDirectory)
                try fileManager.createDirectory(at: materializationDirectory, withIntermediateDirectories: true)
            }

            if planner.cliCreatesFreshOutputDirectory(for: request) {
                trackFreshCleanupCandidate(outputDirectory)
                try fileManager.createDirectory(
                    at: outputDirectory.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
            } else {
                trackFreshCleanupCandidate(outputDirectory)
                try fileManager.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
            }

            let resolvedRequest: FASTQOperationLaunchRequest
            if let materializationDirectory {
                resolvedRequest = try await inputResolver.resolve(
                    request: request,
                    tempDirectory: materializationDirectory
                )
            } else {
                resolvedRequest = request
            }
            let executionPlans = planner.makeExecutionPlans(
                originalRequest: request,
                resolvedRequest: resolvedRequest,
                baseOutputDirectory: outputDirectory
            )
            if case .savont = resolvedRequest {
                freshSavontRollbackCandidates = executionPlans.flatMap { plan in
                    let output = plan.outputTarget.standardizedFileURL
                    return [output, ProvenanceRecorder.fileSidecarURL(for: output)]
                }.filter { !fileManager.fileExists(atPath: $0.path) }
            }

            var invocations: [FASTQCLIInvocation] = []
            var invocationOutputs: [[URL]] = []
            var outputURLs: [URL] = []
            var outputSourceInputs: [URL] = []

            // The tool phase occupies the front half of the progress bar
            // (0...0.5); the import phase that follows takes 0.5...1.0.
            let totalPlans = executionPlans.count
            let operationPhaseLabel = request.operationDisplayTitle

            for (planIndex, executionPlan) in executionPlans.enumerated() {
                let cliCreatesFreshOutputDirectory = planner.cliCreatesFreshOutputDirectory(for: executionPlan)
                let executionDirectory = cliCreatesFreshOutputDirectory
                    ? executionPlan.outputTarget.deletingLastPathComponent()
                    : planner.executionDirectory(for: executionPlan)

                if cliCreatesFreshOutputDirectory {
                    trackFreshCleanupCandidate(executionPlan.outputTarget)
                } else {
                    trackFreshCleanupCandidate(executionDirectory)
                }
                try fileManager.createDirectory(at: executionDirectory, withIntermediateDirectories: true)

                // Pairing comes from the ORIGINAL input: a derived bundle is
                // materialized to a scratch file that carries no metadata,
                // and the CLI must not guess from read names.
                let invocation = try invocationBuilder.buildInvocation(
                    for: executionPlan.resolvedRequest,
                    outputTargetPath: executionPlan.outputTarget.path,
                    pairingMode: executionPlan.originalRequest.inputURLs.first
                        .flatMap(FASTQPairingModeResolver.bundlePairingMode(for:)),
                    pairingMetadataURL: executionPlan.originalRequest.inputURLs.first
                )
                invocations.append(invocation)

                // Name the sample and its position in the batch so the
                // Operations panel shows which of N is running, instead of
                // holding a stale "Launching lungfish-cli..." for the whole run.
                let planSampleName = FASTQOperationPlanner.runFolderName(containing: executionDirectory, under: outputDirectory)
                    ?? executionPlan.resolvedRequest.inputURLs.first.map(FASTQOperationPlanner.sanitizedStem(for:))
                let toolPhaseFraction = 0.01
                    + (Double(planIndex) / Double(totalPlans)) * 0.49
                let toolPhaseMessage: String
                if totalPlans > 1, let planSampleName {
                    toolPhaseMessage = "\(operationPhaseLabel): sample \(planIndex + 1) of \(totalPlans) — \(planSampleName)"
                } else if let planSampleName {
                    toolPhaseMessage = "\(operationPhaseLabel): \(planSampleName)"
                } else {
                    toolPhaseMessage = "\(operationPhaseLabel): running\u{2026}"
                }
                progress(toolPhaseFraction, toolPhaseMessage)

                let result = try await commandRunner.run(
                    invocation: invocation,
                    outputDirectory: executionDirectory,
                    logHandler: logHandler,
                    // Rescale the CLI's own 0...1 progress into this plan's
                    // slice of the tool phase so a multi-sample batch advances
                    // monotonically instead of restarting the bar per sample.
                    progress: { fraction, message in
                        let scaled = 0.01
                            + ((Double(planIndex) + max(0, min(1, fraction)))
                                / Double(totalPlans)) * 0.49
                        progress(scaled, message)
                    }
                )
                let firstOutputIndex = outputURLs.count
                if executionPlan.resolvedRequest.discoversPlannedOutputsOnly {
                    // Savont publishes one FASTA at the exact path reserved by this plan. The
                    // generic CLI runner also discovers pre-existing FASTQ bundles in the shared
                    // Analyses directory; those are unrelated inputs or older results and must
                    // never be attributed to this clustering run.
                    outputURLs.append(contentsOf: planner.discoverOutputs(for: executionPlan, in: executionDirectory))
                } else if result.outputURLs.isEmpty {
                    outputURLs.append(contentsOf: planner.discoverOutputs(for: executionPlan, in: executionDirectory))
                } else {
                    outputURLs.append(contentsOf: result.outputURLs)
                }

                // Restore the original scientific format while each output still
                // has an unambiguous source plan. Execution may have used synthetic
                // FASTQ; its filename must not determine the published bundle type.
                if case .derivative(let operation, let inputs, _) = executionPlan.originalRequest,
                   let firstInput = inputs.first {
                    let formats = inputs.map { SequenceInputResolver.inputSequenceFormat(for: $0) }
                    if let sourceFormat = formats.first ?? nil,
                       formats.allSatisfy({ $0 == sourceFormat }) {
                        let preferred = operation.outputSequenceFormat(sourceSequenceFormat: sourceFormat)
                        for index in firstOutputIndex..<outputURLs.count {
                            outputURLs[index] = try await SequenceProcessingOutputNormalizer.normalize(
                                outputURL: outputURLs[index], preferredFormat: preferred
                            )
                        }
                    }
                    let planOutputCount = outputURLs.count - firstOutputIndex
                    if inputs.count == 1 {
                        outputSourceInputs.append(contentsOf: repeatElement(firstInput, count: planOutputCount))
                    } else if inputs.count == planOutputCount {
                        outputSourceInputs.append(contentsOf: inputs)
                    }
                }
                invocationOutputs.append(Array(outputURLs[firstOutputIndex...]))
            }

            if outputURLs.isEmpty, case .savont = resolvedRequest {
                // Do not replace a missing planned FASTA with unrelated bundles found beside it.
            } else if outputURLs.isEmpty {
                outputURLs = FASTQOperationPlanner.discoverFASTQBundles(in: outputDirectory)
            }

            switch planner.outputMode(for: resolvedRequest) {
            case .groupedResult:
                try planner.persistGroupedResultManifest(
                    originalRequest: request,
                    resolvedRequest: resolvedRequest,
                    outputURLs: outputURLs,
                    outputDirectory: outputDirectory
                )
                try planner.ensureGroupedResultProvenance(
                    originalRequest: request,
                    resolvedRequest: resolvedRequest,
                    invocations: invocations,
                    invocationOutputs: invocationOutputs,
                    outputURLs: outputURLs,
                    outputDirectory: outputDirectory
                )
                stagingCleanup.cleanup(
                    directories: [materializationDirectory].compactMap { $0 },
                    preserving: outputURLs
                )
                return FASTQOperationExecutionResult(
                    resolvedRequest: resolvedRequest,
                    executedInvocations: invocations,
                    importedURLs: [outputDirectory],
                    groupedContainerURL: outputDirectory
                )

            case .perInput, .fixedBatch:
                // Multi-output plans repeat their source identity so later results
                // from a mixed batch cannot be associated with the next input.
                let importRequest = outputSourceInputs.count == outputURLs.count && !outputSourceInputs.isEmpty
                    ? request.replacingInputURLs(with: outputSourceInputs) : request
                let importedURLs = try await directImporter.importOutputs(
                    at: outputURLs,
                    forResolvedRequest: resolvedRequest,
                    originalRequest: importRequest,
                    outputDirectory: outputDirectory,
                    progress: { fraction, message in
                        progress(fraction, message)
                    }
                )
                stagingCleanup.cleanup(
                    directories: [materializationDirectory, outputDirectory].compactMap { $0 },
                    preserving: importedURLs
                )
                return FASTQOperationExecutionResult(
                    resolvedRequest: resolvedRequest,
                    executedInvocations: invocations,
                    importedURLs: importedURLs,
                    groupedContainerURL: nil
                )
            }
        } catch {
            let originalError = error
            var rollbackRemovalFailures: [FASTQOperationRollbackRemovalFailure] = []
            for candidate in freshSavontRollbackCandidates
                where fileManager.fileExists(atPath: candidate.path) {
                do {
                    try savontRollbackRemover.removeItem(at: candidate)
                } catch {
                    rollbackRemovalFailures.append(FASTQOperationRollbackRemovalFailure(
                        path: candidate,
                        message: error.localizedDescription
                    ))
                }
            }
            stagingCleanup.cleanupFailedRun(candidates: failureCleanupCandidates)
            let retainedPaths = freshSavontRollbackCandidates.filter {
                fileManager.fileExists(atPath: $0.path)
            }
            if !rollbackRemovalFailures.isEmpty || !retainedPaths.isEmpty {
                throw FASTQOperationRollbackCleanupError(
                    originalError: originalError,
                    retainedPaths: retainedPaths,
                    removalFailures: rollbackRemovalFailures
                )
            }
            throw originalError
        }
    }

    func buildInvocation(
        for request: FASTQOperationLaunchRequest,
        outputTargetPath: String = "<derived>"
    ) throws -> FASTQCLIInvocation {
        try invocationBuilder.buildInvocation(for: request, outputTargetPath: outputTargetPath)
    }

    /// The commands `request` runs, one for each plan the planner makes, so the Operations row can begin with all of
    /// them before any output exists (docs/contracts/CLI-EQUIVALENCE.md, a command script). A Demultiplex Barcodes
    /// request of several inputs is one plan for each input, and `outputTargetPath` is the run folder the plans write
    /// under (`<run>/<input stem>`). Any other grouped request of several inputs is one command for each input, as the
    /// planner splits it, since a grouped row keeps this command (GROUPED-RESULT-WORDS). Any other request, one input, or
    /// the `<derived>` placeholder is the one command `buildInvocation` gives. DEMUX-GROUPED-DROPS-INPUTS: the row named
    /// the first input only.
    func buildInvocations(
        for request: FASTQOperationLaunchRequest,
        outputTargetPath: String = "<derived>"
    ) throws -> [FASTQCLIInvocation] {
        guard case .derivative(.demultiplex, _, _) = request, outputTargetPath != "<derived>" else {
            if case .derivative(let derivative, let inputURLs, .groupedResult) = request, inputURLs.count > 1 {
                let single = inputURLs.map {
                    FASTQOperationLaunchRequest.derivative(request: derivative, inputURLs: [$0], outputMode: .groupedResult)
                }
                return try single.map { try buildInvocation(for: $0, outputTargetPath: outputTargetPath) }
            }
            return [try buildInvocation(for: request, outputTargetPath: outputTargetPath)]
        }
        let plans = planner.makeExecutionPlans(
            originalRequest: request,
            resolvedRequest: request,
            baseOutputDirectory: URL(fileURLWithPath: outputTargetPath, isDirectory: true)
        )
        guard plans.count > 1 else {
            return [try buildInvocation(for: request, outputTargetPath: outputTargetPath)]
        }
        return try plans.map {
            try buildInvocation(for: $0.resolvedRequest, outputTargetPath: $0.outputTarget.path)
        }
    }

    private func validatePreResolutionTopologyIfNeeded(
        for request: FASTQOperationLaunchRequest
    ) throws {
        if case .savont(let savontRequest) = request,
           savontRequest.inputURLs.count == 1,
           let outputName = savontRequest.singleInputOutputName,
           FASTQSavontClusteringRequest.safeSingleInputOutputName(
                outputName,
                outputDirectoryURL: savontRequest.outputDirectoryURL
           ) == nil {
            throw FASTQOperationExecutionError.invalidSavontOutputName(
                "use a leaf file name without folders, traversal, or an absolute path."
            )
        }
        guard case .assemble(let assemblyRequest, _) = request else { return }

        if assemblyRequest.pairedEnd && assemblyRequest.inputURLs.count != 2 {
            throw FASTQOperationExecutionError.unsupportedAssembly(
                "Paired-end assembly requests must include exactly two sequence inputs."
            )
        }

        // Flye and hifiasm take one input. The files of one bundle are one
        // input, the bundle, whose files lungfish-cli assemble joins (R3).
        let oneInputMessage: String? = switch assemblyRequest.tool {
        case .flye: "Flye expects a single ONT sequence input in v1."
        case .hifiasm: "Hifiasm expects a single ONT or PacBio HiFi/CCS sequence input in v1."
        case .spades, .megahit, .skesa: nil
        }
        if let oneInputMessage,
           assemblyRequest.pairedEnd || AssemblyInputSamples.sampleURLs(assemblyRequest.inputURLs).count != 1 {
            throw FASTQOperationExecutionError.unsupportedAssembly(oneInputMessage)
        }
    }
}

private struct FASTQSourceResolverAdapter: FASTQOperationInputResolving {
    func resolve(
        request: FASTQOperationLaunchRequest,
        tempDirectory: URL
    ) async throws -> FASTQOperationLaunchRequest {
        if request.requiresSingleResolvedFASTQPerInput {
            var resolvedURLs: [URL] = []
            resolvedURLs.reserveCapacity(request.inputURLs.count)
            for inputURL in request.inputURLs {
                resolvedURLs.append(
                    try await resolveSingleExecutionInput(
                        from: inputURL,
                        request: request,
                        tempDirectory: tempDirectory,
                        bridgeFASTAToFASTQ: request.requiresSyntheticFASTQBridge
                    )
                )
            }
            return request.replacingInputURLs(with: resolvedURLs)
        }

        let resolver = FASTQSourceResolver()
        resolver.materializer = { bundleURL, tempDir, progress in
            try await FASTQDerivativeService.shared.materializeDatasetFASTQ(
                fromBundle: bundleURL,
                tempDirectory: tempDir,
                progress: progress
            )
        }

        var resolvedURLs: [URL] = []
        for inputURL in request.inputURLs {
            if FASTQBundle.isBundleURL(inputURL) {
                let urls = try await resolver.resolve(
                    bundleURL: inputURL,
                    tempDirectory: tempDirectory,
                    progress: { _, _ in }
                )
                resolvedURLs.append(contentsOf: urls)
            } else if FASTQBundle.isBundleURL(inputURL.deletingLastPathComponent()) {
                let urls = try await resolver.resolve(
                    bundleURL: inputURL.deletingLastPathComponent(),
                    tempDirectory: tempDirectory,
                    progress: { _, _ in }
                )
                resolvedURLs.append(contentsOf: urls)
            } else {
                resolvedURLs.append(inputURL)
            }
        }

        if request.requiresSyntheticFASTQBridge {
            var bridgedURLs: [URL] = []
            bridgedURLs.reserveCapacity(resolvedURLs.count)
            for resolvedURL in resolvedURLs {
                bridgedURLs.append(
                    try await bridgeFASTAIfNeeded(
                        inputURL: resolvedURL,
                        tempDirectory: tempDirectory
                    )
                )
            }
            resolvedURLs = bridgedURLs
        }

        return request.replacingInputURLs(with: resolvedURLs)
    }

    /// The one file the `fastq` subcommand reads for an input: a bundle, or
    /// a file inside one, resolves through `FASTQCLIMaterializer`, the
    /// resolution `fastq materialize` and a `fastq` subcommand given a bundle
    /// share. A single-file bundle is
    /// its file in place, a bundle that holds several files is every file
    /// joined in `source-files.json` order, a `fullPaired` bundle is R1 and
    /// R2 interleaved, and a virtual derivative is materialized over every
    /// file of its root. A demultiplex is not resolved here, since the CLI is
    /// handed its bundle (DEMUX-STAGED-INPUT).
    private func resolveSingleExecutionInput(
        from inputURL: URL,
        request: FASTQOperationLaunchRequest,
        tempDirectory: URL,
        bridgeFASTAToFASTQ: Bool
    ) async throws -> URL {
        let standardizedInputURL = inputURL.standardizedFileURL
        if let bundleURL = SequenceInputResolver.enclosingFASTQBundleURL(for: standardizedInputURL) {
            let materializedURL = try await FASTQDerivativeService.shared.materializeDatasetFASTQ(
                fromBundle: bundleURL,
                tempDirectory: tempDirectory,
                progress: nil
            )
            return try await bridgeFASTAIfNeeded(
                inputURL: materializedURL,
                tempDirectory: tempDirectory,
                enabled: bridgeFASTAToFASTQ
            )
        }

        if let primarySequenceURL = SequenceInputResolver.resolvePrimarySequenceURL(for: standardizedInputURL) {
            return try await bridgeFASTAIfNeeded(
                inputURL: primarySequenceURL,
                tempDirectory: tempDirectory,
                enabled: bridgeFASTAToFASTQ
            )
        }

        return try await bridgeFASTAIfNeeded(
            inputURL: standardizedInputURL,
            tempDirectory: tempDirectory,
            enabled: bridgeFASTAToFASTQ
        )
    }

    private func bridgeFASTAIfNeeded(
        inputURL: URL,
        tempDirectory: URL,
        enabled: Bool = true
    ) async throws -> URL {
        guard enabled, SequenceFormat.from(url: inputURL) == .fasta else {
            return inputURL
        }

        let outputURL = tempDirectory.appendingPathComponent(
            "synthetic-\(UUID().uuidString).fastq"
        )
        try await SequenceProcessingOutputNormalizer.prepareFASTQInput(
            inputURL: inputURL,
            outputURL: outputURL
        )
        return outputURL
    }
}

/// Runs each invocation of the FASTQ operations dialog on ``CLIProcessLauncher`` (2.10 A41), with
/// the managed storage environment of every CLI launch and the plan's output directory as the
/// working directory, where `map` writes. It decodes the events of the stream the leaf's row
/// names. A cancel of the calling task gives the CLI SIGTERM and ``terminationGracePeriod`` to
/// stop its tools and record the cancel before SIGKILL.
struct LungfishCLIProcessRunner: FASTQOperationCommandRunning {
    /// The time between SIGTERM and SIGKILL after a cancel, ``CLIProcessLauncher/operationGrace``.
    static let terminationGracePeriod = CLIProcessLauncher.operationGrace
    /// How long the run waits for a descendant that holds the output open after the CLI exited,
    /// ``CLIProcessLauncher/operationDrain``.
    static let drainGracePeriod = CLIProcessLauncher.operationDrain

    private let cliURLProvider: @Sendable () -> URL?

    init(cliURLProvider: @escaping @Sendable () -> URL? = { LungfishCLIRunner.findCLI() }) {
        self.cliURLProvider = cliURLProvider
    }

    func run(
        invocation: FASTQCLIInvocation,
        outputDirectory: URL,
        progress: @escaping FASTQOperationProgressHandler
    ) async throws -> FASTQCLIExecutionResult {
        try await run(invocation: invocation, outputDirectory: outputDirectory,
                      logHandler: nil, progress: progress)
    }

    func run(
        invocation: FASTQCLIInvocation,
        outputDirectory: URL,
        logHandler: FASTQOperationLogHandler?,
        progress: @escaping FASTQOperationProgressHandler
    ) async throws -> FASTQCLIExecutionResult {
        guard let cliURL = cliURLProvider() else {
            throw LungfishCLIRunner.RunError.cliNotFound
        }
        var spec = CLIProcessLauncher.spec(
            executableURL: cliURL,
            arguments: invocation.argv,
            terminationGracePeriod: Self.terminationGracePeriod,
            drainGracePeriod: Self.drainGracePeriod
        )
        spec.workingDirectory = outputDirectory

        let deliver: @Sendable (CLIEvent) -> Void = { event in
            switch event {
            case let .start(message):
                progress(0, message)
            case let .progress(fraction, message):
                progress(fraction, message)
            case let .log(level, message):
                if let logHandler {
                    logHandler(OperationLogLevel(rawValue: level.rawValue) ?? .info, message)
                } else {
                    // Compatibility for callers which have only one activity callback.
                    progress(0, message)
                }
            case .output, .complete, .failed, .waiting:
                break
            }
        }
        // Every line arrives here, one at a time and in order, before the launcher returns, so no
        // callback reaches the dialog after the run ends.
        // A plain line is told to the Log only. A caller with no log handler gets none, as before, so no plain line
        // becomes its progress text.
        let reader = FASTQCLIRunReader(
            eventChannel: invocation.eventChannel,
            deliver: deliver,
            deliverPlain: { line in logHandler?(.info, line) }
        )
        let outcome = await CLIProcessLauncher.run(
            spec,
            cancellation: CLIRunCancellation(),
            onStdoutLine: { reader.read($0, on: .standardOutput) },
            onStderrLine: { reader.read($0, on: .standardError) }
        )

        let exit: CLIProcessExit
        switch outcome {
        case .launchFailed(let reason):
            throw LungfishCLIRunner.RunError.launchFailed(reason)
        case .cancelled:
            throw LungfishCLIRunner.RunError.cancelled
        case .exited(let finished):
            exit = finished
        }
        if Task.isCancelled {
            throw LungfishCLIRunner.RunError.cancelled
        }
        if let incomplete = exit.incompleteOutput {
            // A descendant kept the output open after the CLI exited, so the log may miss its last
            // lines. The exit code stays the truth about the run.
            deliver(.log(level: .warning, message: incomplete))
        }
        guard exit.status == 0 else {
            throw LungfishCLIRunner.RunError.nonZeroExit(
                status: exit.status,
                stderr: reader.failureSummary(standardError: exit.stderr)
            )
        }

        return FASTQCLIExecutionResult(
            outputURLs: FASTQOperationPlanner.discoverFASTQBundles(in: outputDirectory)
        )
    }
}
