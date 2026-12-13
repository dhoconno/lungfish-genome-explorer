import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow

struct FASTQOperationCLIInvocationBuilder: Sendable {
    func buildInvocation(for request: FASTQOperationLaunchRequest) throws -> FASTQCLIInvocation {
        try buildInvocation(for: request, outputTargetPath: "<derived>")
    }

    /// The shell-quoted `lungfish-cli` command line for `invocation`, whose
    /// words after `lungfish-cli` are the argv the runner launches
    /// (`FASTQCLIInvocation.argv`).
    ///
    /// Each word is quoted with `shellEscape` and the words are joined with
    /// spaces, as `OperationCenter.buildCLICommand(subcommand:args:)` does, so
    /// an Operations panel row and a provenance record built from one
    /// invocation are the same string.
    static func commandLine(for invocation: FASTQCLIInvocation) -> String {
        ([CLICommandIdentity.executableName] + invocation.argv)
            .map(shellEscape)
            .joined(separator: " ")
    }

    /// Builds the `lungfish-cli` invocation for a request.
    ///
    /// - Parameter pairingMode: the pairing recorded by the input's bundle,
    ///   when the caller already knows it (the execution service reads it
    ///   from the ORIGINAL input, because a derived bundle is materialized
    ///   to a scratch file that carries no metadata). When `nil`, the
    ///   builder looks next to the input path itself.
    /// - Parameter pairingMetadataURL: the ORIGINAL input (bundle or the file
    ///   inside it) whose metadata describes the reads, used as hints when a
    ///   recorded `interleaved` pairing is verified against the records. Its
    ///   bundle also anchors a relative contaminant reference. When `nil`,
    ///   the request's first input is the original.
    func buildInvocation(
        for request: FASTQOperationLaunchRequest,
        outputTargetPath: String,
        pairingMode: IngestionMetadata.PairingMode? = nil,
        pairingMetadataURL: URL? = nil
    ) throws -> FASTQCLIInvocation {
        try legacyBuildInvocation(
            for: request,
            outputTargetPath: outputTargetPath,
            pairingMode: pairingMode,
            pairingMetadataURL: pairingMetadataURL
        )
    }

    /// The `--pairing` arguments that make a `fastq` subcommand treat its
    /// input the way the bundle recorded it, so the CLI never has to guess
    /// from read names and `Copy CLI Command` reproduces the GUI run.
    ///
    /// `.pairedEnd` (separate R1/R2 files) and `nil` leave the CLI in auto
    /// mode, which reads bundle metadata and then read names on its own.
    static func pairingArguments(for pairingMode: IngestionMetadata.PairingMode?) -> [String] {
        switch pairingMode {
        case .interleaved: return ["--pairing", "interleaved"]
        case .singleEnd: return ["--pairing", "single"]
        case .pairedEnd, .none: return []
        }
    }

