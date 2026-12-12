// FastqONTFluidigmSamplesSubcommand.swift - Materialize counted per-sample ONT Fluidigm amplicon FASTQs
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow

// MARK: - ONT Fluidigm Sample Materialization

struct FastqONTFluidigmSamplesSubcommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "ont-fluidigm-samples",
        abstract: "Materialize counted per-sample ONT Fluidigm amplicon FASTQs",
        discussion: """
            Assigns ONT reads to samples with the same exact Fluidigm barcode matching
            used by amplicon genotyping, extracts the CS1-CS2 amplicon insert, then
            writes one physical .lungfishfastq bundle per sample containing unique
            insert exemplars. Payloads are gzip-compressed and duplicate support is
            encoded in FASTQ headers as size=N. The thread count (--threads) is recorded in provenance, is reserved for parallel materialization, and defaults to 1.
            """
    )

    @Argument(help: "Input FASTQ file, directory, or .lungfishfastq bundle")
    var input: String

    @Option(name: .customLong("barcodes"), help: "CSV/TSV file with sample and Fluidigm barcode sequence columns")
    var barcodes: String

    @Option(name: [.customLong("output"), .customShort("o")], help: "Output directory for per-sample .lungfishfastq bundles")
    var output: String

    @OptionGroup var globalOptions: GlobalOptions
    var threads: Int { globalOptions.threads ?? 1 }

    @Option(name: .customLong("primer-mismatches"), help: "Maximum mismatches allowed when detecting CS1/CS2 primer boundaries")
    var primerMismatches: Int = 2

    @Option(name: .customLong("minimum-insert-length"), help: "Minimum CS1-CS2 insert length to retain")
    var minimumInsertLength: Int = 20

    @Flag(
        name: .customLong("canonicalize-reverse-complements"),
        inversion: .prefixedNo,
        help: "Canonicalize exact reverse-complement insert duplicates after orienting CS1-CS2 reads"
    )
    var canonicalizeReverseComplements: Bool = false

    @Flag(name: .customLong("force"), help: "Replace an existing output directory")
    var force: Bool = false

    func run() async throws {
        guard threads > 0 else {
            throw ValidationError("--threads must be positive.")
        }
        guard primerMismatches >= 0 else {
            throw ValidationError("--primer-mismatches must be non-negative.")
        }
        guard minimumInsertLength > 0 else {
            throw ValidationError("--minimum-insert-length must be positive.")
        }

        try await execute(emit: printStatusLine)
    }

    /// Splits the reads and writes the events of the run through `emit`, one line each. The events go
    /// to standard error until 2.8, because the FASTQ operation family reads that stream, and the
    /// command prints its result document on standard output, as it always did. A throw after the
    /// start ends the stream with one `failed` line (plan decision S8).
    func execute(emit: @escaping (String) -> Void) async throws {
        let events = CLIEventEmitter(enabled: true, emit: emit)
        events.emitStart("Starting the ONT Fluidigm sample split.")
        do {
            try await materialize(reporting: events)
        } catch {
            events.emitFailed(CLIFailureWords.describe(error))
            throw error
        }
    }

    private func materialize(reporting events: CLIEventEmitter) async throws {
        let inputURL = URL(fileURLWithPath: input)
        let barcodeURL = URL(fileURLWithPath: barcodes)
        let outputURL = URL(fileURLWithPath: output, isDirectory: true)
        let runClock = ProvenanceRunClock()
        let request = ONTFluidigmAmpliconMaterializationRequest(
            inputURL: inputURL,
            barcodeDefinitionsURL: barcodeURL,
            outputDirectory: outputURL,
            primerMismatches: primerMismatches,
            minimumInsertLength: minimumInsertLength,
            canonicalizeReverseComplements: canonicalizeReverseComplements,
            force: force,
            threads: threads
        )
        let result = try await ONTFluidigmAmpliconMaterializer().run(request) { fraction, message in
            events.emitProgress(fraction, message: message)
        }

        // The argv each sample bundle records, so the envelope and the
        // bundles name one command. It spells out the reverse complement
        // setting either way, because a replay without the flag takes the
        // default (off) whatever the run used (finding R8).
        let cliArguments = request.subcommandArguments

        // Folders get a manifest hash and a byte count, as ProvenanceRunBuilder
        // requires of a directory. Records without them made every run fail
        // after it had written the sample bundles. A bundle input is recorded
        // by the FASTQ files the run read.
        let outputPayloads = result.outputBundleURLs
            .compactMap { FASTQBundle.resolvePrimaryFASTQURL(for: $0) }
        let outputs = [
            ProvenanceRecorder.fileOrDirectoryRecord(url: result.outputDirectory, format: .unknown, role: .output),
            ProvenanceRecorder.fileRecord(url: result.manifestURL, format: .json, role: .output),
        ] + result.outputBundleURLs.map {
            ProvenanceRecorder.fileOrDirectoryRecord(url: $0, format: .unknown, role: .output)
        } + outputPayloads.map {
            ProvenanceRecorder.fileRecord(url: $0, format: .fastq, role: .output)
        }
        let resolvedInputFASTQs = ONTBarcodeDemuxGenotypingPipeline.provenanceInputURLs(for: inputURL)
        let inputRecords = resolvedInputFASTQs.map {
            ProvenanceRecorder.fileOrDirectoryRecord(url: $0, format: .fastq, role: .input)
        } + [
            ProvenanceRecorder.fileRecord(url: barcodeURL, format: .text, role: .input),
        ]
        try await CLIProvenanceSupport.recordSingleStepRun(
            name: "lungfish fastq ont-fluidigm-samples",
            parameters: [
                "input": .file(inputURL),
                "barcodes": .file(barcodeURL),
                "output": .file(outputURL),
                "threads": .integer(threads),
                "force": .boolean(force),
                "forwardPrimer": .string(request.forwardPrimer),
                "reversePrimer": .string(request.reversePrimer),
                "primerMismatches": .integer(primerMismatches),
                "minimumInsertLength": .integer(minimumInsertLength),
                "canonicalizeReverseComplements": .boolean(canonicalizeReverseComplements),
                "payloadRepresentation": .string("deduplicated gzip-compressed CS1-CS2 insert FASTQ"),
                "duplicateCountEncoding": .string("size=N"),
                "inputReadCount": .integer(result.inputReadCount),
                "assignedReadCount": .integer(result.assignedReadCount),
                "extractedReadCount": .integer(result.extractedReadCount),
                "uniqueSequenceCount": .integer(result.uniqueSequenceCount),
                "unassignedReadCount": .integer(result.unassignedReadCount),
                "unextractedReadCount": .integer(result.unextractedReadCount),
                // Each distinct insert is stored once with its read count, so no score is binned (lane C2-ONTBIN).
                "qualityBinning": .string(QualityBinningScheme.none.rawValue),
            ],
            defaults: [
                "threads": .integer(1),
                "qualityBinning": .string(QualityBinningScheme.none.rawValue),
                "force": .boolean(false),
                "forwardPrimer": .string(ONTFluidigmAmpliconMaterializer.defaultForwardPrimer),
                "reversePrimer": .string(ONTFluidigmAmpliconMaterializer.defaultReversePrimer),
                "primerMismatches": .integer(2),
                "minimumInsertLength": .integer(20),
                "canonicalizeReverseComplements": .boolean(false),
                "payloadRepresentation": .string("deduplicated gzip-compressed CS1-CS2 insert FASTQ"),
                "duplicateCountEncoding": .string("size=N"),
            ],
            toolName: "lungfish fastq ont-fluidigm-samples",
            toolVersion: WorkflowRun.currentAppVersion,
            command: [CLICommandIdentity.executableName, "fastq"] + cliArguments,
            stepCommand: [CLICommandIdentity.executableName, "fastq"] + cliArguments,
            inputs: inputRecords,
            outputs: outputs,
            exitCode: 0,
            wallTime: runClock.elapsed,
            stderr: nil,
            status: .completed,
            outputDirectory: result.outputDirectory
        )

        let payload: [String: Any] = [
            "outputDirectory": result.outputDirectory.path,
            "manifest": result.manifestURL.path,
            "outputBundles": result.outputBundleURLs.map(\.path),
            "inputReadCount": result.inputReadCount,
            "assignedReadCount": result.assignedReadCount,
            "extractedReadCount": result.extractedReadCount,
            "uniqueSequenceCount": result.uniqueSequenceCount,
            "unassignedReadCount": result.unassignedReadCount,
            "unextractedReadCount": result.unextractedReadCount,
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write(Data("\n".utf8))

        // A written read that may join amplicons (tag counts, not a confirmed join) keeps only the insert beside its barcode, so the summary counts
        // them (FLD-BIO 1g). The app drops the complete line and shows log lines in the Operations log (BIO SF1).
        let joined = result.joinedAmpliconReadCount
        let joinedWords = joined == 0 ? ""
            : "; \(joined) of them were possible joined reads, and only the insert beside each read's barcode was kept"
        if joined > 0 {
            events.emitLog(.warning, "\(joined) of the \(result.assignedReadCount) assigned reads were possible joined reads: each holds two or more CS1 tags and two or more CS2 tags. Only the insert beside each read's barcode was kept, so any other amplicon in those reads is in no sample's bundle.")
        }
        // A read whose cut ran across an earlier amplicon writes no insert, so the summary counts the reads set aside
        // (FLD-CHIMERA-HIGH-ERROR-WRONG-SAMPLE, ruling BIO-PROBES 5a).
        let crossed = result.crossedAmpliconReadCount
        if crossed > 0 {
            events.emitLog(.warning, "\(crossed) of the \(result.assignedReadCount) assigned reads were set aside with no insert written. In each, the stretch from the CS1 tag to the CS2 tag beside the barcode held another CS1 or CS2 tag, so it ran across two amplicons and could carry another sample's allele.")
        }
        let crossedWords = crossed == 0 ? "" : ". \(crossed) assigned read(s) ran across two amplicons and were set aside"
        events.emitComplete(
            outputs: [result.outputDirectory.path, result.manifestURL.path] + result.outputBundleURLs.map(\.path),
            message: "\(result.outputBundleURLs.count) sample bundle(s), \(result.assignedReadCount) of \(result.inputReadCount) reads assigned"
                + joinedWords + crossedWords
        )
    }
}
