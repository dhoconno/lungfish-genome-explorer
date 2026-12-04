import Foundation
import LungfishCore
import LungfishIO
import os.log

private let logger = Logger(subsystem: LogSubsystem.workflow, category: "ViralVariantCallingPipeline")

public struct ViralVariantCallingPipeline: Sendable {
    private struct CallerParametersPayload: Encodable {
        let caller: String
        let threads: Int
        let minimumAlleleFrequency: Double?
        let minimumDepth: Int?
        let ivarPrimerTrimConfirmed: Bool?
        let ivarConsensusAF: Double?
        let ivarMergeAFThreshold: Double?
        let ivarBadQualityThreshold: Int?
        let ivarIgnoreStrandBias: Bool?
        let medakaModel: String?
        /// Medaka and Clair3 only: the platform the caller ran for.
        let platform: String?
        /// Clair3 only: the resolved `--model_path` directory.
        let clair3ModelPath: String?
        let advancedOptions: String?
        let advancedArguments: [String]?
        let extraArgs: String?
        /// bcftools only: the `--ploidy` value actually passed to `bcftools call`.
        let ploidy: Int?
        /// bcftools only: `"explicit"` when the user chose it, otherwise the
        /// `VariantCallingPloidyInference.Basis` that derived it.
        let ploidyBasis: String?
        /// iVar only, and only when its codon merging was off because the database of the track it reads is missing
        /// or cannot be read, or its export failed (ANNOT-EXPORT-MISSING-TRACK): `"off"`, the reason, and the track.
        let ivarCodonMerging: String?
        let ivarCodonMergingOffReason: String?
        let leftOutTracks: [String]?
        /// iVar only: the annotation track whose CDS iVar read for codon positions (IVAR-GFF-EXPORT-GAPS).
        let ivarCodonTrack: String?

        /// Each property is its own key, except the left-out tracks, which keep the key of the record
        /// (`AnnotationDatabase.LeftOutWords.provenanceKey`).
        private enum CodingKeys: String, CodingKey {
            case caller, threads, minimumAlleleFrequency, minimumDepth, ivarPrimerTrimConfirmed, ivarConsensusAF
            case ivarMergeAFThreshold, ivarBadQualityThreshold, ivarIgnoreStrandBias, medakaModel, platform
            case clair3ModelPath, advancedOptions, advancedArguments, extraArgs, ploidy, ploidyBasis
            case ivarCodonMerging, ivarCodonMergingOffReason, ivarCodonTrack
            case leftOutTracks = "left_out_tracks"
        }
    }

    public typealias ProgressHandler = @Sendable (Double, String) -> Void
    public typealias BAMToFASTQConverter = @Sendable (
        URL,
        URL,
        URL,
        String,
        Int,
        TimeInterval,
        NativeToolRunner,
        Bool
    ) async throws -> Void
    public typealias CallerExecutor = @Sendable (ViralVariantCallingExecutionPlan, NativeToolRunner) async throws -> Void

    private let request: BundleVariantCallingRequest
    private let preflight: BAMVariantCallingPreflightResult
    private let stagingRoot: URL
    private let toolRunner: NativeToolRunner
    private let bamToFASTQConverter: BAMToFASTQConverter
    private let callerExecutor: CallerExecutor?

    public init(
        request: BundleVariantCallingRequest,
        preflight: BAMVariantCallingPreflightResult,
        stagingRoot: URL,
        toolRunner: NativeToolRunner = .shared,
        bamToFASTQConverter: @escaping BAMToFASTQConverter = convertBAMToSingleFASTQ,
        callerExecutor: CallerExecutor? = nil
    ) {
        self.request = request
        self.preflight = preflight
        self.stagingRoot = stagingRoot
        self.toolRunner = toolRunner
        self.bamToFASTQConverter = bamToFASTQConverter
        self.callerExecutor = callerExecutor
    }

    /// The ploidy handed to `bcftools call`: the request's explicit choice,
    /// or the manifest-derived default. Meaningless for the other callers.
    public var resolvedPloidy: VariantCallingPloidy {
        request.ploidy ?? VariantCallingPloidyDefaults.defaultPloidy(for: preflight.manifest)
    }

    private var resolvedPloidyBasis: String {
        if request.ploidy != nil {
            return "explicit"
        }
        return VariantCallingPloidyDefaults.infer(for: preflight.manifest).basis.rawValue
    }

    /// Rejects a bcftools `--ploidy` smuggled in through Extra arguments.
    /// Ploidy has a dedicated setting and the two must not compete (see
    /// `VariantCallingPloidy.reservedExtraArgumentMessage`).
    private func validateAdvancedArguments() throws {
        guard request.caller == .bcftools else { return }
        if VariantCallingPloidy.extraArgumentsSetPloidy(request.advancedArguments) {
            throw ViralVariantCallingPipelineError.reservedAdvancedArgument(
                VariantCallingPloidy.reservedExtraArgumentMessage
            )
        }
    }

    /// The platform Medaka or Clair3 is told to expect: the request's
    /// explicit choice, else what the alignment's read groups record.
    public var resolvedPlatform: VariantCallingPlatform? {
        request.platform ?? preflight.detectedPlatform
    }

    /// Clair3's platform flag and model directory. The model comes from the
    /// request (a shipped model name or a folder path), else from a dorado
    /// `basecall_model=` read-group description, else the platform's generic
    /// shipped model; see `Clair3ModelResolver`.
    private func resolveClair3Configuration() async throws -> (platform: VariantCallingPlatform, modelPath: URL) {
        guard let platform = resolvedPlatform else {
            throw ViralVariantCallingPipelineError.platformUnknown(
                "Clair3 needs the sequencing platform to choose its model, and this alignment's read groups do not record one. Pass --platform ont, hifi or ilmn (Sequencing Platform in the Call Variants dialog)."
            )
        }
        let toolURL = try await toolRunner.findTool(.clair3)
        let modelsDirectory = toolURL.deletingLastPathComponent().appendingPathComponent("models", isDirectory: true)
        let availableModels = (try? FileManager.default.contentsOfDirectory(atPath: modelsDirectory.path)) ?? []
        do {
            let modelPath = try Clair3ModelResolver.resolve(
                requestedModel: request.medakaModel,
                platform: platform,
                readGroupDescriptions: preflight.readGroupDescriptions,
                modelsDirectory: modelsDirectory,
                availableModels: availableModels,
                directoryHoldsWeights: { directory in
                    Clair3ModelResolver.requiredWeightFiles.allSatisfy { weights in
                        FileManager.default.fileExists(atPath: directory.appendingPathComponent(weights).path)
                    }
                }
            )
            return (platform, modelPath)
        } catch let error as Clair3ModelResolver.ResolutionError {
            throw ViralVariantCallingPipelineError.clair3ModelUnavailable(error.localizedDescription)
        }
    }

    public func buildExecutionPlan() async throws -> ViralVariantCallingExecutionPlan {
        try validateAdvancedArguments()
        var platform = resolvedPlatform
        var clair3ModelPath: URL?
        if request.caller == .clair3 {
            let clair3 = try await resolveClair3Configuration()
            platform = clair3.platform
            clair3ModelPath = clair3.modelPath
        }
        let workspaceURL = stagingRoot.appendingPathComponent("workspace", isDirectory: true)
        let inputsURL = workspaceURL.appendingPathComponent("inputs", isDirectory: true)
        let outputsURL = workspaceURL.appendingPathComponent("outputs", isDirectory: true)
        let referenceURL = inputsURL.appendingPathComponent("reference.fa")
        let alignmentURL = inputsURL.appendingPathComponent(preflight.alignmentURL.lastPathComponent)
        let alignmentIndexURL = inputsURL.appendingPathComponent(preflight.alignmentIndexURL.lastPathComponent)
        let medakaFASTQURL = request.caller == .medaka
            ? inputsURL.appendingPathComponent("medaka.fastq")
            : nil
        let rawVCFURL = outputsURL.appendingPathComponent(rawVCFFileName())
        let normalizedVCFURL = outputsURL.appendingPathComponent("variants.normalized.vcf")
        let stagedVCFGZURL = outputsURL.appendingPathComponent("variants.vcf.gz")
        let stagedTabixURL = outputsURL.appendingPathComponent("variants.vcf.gz.tbi")

        return ViralVariantCallingExecutionPlan(
            caller: request.caller,
            workingDirectory: workspaceURL,
            alignmentURL: alignmentURL,
            alignmentIndexURL: alignmentIndexURL,
            referenceURL: referenceURL,
            referenceIndexURL: referenceURL.appendingPathExtension("fai"),
            medakaFASTQURL: medakaFASTQURL,
            rawVCFURL: rawVCFURL,
            normalizedVCFURL: normalizedVCFURL,
            stagedVCFGZURL: stagedVCFGZURL,
            stagedTabixURL: stagedTabixURL,
            commandLine: commandLine(
                caller: request.caller,
                workingDirectory: workspaceURL,
                referenceURL: referenceURL,
                alignmentURL: alignmentURL,
                medakaFASTQURL: medakaFASTQURL,
                rawVCFURL: rawVCFURL,
                platform: platform,
                clair3ModelPath: clair3ModelPath
            ),
            platform: platform,
            clair3ModelPath: clair3ModelPath
        )
    }

    public func run(progress: ProgressHandler? = nil) async throws -> ViralVariantCallingPipelineResult {
        if request.caller == .medaka,
           request.medakaModel?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
            throw ViralVariantCallingPipelineError.medakaRequiresModelMetadata
        }