    /// The `assemble` argv for `request` writing into `outputTargetPath`. It cannot fail, so no row
    /// records a bare `assemble` (Phase 2.10 lane A46). `referenceBundle` adds `--reference-bundle`,
    /// which the Reassemble routes pass so the command publishes the bundle they open. The dialog's
    /// route passes no switch.
    static func assembleArguments(
        for request: AssemblyRunRequest,
        outputTargetPath: String,
        referenceBundle: Bool = false
    ) -> [String] {
        let executionRequest = request.normalizedForExecution()
        var arguments = executionRequest.inputURLs.map(\.path)
        if executionRequest.pairedEnd {
            arguments.append("--paired")
        } else if let readLayout = Self.assembleReadLayoutArgument(for: executionRequest) {
            // A layout the wizard already resolved is passed through so
            // GUI and CLI agree; `nil` leaves the CLI's own resolution
            // (bundle metadata, then a record scan) in charge.
            arguments += ["--read-layout", readLayout]
        }
        arguments += [
            "--assembler", executionRequest.tool.rawValue,
            "--read-type", executionRequest.readType.cliArgument,
            "--project-name", executionRequest.projectName,
            "--threads", "\(executionRequest.threads)",
            "--output", outputTargetPath,
        ]
        if let memoryGB = executionRequest.memoryGB {
            arguments += ["--memory-gb", "\(memoryGB)"]
        }
        if let minContigLength = executionRequest.effectiveMinContigLength {
            arguments += ["--min-contig-length", "\(minContigLength)"]
        }
        if let selectedProfileID = executionRequest.selectedProfileID {
            arguments += ["--profile", selectedProfileID]
            // Without the basis the CLI records an explicit profile with
            // no reason, so a window run lost the read-quality
            // preselection the sheet showed.
            if let basis = executionRequest.profileSelectionBasis, !basis.isEmpty {
                arguments += ["--profile-basis", basis]
            }
        }
        if !executionRequest.extraArguments.isEmpty {
            arguments += ["--extra-args", AdvancedCommandLineOptions.join(executionRequest.extraArguments)]
        }
        if referenceBundle {
            arguments.append("--reference-bundle")
        }
        // `assemble` prints events behind --format json on standard output since 2.10 (lane
        // A46, decision C7), where the runner reads them. A row recorded with --json-events
        // before then still parses, since that switch stays as a hidden alias.
        arguments += ["--format", "json"]
        return arguments
    }

    /// The `assemble --read-layout` value for a request whose single-file
    /// layout is already resolved, or `nil` to leave the CLI in auto mode.
    static func assembleReadLayoutArgument(for request: AssemblyRunRequest) -> String? {
        guard !request.pairedEnd, request.inputURLs.count == 1, let inputLayout = request.inputLayout else {
            return nil
        }
        switch inputLayout {
        case .singleEnd: return "single-end"
        case .strictlyInterleaved: return "interleaved"
        case .mixedMergedAndPairs: return "mixed"
        case .pairedFiles: return nil
        }
    }

    /// ``pairingArguments(for:)`` with a recorded `interleaved` pairing
    /// verified against the records of `inputURL` (metadata of
    /// `metadataURL` as hints): a VSP2 bundle records `interleaved` while
    /// holding merged reads, and only a strictly interleaved file may ask
    /// the CLI to pair by position. Mixed input is passed as `single`,
    /// unless `pairsByName` says the subcommand partitions its input by
    /// read name (the fastp trims), in which case it is passed as
    /// `interleaved` so the pairs of a mixed file still run paired.
    ///
    /// A recorded `single_end` is verified the same way: only a single-end
    /// pairing the user chose at import settles it without reading the file
    /// (the resolver honours `ingestion.pairingSource == explicit`); a
    /// defaulted or pre-2026-09-25 `single_end` over a strictly interleaved
    /// file is passed as `interleaved`, never as a final `single`.
    static func pairingArguments(
        for pairingMode: IngestionMetadata.PairingMode?,
        verifiedAgainst inputURL: URL?,
        metadataFrom metadataURL: URL?,
        pairsByName: Bool = false
    ) -> [String] {
        guard pairingMode == .interleaved || pairingMode == .singleEnd, let inputURL else {
            return pairingArguments(for: pairingMode)
        }
        // This runs on the main actor, so it reads no whole file. A longer file with no recorded count names no
        // pairing, and the command decides when it runs.
        let resolution = FASTQInputLayoutResolver.resolve(
            fastqURL: inputURL, metadataFrom: metadataURL, recordLimit: FASTQReadLayoutClassifier.cueRecordLimit)
        if let scan = resolution.classification, !scan.scannedWholeFile { return [] }
        switch resolution.layout {
        case .strictlyInterleaved: return ["--pairing", "interleaved"]
        case .mixedMergedAndPairs: return ["--pairing", pairsByName ? "interleaved" : "single"]
        case .singleEnd: return ["--pairing", "single"]
        case .pairedFiles: return []
        }
    }

