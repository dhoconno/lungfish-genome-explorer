// FastqCommand.swift - FASTQ processing CLI commands
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow

extension ONTImportStorageMode: ExpressibleByArgument {}
extension QualityBinningScheme: ExpressibleByArgument {}

/// FASTQ processing operations
struct FastqCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "fastq",
        abstract: "FASTQ read processing and quality control",
        discussion: """
            Process FASTQ files using bundled bioinformatics tools (seqkit, fastp,
            bbtools). All tools are embedded — no external installations required.

            Operations include subsetting, quality/adapter trimming, contaminant
            and low-complexity filtering, error correction, primer removal, and
            paired-end utilities.

            Examples:
              lungfish-cli fastq subsample --proportion 0.1 reads.fastq -o subset.fastq
              lungfish-cli fastq quality-trim --threshold 20 reads.fastq -o trimmed.fastq
              lungfish-cli fastq contaminant-filter --mode phix reads.fastq -o clean.fastq
              lungfish-cli fastq entropy-filter --entropy 0.6 reads.fastq -o complex.fastq
              lungfish-cli fastq error-correct reads.fastq -o corrected.fastq
            """,
        subcommands: [
            FastqSubsampleSubcommand.self,
            FastqLengthFilterSubcommand.self,
            FastqTrimSubcommand.self,
            FastqQualityTrimSubcommand.self,
            FastqAdapterTrimSubcommand.self,
            FastqFixedTrimSubcommand.self,
            FastqContaminantFilterSubcommand.self,
            FastqEntropyFilterSubcommand.self,
            FastqPrimerRemovalSubcommand.self,
            FastqErrorCorrectSubcommand.self,
            FastqMergeSubcommand.self,
            FastqRepairSubcommand.self,
            FastqDeinterleaveSubcommand.self,
            FastqInterleaveSubcommand.self,
            FastqDeduplicateSubcommand.self,
            FastqDemultiplexSubcommand.self,
            FastqONTFluidigmSamplesSubcommand.self,
            FastqONTPacBioBarcodeDemuxSubcommand.self,
            FastqScoutSubcommand.self,
            FastqImportONTSubcommand.self,
            FastqIngestSubcommand.self,
            FastqMaterializeSubcommand.self,
            FastqPlatformSubcommand.self,
            FastqQCSummarySubcommand.self,
            FastqPBAAClusterSubcommand.self,
            FastqSavontClusterSubcommand.self,
            FastqFullLengthONTMHCGenotypingSubcommand.self,
            FastqGenotypingSubcommand.self,
            FastqGenotypingCohortSubcommand.self,
            FastqONTGenotypingSubcommand.self,
            FastqONTBarcodeGenotypingSubcommand.self,
            FastqMHCReferenceBundleSubcommand.self,
            FastqTwelveSReferenceMetadataSubcommand.self,
            FastqTwelveSReferenceBundleSubcommand.self,
            FastqTwelveSMatchSubcommand.self,
            FastqTwelveSExportSubcommand.self,
            FastqTwelveSExportUnresolvedSubcommand.self,
            FastqExportSubcommand.self,
            FastqSearchTextSubcommand.self,
            FastqSearchMotifSubcommand.self,
            FastqOrientSubcommand.self,
            FastqScrubHumanSubcommand.self,
            FastqSequenceFilterSubcommand.self,
            FastqRiboDetectorSubcommand.self,
            FastqDeaconRiboSubcommand.self,
            FastqReverseComplementSubcommand.self,
            FastqTranslateSubcommand.self,
        ]
    )
}

// MARK: - Helpers

private let barcodeKitIDsHelpText = BarcodeKitRegistry.builtinKits()
    .map(\.id)
    .joined(separator: ", ")

private let barcodeDefinitionFormatHelpText = """
Custom definitions can be CSV, TSV, or whitespace text with columns id,sequence[,secondary_sequence][,sample_name]; a header line may name the columns instead (id,sequence,sample_name). Example: FLD0001<TAB>GTATCGTCGT.
"""

private let barcodeKitHelpText = """
Barcode kit: \(barcodeKitIDsHelpText), or path to custom CSV/TSV/text barcode definition. \(barcodeDefinitionFormatHelpText)
"""

func resolveBarcodeKitArgument(_ kit: String) throws -> (definition: BarcodeKitDefinition, customURL: URL?, customData: Data?) {
    if let builtin = BarcodeKitRegistry.kit(byID: kit) {
        return (builtin, nil, nil)
    }
    if FileManager.default.fileExists(atPath: kit) {
        let csvURL = URL(fileURLWithPath: kit)
        let name = csvURL.deletingPathExtension().lastPathComponent
        // Read once, so a demultiplexing run keeps the bytes it searched with (L8, `DemultiplexDefinitionCopy`).
        let data = try Data(contentsOf: csvURL)
        return (try BarcodeKitRegistry.loadCustomKit(data: data, name: name), csvURL, data)
    }
    throw ValidationError(
        "Unknown barcode kit '\(kit)'. Use one of: \(barcodeKitIDsHelpText), "
        + "or a path to a custom CSV/TSV/text barcode definition. "
        + "Expected columns: id,sequence[,secondary_sequence][,sample_name]."
    )
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}