        let plan = try await buildExecutionPlan()
        var provenanceSteps: [VariantCallingProvenanceStep] = []
        do {
            try FileManager.default.createDirectory(at: plan.workingDirectory, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(
                at: plan.referenceURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try FileManager.default.createDirectory(
                at: plan.rawVCFURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
        } catch {
            throw ViralVariantCallingPipelineError.workspaceSetupFailed(error.localizedDescription)
        }

        progress?(0.08, "Staging reference and alignment inputs")
        provenanceSteps.append(contentsOf: try await stageAlignmentArtifacts(plan: plan))
        provenanceSteps.append(contentsOf: try await stageReference(plan: plan))

        if request.caller == .medaka, let fastqURL = plan.medakaFASTQURL {
            progress?(0.20, "Reconstructing FASTQ input for Medaka")
            let fastqClock = ProvenanceRunClock()
            do {
                try await bamToFASTQConverter(
                    plan.alignmentURL,
                    fastqURL,
                    plan.referenceURL.deletingLastPathComponent(),
                    "medaka",
                    0x900,
                    600,
                    toolRunner,
                    false
                )
                let completedAt = fastqClock.now
                provenanceSteps.append(
                    VariantCallingProvenanceStep(
                        toolName: "samtools",
                        toolVersion: await nativeToolVersion(for: .samtools),
                        command: await nativeCommand(
                            for: .samtools,
                            arguments: [
                                "fastq",
                                "-F", "2304",
                                "-0", plan.referenceURL.deletingLastPathComponent().appendingPathComponent("medaka_other.fastq").path,
                                "-1", plan.referenceURL.deletingLastPathComponent().appendingPathComponent("medaka_r1.fastq").path,
                                "-2", plan.referenceURL.deletingLastPathComponent().appendingPathComponent("medaka_r2.fastq").path,
                                "-s", plan.referenceURL.deletingLastPathComponent().appendingPathComponent("medaka_singletons.fastq").path,
                                plan.alignmentURL.path,
                            ]
                        ),
                        inputs: [ProvenanceRecorder.fileRecord(url: plan.alignmentURL, format: .bam, role: .input)],
                        outputs: [ProvenanceRecorder.fileRecord(url: fastqURL, format: .fastq, role: .output)],
                        exitCode: 0,
                        wallTime: completedAt.timeIntervalSince(fastqClock.startedAt),
                        stderr: nil,
                        startedAt: fastqClock.startedAt,
                        completedAt: completedAt
                    )
                )
            } catch let error as BAMToFASTQConversionError {
                switch error {
                case .samtoolsFailed(let stderr):
                    throw ViralVariantCallingPipelineError.fastqReconstructionFailed(stderr)
                case .emptySidecarOutputs:
                    throw ViralVariantCallingPipelineError.fastqReconstructionFailed(
                        "No primary read of the alignment could be written to FASTQ, so Medaka has no reads to polish. Check that the BAM holds mapped primary reads and run it again."
                    )
                }
            } catch {
                throw ViralVariantCallingPipelineError.fastqReconstructionFailed(error.localizedDescription)
            }
        }

        progress?(0.45, "Running \(request.caller.displayName)")
        let executedCommandLine: String
        if let callerExecutor {
            try await callerExecutor(plan, toolRunner)
            executedCommandLine = plan.commandLine
        } else {
            let callerResult = try await runCaller(plan: plan)
            executedCommandLine = callerResult.commandLine
            provenanceSteps.append(contentsOf: callerResult.steps)
        }

        guard FileManager.default.fileExists(atPath: plan.rawVCFURL.path) else {
            throw ViralVariantCallingPipelineError.missingCallerOutput(plan.rawVCFURL.path)
        }

        var effectiveMinimumAlleleFrequency: Double?
        var effectiveMinimumDepth: Int?
        if let thresholdFilter = try await applyThresholdFilterIfNeeded(plan: plan, progress: progress) {
            provenanceSteps.append(thresholdFilter.step)
            effectiveMinimumAlleleFrequency = thresholdFilter.appliedMinimumAlleleFrequency
            effectiveMinimumDepth = thresholdFilter.appliedMinimumDepth
        } else if request.caller == .ivar {
            // iVar applies -t/-m natively during calling (see ivarVariantArguments).
            effectiveMinimumAlleleFrequency = request.minimumAlleleFrequency
            effectiveMinimumDepth = request.minimumDepth
        }

        let callerVCFWithReferenceContigsURL = plan.rawVCFURL
            .deletingLastPathComponent()
            .appendingPathComponent("caller-with-reference-contigs.vcf")
        progress?(0.64, "Normalizing VCF headers")
        let reheaderArguments = [
            "reheader",
            "-f", plan.referenceIndexURL.path,
            "-o", callerVCFWithReferenceContigsURL.path,
            plan.rawVCFURL.path,
        ]
        let reheaderClock = ProvenanceRunClock()
        let reheaderResult = try await toolRunner.run(
            .bcftools,
            arguments: reheaderArguments,
            workingDirectory: plan.workingDirectory,
            timeout: AnalysisTimeLimit.launchTimeout
        )
        let reheaderCompletedAt = reheaderClock.now
        provenanceSteps.append(
            VariantCallingProvenanceStep(
                toolName: "bcftools",
                toolVersion: await nativeToolVersion(for: .bcftools),
                command: await nativeCommand(for: .bcftools, arguments: reheaderArguments),
                inputs: [
                    ProvenanceRecorder.fileRecord(url: plan.rawVCFURL, format: .vcf, role: .input),
                    ProvenanceRecorder.fileRecord(url: plan.referenceIndexURL, role: .reference),
                ],
                outputs: [
                    ProvenanceRecorder.fileRecord(url: callerVCFWithReferenceContigsURL, format: .vcf, role: .output),
                ],
                exitCode: reheaderResult.exitCode,
                wallTime: reheaderCompletedAt.timeIntervalSince(reheaderClock.startedAt),
                stderr: reheaderResult.stderr,
                startedAt: reheaderClock.startedAt,
                completedAt: reheaderCompletedAt
            )
        )
        guard reheaderResult.isSuccess else {
            throw ViralVariantCallingPipelineError.normalizationFailed(reheaderResult.combinedOutput)
        }

        progress?(0.70, "Sorting VCF")
        let sortArguments = [
            "sort",
            "-O", "v",
            "-o", plan.normalizedVCFURL.path,
            callerVCFWithReferenceContigsURL.path,
        ]
        let sortClock = ProvenanceRunClock()
        let sortResult = try await toolRunner.run(
            .bcftools,
            arguments: sortArguments,
            workingDirectory: plan.workingDirectory,
            timeout: AnalysisTimeLimit.launchTimeout
        )
        let sortCompletedAt = sortClock.now
        provenanceSteps.append(
                VariantCallingProvenanceStep(
                    toolName: "bcftools",
                    toolVersion: await nativeToolVersion(for: .bcftools),
                    command: await nativeCommand(for: .bcftools, arguments: sortArguments),
                inputs: [ProvenanceRecorder.fileRecord(url: callerVCFWithReferenceContigsURL, format: .vcf, role: .input)],
                outputs: [ProvenanceRecorder.fileRecord(url: plan.normalizedVCFURL, format: .vcf, role: .output)],
                exitCode: sortResult.exitCode,
                wallTime: sortCompletedAt.timeIntervalSince(sortClock.startedAt),
                stderr: sortResult.stderr,
                startedAt: sortClock.startedAt,
                completedAt: sortCompletedAt
            )
        )
        guard sortResult.isSuccess else {
            throw ViralVariantCallingPipelineError.normalizationFailed(sortResult.combinedOutput)
        }

        // The caller and bcftools name the executable's conda path and the
        // /var/folders workspace in `##source` and `##bcftools_*Command`.
        // Those are per-user build-machine paths; a bundle is shared and
        // published, so the header keeps only tool name, version, flags and
        // workspace-relative paths. The real argv stays in the provenance
        // steps recorded above.
        progress?(0.78, "Removing machine-specific paths from VCF header")
        let callerVersion = await toolRunner.getToolVersion(versionTool(for: request.caller)) ?? "unknown"
        var headerToolVersions: [String: String] = [:]
        if let bcftoolsVersion = await toolRunner.getToolVersion(.bcftools) {
            headerToolVersions[NativeTool.bcftools.executableName] = bcftoolsVersion
        }
        if callerVersion != "unknown" {
            headerToolVersions[nativeTool(for: request.caller).executableName] = callerVersion
            headerToolVersions[versionTool(for: request.caller).executableName] = callerVersion
        }
        do {
            try VCFHeaderPathSanitizer.sanitizeFile(
                at: plan.normalizedVCFURL,
                context: VCFHeaderPathSanitizer.Context(
                    workspaceURLs: [plan.workingDirectory],
                    toolVersions: headerToolVersions,
                    portable: PortablePath.Context.forWriting(
                        at: preflight.alignmentURL,
                        workspaceURLs: [plan.workingDirectory]
                    )
                )
            )
        } catch {
            throw ViralVariantCallingPipelineError.normalizationFailed(
                "Failed to rewrite machine-specific paths in the VCF header: \(error.localizedDescription)"
            )
        }

        progress?(0.82, "Compressing normalized VCF")
        let bgzipClock = ProvenanceRunClock()
        let bgzipResult = try await toolRunner.bgzipCompress(
            inputPath: plan.normalizedVCFURL,
            keepOriginal: true,
            threads: request.threads
        )
        let bgzipCompletedAt = bgzipClock.now
        let compressedNormalizedURL = plan.normalizedVCFURL.appendingPathExtension("gz")
        provenanceSteps.append(
            VariantCallingProvenanceStep(
                toolName: "bgzip",
                toolVersion: await nativeToolVersion(for: .bgzip),
                command: await nativeCommand(
                    for: .bgzip,
                    arguments: bgzipArguments(inputURL: plan.normalizedVCFURL, keepOriginal: true, threads: request.threads)
                ),
                inputs: [ProvenanceRecorder.fileRecord(url: plan.normalizedVCFURL, format: .vcf, role: .input)],
                outputs: [ProvenanceRecorder.fileRecord(url: compressedNormalizedURL, format: .vcf, role: .output)],
                exitCode: bgzipResult.exitCode,
                wallTime: bgzipCompletedAt.timeIntervalSince(bgzipClock.startedAt),
                stderr: bgzipResult.stderr,
                startedAt: bgzipClock.startedAt,
                completedAt: bgzipCompletedAt
            )
        )
        guard bgzipResult.isSuccess else {
            throw ViralVariantCallingPipelineError.compressionFailed(bgzipResult.combinedOutput)
        }

        do {
            if FileManager.default.fileExists(atPath: plan.stagedVCFGZURL.path) {
                try FileManager.default.removeItem(at: plan.stagedVCFGZURL)
            }
            try FileManager.default.moveItem(at: compressedNormalizedURL, to: plan.stagedVCFGZURL)
        } catch {
            throw ViralVariantCallingPipelineError.compressionFailed(error.localizedDescription)
        }

        progress?(0.92, "Indexing compressed VCF")
        let tabixArguments = ["-f", "-p", "vcf", plan.stagedVCFGZURL.path]
        let tabixClock = ProvenanceRunClock()
        let tabixResult = try await toolRunner.run(
            .tabix,
            arguments: tabixArguments,
            workingDirectory: plan.workingDirectory,
            timeout: AnalysisTimeLimit.launchTimeout
        )
        let tabixCompletedAt = tabixClock.now
        provenanceSteps.append(
                VariantCallingProvenanceStep(
                    toolName: "tabix",
                    toolVersion: await nativeToolVersion(for: .tabix),
                    command: await nativeCommand(for: .tabix, arguments: tabixArguments),
                inputs: [ProvenanceRecorder.fileRecord(url: plan.stagedVCFGZURL, format: .vcf, role: .input)],
                outputs: [ProvenanceRecorder.fileRecord(url: plan.stagedTabixURL, role: .index)],
                exitCode: tabixResult.exitCode,
                wallTime: tabixCompletedAt.timeIntervalSince(tabixClock.startedAt),
                stderr: tabixResult.stderr,
                startedAt: tabixClock.startedAt,
                completedAt: tabixCompletedAt
            )
        )
        guard tabixResult.isSuccess else {
            throw ViralVariantCallingPipelineError.indexingFailed(tabixResult.combinedOutput)
        }

        guard let referenceFASTASHA256 = ProvenanceRecorder.sha256(of: plan.referenceURL) else {
            throw ViralVariantCallingPipelineError.referenceStagingFailed("Failed to compute staged FASTA checksum.")
        }

        // Read once, so the run's note and its caller settings cannot disagree. iVar's step records no GFF input when
        // the export of the track it was to read failed, and that turns codon merging off too.
        let codonChoice = ivarCodonTrackChoice()
        let ivarSteps = provenanceSteps.filter { $0.toolName == "ivar" }
        let exportFailed = !ivarSteps.isEmpty && !ivarSteps.contains { $0.inputs.contains { $0.format == .gff3 } }
        let codonLeftOut = codonChoice.leftOut
            ?? codonChoice.read.flatMap { exportFailed ? AnnotationDatabase.LeftOutTrack(id: $0.id, name: $0.name) : nil }
        let codonTrack = codonLeftOut == nil ? codonChoice.read?.name : nil
        // A track the run read that ends left out is a write that failed, and one the reader named is a database it could not read.
        let codonOffNote = codonLeftOut.map { Self.codonMergingOffNote($0, exportFailed: codonChoice.leftOut == nil) }
        var notes = codonOffNote.map { [$0] } ?? []
        if let codonTrack {
            if !codonChoice.notRead.isEmpty {
                notes.append(Self.codonTrackNote(read: codonTrack, notRead: codonChoice.notRead))
            }
            notes += Self.codonTracksSkippedNotes(read: codonTrack, skipped: codonChoice.skipped)
        }

        return ViralVariantCallingPipelineResult(
            normalizedVCFURL: plan.normalizedVCFURL,
            stagedVCFGZURL: plan.stagedVCFGZURL,
            stagedTabixURL: plan.stagedTabixURL,
            referenceFASTAURL: plan.referenceURL,
            referenceFASTASHA256: referenceFASTASHA256,
            callerVersion: callerVersion,
            callerParametersJSON: callerParametersJSON(
                appliedMinimumAlleleFrequency: effectiveMinimumAlleleFrequency,
                appliedMinimumDepth: effectiveMinimumDepth,
                plan: plan,
                codonLeftOut: codonLeftOut,
                codonOffNote: codonOffNote,
                codonTrack: codonTrack
            ),
            commandLine: executedCommandLine,
            provenanceSteps: provenanceSteps,
            notes: notes
        )
    }

    /// The annotation track iVar reads codon positions from (IVAR-GFF-EXPORT-GAPS): the first listed track whose
    /// database opens and holds a CDS, with the names of the later tracks that hold one too. When no track that opens
    /// holds a CDS, the first track that could not be read is left out, since it may be the one that does. Empty for
    /// another caller and for a bundle with no annotation database, which are normal. The plan line, the run and its
    /// result all read this one choice, through the shared reader. The tracks listed before the one read that could not
    /// be read come back too (`skipped`), so the run can name them (IVAR-UNREADABLE-TRACK-SKIPPED-SILENT).
    private func ivarCodonTrackChoice() -> (
        read: AnnotationDatabase.OpenedTrack?, notRead: [String], leftOut: AnnotationDatabase.LeftOutTrack?,
        skipped: [AnnotationDatabase.LeftOutTrack]
    ) {
        guard request.caller == .ivar, let manifest = try? BundleManifest.load(from: request.bundleURL) else {
            return (nil, [], nil, [])
        }
        let tracks = AnnotationDatabase.openBundleTracks(bundleURL: request.bundleURL, manifest: manifest)
        let withCDS = tracks.opened.filter { $0.database.allTypes().contains("CDS") }
        let order = manifest.annotations.map(\.id)
        let readPosition = withCDS.first.flatMap { order.firstIndex(of: $0.id) }
        let skipped = tracks.leftOut.filter { track in
            guard let readPosition, let position = order.firstIndex(of: track.id) else { return false }
            return position < readPosition
        }
        return (withCDS.first, withCDS.dropFirst().map(\.name), withCDS.isEmpty ? tracks.leftOut.first : nil, skipped)
    }

    /// The run's words when more than one track holds a CDS, since iVar reads one GFF.
    static func codonTrackNote(read track: String, notRead others: [String]) -> String {
        "Codon and amino-acid changes come from \(track), the bundle's first annotation track with CDS features. "
            + "iVar reads one track, so it did not read \(others.joined(separator: ", "))."
    }

    /// The run's words for the tracks listed before the one iVar read whose databases could not be read, one note for
    /// those that cannot be read and one for those a newer Lungfish made, since each has its own remedy
    /// (IVAR-UNREADABLE-TRACK-SKIPPED-SILENT).
    static func codonTracksSkippedNotes(read track: String, skipped: [AnnotationDatabase.LeftOutTrack]) -> [String] {
        let words = AnnotationDatabase.LeftOutWords.self
        return [(false, false), (false, true), (true, false)].compactMap { newer, outside -> String? in
            let group = skipped.filter { ($0.madeByNewerVersion == true) == newer && ($0.outsideBundle == true) == outside }
            guard !group.isEmpty else { return nil }
            let one = group.count == 1
            return "\(words.names(group)) \(one ? "is" : "are") listed before \(track), the track the codon and "
                + "amino-acid changes come from, but \(one ? "its annotation database" : "their annotation databases") "
                + "\(words.matter(newer, one, outside: outside)), so iVar could not check \(one ? "it" : "them") for CDS features. "
                + "\(words.fix(newer, outside: outside)) Then call variants again."
        }
    }

    /// The run's words when codon merging was off for a left-out track: the cause, then the effect, then the remedy and
    /// the step to repeat, since the calls of this run stay without codon or amino-acid changes until they are made again.
    /// A database a newer Lungfish made says to update and not to import again (IVAR-NOTE-NEWER-DB-WORDS). A track whose
    /// database opened but whose GFF could not be written says so, with a remedy for the disk (IVAR-EXPORT-FAIL-WORDS).
    static func codonMergingOffNote(_ track: AnnotationDatabase.LeftOutTrack, exportFailed: Bool = false) -> String {
        let (newer, outside) = (track.madeByNewerVersion == true, track.outsideBundle == true)
        let cause = exportFailed
            ? "the annotations of \(track.name) could not be written for iVar"
            : "the annotation database of \(track.name) " + AnnotationDatabase.LeftOutWords.matter(newer, true, outside: outside)
        let remedy = exportFailed ? "Check that the disk has free space." : AnnotationDatabase.LeftOutWords.fix(newer, outside: outside)
        return "Codon merging was off for this run, because \(cause). "
            + "So the calls of this run carry no codon or amino-acid change. \(remedy) Then call variants again."
    }

    /// A post-call `bcftools view -i` filter applied to the raw caller VCF,
    /// in place, so the minimum AF and depth the user set in the dialog are
    /// actually honoured for the four callers that do not accept them as
    /// native flags (LoFreq, bcftools, Medaka, Clair3). iVar applies its own
    /// `-t`/`-m` thresholds during calling and is not touched here.
    ///
    /// Returns `nil` when no filter applies (iVar, or neither threshold set),
    /// so the caller can tell "not applicable" from "applied with these
    /// values" for provenance.
    struct ThresholdFilterOutcome {
        let step: VariantCallingProvenanceStep
        let appliedMinimumAlleleFrequency: Double?
        let appliedMinimumDepth: Int?
    }

    /// The bcftools filter expression fragment selecting the alt allele
    /// frequency for each caller's VCF tag layout, or `nil` if the caller
    /// does not emit a usable AF-bearing tag (in which case only the depth
    /// threshold, if any, is applied).
    private func alleleFrequencyExpression(for caller: ViralVariantCaller) -> String? {
        switch caller {
        case .lofreq:
            // LoFreq emits a per-record INFO/AF (confirmed via managed
            // lofreq call output).
            return "INFO/AF"
        case .medaka:
            // medaka.annotated.vcf (medaka 2.2.2) declares no AF. With
            // `medaka_variant -s` the annotator writes INFO/SR, the depth of
            // spanning reads best aligned to each allele as (ref fwd, ref
            // rev, alt fwd, alt rev), so the alt fraction is alt/(ref+alt).
            return "(INFO/SR[2]+INFO/SR[3])/(INFO/SR[0]+INFO/SR[1]+INFO/SR[2]+INFO/SR[3])"
        case .bcftools:
            // bcftools call has no native AF tag; with `-a FORMAT/AD` (added
            // in bcftoolsMpileupArguments) the alt-allele
            // frequency is AD[1]/(AD[0]+AD[1]).
            return "(FORMAT/AD[0:1])/(FORMAT/AD[0:0]+FORMAT/AD[0:1])"
        case .clair3:
            // Clair3 (per shared/utils.py / UnifyRepresentation.py) writes a
            // per-sample FORMAT/AF.
            return "FORMAT/AF"
        case .ivar:
            return nil
        }
    }

    private func depthExpression(for caller: ViralVariantCaller) -> String {
        switch caller {
        case .lofreq, .medaka:
            return "INFO/DP"
        case .bcftools, .clair3:
            return "FORMAT/DP"
        case .ivar:
            return "INFO/DP"
        }
    }

    /// Returns whether `tag` (e.g. `"AF"`, `"DP"`) is declared as an INFO or
    /// FORMAT field in the raw VCF's header. A filter expression that
    /// references an undeclared tag makes `bcftools view -i` fail closed
    /// with "tag is not defined in the VCF header" even when every record is
    /// missing that field for the same reason, so this is checked up front
    /// and the corresponding threshold is skipped (and not claimed as
    /// applied in provenance) rather than failing the whole variant call.
    private func vcfHeaderDeclaresTag(_ tag: String, at url: URL) -> Bool {
        guard let data = FileManager.default.contents(atPath: url.path),
              let text = String(data: data, encoding: .utf8) else {
            return false
        }
        for line in text.split(separator: "\n") {
            guard line.hasPrefix("##INFO=<ID=\(tag),") || line.hasPrefix("##FORMAT=<ID=\(tag),") else {
                if line.hasPrefix("#CHROM") { break }
                continue
            }
            return true
        }
        return false
    }

    private func applyThresholdFilterIfNeeded(
        plan: ViralVariantCallingExecutionPlan,
        progress: ProgressHandler?
    ) async throws -> ThresholdFilterOutcome? {
        guard request.caller != .ivar else { return nil }

        let minimumAlleleFrequency = request.minimumAlleleFrequency
        let minimumDepth = request.minimumDepth
        guard minimumAlleleFrequency != nil || minimumDepth != nil else { return nil }

        var conditions: [String] = []
        var appliedAF: Double?
        var appliedDP: Int?

        if let minimumAlleleFrequency, let afExpression = alleleFrequencyExpression(for: request.caller) {
            let afTag: String
            switch request.caller {
            case .bcftools: afTag = "AD"
            case .medaka: afTag = "SR"
            default: afTag = "AF"
            }
            if vcfHeaderDeclaresTag(afTag, at: plan.rawVCFURL) {
                conditions.append("\(afExpression)>=\(minimumAlleleFrequency)")
                appliedAF = minimumAlleleFrequency
            } else {
                logger.warning("Skipping minimum-AF filter for \(request.caller.rawValue, privacy: .public): raw VCF header does not declare \(afTag, privacy: .public)")
            }
        }
        if let minimumDepth {
            let dpTag = "DP"
            if vcfHeaderDeclaresTag(dpTag, at: plan.rawVCFURL) {
                conditions.append("\(depthExpression(for: request.caller))>=\(minimumDepth)")
                appliedDP = minimumDepth
            } else {
                logger.warning("Skipping minimum-depth filter for \(request.caller.rawValue, privacy: .public): raw VCF header does not declare \(dpTag, privacy: .public)")
            }
        }

        guard !conditions.isEmpty else { return nil }

        let expression = conditions.joined(separator: " && ")
        let filteredURL = plan.rawVCFURL
            .deletingLastPathComponent()
            .appendingPathComponent("threshold-filtered.vcf")
        let arguments = [
            "view",
            "-i", expression,
            "-o", filteredURL.path,
            plan.rawVCFURL.path,
        ]

        progress?(0.60, "Applying minimum AF and depth thresholds")
        let filterClock = ProvenanceRunClock()
        let result = try await toolRunner.run(
            .bcftools,
            arguments: arguments,
            workingDirectory: plan.workingDirectory,
            timeout: AnalysisTimeLimit.launchTimeout
        )
        let completedAt = filterClock.now
        guard result.isSuccess else {
            throw ViralVariantCallingPipelineError.callerExecutionFailed(result.combinedOutput)
        }

        let inputRecord = ProvenanceRecorder.fileRecord(url: plan.rawVCFURL, format: .vcf, role: .input)
        let outputRecord = ProvenanceRecorder.fileRecord(url: filteredURL, format: .vcf, role: .output)

        // Replace the raw VCF in place so every downstream step (reheader,
        // sort, bgzip, tabix) sees the filtered variants without needing to
        // know a filter ran.
        try FileManager.default.removeItem(at: plan.rawVCFURL)
        try FileManager.default.moveItem(at: filteredURL, to: plan.rawVCFURL)

        let step = VariantCallingProvenanceStep(
            toolName: "bcftools",
            toolVersion: await nativeToolVersion(for: .bcftools),
            command: await nativeCommand(for: .bcftools, arguments: arguments),
            inputs: [inputRecord],
            outputs: [outputRecord],
            exitCode: result.exitCode,
            wallTime: completedAt.timeIntervalSince(filterClock.startedAt),
            stderr: result.stderr,
            startedAt: filterClock.startedAt,
            completedAt: completedAt
        )
        return ThresholdFilterOutcome(
            step: step,
            appliedMinimumAlleleFrequency: appliedAF,
            appliedMinimumDepth: appliedDP
        )
    }

    private func stageAlignmentArtifacts(plan: ViralVariantCallingExecutionPlan) async throws -> [VariantCallingProvenanceStep] {
        let stagingClock = ProvenanceRunClock()
        do {
            if preflight.contigValidation == .matchedByAlias {
                return try await rewriteAlignmentHeader(plan: plan)
            } else {
                try stageInputArtifact(from: preflight.alignmentURL, to: plan.alignmentURL)
                try stageInputArtifact(from: preflight.alignmentIndexURL, to: plan.alignmentIndexURL)
                let completedAt = stagingClock.now
                return [
                    VariantCallingProvenanceStep(
                        toolName: "lungfish alignment-staging",
                        toolVersion: WorkflowRun.currentAppReleaseVersion,
                        command: [
                            "lungfish-internal", "stage-alignment",
                            "--input-bam", preflight.alignmentURL.path,
                            "--input-index", preflight.alignmentIndexURL.path,
                            "--output-bam", plan.alignmentURL.path,
                            "--output-index", plan.alignmentIndexURL.path,
                            "--mode", "symlink",
                        ],
                        inputs: [
                            ProvenanceRecorder.fileRecord(url: preflight.alignmentURL, format: .bam, role: .input),
                            ProvenanceRecorder.fileRecord(url: preflight.alignmentIndexURL, role: .index),
                        ],
                        outputs: [
                            ProvenanceRecorder.fileRecord(url: plan.alignmentURL, format: .bam, role: .output),
                            ProvenanceRecorder.fileRecord(url: plan.alignmentIndexURL, role: .index),
                        ],
                        exitCode: 0,
                        wallTime: completedAt.timeIntervalSince(stagingClock.startedAt),
                        stderr: nil,
                        startedAt: stagingClock.startedAt,
                        completedAt: completedAt
                    )
                ]
            }
        } catch {
            throw ViralVariantCallingPipelineError.alignmentStagingFailed(error.localizedDescription)
        }
    }

    private func stageReference(plan: ViralVariantCallingExecutionPlan) async throws -> [VariantCallingProvenanceStep] {
        let stagingClock = ProvenanceRunClock()
        do {
            if FileManager.default.fileExists(atPath: plan.referenceURL.path) {
                try FileManager.default.removeItem(at: plan.referenceURL)
            }

            if preflight.referenceFASTAURL.pathExtension.lowercased() == "gz" {
                let contents = try await GzipInputStream(url: preflight.referenceFASTAURL).readAll()
                try contents.write(to: plan.referenceURL, atomically: true, encoding: .utf8)
            } else {
                try FileManager.default.copyItem(at: preflight.referenceFASTAURL, to: plan.referenceURL)
            }
            let stagedAt = stagingClock.now

            let faiResult = try await toolRunner.indexFASTA(fastaPath: plan.referenceURL)
            let indexedAt = stagingClock.now
            guard faiResult.isSuccess else {
                throw ViralVariantCallingPipelineError.referenceStagingFailed(faiResult.combinedOutput)
            }
            return [
                VariantCallingProvenanceStep(
                    toolName: "lungfish reference-staging",
                    toolVersion: WorkflowRun.currentAppReleaseVersion,
                    command: [
                        "lungfish-internal", "stage-reference",
                        "--input", preflight.referenceFASTAURL.path,
                        "--output", plan.referenceURL.path,
                        "--mode", preflight.referenceFASTAURL.pathExtension.lowercased() == "gz" ? "decompress-gzip" : "copy",
                    ],
                    inputs: [
                        ProvenanceRecorder.fileRecord(url: preflight.referenceFASTAURL, format: .fasta, role: .reference)
                    ],
                    outputs: [
                        ProvenanceRecorder.fileRecord(url: plan.referenceURL, format: .fasta, role: .output)
                    ],
                    exitCode: 0,
                    wallTime: stagedAt.timeIntervalSince(stagingClock.startedAt),
                    stderr: nil,
                    startedAt: stagingClock.startedAt,
                    completedAt: stagedAt
                ),
                VariantCallingProvenanceStep(
                    toolName: "samtools",
                    toolVersion: await nativeToolVersion(for: .samtools),
                    command: await nativeCommand(for: .samtools, arguments: ["faidx", plan.referenceURL.path]),
                    inputs: [
                        ProvenanceRecorder.fileRecord(url: plan.referenceURL, format: .fasta, role: .input)
                    ],
                    outputs: [
                        ProvenanceRecorder.fileRecord(url: plan.referenceIndexURL, role: .index)
                    ],
                    exitCode: faiResult.exitCode,
                    wallTime: indexedAt.timeIntervalSince(stagedAt),
                    stderr: faiResult.stderr,
                    startedAt: stagedAt,
                    completedAt: indexedAt
                )
            ]
        } catch let error as ViralVariantCallingPipelineError {
            throw error
        } catch {
            throw ViralVariantCallingPipelineError.referenceStagingFailed(error.localizedDescription)
        }
    }

    private func runCaller(plan: ViralVariantCallingExecutionPlan) async throws -> (commandLine: String, steps: [VariantCallingProvenanceStep]) {
        switch request.caller {
        case .lofreq:
            let tool = nativeTool(for: request.caller)
            if lofreqRequiresIndelQualityPreprocessing {
                let indelqualBAMURL = lofreqIndelqualBAMURL(plan: plan)
                let indelqualIndexURL = lofreqIndelqualIndexURL(indelqualBAMURL: indelqualBAMURL)
                let indelqualArguments = lofreqIndelqualArguments(plan: plan, outputBAMURL: indelqualBAMURL)
                let indelqualClock = ProvenanceRunClock()
                let indelqualResult = try await toolRunner.run(
                    .lofreq,
                    arguments: indelqualArguments,
                    workingDirectory: plan.workingDirectory,
                    timeout: AnalysisTimeLimit.launchTimeout
                )
                let indelqualCompletedAt = indelqualClock.now
                guard indelqualResult.isSuccess else {
                    throw ViralVariantCallingPipelineError.callerExecutionFailed(indelqualResult.combinedOutput)
                }
                let indelqualCommand = await nativeCommand(for: tool, arguments: indelqualArguments)
                let indelqualStep = VariantCallingProvenanceStep(
                    toolName: tool.executableName,
                    toolVersion: await nativeToolVersion(for: tool),
                    command: indelqualCommand,
                    inputs: [
                        ProvenanceRecorder.fileRecord(url: plan.referenceURL, format: .fasta, role: .reference),
                        ProvenanceRecorder.fileRecord(url: plan.alignmentURL, format: .bam, role: .input),
                        ProvenanceRecorder.fileRecord(url: plan.alignmentIndexURL, role: .index),
                    ],
                    outputs: [ProvenanceRecorder.fileRecord(url: indelqualBAMURL, format: .bam, role: .output)],
                    exitCode: indelqualResult.exitCode,
                    wallTime: indelqualCompletedAt.timeIntervalSince(indelqualClock.startedAt),
                    stderr: indelqualResult.stderr,
                    startedAt: indelqualClock.startedAt,
                    completedAt: indelqualCompletedAt
                )

                let indexArguments = lofreqIndexArguments(indelqualBAMURL: indelqualBAMURL)
                let indexClock = ProvenanceRunClock()
                let indexResult = try await toolRunner.run(
                    .lofreq,
                    arguments: indexArguments,
                    workingDirectory: plan.workingDirectory,
                    timeout: AnalysisTimeLimit.launchTimeout
                )
                let indexCompletedAt = indexClock.now
                guard indexResult.isSuccess else {
                    throw ViralVariantCallingPipelineError.callerExecutionFailed(indexResult.combinedOutput)
                }
                let indexCommand = await nativeCommand(for: tool, arguments: indexArguments)
                let indexStep = VariantCallingProvenanceStep(
                    toolName: tool.executableName,
                    toolVersion: await nativeToolVersion(for: tool),
                    command: indexCommand,
                    inputs: [ProvenanceRecorder.fileRecord(url: indelqualBAMURL, format: .bam, role: .input)],
                    outputs: [ProvenanceRecorder.fileRecord(url: indelqualIndexURL, role: .index)],
                    exitCode: indexResult.exitCode,
                    wallTime: indexCompletedAt.timeIntervalSince(indexClock.startedAt),
                    stderr: indexResult.stderr,
                    startedAt: indexClock.startedAt,
                    completedAt: indexCompletedAt
                )

                let callArguments = lofreqCallArguments(plan: plan, alignmentURL: indelqualBAMURL)
                let callClock = ProvenanceRunClock()
                let callResult = try await toolRunner.run(
                    .lofreq,
                    arguments: callArguments,
                    workingDirectory: plan.workingDirectory,
                    timeout: AnalysisTimeLimit.launchTimeout
                )
                let callCompletedAt = callClock.now
                guard callResult.isSuccess else {
                    throw ViralVariantCallingPipelineError.callerExecutionFailed(callResult.combinedOutput)
                }
                let callCommand = await nativeCommand(for: tool, arguments: callArguments)
                let callStep = VariantCallingProvenanceStep(
                    toolName: tool.executableName,
                    toolVersion: await nativeToolVersion(for: tool),
                    command: callCommand,
                    inputs: [
                        ProvenanceRecorder.fileRecord(url: plan.referenceURL, format: .fasta, role: .reference),
                        ProvenanceRecorder.fileRecord(url: indelqualBAMURL, format: .bam, role: .input),
                        ProvenanceRecorder.fileRecord(url: indelqualIndexURL, role: .index),
                    ],
                    outputs: [ProvenanceRecorder.fileRecord(url: plan.rawVCFURL, format: .vcf, role: .output)],
                    exitCode: callResult.exitCode,
                    wallTime: callCompletedAt.timeIntervalSince(callClock.startedAt),
                    stderr: callResult.stderr,
                    startedAt: callClock.startedAt,
                    completedAt: callCompletedAt
                )
                return (
                    [
                        shellCommand(indelqualCommand),
                        shellCommand(indexCommand),
                        shellCommand(callCommand),
                    ].joined(separator: " && "),
                    [indelqualStep, indexStep, callStep]
                )
            }

            let arguments = lofreqCallArguments(plan: plan, alignmentURL: plan.alignmentURL)
            let lofreqClock = ProvenanceRunClock()
            let result = try await toolRunner.run(
                .lofreq,
                arguments: arguments,
                workingDirectory: plan.workingDirectory,
                timeout: AnalysisTimeLimit.launchTimeout
            )
            let completedAt = lofreqClock.now
            guard result.isSuccess else {
                throw ViralVariantCallingPipelineError.callerExecutionFailed(result.combinedOutput)
            }
            let step = VariantCallingProvenanceStep(
                toolName: tool.executableName,
                toolVersion: await nativeToolVersion(for: tool),
                command: await nativeCommand(for: tool, arguments: arguments),
                inputs: [
                    ProvenanceRecorder.fileRecord(url: plan.referenceURL, format: .fasta, role: .reference),
                    ProvenanceRecorder.fileRecord(url: plan.alignmentURL, format: .bam, role: .input),
                    ProvenanceRecorder.fileRecord(url: plan.alignmentIndexURL, role: .index),
                ],
                outputs: [ProvenanceRecorder.fileRecord(url: plan.rawVCFURL, format: .vcf, role: .output)],
                exitCode: result.exitCode,
                wallTime: completedAt.timeIntervalSince(lofreqClock.startedAt),
                stderr: result.stderr,
                startedAt: lofreqClock.startedAt,
                completedAt: completedAt
            )
            return (([tool.executableName] + arguments).map(shellEscape).joined(separator: " "), [step])
        case .ivar:
            let gffURL = await exportBundleGFFIfAvailable(plan: plan)
            let mpileupArguments = ivarMpileupArguments(plan: plan)
            let variantArguments = ivarVariantArguments(plan: plan, gffURL: gffURL)
            let mpileupCommand = await nativeCommand(for: .samtools, arguments: mpileupArguments)
            let variantCommand = await nativeCommand(for: .ivar, arguments: variantArguments)
            let pipeRecord = FileRecord(
                path: "pipe:stdout:samtools-mpileup",
                format: .text,
                role: .output
            )
            let ivarClock = ProvenanceRunClock()
            let result = try await toolRunner.runPipeline(
                [
                    NativePipelineStage(.samtools, arguments: mpileupArguments),
                    NativePipelineStage(.ivar, arguments: variantArguments),
                ],
                workingDirectory: plan.workingDirectory,
                timeout: AnalysisTimeLimit.launchTimeout
            )
            let completedAt = ivarClock.now
            guard result.isSuccess else {
                throw ViralVariantCallingPipelineError.callerExecutionFailed(result.combinedStderr)
            }
            let tsvURL = plan.workingDirectory.appendingPathComponent("ivar.tsv-prefix.tsv")
            let allHapURL = plan.workingDirectory.appendingPathComponent("ivar.all-haplotypes.vcf")
            let manifest = try BundleManifest.load(from: request.bundleURL)
            let contigs = (manifest.genome?.chromosomes ?? []).map { chrom in
                IVarTSVToVCFConverter.Contig(name: chrom.name, length: Int(chrom.length))
            }
            let ivarVersion = await nativeToolVersion(for: .ivar)
            let options = IVarTSVToVCFConverter.Options(
                consensusAF: request.ivarConsensusAF,
                mergeAFThreshold: request.ivarMergeAFThreshold,
                badQualityThreshold: request.ivarBadQualityThreshold,
                ignoreStrandBias: request.ivarIgnoreStrandBias,
                sourceLine: Self.ivarVCFSourceLine(
                    ivarVersion: ivarVersion,
                    lungfishVersion: WorkflowRun.currentAppVersion
                ),
                contigs: contigs,
                gffMissingNote: gffURL == nil,
                sampleName: Self.ivarVCFSampleName(for: preflight.alignmentTrack)
            )
            try IVarTSVToVCFConverter().convert(
                tsvURL: tsvURL,
                primaryVCFURL: plan.rawVCFURL,
                allHaplotypesVCFURL: allHapURL,
                options: options
            )
            let conversionCompletedAt = ivarClock.now
            let samtoolsStep = VariantCallingProvenanceStep(
                toolName: "samtools",
                toolVersion: await nativeToolVersion(for: .samtools),
                command: mpileupCommand,
                inputs: [
                    ProvenanceRecorder.fileRecord(url: plan.referenceURL, format: .fasta, role: .reference),
                    ProvenanceRecorder.fileRecord(url: plan.alignmentURL, format: .bam, role: .input),
                    ProvenanceRecorder.fileRecord(url: plan.alignmentIndexURL, role: .index),
                ],
                outputs: [pipeRecord],
                exitCode: result.exitCodes.indices.contains(0) ? result.exitCodes[0] : nil,
                wallTime: completedAt.timeIntervalSince(ivarClock.startedAt),
                stderr: result.stderrByStage.indices.contains(0) ? result.stderrByStage[0] : nil,
                startedAt: ivarClock.startedAt,
                completedAt: completedAt
            )
            let ivarInputs = gffURL
                .map { [ProvenanceRecorder.fileRecord(url: $0, format: .gff3, role: .input)] }
                ?? []
            let ivarStep = VariantCallingProvenanceStep(
                toolName: "ivar",
                toolVersion: await nativeToolVersion(for: .ivar),
                command: variantCommand,
                inputs: [
                    FileRecord(path: pipeRecord.path, format: pipeRecord.format, role: .input),
                    ProvenanceRecorder.fileRecord(url: plan.referenceURL, format: .fasta, role: .reference),
                ] + ivarInputs,
                outputs: [ProvenanceRecorder.fileRecord(url: tsvURL, format: .text, role: .output)],
                exitCode: result.exitCodes.indices.contains(1) ? result.exitCodes[1] : nil,
                wallTime: completedAt.timeIntervalSince(ivarClock.startedAt),
                stderr: result.stderrByStage.indices.contains(1) ? result.stderrByStage[1] : nil,
                startedAt: ivarClock.startedAt,
                completedAt: completedAt
            )
            let converterStep = VariantCallingProvenanceStep(
                toolName: "lungfish ivar-tsv-to-vcf-converter",
                toolVersion: WorkflowRun.currentAppReleaseVersion,
                command: [
                    "lungfish-internal", "ivar-tsv-to-vcf",
                    "--input", tsvURL.path,
                    "--output", plan.rawVCFURL.path,
                    "--all-haplotypes-output", allHapURL.path,
                    "--consensus-af", String(request.ivarConsensusAF),
                    "--merge-af-threshold", String(request.ivarMergeAFThreshold),
                    "--codon-merge-rule", "every-frequency-above-consensus-af-else-one-record-for-each-change",
                    "--bad-quality-threshold", String(request.ivarBadQualityThreshold),
                    "--ignore-strand-bias", String(request.ivarIgnoreStrandBias),
                ],
                inputs: [ProvenanceRecorder.fileRecord(url: tsvURL, format: .text, role: .input)],
                outputs: [
                    ProvenanceRecorder.fileRecord(url: plan.rawVCFURL, format: .vcf, role: .output),
                    ProvenanceRecorder.fileRecord(url: allHapURL, format: .vcf, role: .output),
                ],
                exitCode: 0,
                wallTime: conversionCompletedAt.timeIntervalSince(completedAt),
                stderr: nil,
                startedAt: completedAt,
                completedAt: conversionCompletedAt
            )
            return (
                "\(shellCommand(mpileupCommand)) | \(shellCommand(variantCommand))",
                [samtoolsStep, ivarStep, converterStep]
            )
        case .bcftools:
            let mpileupArguments = bcftoolsMpileupArguments(plan: plan)
            let callArguments = bcftoolsCallArguments(plan: plan)
            let mpileupCommand = await nativeCommand(for: .bcftools, arguments: mpileupArguments)
            let callCommand = await nativeCommand(for: .bcftools, arguments: callArguments)
            let pipeRecord = FileRecord(
                path: "pipe:stdout:bcftools-mpileup",
                format: .bcf,
                role: .output
            )
            let bcftoolsClock = ProvenanceRunClock()
            let result = try await toolRunner.runPipeline(
                [
                    NativePipelineStage(.bcftools, arguments: mpileupArguments),
                    NativePipelineStage(.bcftools, arguments: callArguments),
                ],
                workingDirectory: plan.workingDirectory,
                timeout: AnalysisTimeLimit.launchTimeout
            )
            let completedAt = bcftoolsClock.now
            let mpileupStep = VariantCallingProvenanceStep(
                toolName: "bcftools",
                toolVersion: await nativeToolVersion(for: .bcftools),
                command: mpileupCommand,
                inputs: [
                    ProvenanceRecorder.fileRecord(url: plan.referenceURL, format: .fasta, role: .reference),
                    ProvenanceRecorder.fileRecord(url: plan.alignmentURL, format: .bam, role: .input),
                    ProvenanceRecorder.fileRecord(url: plan.alignmentIndexURL, role: .index),
                ],
                outputs: [pipeRecord],
                exitCode: result.exitCodes.indices.contains(0) ? result.exitCodes[0] : nil,
                wallTime: completedAt.timeIntervalSince(bcftoolsClock.startedAt),
                stderr: result.stderrByStage.indices.contains(0) ? result.stderrByStage[0] : nil,
                startedAt: bcftoolsClock.startedAt,
                completedAt: completedAt
            )
            let callStep = VariantCallingProvenanceStep(
                toolName: "bcftools",
                toolVersion: await nativeToolVersion(for: .bcftools),
                command: callCommand,
                inputs: [
                    FileRecord(path: pipeRecord.path, format: pipeRecord.format, role: .input),
                    ProvenanceRecorder.fileRecord(url: plan.referenceURL, format: .fasta, role: .reference),
                ],
                outputs: [ProvenanceRecorder.fileRecord(url: plan.rawVCFURL, format: .vcf, role: .output)],
                exitCode: result.exitCodes.indices.contains(1) ? result.exitCodes[1] : nil,
                wallTime: completedAt.timeIntervalSince(bcftoolsClock.startedAt),
                stderr: result.stderrByStage.indices.contains(1) ? result.stderrByStage[1] : nil,
                startedAt: bcftoolsClock.startedAt,
                completedAt: completedAt
            )
            guard result.isSuccess else {
                throw ViralVariantCallingPipelineError.callerExecutionFailed(result.combinedStderr)
            }
            return (
                "\(shellCommand(mpileupCommand)) | \(shellCommand(callCommand))",
                [mpileupStep, callStep]
            )
        case .medaka:
            // medaka 2.x: `medaka_variant` aligns the reads with mini_align,
            // runs `medaka inference` and `medaka vcf`, sorts, and annotates
            // depth and allele frequency into <out>/medaka.annotated.vcf.
            let tool = NativeTool.medakaVariant
            let arguments = medakaArguments(plan: plan)
            let annotatedVCF = plan.medakaOutputDirectory.appendingPathComponent("medaka.annotated.vcf")
            let medakaClock = ProvenanceRunClock()
            let result = try await toolRunner.run(
                tool,
                arguments: arguments,
                workingDirectory: plan.workingDirectory,
                timeout: AnalysisTimeLimit.launchTimeout
            )
            let completedAt = medakaClock.now
            let step = VariantCallingProvenanceStep(
                toolName: tool.executableName,
                toolVersion: await nativeToolVersion(for: .medaka),
                command: await nativeCommand(for: tool, arguments: arguments),
                inputs: [
                    ProvenanceRecorder.fileRecord(url: plan.referenceURL, format: .fasta, role: .reference),
                    plan.medakaFASTQURL.map { ProvenanceRecorder.fileRecord(url: $0, format: .fastq, role: .input) },
                ].compactMap { $0 },
                outputs: [ProvenanceRecorder.fileRecord(url: annotatedVCF, format: .vcf, role: .output)],
                exitCode: result.exitCode,
                wallTime: completedAt.timeIntervalSince(medakaClock.startedAt),
                stderr: result.stderr,
                startedAt: medakaClock.startedAt,
                completedAt: completedAt
            )
            guard result.isSuccess else {
                throw ViralVariantCallingPipelineError.callerExecutionFailed(result.combinedOutput)
            }
            try adoptCallerOutput(annotatedVCF, as: plan.rawVCFURL)
            return (([tool.executableName] + arguments).map(shellEscape).joined(separator: " "), [step])
        case .clair3:
            let tool = NativeTool.clair3
            let arguments = clair3Arguments(plan: plan)
            let mergedVCFGZ = plan.clair3OutputDirectory.appendingPathComponent("merge_output.vcf.gz")
            let clair3Clock = ProvenanceRunClock()
            let result = try await toolRunner.run(
                tool,
                arguments: arguments,
                workingDirectory: plan.workingDirectory,
                timeout: AnalysisTimeLimit.launchTimeout
            )
            let completedAt = clair3Clock.now
            let step = VariantCallingProvenanceStep(
                toolName: tool.executableName,
                toolVersion: await nativeToolVersion(for: tool),
                command: await nativeCommand(for: tool, arguments: arguments),
                inputs: [
                    ProvenanceRecorder.fileRecord(url: plan.referenceURL, format: .fasta, role: .reference),
                    ProvenanceRecorder.fileRecord(url: plan.alignmentURL, format: .bam, role: .input),
                    ProvenanceRecorder.fileRecord(url: plan.alignmentIndexURL, role: .index),
                ] + (plan.clair3ModelPath.map { [ProvenanceRecorder.fileRecord(url: $0, role: .reference)] } ?? []),
                outputs: [ProvenanceRecorder.fileRecord(url: mergedVCFGZ, format: .vcf, role: .output)],
                exitCode: result.exitCode,
                wallTime: completedAt.timeIntervalSince(clair3Clock.startedAt),
                stderr: result.stderr,
                startedAt: clair3Clock.startedAt,
                completedAt: completedAt
            )
            guard result.isSuccess else {
                throw ViralVariantCallingPipelineError.callerExecutionFailed(result.combinedOutput)
            }
            // merge_output.vcf.gz is bgzipped. The raw VCF must be plain text:
            // the threshold filter reads its header to decide whether AF and
            // DP are declared, and a gzip stream read as UTF-8 declares
            // nothing, which silently dropped both thresholds.
            if FileManager.default.fileExists(atPath: mergedVCFGZ.path) {
                do {
                    let text = try await GzipInputStream(url: mergedVCFGZ).readAll()
                    if FileManager.default.fileExists(atPath: plan.rawVCFURL.path) {
                        try FileManager.default.removeItem(at: plan.rawVCFURL)
                    }
                    try text.write(to: plan.rawVCFURL, atomically: true, encoding: .utf8)
                } catch {
                    throw ViralVariantCallingPipelineError.normalizationFailed(
                        "Could not decompress Clair3 output \(mergedVCFGZ.path): \(error.localizedDescription)"
                    )
                }
            }
            return (([tool.executableName] + arguments).map(shellEscape).joined(separator: " "), [step])
        }
    }

    private func adoptCallerOutput(_ producedVCF: URL, as rawVCFURL: URL) throws {
        guard FileManager.default.fileExists(atPath: producedVCF.path) else {
            throw ViralVariantCallingPipelineError.missingCallerOutput(producedVCF.path)
        }
        if FileManager.default.fileExists(atPath: rawVCFURL.path) {
            try FileManager.default.removeItem(at: rawVCFURL)
        }
        try FileManager.default.copyItem(at: producedVCF, to: rawVCFURL)
    }

    private func stageInputArtifact(from sourceURL: URL, to stagedURL: URL) throws {
        if FileManager.default.fileExists(atPath: stagedURL.path) {
            try FileManager.default.removeItem(at: stagedURL)
        }
        try FileManager.default.createSymbolicLink(at: stagedURL, withDestinationURL: sourceURL)
    }

    private func rewriteAlignmentHeader(plan: ViralVariantCallingExecutionPlan) async throws -> [VariantCallingProvenanceStep] {
        let headerRewriteClock = ProvenanceRunClock()
        let headerResult = try await toolRunner.run(
            .samtools,
            arguments: ["view", "-H", preflight.alignmentURL.path],
            timeout: 120
        )
        let headerCompletedAt = headerRewriteClock.now
        guard headerResult.isSuccess else {
            throw ViralVariantCallingPipelineError.alignmentStagingFailed(headerResult.combinedOutput)
        }

        let rewrittenHeader = remapAlignmentHeader(headerResult.stdout)
        let rawHeaderURL = plan.workingDirectory.appendingPathComponent("original-header.sam")
        let rewrittenHeaderURL = plan.workingDirectory.appendingPathComponent("rewritten-header.sam")
        try headerResult.stdout.write(to: rawHeaderURL, atomically: true, encoding: .utf8)
        try rewrittenHeader.write(to: rewrittenHeaderURL, atomically: true, encoding: .utf8)

        let reheaderStartedAt = headerRewriteClock.now
        let reheaderResult = try await toolRunner.runWithFileOutput(
            .samtools,
            arguments: ["reheader", rewrittenHeaderURL.path, preflight.alignmentURL.path],
            outputFile: plan.alignmentURL,
            workingDirectory: plan.workingDirectory,
            timeout: AnalysisTimeLimit.launchTimeout
        )
        let reheaderCompletedAt = headerRewriteClock.now
        guard reheaderResult.isSuccess else {
            throw ViralVariantCallingPipelineError.alignmentStagingFailed(reheaderResult.combinedOutput)
        }

        let indexStartedAt = headerRewriteClock.now
        let indexResult = try await toolRunner.run(
            .samtools,
            arguments: ["index", plan.alignmentURL.path],
            workingDirectory: plan.workingDirectory,
            timeout: AnalysisTimeLimit.launchTimeout
        )
        let indexCompletedAt = headerRewriteClock.now
        guard indexResult.isSuccess else {
            throw ViralVariantCallingPipelineError.alignmentStagingFailed(indexResult.combinedOutput)
        }
        return [
            VariantCallingProvenanceStep(
                toolName: "samtools",
                toolVersion: await nativeToolVersion(for: .samtools),
                command: await nativeCommand(for: .samtools, arguments: ["view", "-H", preflight.alignmentURL.path]),
                inputs: [ProvenanceRecorder.fileRecord(url: preflight.alignmentURL, format: .bam, role: .input)],
                outputs: [ProvenanceRecorder.fileRecord(url: rawHeaderURL, format: .sam, role: .output)],
                exitCode: headerResult.exitCode,
                wallTime: headerCompletedAt.timeIntervalSince(headerRewriteClock.startedAt),
                stderr: headerResult.stderr,
                startedAt: headerRewriteClock.startedAt,
                completedAt: headerCompletedAt
            ),
            VariantCallingProvenanceStep(
                toolName: "lungfish alignment-header-remap",
                toolVersion: WorkflowRun.currentAppReleaseVersion,
                command: [
                    "lungfish-internal", "remap-sam-header",
                    "--input-header", rawHeaderURL.path,
                    "--output-header", rewrittenHeaderURL.path,
                    "--reference-name-map", referenceNameMapDescription(),
                ],
                inputs: [ProvenanceRecorder.fileRecord(url: rawHeaderURL, format: .sam, role: .input)],
                outputs: [ProvenanceRecorder.fileRecord(url: rewrittenHeaderURL, format: .sam, role: .output)],
                exitCode: 0,
                wallTime: reheaderStartedAt.timeIntervalSince(headerCompletedAt),
                stderr: nil,
                startedAt: headerCompletedAt,
                completedAt: reheaderStartedAt
            ),
            VariantCallingProvenanceStep(
                toolName: "samtools",
                toolVersion: await nativeToolVersion(for: .samtools),
                command: await nativeCommand(
                    for: .samtools,
                    arguments: ["reheader", rewrittenHeaderURL.path, preflight.alignmentURL.path]
                ),
                inputs: [
                    ProvenanceRecorder.fileRecord(url: preflight.alignmentURL, format: .bam, role: .input),
                    ProvenanceRecorder.fileRecord(url: rewrittenHeaderURL, format: .sam, role: .input),
                ],
                outputs: [ProvenanceRecorder.fileRecord(url: plan.alignmentURL, format: .bam, role: .output)],
                exitCode: reheaderResult.exitCode,
                wallTime: reheaderCompletedAt.timeIntervalSince(reheaderStartedAt),
                stderr: reheaderResult.stderr,
                startedAt: reheaderStartedAt,
                completedAt: reheaderCompletedAt
            ),
            VariantCallingProvenanceStep(
                toolName: "samtools",
                toolVersion: await nativeToolVersion(for: .samtools),
                command: await nativeCommand(for: .samtools, arguments: ["index", plan.alignmentURL.path]),
                inputs: [ProvenanceRecorder.fileRecord(url: plan.alignmentURL, format: .bam, role: .input)],
                outputs: [ProvenanceRecorder.fileRecord(url: plan.alignmentIndexURL, role: .index)],
                exitCode: indexResult.exitCode,
                wallTime: indexCompletedAt.timeIntervalSince(indexStartedAt),
                stderr: indexResult.stderr,
                startedAt: indexStartedAt,
                completedAt: indexCompletedAt
            ),
        ]
    }

    private func remapAlignmentHeader(_ headerText: String) -> String {
        let lines = headerText.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            guard line.hasPrefix("@SQ") else {
                return String(line)
            }

            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            let rewrittenFields = fields.map { field -> String in
                guard field.hasPrefix("SN:") else {
                    return field
                }
                let originalName = String(field.dropFirst(3))
                let remappedName = preflight.referenceNameMap[originalName] ?? originalName
                return "SN:\(remappedName)"
            }
            return rewrittenFields.joined(separator: "\t")
        }
        return lines.joined(separator: "\n")
    }

    private func referenceNameMapDescription() -> String {
        preflight.referenceNameMap
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: ",")
    }