    /// The `--ref` path for a custom contaminant reference. An absolute path
    /// stays as given. A relative one names a file in the input bundle,
    /// `bundle.appendingPathComponent(path)`, as the run resolves it.
    ///
    /// The command used to pass a relative path as given, and `lungfish-cli
    /// fastq contaminant-filter` resolves it against its own working
    /// directory, so the recorded command found no reference, or another
    /// file, when it ran from another folder (findings R3 and R8). An input
    /// outside any bundle gives a relative path no folder, so it has no
    /// command.
    static func contaminantReferencePath(_ reference: String, originalInputURL: URL?) throws -> String {
        guard !reference.hasPrefix("/") else { return reference }
        guard let bundleURL = fastqBundle(containing: originalInputURL) else {
            throw FASTQOperationCLIInvocationError.contaminantReferenceNeedsBundle(reference: reference)
        }
        return bundleURL.appendingPathComponent(reference).path
    }

    /// The `.lungfishfastq` bundle `url` names or lies in, found from the
    /// path alone.
    private static func fastqBundle(containing url: URL?) -> URL? {
        guard let url else { return nil }
        if url.pathExtension.lowercased() == FASTQBundle.directoryExtension {
            return url
        }
        return SequenceInputResolver.enclosingFASTQBundleURL(for: url)
    }