// MARK: - Demultiplex

struct FastqDemultiplexSubcommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "demultiplex",
        abstract: "Demultiplex reads by internal barcodes",
        discussion: """
            Splits multiplexed FASTA or FASTQ reads into per-barcode output files using
            embedded cutadapt. Supports single- and dual-indexed Illumina kits,
            Fluidigm Access Array indexes, custom barcode definition files, and
            terminally anchored barcode location (5', 3', or both ends) for
            cutadapt demultiplexing. Cutadapt runs 4 threads unless --threads sets another count.

            Useful for re-demultiplexing or for demultiplexing with custom barcode sets.

            Built-in kits: \(barcodeKitIDsHelpText).

            Custom definitions can be CSV, TSV, or whitespace-delimited text:
              id,sequence[,secondary_sequence][,sample_name]
              FLD0001<TAB>GTATCGTCGT
            A header line may name the columns instead, so id,sequence,sample_name
            puts sample names in the third column.
            With --location bothends and no sample sheet, secondary_sequence may
            be written as it appears at the end of the read or as the i5 primer's
            barcode, since the run reads it the way the first 10,000 reads carry
            it, and the run's log says which.
            In paired reads with --location bothends, no sample sheet and both
            --max-distance options at 0, a row also matches a pair that holds its
            first barcode at the start of one read and its second at the start of
            the other. Any other run searches each read of a pair on its own.

            For the built-in ONT kits (native, rapid, PCR and 16S barcoding, and Fluidigm
            Access Array) and M13 Universal Primers, Cutadapt searches for barcodes at
            both read ends in both orientations. If the kit puts barcodes at both ends,
            both must carry the same barcode. Otherwise, one barcode at either end is
            enough. --location and --max-distance-* do not apply to those kits.

            Interleaved pairs are demultiplexed by fragment. Both mates go to the
            barcode their calls agree on, or to the barcode of the one mate that
            carries one, and a pair whose mates carry different barcodes goes to
            unassigned whole. Merged and single reads keep their own call.

            Engines:
              cutadapt    Established fuzzy adapter matcher; supports error rate and indels.
              exact-bare  Swift-native exact matching for bare A/C/G/T barcodes; scans whole reads,
                          searches reverse complements, and preserves reads.
              header-index  Splits reads by the index bcl2fastq or BCL Convert wrote in their names,
                          at most one mismatch in each index; runs no tool and preserves reads.

            Examples:
              lungfish-cli fastq demultiplex reads.fastq.gz --kit truseq-single-a -o demux-out/
              lungfish-cli fastq demultiplex reads.fastq.gz --kit custom.csv -o demux-out/ --engine exact-bare
              lungfish-cli fastq demultiplex reads.fastq.gz --kit custom.csv -o demux-out/ --location bothends
            """
    )

    @Argument(help: "Input FASTA/FASTQ file or .lungfishfastq bundle")
    var input: String

    @Option(name: .customLong("kit"),
            help: .init(barcodeKitHelpText))
    var kit: String

    @Option(name: [.customLong("output"), .customShort("o")],
            help: "Output directory for per-barcode bundles")
    var output: String

    @Option(name: .customLong("location"),
            help: "Cutadapt barcode location: 5prime, 3prime, bothends")
    var location: String = "bothends"

    @Option(name: .customLong("max-distance-5prime"),
            help: "Cutadapt max bases from the read's own 5' end where barcodes may start, on either strand. When reads come from both strands and the bases before the first barcode and after the last differ in number, set both distances to the larger. A PacBio single-end kit searches at least the first 20 bases.")
    var maxDistanceFrom5Prime: Int = 0

    @Option(name: .customLong("max-distance-3prime"),
            help: "Cutadapt max bases from the read's own 3' end where barcodes may end, on either strand. When reads come from both strands and the bases before the first barcode and after the last differ in number, set both distances to the larger")
    var maxDistanceFrom3Prime: Int = 0

    @Option(name: .customLong("error-rate"),
            help: "Cutadapt maximum error rate for barcode matching")
    var errorRate: Double = 0.15

    @Option(name: .customLong("overlap"),
            help: "Cutadapt minimum overlap length (default: the platform's value for an ONT or PacBio kit, 20 for ONT and 14 for PacBio, cut to the shortest barcode's length less 4; 3 for Fluidigm Access Array and every other kit)")
    var overlap: Int?

    /// Cutadapt's `--no-indels`, which a Demux-tab plan writes when Allow indels is off (ruling BIO-DEMUX item 6).
    @Flag(name: .customLong("no-indels"), help: "Disallow indels in barcode matching (read-base search only)")
    var noIndels: Bool = false

    @Option(name: .customLong("engine"),
            help: "Demultiplexing engine: cutadapt, exact-bare or header-index. Without it, a file whose read names carry the indexes of two or more of the kit's barcodes is split by those names (header-index) and any other file is searched with cutadapt. Naming cutadapt or exact-bare always searches the read sequences")
    var engine: String?

    @Flag(name: .customLong("no-trim"),
          help: "Cutadapt only: keep barcode sequences in output reads (exact-bare always preserves reads)")
    var noTrim: Bool = false

    @Flag(name: .customLong("discard-unassigned"),
          help: "Discard reads that do not match any barcode")
    var discardUnassigned: Bool = false

    @Flag(name: .customLong("keep-unchecked-samples"), help: ArgumentHelp(FastqDemultiplexSubcommand.keepUncheckedSamplesHelp))
    var keepUncheckedSamples: Bool = false

    @OptionGroup(visibility: .hidden) var globalOptions: GlobalOptions
    var threads: Int { globalOptions.threads ?? 4 }

    @Flag(name: .customLong("replace"),
          help: "Delete an existing, non-empty output directory before writing. Without it the command refuses to overwrite earlier results and names the directory.")
    var replace: Bool = false

    func run() async throws {
        guard errorRate >= 0 && errorRate <= 1 else {
            throw ValidationError("Error rate must be between 0 and 1 (got \(errorRate))")
        }
        guard maxDistanceFrom5Prime >= 0, maxDistanceFrom3Prime >= 0 else {
            throw ValidationError("Max barcode distances must be non-negative")
        }

        let outputURL = URL(fileURLWithPath: output)
        // The output is checked before a bundle is joined for the run, and
        // earlier results are deleted only below, once the input, the kit,
        // the location and the engine have passed (R3, final review B2).
        let replacesEarlierOutput = try Self.checkOutputDirectory(outputURL, replace: replace)
        // A bundle is demultiplexed as its reads (every file of a multi-file
        // bundle, the materialized reads of a virtual one), with the bundle
        // kept as the lineage source (R3, lane 1x).
        let resolvedInput = try await FASTQSubcommandInput.resolve(input, operationName: "demultiplex", contextURL: outputURL)
        defer { resolvedInput.cleanup() }
        let inputURL = resolvedInput.executionURL

        // Resolve barcode kit
        let resolvedKit = try resolveBarcodeKitArgument(kit)
        let barcodeKit = resolvedKit.definition
        let customKitURL = resolvedKit.customURL
        let definitionCopy = try DemultiplexDefinitionCopy.make(sourceURL: customKitURL, data: resolvedKit.customData)

        let sourceBundleURL = resolvedInput.wasMaterialized || FASTQBundle.isBundleURL(resolvedInput.originalURL)
            ? resolvedInput.bundleURL
            : nil
        let sourceManifest = sourceBundleURL.flatMap { FASTQBundle.loadDerivedManifest(in: $0) }
        // A source that holds its reads as files (a merge, repair or
        // deinterleave bundle) is the barcode bundles' root, never its own
        // raw root (D1, Phase 1.5 lane A7).
        let childRoot = sourceBundleURL.flatMap {
            FASTQDerivedPayloadRoot.childRoot(ofSource: $0, manifest: sourceManifest)
        }
        let rootBundleURL = childRoot?.bundleURL
        let rootFASTQFilename = childRoot?.rootFASTQFilename
        let inputPairingMode = sourceManifest?.pairingMode
            ?? sourceBundleURL
                .flatMap { FASTQBundle.resolvePrimaryFASTQURL(for: $0) }
                .flatMap { FASTQMetadataStore.load(for: $0)?.ingestion?.pairingMode }
        let inputSequenceFormat = sourceManifest?.sequenceFormat
            ?? SequenceInputResolver.inputSequenceFormat(for: inputURL)
        let fastaInput = inputSequenceFormat == .fasta

        // Parse barcode location
        let barcodeLocation: BarcodeLocation
        switch location.lowercased() {
        case "5prime", "five-prime", "fiveprime": barcodeLocation = .fivePrime
        case "3prime", "three-prime", "threeprime": barcodeLocation = .threePrime
        case "bothends", "both", "both-ends", "both_ends": barcodeLocation = .bothEnds
        default:
            throw ValidationError("Invalid barcode location '\(location)'. Use: 5prime, 3prime, bothends")
        }

        // With no --engine the route owner reads the first read names in the preflight below (L4 of the 3.3 tally),
        // and the recorded command and the record name the engine that ran.
        let requestedEngine: DemultiplexEngine?
        switch engine?.lowercased() {
        case nil:
            requestedEngine = nil
        case "cutadapt":
            requestedEngine = .cutadapt
        case "exact-bare", "exact-bare-barcode", "exactbare", "bare":
            requestedEngine = .exactBareBarcode
        case "header-index", "headerindex":
            requestedEngine = .headerIndex
        default:
            throw ValidationError("Invalid demultiplexing engine '\(engine ?? "")'. Use: cutadapt, exact-bare or header-index")
        }
        let demultiplexEngine = requestedEngine ?? .cutadapt
        let effectiveTrimBarcodes = demultiplexEngine == .exactBareBarcode ? false : !noTrim
        // Without --overlap an ONT or PacBio kit is searched at its platform's minimum overlap, as plans and Detect search it,
        // and Fluidigm Access Array, whose outputs stay byte-identical, and every other kit keep 3
        // (`BarcodeKitDefinition.defaultMinimumOverlap`, DEMUX-CLI-OVERLAP-DEFAULT-VS-DIALOG, DEMUX-PACBIO-FULL-CONSTRUCT-OVERLAP-3).
        let defaultOverlap = barcodeKit.defaultMinimumOverlap
        let resolvedOverlap = overlap ?? defaultOverlap

        if demultiplexEngine == .cutadapt, barcodeKit.searchesFullPlatformConstruct,
           barcodeLocation != .bothEnds || maxDistanceFrom5Prime != 0 || maxDistanceFrom3Prime != 0 {
            FileHandle.standardError.write(Data("""
                Note: Cutadapt searches for \(barcodeKit.displayName) barcodes at both read ends in both \
                orientations. If the kit puts barcodes at both ends, \
                both must carry the same barcode. Otherwise, one barcode at either end is enough. \
                --location and --max-distance-5prime/3prime do not apply to this kit and are ignored.

                """.utf8))
        }

        func configuration(input: URL) -> DemultiplexConfig {
            DemultiplexConfig(
                inputURL: input,
                sourceBundleURL: fastaInput ? nil : sourceBundleURL,
                barcodeKit: barcodeKit,
                outputDirectory: outputURL,
                barcodeLocation: barcodeLocation,
                errorRate: errorRate,
                minimumOverlap: resolvedOverlap,
                maxDistanceFrom5Prime: maxDistanceFrom5Prime,
                maxDistanceFrom3Prime: maxDistanceFrom3Prime,
                trimBarcodes: effectiveTrimBarcodes,
                unassignedDisposition: discardUnassigned ? .discard : .keep,
                threads: threads,
                engine: requestedEngine,
                // FASTA execution uses a synthetic FASTQ solely inside the tool boundary.
                // Publish complete FASTA bundles instead of virtual synthetic-quality previews.
                rootBundleURL: fastaInput ? nil : rootBundleURL,
                rootFASTQFilename: fastaInput ? nil : rootFASTQFilename,
                inputPairingMode: inputPairingMode,
                inputSequenceFormat: inputSequenceFormat,
                useNoIndels: noIndels,
                keepsUncheckedSamples: keepUncheckedSamples
            )
        }

        // Every refusal comes before --replace deletes anything, first a file the
        // run reads inside the output folder, then the pipeline's own (L5 item 0).
        let pipeline = DemultiplexingPipeline()
        if replacesEarlierOutput {
            let sourceParent = sourceBundleURL.flatMap { bundle in
                sourceManifest.map { FASTQBundle.resolveBundle(relativePath: $0.parentBundleRelativePath, from: bundle) }
            }
            let sourceRoot = sourceBundleURL.flatMap { bundle in
                sourceManifest.map { FASTQBundle.resolveBundle(relativePath: $0.rootBundleRelativePath, from: bundle) }
            }
            try Self.refuseReadFiles(
                inside: outputURL,
                [resolvedInput.originalURL, resolvedInput.executionURL, resolvedInput.bundleURL,
                 rootBundleURL, sourceParent, sourceRoot, customKitURL].compactMap { $0 }
            )
        }
        try await pipeline.preflight(config: configuration(input: inputURL))
        // The earlier output waits aside until the new bundles are published,
        // and comes back when the run fails (review A N4).
        let earlierOutput = replacesEarlierOutput ? try SetAsideOutput.setAside(outputURL) : nil
        let preparedFASTA: FastqDemultiplexSequenceFormat.PreparedInput?
        let runClock: ProvenanceRunClock
        let result: DemultiplexResult
        do {
            preparedFASTA = fastaInput
                ? try await FastqDemultiplexSequenceFormat.prepareFASTA(inputURL: inputURL, outputDirectory: outputURL)
                : nil
            let config = configuration(input: preparedFASTA?.url ?? inputURL)
            runClock = ProvenanceRunClock()
            result = try await pipeline.run(config: config) { fraction, message in
                FileHandle.standardError.write(Data("[\(String(format: "%3.0f%%", fraction * 100))] \(message)\n".utf8))
            }
        } catch {
            if let earlierOutput, (try? earlierOutput.restore()) == nil {
                FileHandle.standardError.write(Data("The earlier output could not be moved back from \(earlierOutput.asideURL.path).\n".utf8))
            }
            throw error
        }
        earlierOutput?.discard()
        // The run keeps the definition it read, and the recorded command and the record name the copy (L8, QA).
        let keptKitURL = try definitionCopy?.keep(in: outputURL)
        let recordedKit = keptKitURL?.path ?? kit
        // The engine that ran, which the route owner chose when --engine was left out. Only cutadapt takes its options.
        let ranEngine = result.engine ?? demultiplexEngine
        var cliArguments = ["demultiplex", resolvedInput.originalURL.path, "--kit", recordedKit, "--output", output,
                            "--engine", ranEngine.rawValue]
        if ranEngine == .cutadapt {
            if location != "bothends" {
                cliArguments += ["--location", location]
            }
            if maxDistanceFrom5Prime != 0 {
                cliArguments += ["--max-distance-5prime", String(maxDistanceFrom5Prime)]
            }
            if maxDistanceFrom3Prime != 0 {
                cliArguments += ["--max-distance-3prime", String(maxDistanceFrom3Prime)]
            }
            if errorRate != 0.15 {
                cliArguments += ["--error-rate", String(errorRate)]
            }
            // Always recorded, since the value left out depends on the kit and older records without it ran at 3.
            cliArguments += ["--overlap", String(resolvedOverlap)]
            if noIndels {
                cliArguments.append("--no-indels")
            }
            if noTrim {
                cliArguments.append("--no-trim")
            }
        }
        if threads != 4 {
            cliArguments += ["--threads", String(threads)]
        }
        if discardUnassigned {
            cliArguments.append("--discard-unassigned")
        }
        if keepUncheckedSamples { cliArguments.append("--keep-unchecked-samples") }
        if replace {
            cliArguments.append("--replace")
        }
        let outputBundleURLs = result.outputBundleURLs
            + (result.unassignedBundleURL.map { [$0] } ?? [])
        let outputPayloads: [URL]
        if fastaInput {
            outputPayloads = try outputBundleURLs.map { try FastqDemultiplexSequenceFormat.retainToolPayload(in: $0) }
        } else {
            outputPayloads = outputBundleURLs.compactMap { FASTQBundle.resolvePrimaryFASTQURL(for: $0) }
        }
        let manifestURL = outputURL.appendingPathComponent(DemultiplexManifest.filename)
        let outputRecords = [ProvenanceRecorder.fileRecord(url: manifestURL, format: .json, role: .output)]
            + outputPayloads.map { ProvenanceRecorder.fileRecord(url: $0, format: .fastq, role: .output) }
        let demultiplexToolName = result.manifest.parameters.tool
        let demultiplexToolVersion: String
        if demultiplexToolName == NativeTool.cutadapt.rawValue {
            demultiplexToolVersion = await NativeToolRunner.shared.getToolVersion(.cutadapt) ?? "unknown"
        } else {
            demultiplexToolVersion = LungfishCLI.configuration.version
        }
        let stepCommand = result.nativeCommand
            ?? result.manifest.parameters.commandLine?.split(separator: " ").map(String.init)
        let inputRecords = try resolvedInput.inputRecords()
            + (keptKitURL.map { provenanceRecords(for: $0, format: .text, role: .reference) } ?? [])
        var provenanceParameters: [String: ParameterValue] = [
            "input": .file(resolvedInput.originalURL),
            "kit": .string(recordedKit),
            "resolvedKit": .string(barcodeKit.id),
            "customBarcodeKit": keptKitURL.map(ParameterValue.file) ?? .null,
            "output": .file(outputURL),
            "engine": .string(ranEngine.rawValue),
            "indexSource": .string(ranEngine == .headerIndex ? "read-names" : "read-sequences"),
            "inputFormat": .string((inputSequenceFormat ?? .fastq).rawValue),
            "outputFormat": .string((inputSequenceFormat ?? .fastq).rawValue),
            "discardUnassigned": .boolean(discardUnassigned),
        ]
        var provenanceDefaults: [String: ParameterValue] = [
            // No default engine: the route owner chooses when --engine is left out, and the record names the engine
            // that ran (L4).
            "engine": .null,
            "discardUnassigned": .boolean(false),
            "customBarcodeKit": .null,
        ]
        if ranEngine == .headerIndex {
            provenanceParameters["indexMismatches"] = .integer(DemultiplexSearchRouteOwner.indexMismatches)
            provenanceParameters["threads"] = .integer(threads)
            provenanceDefaults["threads"] = .integer(4)
        } else if ranEngine == .exactBareBarcode {
            provenanceParameters["searchMode"] = .string("whole-read")
            // Exact Bare Barcode does not check for chance matches (DEMUX-EXACT-BARE-NO-FLOOR, UX-EXACT-BARE-WORDS).
            provenanceParameters["chanceCheck"] = .string("none")
            // Whether the person chose to search the sequences though the read names carry the kit's barcodes, which
            // preflight refuses without --keep-unchecked-samples (DEMUX-EXACT-BARE-NO-FLOOR, BIO-DEMUX-THREE item 7).
            provenanceParameters["optIn"] = .boolean(keepUncheckedSamples)
            provenanceDefaults["optIn"] = .boolean(false)
            provenanceParameters["searchReverseComplement"] = .boolean(true)
            provenanceParameters["trimBarcodes"] = .boolean(false)
            provenanceParameters["threads"] = .integer(threads)
            provenanceDefaults["searchMode"] = .string("whole-read")
            provenanceDefaults["searchReverseComplement"] = .boolean(true)
            provenanceDefaults["trimBarcodes"] = .boolean(false)
            provenanceDefaults["threads"] = .integer(4)
        } else {
            provenanceParameters["location"] = .string(location)
            provenanceParameters["resolvedLocation"] = .string(barcodeLocation.rawValue)
            provenanceParameters["maxDistanceFrom5Prime"] = .integer(maxDistanceFrom5Prime)
            provenanceParameters["maxDistanceFrom3Prime"] = .integer(maxDistanceFrom3Prime)
            provenanceParameters["errorRate"] = .number(errorRate)
            provenanceParameters["overlap"] = .integer(resolvedOverlap)
            // Recorded only when given, against a default of false, as the defaults of --no-trim and
            // --discard-unassigned are recorded (ruling BIO-DEMUX item 7).
            if noIndels { provenanceParameters["noIndels"] = .boolean(true) }
            provenanceDefaults["noIndels"] = .boolean(false)
            provenanceParameters["trimBarcodes"] = .boolean(effectiveTrimBarcodes)
            provenanceParameters["threads"] = .integer(threads)
            provenanceDefaults["location"] = .string("bothends")
            provenanceDefaults["maxDistanceFrom5Prime"] = .integer(0)
            provenanceDefaults["maxDistanceFrom3Prime"] = .integer(0)
            provenanceDefaults["errorRate"] = .number(0.15)
            provenanceDefaults["overlap"] = .integer(defaultOverlap)
            provenanceDefaults["trimBarcodes"] = .boolean(true)
            provenanceDefaults["threads"] = .integer(4)
        }
        // The way the first reads carry the secondary sequence of a custom dual-index definition at Both Ends with no
        // sample sheet, and the votes that chose it, on that route only (DEMUX-DUAL-FORM, BIO-DUAL-FORM item 2).
        if let choice = result.secondaryForm {
            provenanceParameters["secondaryForm"] = .string(choice.form.rawValue)
            provenanceParameters["secondaryFormVotes"] = .dictionary(choice.votes.mapValues { ParameterValue.integer($0) })
        }
        // The placed reads that two rows fit at their fewest errors, which went to Unassigned, on that route with a
        // distance above 0 (DEMUX-DUAL-OFFSET-SHIFT, BIO-OFFSET-SHIFT item 4).
        if let ambiguous = result.ambiguousReads { provenanceParameters["ambiguousReads"] = .integer(ambiguous) }
        if let ends = result.ambiguousReadsEnds, ends != .both { provenanceParameters["ambiguousReadsEnds"] = .string(ends.rawValue) }

        // How the mates of a paired input were placed (A9, D6).
        if let mateCalls = result.manifest.mateCalls {
            provenanceParameters["mateCalls"] = .dictionary([
                "pairs": .integer(mateCalls.pairs),
                "bothMatesAgree": .integer(mateCalls.bothMatesAgree),
                "oneMateCalled": .integer(mateCalls.oneMateCalled),
                "matesDisagree": .integer(mateCalls.matesDisagree),
                "neitherMateCalled": .integer(mateCalls.neitherMateCalled),
                "singleReads": .integer(mateCalls.singleReads),
            ])
        }

        // Barcodes at or below BIO's chance floor keep their outputs and are named with their counts (L5).
        if let floor = result.chanceFloor {
            provenanceParameters["chanceFloor"] = Self.chanceFloorParameter(floor, optIn: keepUncheckedSamples)
        }
        let demultiplexEnvelope = try await CLIProvenanceSupport.recordSingleStepRun(
            name: "lungfish fastq demultiplex",
            parameters: provenanceParameters,
            defaults: provenanceDefaults,
            toolName: demultiplexToolName,
            toolVersion: demultiplexToolVersion,
            command: [CLICommandIdentity.executableName, "fastq"] + cliArguments,
            stepCommand: stepCommand,
            stepInputs: preparedFASTA.map { [ProvenanceRecorder.fileRecord(url: $0.url, format: .fastq, role: .input)] },
            extraSteps: (preparedFASTA?.steps ?? []) + (try resolvedInput.materializationSteps()),
            inputs: inputRecords,
            outputs: outputRecords,
            exitCode: 0,
            wallTime: runClock.elapsed,
            stderr: nil,
            status: .completed,
            outputDirectory: outputURL
        )

        if fastaInput {
            // Focused output sidecars omit prerequisites with different outputs.
            // Normalization needs the full bridge/materialization dependency chain.
            let sidecarWriter = ProvenanceWriter()
            for payload in outputPayloads {
                try sidecarWriter.write(
                    demultiplexEnvelope, toSidecar: ProvenanceRecorder.fileSidecarURL(for: payload)
                )
            }
            var normalizedBundles: [ProvenanceEnvelope] = []
            for (bundle, payload) in zip(outputBundleURLs, outputPayloads) {
                normalizedBundles.append(try await FastqDemultiplexSequenceFormat.publishFASTA(
                    bundleURL: bundle, toolPayload: payload,
                    toolName: demultiplexToolName, toolVersion: demultiplexToolVersion
                ))
            }
            try FastqDemultiplexSequenceFormat.publishDirectoryProvenance(outputURL, bundles: normalizedBundles)
        }

        // Summary output
        FileHandle.standardError.write(Data("\n--- Demultiplexing Summary ---\n".utf8))
        FileHandle.standardError.write(Data("Kit: \(barcodeKit.displayName)\n\(Self.routeSummary(ranEngine))\n".utf8))
        FileHandle.standardError.write(Data("Input reads: \(result.manifest.inputReadCount)\n".utf8))
        FileHandle.standardError.write(Data("Assigned: \(result.manifest.assignedReadCount) (\(String(format: "%.1f%%", result.manifest.assignmentRate * 100)))\n".utf8))
        FileHandle.standardError.write(Data("Unassigned: \(result.manifest.unassigned.readCount)\n".utf8))
        if let line = DemultiplexingPipeline.ambiguousReadsLine(result.ambiguousReads ?? 0, ends: result.ambiguousReadsEnds ?? .both) {
            FileHandle.standardError.write(Data((line + "\n").utf8))
        }
        if let mateCalls = result.manifest.mateCalls {
            FileHandle.standardError.write(Data((
                "Mate pairs: \(mateCalls.pairs) (\(mateCalls.bothMatesAgree) with both mates called alike, "
                + "\(mateCalls.oneMateCalled) placed by their one called mate, "
                + "\(mateCalls.matesDisagree) sent to unassigned because their mates disagree)\n"
            ).utf8))
        }
        FileHandle.standardError.write(Data("Barcodes with reads: \(result.manifest.barcodes.filter { $0.readCount > 0 }.count)\n".utf8))
        for line in Self.chanceSummaryLines(engine: ranEngine, readCounts: result.manifest.barcodes.map(\.readCount), chanceFloor: result.chanceFloor) {
            FileHandle.standardError.write(Data((line + "\n").utf8))
        }
        FileHandle.standardError.write(Data("Output: \(output)\n".utf8))
        FileHandle.standardError.write(Data("Time: \(String(format: "%.1f", result.wallClockSeconds))s\n".utf8))

        for barcode in result.manifest.barcodes where barcode.readCount > 0 {
            FileHandle.standardError.write(Data("  \(barcode.displayName): \(barcode.readCount) reads\n".utf8))
        }
    }
}