    private func rawVCFFileName() -> String {
        switch request.caller {
        case .lofreq:
            return "lofreq.raw.vcf"
        case .ivar:
            return "ivar.raw.vcf"
        case .medaka:
            return "medaka.raw.vcf"
        case .bcftools:
            return "bcftools.raw.vcf"
        case .clair3:
            return "clair3.raw.vcf"
        }
    }

    private func commandLine(
        caller: ViralVariantCaller,
        workingDirectory: URL,
        referenceURL: URL,
        alignmentURL: URL,
        medakaFASTQURL: URL?,
        rawVCFURL: URL,
        platform: VariantCallingPlatform?,
        clair3ModelPath: URL?
    ) -> String {
        let plan = placeholderPlan(
            workingDirectory: workingDirectory,
            referenceURL: referenceURL,
            alignmentURL: alignmentURL,
            medakaFASTQURL: medakaFASTQURL,
            rawVCFURL: rawVCFURL,
            platform: platform,
            clair3ModelPath: clair3ModelPath
        )
        switch caller {
        case .lofreq:
            if lofreqRequiresIndelQualityPreprocessing {
                let indelqualBAMURL = lofreqIndelqualBAMURL(plan: plan)
                return [
                    ([nativeTool(for: caller).executableName] + lofreqIndelqualArguments(
                        plan: plan,
                        outputBAMURL: indelqualBAMURL
                    )).map(shellEscape).joined(separator: " "),
                    ([nativeTool(for: caller).executableName] + lofreqIndexArguments(
                        indelqualBAMURL: indelqualBAMURL
                    )).map(shellEscape).joined(separator: " "),
                    ([nativeTool(for: caller).executableName] + lofreqCallArguments(
                        plan: plan,
                        alignmentURL: indelqualBAMURL
                    )).map(shellEscape).joined(separator: " "),
                ].joined(separator: " && ")
            }
            return ([nativeTool(for: caller).executableName] + lofreqCallArguments(
                plan: plan,
                alignmentURL: plan.alignmentURL
            )).map(shellEscape).joined(separator: " ")
        case .ivar:
            return """
            samtools \(ivarMpileupArguments(plan: plan).map(shellEscape).joined(separator: " ")) | ivar \(ivarVariantArguments(plan: plan, gffURL: plannedIVarGFFURL(workingDirectory: workingDirectory)).map(shellEscape).joined(separator: " "))
            """
        case .medaka:
            return ([NativeTool.medakaVariant.executableName] + medakaArguments(
                plan: plan
            )).map(shellEscape).joined(separator: " ")
        case .bcftools:
            return """
            bcftools \(bcftoolsMpileupArguments(plan: plan).map(shellEscape).joined(separator: " ")) | bcftools \(bcftoolsCallArguments(plan: plan).map(shellEscape).joined(separator: " "))
            """
        case .clair3:
            return ([nativeTool(for: caller).executableName] + clair3Arguments(
                plan: plan
            )).map(shellEscape).joined(separator: " ")
        }
    }