    private func legacyBuildInvocation(
        for request: FASTQOperationLaunchRequest,
        outputTargetPath: String,
        pairingMode: IngestionMetadata.PairingMode?,
        pairingMetadataURL: URL?
    ) throws -> FASTQCLIInvocation {
        switch request {
        case .refreshQCSummary(let inputURLs):
            return FASTQCLIInvocation(
                subcommand: "fastq",
                arguments: ["qc-summary"] + inputURLs.map(\.path) + ["--output", outputTargetPath]
            )

        case .derivative(let request, let inputURLs, _):
            let resolvedPairingMode = pairingMode
                ?? inputURLs.first.flatMap(FASTQPairingModeResolver.bundlePairingMode(for:))
            return FASTQCLIInvocation(
                subcommand: "fastq",
                arguments: try fastqArguments(
                    for: request,
                    inputURLs: inputURLs,
                    originalInputURL: pairingMetadataURL ?? inputURLs.first,
                    outputTarget: outputTargetPath,
                    pairingArguments: Self.pairingArguments(
                        for: resolvedPairingMode,
                        verifiedAgainst: inputURLs.first,
                        metadataFrom: pairingMetadataURL ?? inputURLs.first
                    ),
                    byNamePairingArguments: Self.pairingArguments(
                        for: resolvedPairingMode,
                        verifiedAgainst: inputURLs.first,
                        metadataFrom: pairingMetadataURL ?? inputURLs.first,
                        pairsByName: true
                    )
                )
            )

        case .ontFluidigmSampleSplit(let inputFASTQURL, let barcodeDefinitionsURL, let threads):
            return FASTQCLIInvocation(
                subcommand: "fastq",
                arguments: [
                    "ont-fluidigm-samples",
                    inputFASTQURL.path,
                    "--barcodes", barcodeDefinitionsURL.path,
                    "--output", outputTargetPath,
                    "--threads", String(threads),
                ]
            )

        case .ontPacBioBarcodeDemux(
            let inputFASTQURL,
            let barcodeDefinitionsURL,
            let threads,
            let chunkJobs,
            let maxReadsPerSlice,
            let maxBytesPerCutadapt
        ):
            return FASTQCLIInvocation(
                subcommand: "fastq",
                arguments: [
                    "ont-pacbio-barcode-demux",
                    inputFASTQURL.path,
                    "--barcodes", barcodeDefinitionsURL.path,
                    "--output", outputTargetPath,
                    "--threads", String(threads),
                    "--chunk-jobs", String(chunkJobs),
                    "--max-reads-per-slice", String(maxReadsPerSlice),
                    "--max-bytes-per-cutadapt", String(maxBytesPerCutadapt),
                ]
            )

        case .map(let inputURLs, let referenceURL, _):
            var arguments = inputURLs.map(\.path)
            arguments += ["--reference", referenceURL.path]
            if inputURLs.count == 2 {
                arguments.append("--paired")
            }
            // `map` prints events behind --format json since 2.10 (lane A46), which the runner reads.
            arguments += ["--format", "json"]
            return FASTQCLIInvocation(subcommand: "map", arguments: arguments)

        case .assemble(let request, _):
            return FASTQCLIInvocation(
                subcommand: "assemble",
                arguments: Self.assembleArguments(for: request, outputTargetPath: outputTargetPath)
            )

        case .pbaa(let request):
            let outputDirectoryPath = outputTargetPath == "<derived>"
                ? request.outputDirectory.path
                : outputTargetPath
            var arguments = [
                "pbaa-cluster",
                request.inputFASTQURL.path,
                "--guide", request.guideSourceURL.path,
                "--output-dir", outputDirectoryPath,
                "--output-name", request.outputName,
                "--threads", String(request.threads),
                "--seed", String(request.seed),
            ]
            if !request.extraArgumentsText.isEmpty {
                arguments += ["--extra-args", request.extraArgumentsText]
            }
            return FASTQCLIInvocation(subcommand: "fastq", arguments: arguments)

        case .savont(let request):
            guard let inputURL = request.inputURLs.first else {
                throw CocoaError(.fileNoSuchFile, userInfo: [
                    NSLocalizedDescriptionKey: "Savont clustering requires one FASTQ input per CLI invocation."
                ])
            }
            var arguments = [
                "savont-cluster", inputURL.path,
                "--output", outputTargetPath,
                "--threads", String(request.threads),
                "--quality-value-cutoff", String(request.qualityValueCutoff),
                "--min-cluster-size", String(request.minimumClusterSize),
            ]
            if let minimumReadLength = request.minimumReadLength {
                arguments += ["--min-read-length", String(minimumReadLength)]
            }
            if let maximumReadLength = request.maximumReadLength {
                arguments += ["--max-read-length", String(maximumReadLength)]
            }
            if request.singleStrand {
                arguments.append("--single-strand")
            }
            return FASTQCLIInvocation(subcommand: "fastq", arguments: arguments)

        case .ontGenotyping(let request):
            let outputDirectoryPath = outputTargetPath == "<derived>"
                ? request.outputDirectory.path
                : outputTargetPath
            var arguments = ["genotype"] + request.inputFASTQURLs.map(\.path)
            arguments += [
                "--mode", request.mode.cliArgument,
                "--read-type", request.readType.cliArgument,
                "--reference", request.referenceSourceURL.path,
                "--output-dir", outputDirectoryPath,
                "--output-name", request.outputName,
                "--analysis-name", request.analysisName,
                "--threads", String(request.threads),
                "--sort-threads", String(request.sortThreads),
                "--min-support", String(request.minSupport),
            ]
            request.appendHaplotypeThresholdArguments(to: &arguments)
            if let barcodeDefinitionsURL = request.barcodeDefinitionsURL {
                arguments += ["--barcodes", barcodeDefinitionsURL.path]
            }
            if let demuxManifestURL = request.demuxManifestURL {
                arguments += ["--demux-manifest", demuxManifestURL.path]
            }
            if let haplotypeDefinitionSetID = request.haplotypeDefinitionSetID {
                if let haplotypeAssayID = request.haplotypeAssayID {
                    arguments += ["--haplotype-assay", haplotypeAssayID]
                }
                if let haplotypeSpeciesCode = request.haplotypeSpeciesCode {
                    arguments += ["--haplotype-species", haplotypeSpeciesCode]
                }
                if let haplotypeDefinitionScope = request.haplotypeDefinitionScope {
                    arguments += ["--haplotype-definition-scope", haplotypeDefinitionScope.rawValue]
                }
                arguments += ["--haplotype-definition", haplotypeDefinitionSetID]
            }
            if let projectURL = request.projectURL {
                arguments += ["--project", projectURL.path]
            }
            if !request.extraArguments.isEmpty {
                arguments += ["--extra-args", AdvancedCommandLineOptions.join(request.extraArguments)]
            }
            return FASTQCLIInvocation(subcommand: "fastq", arguments: arguments)
        }
    }