struct FastqScoutSubcommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "scout",
        abstract: "Scout barcode assignments before FASTQ demultiplexing",
        discussion: """
            Counts the barcodes of a kit in the first reads of a file and writes a
            scout-result.json file with per-barcode hit counts and suggested
            accept/reject dispositions. For Illumina and Element kits it reads the
            index that bcl2fastq or BCL Convert wrote in each read name and accepts
            a barcode only above its chance bound. Other kits are searched in the
            read bases. Ultima and MGI kits, and a file whose read names hold no
            index, are refused with words that say so.
            """
    )

    @Argument(help: "Input FASTQ file or .lungfishfastq bundle")
    var input: String

    @Option(name: .customLong("kit"), help: .init(barcodeKitHelpText))
    var kit: String

    @Option(name: [.customLong("output"), .customShort("o")], help: "Output scout-result.json path")
    var output: String

    @Option(name: .customLong("read-limit"), help: "Maximum reads to scan")
    var readLimit: Int = 10_000

    @Option(name: .customLong("accept-threshold"), help: "Minimum hits to auto-accept a barcode found in the read bases (a count from the read-name index is accepted above its chance bound)")
    var acceptThreshold: Int = 10

    @Option(name: .customLong("reject-threshold"), help: "Maximum hits to auto-reject a barcode found in the read bases")
    var rejectThreshold: Int = 3

    @Option(name: .customLong("error-rate"), help: "Override barcode matching error rate (read-base search only)")
    var errorRate: Double?

    @Option(name: .customLong("overlap"), help: "Override minimum barcode overlap (read-base search only)")
    var overlap: Int?

    @Option(name: .customLong("source-platform"), help: "Source platform: illumina, ont, pacbio, element, ultima, mgi")
    var sourcePlatform: String?

    @Flag(name: .customLong("no-indels"), help: "Disallow indels in barcode matching (read-base search only)")
    var useNoIndels: Bool = false

    @OptionGroup(visibility: .hidden) var globalOptions: GlobalOptions

    func run() async throws {
        guard readLimit > 0 else {
            throw ValidationError("--read-limit must be greater than zero")
        }
        guard acceptThreshold >= 0, rejectThreshold >= 0 else {
            throw ValidationError("Scout thresholds must be non-negative")
        }
        if let errorRate {
            guard errorRate >= 0 && errorRate <= 1 else {
                throw ValidationError("--error-rate must be between 0 and 1")
            }
        }
        if let overlap {
            guard overlap > 0 else {
                throw ValidationError("--overlap must be greater than zero")
            }
        }

        let outputURL = URL(fileURLWithPath: output)
        let outputDirectory = outputURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let resolvedInput = try await FASTQSubcommandInput.resolve(input, operationName: "scout", contextURL: outputURL)
        defer { resolvedInput.cleanup() }
        let inputURL = resolvedInput.executionURL
        let resolvedKit = try resolveBarcodeKitArgument(kit)
        let resolvedSourcePlatform: LungfishIO.SequencingPlatform?
        if let sourcePlatform {
            let parsed = LungfishIO.SequencingPlatform(vendor: sourcePlatform)
            guard parsed != .unknown else {
                throw ValidationError("Unknown source platform '\(sourcePlatform)'")
            }
            resolvedSourcePlatform = parsed
        } else {
            resolvedSourcePlatform = nil
        }

        let pipeline = DemultiplexingPipeline()
        let runClock = ProvenanceRunClock()
        let result = try await pipeline.scout(
            inputURL: inputURL,
            kit: resolvedKit.definition,
            sourcePlatform: resolvedSourcePlatform,
            errorRate: errorRate,
            minimumOverlap: overlap,
            useNoIndels: useNoIndels,
            readLimit: readLimit,
            acceptThreshold: acceptThreshold,
            rejectThreshold: rejectThreshold
        ) { fraction, message in
            guard !globalOptions.quiet else { return }
            FileHandle.standardError.write(Data("[\(String(format: "%3.0f%%", fraction * 100))] \(message)\n".utf8))
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(result).write(to: outputURL, options: .atomic)

        var command = [
            CLICommandIdentity.executableName, "fastq", "scout",
            resolvedInput.originalURL.path,
            "--kit", kit,
            "--output", outputURL.path,
        ]
        if readLimit != 10_000 {
            command += ["--read-limit", String(readLimit)]
        }
        if acceptThreshold != 10 {
            command += ["--accept-threshold", String(acceptThreshold)]
        }
        if rejectThreshold != 3 {
            command += ["--reject-threshold", String(rejectThreshold)]
        }
        if let errorRate {
            command += ["--error-rate", String(errorRate)]
        }
        if let overlap {
            command += ["--overlap", String(overlap)]
        }
        if let sourcePlatform {
            command += ["--source-platform", sourcePlatform]
        }
        if useNoIndels {
            command.append("--no-indels")
        }

        var inputRecords = try resolvedInput.inputRecords()
        if let customURL = resolvedKit.customURL {
            inputRecords += provenanceRecords(for: customURL, format: .text, role: .reference)
        }
        let customBarcodeKitParameter: ParameterValue = resolvedKit.customURL.map { .file($0) } ?? .null
        let errorRateParameter: ParameterValue = errorRate.map { .number($0) } ?? .null
        let overlapParameter: ParameterValue = overlap.map { .integer($0) } ?? .null
        let sourcePlatformParameter: ParameterValue = sourcePlatform.map { .string($0) } ?? .null
        let resolvedSourcePlatformParameter: ParameterValue = resolvedSourcePlatform.map { .string($0.rawValue) } ?? .null
        let parameters: [String: ParameterValue] = [
            "input": .file(resolvedInput.originalURL),
            "kit": .string(kit),
            "resolvedKit": .string(resolvedKit.definition.id),
            "customBarcodeKit": customBarcodeKitParameter,
            "output": .file(outputURL),
            "readLimit": .integer(readLimit),
            "acceptThreshold": .integer(acceptThreshold),
            "rejectThreshold": .integer(rejectThreshold),
            "errorRate": errorRateParameter,
            "overlap": overlapParameter,
            "sourcePlatform": sourcePlatformParameter,
            "resolvedSourcePlatform": resolvedSourcePlatformParameter,
            "noIndels": .boolean(useNoIndels),
        ]
        let defaults: [String: ParameterValue] = [
            "readLimit": .integer(10_000),
            "acceptThreshold": .integer(10),
            "rejectThreshold": .integer(3),
            "errorRate": .null,
            "overlap": .null,
            "sourcePlatform": .null,
            "noIndels": .boolean(false),
        ]
        let outputRecords = [
            ProvenanceRecorder.fileRecord(url: outputURL, format: .json, role: .output),
        ]
        try await CLIProvenanceSupport.recordSingleStepRun(
            name: "lungfish fastq scout",
            parameters: parameters,
            defaults: defaults,
            toolName: "lungfish fastq scout",
            toolVersion: WorkflowRun.currentAppVersion,
            command: command,
            extraSteps: try resolvedInput.materializationSteps(),
            inputs: inputRecords,
            outputs: outputRecords,
            exitCode: 0,
            wallTime: runClock.elapsed,
            stderr: nil,
            status: .completed,
            outputDirectory: outputDirectory
        )

        if !globalOptions.quiet {
            FileHandle.standardError.write(Data("\n--- Barcode Scout Summary ---\n".utf8))
            FileHandle.standardError.write(Data("Kit: \(resolvedKit.definition.displayName)\n".utf8))
            FileHandle.standardError.write(Data("Reads scanned: \(result.readsScanned)\n".utf8))
            FileHandle.standardError.write(Data("Assigned: \(result.readsScanned - result.unassignedCount) (\(String(format: "%.1f%%", result.assignmentRate * 100)))\n".utf8))
            FileHandle.standardError.write(Data("Accepted barcodes: \(result.acceptedCount)\n".utf8))
            FileHandle.standardError.write(Data("Output: \(outputURL.path)\n".utf8))
        }
    }
}