    private func placeholderPlan(
        workingDirectory: URL,
        referenceURL: URL,
        alignmentURL: URL,
        medakaFASTQURL: URL?,
        rawVCFURL: URL,
        platform: VariantCallingPlatform?,
        clair3ModelPath: URL?
    ) -> ViralVariantCallingExecutionPlan {
        ViralVariantCallingExecutionPlan(
            caller: request.caller,
            workingDirectory: workingDirectory,
            alignmentURL: alignmentURL,
            alignmentIndexURL: alignmentURL.appendingPathExtension("bai"),
            referenceURL: referenceURL,
            referenceIndexURL: referenceURL.appendingPathExtension("fai"),
            medakaFASTQURL: medakaFASTQURL,
            rawVCFURL: rawVCFURL,
            normalizedVCFURL: rawVCFURL.deletingLastPathComponent().appendingPathComponent("variants.normalized.vcf"),
            stagedVCFGZURL: rawVCFURL.deletingLastPathComponent().appendingPathComponent("variants.vcf.gz"),
            stagedTabixURL: rawVCFURL.deletingLastPathComponent().appendingPathComponent("variants.vcf.gz.tbi"),
            commandLine: "",
            platform: platform,
            clair3ModelPath: clair3ModelPath
        )
    }

    /// The GFF the plan line names. The run passes `-g` for the track `ivarCodonTrackChoice()` reads, the first whose
    /// database opens and holds a CDS (`exportBundleGFFIfAvailable`), so the plan applies the same choice
    /// (IVAR-PLAN-LINE-SAYS-GFF, IVAR-GFF-EXPORT-GAPS).
    private func plannedIVarGFFURL(workingDirectory: URL) -> URL? {
        guard ivarCodonTrackChoice().read != nil else { return nil }
        return workingDirectory.appendingPathComponent("ivar-annotations.gff3")
    }

