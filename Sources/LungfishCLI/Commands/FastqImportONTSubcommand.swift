// FastqImportONTSubcommand.swift - Import ONT output directory into per-barcode bundles
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow

// MARK: - Import ONT

struct FastqImportONTSubcommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "import-ont",
        abstract: "Import ONT output directory into per-barcode bundles",
        discussion: """
            Imports Oxford Nanopore sequencing output directories into per-barcode
            .lungfishfastq bundles. Concatenates chunked FASTQ files within each
            barcode directory and generates a demultiplex manifest.

            Accepts either a fastq_pass/ parent directory or a single barcode
            directory (e.g., fastq_pass/barcode01/).

            Examples:
              lungfish-cli fastq import-ont fastq_pass/ -o imported/
              lungfish-cli fastq import-ont fastq_pass/barcode13/ -o imported/
              lungfish-cli fastq import-ont fastq_pass/ -o imported/ --include-unclassified
            """
    )

    @Argument(help: "ONT output directory (fastq_pass/ or single barcode directory)")
    var input: String

    @Option(name: [.customLong("output"), .customShort("o")],
            help: "Output directory for .lungfishfastq bundles")
    var output: String

    @Flag(name: .customLong("include-unclassified"),
          help: "Include unclassified reads (default: skip)")
    var includeUnclassified: Bool = false

    @Option(name: .customLong("concurrency"),
            help: "Max concurrent barcode imports")
    var concurrency: Int = 4

    @Option(name: .customLong("storage-mode"),
            help: "How to store ONT chunks inside each bundle")
    var storageMode: ONTImportStorageMode = .chunked

    @Flag(name: .customLong("optimize-storage"),
          help: "Reorder flattened per-barcode FASTQ payloads to improve compression, with BBTools clumpify unless --clumping-tool names another tool")
    var optimizeStorage: Bool = false

    @Option(name: .customLong("clumping-tool"),
            help: "Storage optimization tool for flattened per-barcode payloads: bbtools, trim-galore, auto or none. bbtools and trim-galore reorder the reads as --optimize-storage does and need --storage-mode flattened. auto follows the platform rule, which reorders no ONT reads, so it stores the reads as none does. trim-galore also performs adapter/quality filtering, removes short reads and bins no quality scores",
            transform: ImportCommand.FastqSubcommand.parseClumpingTool)
    var clumpingTool: ClumpingTool?

    @Option(name: .customLong("quality-binning"),
            help: "Quality binning: fiveStep (8 quality levels, keeps every Q10, Q20 and Q30 count), illumina4 (7 quality levels, to replay older imports), eightLevel (~21 quality levels) or none, which keeps every score. A chunked import bins each chunk with reformat.sh and --optimize-storage bins with clumpify, while trim-galore bins nothing. Binning is lossy.")
    var qualityBinning: QualityBinningScheme = IngestionPlatform.ont.defaultQualityBinning

    @OptionGroup var globalOptions: GlobalOptions

    /// The import itself. `run()` and `execute(emit:cancelRequested:)` in
    /// FastqImportONTSubcommand+Events.swift put SIGTERM and the event
    /// stream around it, so a failure here ends the stream in one `failed` event.
    func importONT(events: CLIEventEmitter) async throws {
        guard concurrency >= 1 else {
            throw ValidationError("Concurrency must be at least 1 (got \(concurrency))")
        }
        try validateStorageOptions()

        let inputURL = URL(fileURLWithPath: input)
        let outputURL = URL(fileURLWithPath: output)

        guard FileManager.default.fileExists(atPath: inputURL.path) else {
            throw CLIError.inputFileNotFound(path: input)
        }

        let cliArguments = replayArguments(inputURL: inputURL, outputURL: outputURL)
        let argv = [CLICommandIdentity.executableName, "fastq"] + cliArguments
        if FASTQBundle.isBundleURL(inputURL) {
            // A bundle is copied as it is, so a named tool is refused before any copy (fix round 1). --optimize-storage
            // alone keeps the meaning a saved command had, a plain copy, and the record says it was not applied
            // (fix round 2, Codex recheck S2).
            if let clumpingTool, clumpingTool == .bbtools || clumpingTool == .trimGalore {
                throw ValidationError(
                    "\(inputURL.lastPathComponent) is an existing FASTQ bundle, which import-ont copies as it is without "
                        + "reordering its reads. Run the command again without --clumping-tool."
                )
            }
            if optimizeStorage {
                FileHandle.standardError.write(Data("\(Self.bundleCopyIgnoresOptimizeStorage)\n".utf8))
            }
            let destinationBundleURL = FASTQBundleCopyImportWorkflow.resolvedDestinationBundleURL(
                outputURL: outputURL,
                sourceBundleURL: inputURL
            )
            FileHandle.standardError.write(Data("Detected existing FASTQ bundle; copying atomically\n".utf8))
            let workflow = FASTQBundleCopyImportWorkflow()
            let result = try workflow.importBundle(
                sourceBundleURL: inputURL,
                outputURL: outputURL,
                context: FASTQBundleCopyImportWorkflow.CommandContext(
                    workflowName: "lungfish fastq import-ont",
                    workflowVersion: LungfishAppVersion.short,
                    toolName: "lungfish fastq import-ont",
                    toolVersion: LungfishAppVersion.short,
                    argv: argv,
                    durableReplayArgv: argv,
                    reproducibleCommand: argv.map(shellEscape).joined(separator: " "),
                    explicitOptions: [
                        "input": .file(inputURL),
                        "output": .file(outputURL),
                        "includeUnclassified": .boolean(includeUnclassified),
                        "concurrency": .integer(concurrency),
                        "storageMode": .string(storageMode.rawValue),
                        "optimizeStorage": .boolean(optimizeStorage),
                        "qualityBinning": .string(qualityBinning.rawValue)
                    ],
                    defaultOptions: [
                        "includeUnclassified": .boolean(false),
                        "concurrency": .integer(4),
                        "storageMode": .string(ONTImportStorageMode.chunked.rawValue),
                        "optimizeStorage": .boolean(false),
                        "qualityBinning": .string(IngestionPlatform.ont.defaultQualityBinning.rawValue),
                        "sourceKind": .string("raw-ont-directory")
                    ],
                    resolvedOptions: [
                        "input": .file(inputURL),
                        "output": .file(outputURL),
                        "destinationBundle": .file(destinationBundleURL),
                        "includeUnclassified": .boolean(includeUnclassified),
                        "concurrency": .integer(concurrency),
                        "storageMode": .string(storageMode.rawValue),
                        "optimizeStorage": .boolean(false),
                        "qualityBinning": .string(qualityBinning.rawValue),
                        "sourceKind": .string("existing-fastq-bundle"),
                        "copyMode": .string("atomic-bundle-copy"),
                        "caller": .string("cli")
                    ].merging(
                        optimizeStorage ? ["storageOptimizationNotApplied": .string(Self.bundleCopyIgnoresOptimizeStorage)] : [:]
                    ) { _, note in note },
                    runtimeIdentity: ProvenanceRuntimeIdentity(appVersion: LungfishAppVersion.short)
                )
            )

            FileHandle.standardError.write(Data("\n--- ONT Import Summary ---\n".utf8))
            FileHandle.standardError.write(Data("Source: existing FASTQ bundle\n".utf8))
            FileHandle.standardError.write(Data("Bundle: \(result.bundleURL.lastPathComponent)\n".utf8))
            FileHandle.standardError.write(Data("Files copied: \(result.copiedFileCount)\n".utf8))
            FileHandle.standardError.write(Data("Bytes copied: \(result.totalCopiedBytes)\n".utf8))
            FileHandle.standardError.write(Data("Output: \(result.bundleURL.path)\n".utf8))
            FileHandle.standardError.write(Data("Time: \(String(format: "%.1f", result.wallClockSeconds))s\n".utf8))
            events.emitComplete(
                outputs: [result.bundleURL.path],
                message: "Copied \(result.bundleURL.lastPathComponent)"
            )
            return
        }

        let importer = ONTDirectoryImporter()

        // Detect layout first
        let layout = try importer.detectLayout(at: inputURL)
        FileHandle.standardError.write(Data("Detected \(layout.barcodeDirectories.count) barcode directories, \(layout.totalChunkCount) chunks\n".utf8))

        let config = ONTImportConfig(
            sourceDirectory: inputURL,
            outputDirectory: outputURL,
            maxConcurrentBarcodes: concurrency,
            includeUnclassified: includeUnclassified,
            storageMode: storageMode
        )

        let workflow = ONTImportWorkflow()
        // The stage words are the workflow's own. With events on, each one is a progress line, and the
        // percentage line on standard error stays out, since the window's log would hold it twice.
        let eventsOn = globalOptions.outputFormat == .json
        let workflowResult = try await workflow.importDirectory(
            config: config,
            context: ONTImportWorkflow.CommandContext(
                caller: .cli,
                workflowName: "lungfish fastq import-ont",
                workflowVersion: LungfishAppVersion.short,
                toolName: "lungfish fastq import-ont",
                toolVersion: LungfishAppVersion.short,
                argv: argv,
                durableReplayArgv: argv,
                reproducibleCommand: argv.map(shellEscape).joined(separator: " "),
                explicitOptions: [
                    "input": .file(inputURL),
                    "output": .file(outputURL),
                    "includeUnclassified": .boolean(includeUnclassified),
                    "concurrency": .integer(concurrency),
                    "storageMode": .string(storageMode.rawValue),
                    "optimizeStorage": .boolean(optimizeStorage),
                    "clumpingTool": clumpingTool.map { ParameterValue.string($0.rawValue) } ?? .null,
                    "qualityBinning": .string(qualityBinning.rawValue)
                ],
                defaultOptions: [
                    "includeUnclassified": .boolean(false),
                    "concurrency": .integer(4),
                    "storageMode": .string(ONTImportStorageMode.chunked.rawValue),
                    "optimizeStorage": .boolean(false),
                    "clumpingTool": .string(ClumpingTool.none.rawValue),
                    "qualityBinning": .string(IngestionPlatform.ont.defaultQualityBinning.rawValue),
                    "useVirtualConcatenation": .boolean(true)
                ],
                resolvedOptions: [
                    "input": .file(inputURL),
                    "output": .file(outputURL),
                    "includeUnclassified": .boolean(includeUnclassified),
                    "concurrency": .integer(concurrency),
                    "storageMode": .string(storageMode.rawValue),
                    "optimizeStorage": .boolean(storageOptimization.optimizeStorage),
                    "clumpingTool": .string(storageOptimization.clumpingTool.rawValue),
                    "qualityBinning": .string(qualityBinning.rawValue),
                    "useVirtualConcatenation": .boolean(storageMode.usesVirtualConcatenation),
                    "caller": .string("cli"),
                    "barcodeDirectoryCount": .integer(layout.barcodeDirectories.count),
                    "chunkCount": .integer(layout.totalChunkCount)
                ],
                runtimeIdentity: ProvenanceRuntimeIdentity(appVersion: LungfishAppVersion.short)
            ),
            optimization: ONTImportWorkflow.OptimizationConfig(
                optimizeStorage: requestedClumpingTool != ClumpingTool.none,
                clumpingTool: requestedClumpingTool,
                qualityBinning: qualityBinning,
                threads: concurrency
            )
        ) { fraction, message in
            events.emitProgress(fraction, message: message)
            if !eventsOn {
                FileHandle.standardError.write(Data("[\(String(format: "%3.0f%%", fraction * 100))] \(message)\n".utf8))
            }
        }
        let result = workflowResult.importResult

        // Summary output
        FileHandle.standardError.write(Data("\n--- ONT Import Summary ---\n".utf8))
        if let flowCell = result.flowCellID {
            FileHandle.standardError.write(Data("Flow Cell: \(flowCell)\n".utf8))
        }
        if let sample = result.sampleID {
            FileHandle.standardError.write(Data("Sample: \(sample)\n".utf8))
        }
        if let model = result.basecallModel {
            FileHandle.standardError.write(Data("Basecall Model: \(model)\n".utf8))
        }
        FileHandle.standardError.write(Data("Barcodes: \(result.bundleURLs.count)\n".utf8))
        FileHandle.standardError.write(Data("Total reads: \(result.totalReadCount)\n".utf8))
        // Trim Galore removes reads, and the row and the summary say how many apart from the assignment (fix round 1).
        let removed = workflowResult.readsRemovedByStorage.map { ", \($0) removed by Trim Galore" } ?? ""
        if let count = workflowResult.readsRemovedByStorage {
            FileHandle.standardError.write(Data("Reads removed by Trim Galore: \(count)\n".utf8))
        }
        FileHandle.standardError.write(Data("Output: \(output)\n".utf8))
        FileHandle.standardError.write(Data("Time: \(String(format: "%.1f", result.wallClockSeconds))s\n".utf8))

        for barcode in result.manifest.barcodes {
            FileHandle.standardError.write(Data("  \(barcode.barcodeID): \(barcode.readCount) reads\n".utf8))
        }
        // The bundles in barcode order, so the window opens the first, with the words the row ended on.
        events.emitComplete(
            outputs: result.bundleURLs.map(\.path),
            message: "\(result.bundleURLs.count) barcode bundles, \(result.totalReadCount) reads\(removed)"
        )
    }

    /// The command a record replays, with `import-ont` first. It names the storage that ran, so a run replays the same.
    func replayArguments(inputURL: URL, outputURL: URL) -> [String] {
        var cliArguments = ["import-ont", inputURL.path, "--output", outputURL.path]
        if includeUnclassified {
            cliArguments.append("--include-unclassified")
        }
        if concurrency != 4 {
            cliArguments += ["--concurrency", String(concurrency)]
        }
        if storageMode != .chunked {
            cliArguments += ["--storage-mode", storageMode.rawValue]
        }
        // The tool is named whenever the reads are reordered, so the record replays the tool that ran (lane F-TGCLUMP).
        // A bundle copy reorders nothing, so it replays --optimize-storage alone as it was given (fix round 2).
        let storage = storageOptimization
        if FASTQBundle.isBundleURL(inputURL) {
            if optimizeStorage { cliArguments.append("--optimize-storage") }
            // A tool the copy accepted, auto or none, is kept, so the replay passes the same checks (fix round 3).
            if let clumpingTool { cliArguments += ["--clumping-tool", clumpingTool.rawValue] }
        } else if storage.optimizeStorage {
            cliArguments += ["--optimize-storage", "--clumping-tool", storage.clumpingTool.rawValue]
        }
        // The binning is always named, so the record replays the same whatever the default is (lane C2-BINNING).
        cliArguments += ["--quality-binning", qualityBinning.rawValue]
        // The window launches the leaf with this option and its row records the argv it ran, so the record
        // names the same command (CLI-EQUIVALENCE, same provenance).
        if globalOptions.outputFormat == .json {
            cliArguments += ["--format", "json"]
        }
        return cliArguments
    }

    /// What a bundle copy says, and records, when it is given `--optimize-storage` (fix round 2, Codex recheck S2).
    static let bundleCopyIgnoresOptimizeStorage =
        "An existing FASTQ bundle is copied as it is, so --optimize-storage reordered no reads."

    /// The tool the storage flags ask for. `--optimize-storage` alone keeps its meaning, BBTools clumpify, and
    /// `--clumping-tool` names the tool (lane F-TGCLUMP). `none` when neither asks.
    var requestedClumpingTool: ClumpingTool {
        clumpingTool ?? (optimizeStorage ? .bbtools : ClumpingTool.none)
    }

    /// What the import runs: the requested tool with `auto` resolved for ONT reads, which reorders none, and whether
    /// any tool reorders the reads (fix round 1, Codex S2). The workflow resolves it the same way.
    var storageOptimization: (optimizeStorage: Bool, clumpingTool: ClumpingTool) {
        let optimization = ONTImportWorkflow.OptimizationConfig(optimizeStorage: true, clumpingTool: requestedClumpingTool)
        return (optimization.optimizeStorage, optimization.clumpingTool)
    }

    /// A tool that reorders reads needs flattened storage, and `--optimize-storage` cannot name `none`.
    private func validateStorageOptions() throws {
        if optimizeStorage, clumpingTool == ClumpingTool.none {
            throw ValidationError("--optimize-storage reorders the reads, so it cannot run with --clumping-tool none")
        }
        guard storageOptimization.optimizeStorage, storageMode != .flattened else { return }
        if let clumpingTool {
            throw ValidationError("--clumping-tool \(clumpingTool.rawValue) requires --storage-mode flattened")
        }
        throw ValidationError("--optimize-storage requires --storage-mode flattened")
    }
}