    private func qualityTrimModeArgument(for mode: FASTQQualityTrimMode) -> String {
        switch mode {
        case .cutRight:
            return "cut-right"
        case .cutFront:
            return "cut-front"
        case .cutTail:
            return "cut-tail"
        case .cutBoth:
            return "cut-both"
        }
    }

    private func sequenceSearchEndArgument(for searchEnd: FASTQAdapterSearchEnd) -> String {
        switch searchEnd {
        case .fivePrime:
            return "left"
        case .threePrime:
            return "right"
        }
    }

    /// - Parameter originalInputURL: the input the user chose, a bundle or a
    ///   file inside one. The execution service materializes a bundle to a
    ///   scratch file before the CLI runs, so `inputURLs` may no longer name it.
    /// - Parameter byNamePairingArguments: the `--pairing` arguments for a
    ///   subcommand that partitions its input by read name (the fastp trims,
    ///   which run the pairs of a mixed file paired and its unpaired reads
    ///   single-end), as opposed to `pairingArguments` for a positional
    ///   tool that must run a mixed file as single reads.
    private func fastqArguments(
        for request: FASTQDerivativeRequest,
        inputURLs: [URL],
        originalInputURL: URL?,
        outputTarget: String,
        pairingArguments: [String],
        byNamePairingArguments: [String]
    ) throws -> [String] {
        guard let inputURL = inputURLs.first else {
            return ["qc-summary", "--output", outputTarget]
        }

        switch request {
        case .subsampleProportion(let proportion):
            return ["subsample", inputURL.path, "--proportion", String(proportion)] + pairingArguments + ["-o", outputTarget]
        case .subsampleCount(let count):
            return ["subsample", inputURL.path, "--count", "\(count)"] + pairingArguments + ["-o", outputTarget]
        case .lengthFilter(let min, let max):
            // `fastq length-filter` splits a mixed file by name and filters
            // its pairs as pairs, so a merge bundle is told `interleaved`
            // (final review A, N7). `single` ran every record on its own.
            var arguments = ["length-filter", inputURL.path]
            if let min { arguments += ["--min", "\(min)"] }
            if let max { arguments += ["--max", "\(max)"] }
            arguments += byNamePairingArguments
            arguments += ["-o", outputTarget]
            return arguments
        case .searchText(let query, let field, let regex):
            var arguments = ["search-text", inputURL.path, "--query", query, "--field", field.rawValue]
            if regex { arguments.append("--regex") }
            arguments += pairingArguments
            arguments += ["-o", outputTarget]
            return arguments
        case .searchMotif(let pattern, let regex):
            var arguments = ["search-motif", inputURL.path, "--pattern", pattern]
            if regex { arguments.append("--regex") }
            arguments += pairingArguments
            arguments += ["-o", outputTarget]
            return arguments
        case .deduplicate(let preset, let substitutions, let optical, let opticalDistance):
            // Deduplicate splits a mixed file by name and runs its pairs
            // paired, so it takes the by-name pairing like the fastp trims.
            var arguments = ["deduplicate", inputURL.path, "--subs", "\(substitutions)"] + byNamePairingArguments + ["-o", outputTarget]
            if optical { arguments += ["--optical", "--dupedist", "\(opticalDistance)"] }
            _ = preset
            return arguments
        case .fastpTrim(let threshold, let windowSize, let mode, let adapterMode, let adapterSequence):
            var arguments = [
                "trim", inputURL.path,
                "--threshold", "\(threshold)",
                "--window", "\(windowSize)",
                "--mode", qualityTrimModeArgument(for: mode),
            ]
            switch adapterMode {
            case .autoDetect:
                arguments.append("--adapter-trimming")
            case .specified:
                guard let adapterSequence else {
                    throw FASTQOperationExecutionError.unsupportedAdapterTrim(
                        "manual adapter mode requires a literal adapter sequence"
                    )
                }
                arguments += ["--adapter-trimming", "--adapter", adapterSequence]
            case .fastaFile:
                throw FASTQOperationExecutionError.unsupportedAdapterTrim("fastaFile mode is not encodable")
            }
            arguments += byNamePairingArguments
            arguments += ["-o", outputTarget]
            return arguments
        case .qualityTrim(let threshold, let windowSize, let mode, let extraArguments):
            var arguments = [
                "quality-trim", inputURL.path,
                "--threshold", "\(threshold)",
                "--window", "\(windowSize)",
                "--mode", qualityTrimModeArgument(for: mode),
            ] + byNamePairingArguments + ["-o", outputTarget]
            if !extraArguments.isEmpty {
                arguments += ["--extra-args", AdvancedCommandLineOptions.join(extraArguments)]
            }
            return arguments
        case .adapterTrim(let mode, let sequence, let sequenceR2, let fastaFilename):
            guard sequenceR2 == nil, fastaFilename == nil else {
                throw FASTQOperationExecutionError.unsupportedAdapterTrim("sequenceR2 and fastaFilename are not encodable")
            }
            var arguments = ["adapter-trim", inputURL.path]
            switch mode {
            case .autoDetect:
                guard sequence == nil else {
                    throw FASTQOperationExecutionError.unsupportedAdapterTrim(
                        "auto-detect cannot carry a literal adapter sequence"
                    )
                }
            case .specified:
                guard let sequence else {
                    throw FASTQOperationExecutionError.unsupportedAdapterTrim(
                        "manual adapter mode requires a literal adapter sequence"
                    )
                }
                arguments += ["--adapter", sequence]
            case .fastaFile:
                throw FASTQOperationExecutionError.unsupportedAdapterTrim("fastaFile mode is not encodable")
            }
            arguments += byNamePairingArguments
            arguments += ["-o", outputTarget]
            return arguments
        case .fixedTrim(let from5Prime, let from3Prime):
            var arguments = ["fixed-trim", inputURL.path]
            if from5Prime > 0 { arguments += ["--front", "\(from5Prime)"] }
            if from3Prime > 0 { arguments += ["--tail", "\(from3Prime)"] }
            arguments += byNamePairingArguments
            arguments += ["-o", outputTarget]
            return arguments
        case .contaminantFilter(let mode, let referenceFasta, let kmerSize, let hammingDistance):
            var arguments = [
                "contaminant-filter", inputURL.path,
                "--mode", mode.rawValue,
                "--kmer", "\(kmerSize)",
                "--hdist", "\(hammingDistance)",
            ] + pairingArguments + ["-o", outputTarget]
            if let referenceFasta {
                let reference = try Self.contaminantReferencePath(referenceFasta, originalInputURL: originalInputURL)
                arguments.insert(contentsOf: ["--ref", reference], at: 4)
            }
            return arguments
        case .lowComplexityFilter(let entropy, let window, let kmer):
            return [
                "entropy-filter", inputURL.path,
                "--entropy", FASTQDerivativeRequest.entropyArgument(entropy),
                "--window", "\(window)",
                "--kmer", "\(kmer)",
            ] + pairingArguments + ["-o", outputTarget]
        case .pairedEndMerge(let strictness, let minOverlap):
            var arguments = ["merge", inputURL.path, "--min-overlap", "\(minOverlap)", "-o", outputTarget]
            if strictness == .strict { arguments.append("--strict") }
            // The dialog offers no choice about duplicates. Counting wrote Q40 on every base, broke the unmerged
            // pairs and made one record stand for N reads (MERGE-COUNTED-INVENTED-Q), so the argv never carries it.
            return arguments
        case .pairedEndRepair:
            return ["repair", inputURL.path, "-o", outputTarget]
        case .reverseComplement:
            return ["reverse-complement", inputURL.path, "-o", outputTarget]
        case .translate(let frameOffset):
            return ["translate", inputURL.path, "--frame", "\(frameOffset + 1)", "-o", outputTarget]
        case .primerRemoval(let configuration):
            if configuration.tool == .cutadapt {
                guard configuration.source == .reference,
                      configuration.readMode == .single,
                      configuration.mode == .linked,
                      let referenceFasta = configuration.referenceFasta
                else {
                    throw FASTQOperationExecutionError.unsupportedPrimerRemoval(
                        "only reference cutadapt linked primer trimming is encodable"
                    )
                }
                return [
                    "primer-remove",
                    inputURL.path,
                    "--ref", referenceFasta,
                    "--engine", "cutadapt-linked",
                    "--minimum-overlap", "\(configuration.minimumOverlap)",
                    "--error-rate", String(format: "%.2f", configuration.errorRate),
                    "-o", outputTarget,
                ]
            }
            guard configuration.readMode == .single,
                  configuration.mode == .fivePrime,
                  configuration.anchored5Prime,
                  configuration.anchored3Prime,
                  configuration.errorRate == 0.12,
                  configuration.minimumOverlap == 12,
                  configuration.allowIndels,
                  !configuration.keepUntrimmed,
                  configuration.searchReverseComplement,
                  configuration.pairFilter == .any,
                  configuration.ktrimDirection == .left
            else {
                throw FASTQOperationExecutionError.unsupportedPrimerRemoval(
                    "only the literal/reference bbduk subset with the default read-mode flags is encodable"
                )
            }
            var arguments = ["primer-remove", inputURL.path]
            if let sequence = configuration.forwardSequence, configuration.source == .literal {
                arguments += ["--literal", sequence]
            } else if let referenceFasta = configuration.referenceFasta, configuration.source == .reference {
                arguments += ["--ref", referenceFasta]
            } else {
                throw FASTQOperationExecutionError.unsupportedPrimerRemoval(
                    "literal and reference primer inputs must match the selected source"
                )
            }
            arguments += [
                "--kmer", "\(configuration.kmerSize)",
                "--mink", "\(configuration.minKmer)",
                "--hdist", "\(configuration.hammingDistance)",
                "-o", outputTarget,
            ]
            return arguments
        case .sequencePresenceFilter(
            let sequence,
            let fastaPath,
            let searchEnd,
            let minOverlap,
            let errorRate,
            let keepMatched,
            let searchReverseComplement
        ):
            var arguments = [
                "sequence-filter", inputURL.path,
                "--search-end", sequenceSearchEndArgument(for: searchEnd),
                "--min-overlap", "\(minOverlap)",
                "--error-rate", String(format: "%.2f", errorRate),
                "-o", outputTarget,
            ]
            if let sequence {
                arguments += ["--sequence", sequence]
            } else if let fastaPath {
                arguments += ["--fasta-path", fastaPath]
            }
            if keepMatched { arguments.append("--keep-matched") }
            if searchReverseComplement { arguments.append("--search-rc") }
            arguments += pairingArguments
            return arguments
        case .errorCorrection(let kmerSize):
            return ["error-correct", inputURL.path, "--kmer", "\(kmerSize)", "-o", outputTarget]
        case .demultiplex(
            let kitID,
            let customCSVPath,
            let location,
            let symmetryMode,
            let maxDistanceFrom5Prime,
            let maxDistanceFrom3Prime,
            let errorRate,
            let engine,
            let trimBarcodes,
            let minimumOverlap,
            let allowIndels,
            let sampleAssignments,
            let kitOverride,
            let keepUncheckedSamples
        ):
            guard sampleAssignments?.isEmpty ?? true else {
                throw FASTQOperationExecutionError.unsupportedDemultiplex("sampleAssignments are not encodable")
            }
            guard symmetryMode == nil else {
                throw FASTQOperationExecutionError.unsupportedDemultiplex("symmetryMode is not encodable")
            }
            guard kitOverride == nil else {
                throw FASTQOperationExecutionError.unsupportedDemultiplex("kitOverride is not encodable")
            }
            // A picked Exact Bare Barcode or Read Names engine searches no base with cutadapt, so it takes none of
            // cutadapt's options, and its engine is written so the run takes the route the person chose. The person's Keep
            // Unchecked Samples is written for either, so the recorded command reproduces the run (DEMUX-FLOOR-SATURATED-KIT).
            let keepArguments = keepUncheckedSamples == true ? ["--keep-unchecked-samples"] : []
            if engine != .cutadapt {
                return [
                    "demultiplex", inputURL.path,
                    "--kit", customCSVPath ?? kitID,
                    "-o", outputTarget,
                    "--engine", engine.rawValue,
                ] + keepArguments
            }
            var arguments = [
                "demultiplex", inputURL.path,
                "--kit", customCSVPath ?? kitID,
                "-o", outputTarget,
                "--location", location,
                "--max-distance-5prime", "\(maxDistanceFrom5Prime)",
                "--max-distance-3prime", "\(maxDistanceFrom3Prime)",
                "--error-rate", String(format: "%.2f", errorRate),
            ]
            // The Demux tab's Min Overlap and Allow indels, set only by a plan, so the dialog alone writes neither and
            // keeps today's argv (ruling BIO-DEMUX item 5, DEMUXPLAN K2).
            if let minimumOverlap { arguments += ["--overlap", "\(minimumOverlap)"] }
            if allowIndels == false { arguments.append("--no-indels") }
            // The dialog's default engine writes no --engine, so the run asks the route owner, which reads the read
            // names before it searches the bases (L4 of the 3.3 tally). A picked other engine is written above.
            if !trimBarcodes { arguments.append("--no-trim") }
            return arguments + keepArguments
        case .orient(let referenceURL, let wordLength, let dbMask, let saveUnoriented, let extraArguments):
            guard !saveUnoriented else {
                throw FASTQOperationExecutionError.unsupportedOrient("saveUnoriented is not encodable")
            }
            var arguments = [
                "orient", inputURL.path,
                "--reference", referenceURL.path,
                "--word-length", "\(wordLength)",
                "--db-mask", dbMask,
                "-o", outputTarget,
            ]
            if !extraArguments.isEmpty {
                arguments += ["--extra-args", AdvancedCommandLineOptions.join(extraArguments)]
            }
            return arguments
        case .humanReadScrub(let databaseID, _):
            return ["scrub-human", inputURL.path, "--database-id", databaseID] + pairingArguments + ["-o", outputTarget]
        case .ribosomalRNAFilter(let retention, _):
            return [
                "deacon-ribo", inputURL.path,
                "--database-id", DeaconRibokmersDatabaseInstaller.databaseID,
                "--retain", retention.rawValue,
            ] + pairingArguments + ["-o", outputTarget]
        case .ampliconDownsample(let settings):
            // The command reads the bundle's own layout, so it takes no pairing flag (plan, The command). It prints its
            // start, progress, log and complete events behind --format json on standard output (L2 report).
            return settings.cliArguments(inputPath: inputURL.path, outputTarget: outputTarget) + ["--format", "json"]
        }
    }
}

/// Why `FASTQOperationCLIInvocationBuilder` cannot write a `lungfish-cli`
/// command for a request, because its input lacks a value the command needs.
/// The Operations rows and derivative manifests that record the command record
/// none, and a dialog run fails with the description before the CLI starts.
/// A missing input value is a CLI parity gap the tests pin.
enum FASTQOperationCLIInvocationError: Error, LocalizedError, Equatable {
    /// A relative contaminant reference whose input is in no bundle to resolve it in.
    case contaminantReferenceNeedsBundle(reference: String)

    var errorDescription: String? {
        switch self {
        case .contaminantReferenceNeedsBundle(let reference):
            return "The contaminant reference \(reference) is a relative path, and the input is in no .lungfishfastq bundle to resolve it in. Choose the reference by its full path."
        }
    }
}