    private var lofreqRequiresIndelQualityPreprocessing: Bool {
        request.advancedArguments.contains("--call-indels")
    }

    private func lofreqIndelqualBAMURL(plan: ViralVariantCallingExecutionPlan) -> URL {
        plan.rawVCFURL.deletingLastPathComponent().appendingPathComponent("lofreq.indelqual.bam")
    }

    private func lofreqIndelqualIndexURL(indelqualBAMURL: URL) -> URL {
        indelqualBAMURL.appendingPathExtension("bai")
    }

    private func lofreqIndelqualArguments(
        plan: ViralVariantCallingExecutionPlan,
        outputBAMURL: URL
    ) -> [String] {
        [
            "indelqual",
            "--dindel",
            "-f", plan.referenceURL.path,
            "-o", outputBAMURL.path,
            plan.alignmentURL.path,
        ]
    }

    private func lofreqIndexArguments(indelqualBAMURL: URL) -> [String] {
        ["index", indelqualBAMURL.path]
    }

    private func lofreqCallArguments(plan: ViralVariantCallingExecutionPlan, alignmentURL: URL) -> [String] {
        return ["call"]
            + request.advancedArguments
            + [
            "-f", plan.referenceURL.path,
            "-o", plan.rawVCFURL.path,
            alignmentURL.path,
        ]
    }

    private func ivarMpileupArguments(plan: ViralVariantCallingExecutionPlan) -> [String] {
        [
            "mpileup",
            "-aa",
            "-A",
            "-d", "600000",
            "-B",
            "-Q", "20",
            "-q", "0",
            "-f", plan.referenceURL.path,
            plan.alignmentURL.path,
        ]
    }

    /// The `##source=` line of an iVar VCF. `lungfishVersion` is
    /// `WorkflowRun.currentAppVersion`, which already reads
    /// `Lungfish <version> (<build>)`, so it is not prefixed again (the
    /// header used to read `Lungfish Lungfish 2026.9.52 (dev)`).
    static func ivarVCFSourceLine(ivarVersion: String, lungfishVersion: String) -> String {
        "iVar \(ivarVersion) (TSV-to-VCF: \(lungfishVersion))"
    }

    /// The sample column name of an iVar VCF: the alignment's `@RG SM:`
    /// sample, which is what bcftools names its sample column from, else
    /// the alignment track's name. iVar itself writes no VCF, and the
    /// converter's default (the TSV's basename) named the column
    /// `ivar.tsv-prefix` after the scratch prefix passed to `ivar variants`.
    static func ivarVCFSampleName(for alignmentTrack: AlignmentTrackInfo) -> String {
        let sampleNames = alignmentTrack.sampleNames
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if let sample = sampleNames.first {
            return sample
        }
        let trackName = alignmentTrack.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trackName.isEmpty ? alignmentTrack.id : trackName
    }

    private func ivarVariantArguments(plan: ViralVariantCallingExecutionPlan, gffURL: URL?) -> [String] {
        let prefix = plan.workingDirectory.appendingPathComponent("ivar.tsv-prefix").path
        var args: [String] = ["variants"]
        args.append(contentsOf: request.advancedArguments)
        args.append(contentsOf: [
            "-p", prefix,
            "-q", "20",
            "-t", String(request.minimumAlleleFrequency ?? 0.05),
            "-m", String(request.minimumDepth ?? 10),
            "-r", plan.referenceURL.path,
        ])
        if let gffURL {
            args.append(contentsOf: ["-g", gffURL.path])
        }
        return args
    }

    private func bgzipArguments(inputURL: URL, keepOriginal: Bool, threads: Int) -> [String] {
        var args = ["-f"]
        if keepOriginal {
            args.append("-k")
        }
        if threads > 1 {
            args.append(contentsOf: ["-@", "\(threads)"])
        }
        args.append(inputURL.path)
        return args
    }

    private func exportBundleGFFIfAvailable(plan: ViralVariantCallingExecutionPlan) async -> URL? {
        // The track `ivarCodonTrackChoice()` reads, the first that holds a CDS. None is normal for a bundle without CDS.
        // A track the shared reader cannot read (ANNOT-EXPORT-MISSING-TRACK), or an export that fails, turns codon
        // merging off, and the run's result and caller settings say so (`codonMergingOffNote`).
        guard let track = ivarCodonTrackChoice().read else { return nil }
        do {
            let outURL = plan.workingDirectory.appendingPathComponent("ivar-annotations.gff3")
            try AnnotationDatabaseGFFExporter.export(database: track.database, to: outURL)
            return outURL
        } catch {
            logger.error("Failed to export bundle GFF for iVar codon merging: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// `medaka_variant` (medaka 2.2.2): `-i` reads, `-r` reference, `-o`
    /// output folder, `-m` model, `-t` threads. `-f` forces a rerun rather
    /// than reusing stale intermediates in the output folder, and `-s` makes
    /// the annotator realign spanning reads so INFO/SR carries per-allele
    /// read support, which the Minimum Allele Frequency filter needs. Extra
    /// arguments are the wrapper's own short flags, such as `-b 200`.
    private func medakaArguments(plan: ViralVariantCallingExecutionPlan) -> [String] {
        return request.advancedArguments
            + [
            "-i", plan.medakaFASTQURL?.path ?? "",
            "-r", plan.referenceURL.path,
            "-o", plan.medakaOutputDirectory.path,
            "-m", request.medakaModel ?? "",
            "-t", String(max(1, request.threads)),
            "-s",
            "-f",
        ]
    }

    /// `run_clair3.sh` (Clair3 2.0.2). `--platform` and `--model_path` come
    /// from the resolved plan rather than a hardcoded `ont`, and
    /// `--include_all_ctgs` is always on: Clair3 otherwise calls only contigs
    /// named like human chromosomes and silently returns nothing for a viral
    /// or mitochondrial reference such as `MN908947.3` or `NC_012920.1`.
    private func clair3Arguments(plan: ViralVariantCallingExecutionPlan) -> [String] {
        var arguments = [
            "--bam_fn=\(plan.alignmentURL.path)",
            "--ref_fn=\(plan.referenceURL.path)",
            "--threads=\(max(1, request.threads))",
            "--platform=\(plan.platform?.clair3Value ?? "")",
            "--model_path=\(plan.clair3ModelPath?.path ?? "")",
            "--output=\(plan.clair3OutputDirectory.path)",
        ]
        if !request.advancedArguments.contains(where: { $0.hasPrefix("--include_all_ctgs") }) {
            arguments.append("--include_all_ctgs")
        }
        return arguments + request.advancedArguments
    }

    /// Amplicon depth at a single position can run into the hundreds of
    /// thousands of reads (PCR amplicon pileups, high-coverage clinical
    /// samples). bcftools' own default max-depth is 250, which silently
    /// subsamples the pileup before calling. `0` disables the cap entirely
    /// (see `bcftools mpileup` docs: "-d, --max-depth INT ... 0 for
    /// unlimited"), which is appropriate here because LGE stages one BAM at a
    /// time into a scratch workspace rather than streaming a shared pileup
    /// across a genome-wide multi-sample run where an unbounded depth could
    /// be memory-hazardous.
    static let bcftoolsAmpliconMaxDepth = "0"

    private func bcftoolsMpileupArguments(plan: ViralVariantCallingExecutionPlan) -> [String] {
        [
            "mpileup",
            "-Ou",
            "-A",
            "-d", Self.bcftoolsAmpliconMaxDepth,
            "-a", "FORMAT/AD,FORMAT/DP,INFO/AD",
            "-f", plan.referenceURL.path,
            plan.alignmentURL.path,
        ]
    }

    /// `--ploidy` is haploid for viral and bacterial references and
    /// diploid for a human or other eukaryotic reference; see
    /// `VariantCallingPloidyDefaults` for how the default is derived and
    /// `validateAdvancedArguments` for why Extra arguments cannot set it.
    private func bcftoolsCallArguments(plan: ViralVariantCallingExecutionPlan) -> [String] {
        ["call"]
            + request.advancedArguments
            + [
                "--ploidy", resolvedPloidy.commandLineValue,
                "-mv",
                "-Ov",
                "-o", plan.rawVCFURL.path,
            ]
    }

    private func callerParametersJSON(
        appliedMinimumAlleleFrequency: Double?,
        appliedMinimumDepth: Int?,
        plan: ViralVariantCallingExecutionPlan,
        codonLeftOut: AnnotationDatabase.LeftOutTrack?,
        codonOffNote: String?,
        codonTrack: String?
    ) -> String {
        let isIvar = request.caller == .ivar
        let isBcftools = request.caller == .bcftools
        let isLongReadCaller = request.caller == .medaka || request.caller == .clair3
        let payload = CallerParametersPayload(
            caller: request.caller.rawValue,
            // `lofreq call` has no thread option, so a LoFreq run names the one thread it ran on (LOFREQ-SINGLE-THREAD).
            threads: request.caller == .lofreq ? 1 : request.threads,
            minimumAlleleFrequency: appliedMinimumAlleleFrequency,
            minimumDepth: appliedMinimumDepth,
            ivarPrimerTrimConfirmed: isIvar ? request.ivarPrimerTrimConfirmed : nil,
            ivarConsensusAF: isIvar ? request.ivarConsensusAF : nil,
            ivarMergeAFThreshold: isIvar ? request.ivarMergeAFThreshold : nil,
            ivarBadQualityThreshold: isIvar ? request.ivarBadQualityThreshold : nil,
            ivarIgnoreStrandBias: isIvar ? request.ivarIgnoreStrandBias : nil,
            medakaModel: request.medakaModel,
            platform: isLongReadCaller ? plan.platform?.rawValue : nil,
            clair3ModelPath: request.caller == .clair3 ? plan.clair3ModelPath?.path : nil,
            advancedOptions: AdvancedCommandLineOptions.join(request.advancedArguments),
            advancedArguments: request.advancedArguments,
            extraArgs: AdvancedCommandLineOptions.join(request.advancedArguments),
            ploidy: isBcftools ? resolvedPloidy.rawValue : nil,
            ploidyBasis: isBcftools ? resolvedPloidyBasis : nil,
            ivarCodonMerging: codonLeftOut == nil ? nil : "off",
            ivarCodonMergingOffReason: codonOffNote,
            leftOutTracks: codonLeftOut.map { [$0.name] },
            ivarCodonTrack: isIvar ? codonTrack : nil
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(payload),
              let string = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return string
    }

    private func nativeTool(for caller: ViralVariantCaller) -> NativeTool {
        switch caller {
        case .lofreq:
            return .lofreq
        case .ivar:
            return .ivar
        case .medaka:
            return .medakaVariant
        case .bcftools:
            return .bcftools
        case .clair3:
            return .clair3
        }
    }

    /// The executable whose `--version` names the caller's release. The
    /// `medaka_variant` wrapper has no version flag of its own; `medaka`
    /// answers for it.
    private func versionTool(for caller: ViralVariantCaller) -> NativeTool {
        caller == .medaka ? .medaka : nativeTool(for: caller)
    }

    private func nativeCommand(for tool: NativeTool, arguments: [String]) async -> [String] {
        if let toolURL = try? await toolRunner.findTool(tool) {
            return [toolURL.path] + arguments
        }
        return [tool.executableName] + arguments
    }

    private func shellCommand(_ command: [String]) -> String {
        command.map(shellEscape).joined(separator: " ")
    }

    private func nativeToolVersion(for tool: NativeTool) async -> String {
        let version = await toolRunner.getToolVersion(tool) ?? "unknown"
        return "\(version) (\(runtimeIdentity(for: tool)))"
    }

    private func runtimeIdentity(for tool: NativeTool) -> String {
        ProvenanceManagedEnvironment.recordedRuntime(for: tool)
    }
}
