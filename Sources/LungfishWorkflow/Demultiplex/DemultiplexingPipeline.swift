// DemultiplexingPipeline.swift - Cutadapt-based barcode demultiplexing
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO
import os.log

private let logger = Logger(subsystem: LogSubsystem.workflow, category: "DemultiplexingPipeline")

// MARK: - Demultiplexing Pipeline

/// Demultiplexes FASTQ reads using bundled cutadapt.
///
/// Pipeline steps:
/// 1. Generate adapter FASTA from barcode kit definition
/// 2. Run cutadapt with `{name}` output pattern for per-barcode files
/// 3. Create `.lungfishfastq` bundles from each output file
/// 4. Generate a `DemultiplexManifest` with per-barcode statistics
///
/// Supports both single-indexed and dual-indexed kits and terminally anchored
/// barcode matching with configurable 5'/3' search windows.
///
/// ```
/// input.lungfishfastq/
///   reads.fastq.gz
///   demux-manifest.json          <- written after demux
/// input-demux/
///   D701.lungfishfastq/          <- per-barcode bundles
///   D702.lungfishfastq/
///   unassigned.lungfishfastq/
/// ```
public final class DemultiplexingPipeline: @unchecked Sendable {

    let runner: NativeToolRunner
    private let cutadaptVersionOverride: String?
    /// Reads the root files a run rebuilds its virtual barcode bundles from.
    let rootRecordSource: VirtualRootRecordSource
    static let observedForwardOrientationSuffix = "__lge_forward"
    static let observedReverseComplementOrientationSuffix = "__lge_reverse_complement"
    /// The most cutadapt lines a dual-index run at Both Ends with no sample sheet may give, on both routes: a custom dual-index
    /// definition counts `(o5 + 1) x (o3 + 1) x 2` a pair, and the built-in dual route counts the lines its writer writes
    /// (BIO-DUAL-ANCHOR item 5, DEMUX-BUILTIN-DUAL-LINES). It admits 96 pairs at 3/3 and 4/4 and one pair at 52/47.
    static let observedPairLineCap = 6_000

    struct DemuxTrimEntry: Sendable {
        let readID: String
        let mate: Int
        let trim5p: Int
        let trim3p: Int
        let rootReadLength: Int?
    }

    public convenience init() {
        self.init(runner: .shared)
    }

    public convenience init(runner: NativeToolRunner, cutadaptVersionOverride: String? = nil) {
        self.init(runner: runner, cutadaptVersionOverride: cutadaptVersionOverride, rootRecordSource: Self.fileRootRecordSource)
    }

    init(runner: NativeToolRunner, cutadaptVersionOverride: String? = nil, rootRecordSource: @escaping VirtualRootRecordSource) {
        self.runner = runner
        self.cutadaptVersionOverride = cutadaptVersionOverride
        self.rootRecordSource = rootRecordSource
    }

    /// Runs the demultiplexing pipeline.
    ///
    /// - Parameters:
    ///   - config: Demultiplexing configuration.
    ///   - progress: Progress callback (fraction 0-1, status message).
    /// - Returns: Demultiplex result with manifest and bundle URLs.
    public func run(
        config: DemultiplexConfig,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> DemultiplexResult {
        // Every refusal comes before the run writes anything (L5 item 0).
        let route = try await preflight(config: config)
        // The bundles are published only once every one is finished, and a
        // failed run leaves none (L5 item 4).
        let staging = try DemultiplexStagingArea(publishedDirectory: config.outputDirectory)
        do {
            let result = try await runEngine(config: staging.stagedConfig(config), route: route, progress: progress)
            return try staging.publish(result)
        } catch {
            staging.discard()
            throw error
        }
    }

    /// Runs the engine `config` and its preflight's `route` select, writing into its staging folder.
    private func runEngine(
        config: DemultiplexConfig,
        route: DemultiplexSearchRoute,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> DemultiplexResult {
        let runClock = ProvenanceRunClock()
        let inputFASTQ = resolveInputFASTQ(config.inputURL)

        let fm = FileManager.default

        // Asymmetric kits with sample assignments: use Swift-native exact barcode demux
        // instead of cutadapt. This handles internal barcode search, 4 orientation patterns,
        // minimum insert distance, and exact matching required for PacBio barcodes on ONT.
        if config.symmetryMode == .asymmetric && !config.sampleAssignments.isEmpty {
            return try await runExactBarcodeDemux(
                config: config,
                inputFASTQ: inputFASTQ,
                runClock: runClock,
                progress: progress
            )
        }

        // The split by the read-name index goes through the exact-bare pass and its bundle writer (ARCH pin 4).
        if config.engine == .exactBareBarcode || route.isHeaderIndex {
            return try await runExactBareBarcodeDemux(
                config: config,
                inputFASTQ: inputFASTQ,
                runClock: runClock,
                byReadNames: route.isHeaderIndex,
                progress: progress
            )
        }

        // Create working directories
        let workDir = try ProjectTempDirectory.create(
            prefix: "lungfish-demux-",
            contextURL: config.outputDirectory,
            policy: .requireProjectContext
        )
        defer { try? fm.removeItem(at: workDir) }

        try fm.createDirectory(at: config.outputDirectory, withIntermediateDirectories: true)

        // Fetch cutadapt version for provenance recording
        let cutadaptVersion: String?
        if let cutadaptVersionOverride {
            cutadaptVersion = cutadaptVersionOverride
        } else {
            cutadaptVersion = await runner.getToolVersion(.cutadapt)
        }

        // Step 1: Generate adapter FASTA (5% progress)
        progress(0.0, "Generating adapter sequences...")
        // A file that holds mates is read again beside cutadapt's outputs to
        // place both mates of each fragment, so its outputs stay plain (A9, D6).
        let readLayout = try demultiplexReadLayout(config: config, inputFASTQ: inputFASTQ)
        let placesMates = readLayout.isPaired
        var adapterConfig = try await createAdapterConfiguration(
            for: config,
            workDirectory: workDir, readsInPairs: placesMates
        )
        if let choice = adapterConfig.secondaryForm { progress(0.02, choice.line) }

        try requireAdapterSequences(in: adapterConfig.adapterFASTA, kitName: config.barcodeKit.displayName)

        // Step 2: Build cutadapt command (5% progress)
        progress(0.05, "Configuring cutadapt...")

        let demuxOutputDir = workDir.appendingPathComponent("demux-output", isDirectory: true)
        try fm.createDirectory(at: demuxOutputDir, withIntermediateDirectories: true)

        let usesPlainTemporaryOutputs = try writesPlainCutadaptOutputs(config, adapterFASTA: adapterConfig.adapterFASTA)
        let temporaryFASTQExtension = usesPlainTemporaryOutputs || placesMates ? "fastq" : "fastq.gz"
        let outputPattern = demuxOutputDir
            .appendingPathComponent("{name}.\(temporaryFASTQExtension)").path
        let unassignedPath = demuxOutputDir
            .appendingPathComponent("unassigned.\(temporaryFASTQExtension)").path
        let jsonReportPath = workDir
            .appendingPathComponent("cutadapt-report.json").path

        // Final outputs can be virtual when root lineage is known. Intermediate multi-step
        // outputs must stay materialized so the next cutadapt stage consumes full FASTQ,
        // not a preview/read-ID pointer bundle.
        let isVirtualMode = config.rootBundleURL != nil && !config.captureTrimsForChaining
        let needsTrimCapture = isVirtualMode || config.captureTrimsForChaining
        let infoFilePath = needsTrimCapture
            ? workDir.appendingPathComponent("cutadapt-info.tsv").path
            : nil

        let isSymmetricLongRead = config.symmetryMode == .symmetric
            && config.barcodeKit.platform.readsCanBeReverseComplemented
            && config.searchReverseComplement

        var args = buildCutadaptArguments(
            config: config,
            adapterFASTA: adapterConfig.adapterFASTA,
            adapterFlag: adapterConfig.adapterFlag,
            outputPattern: outputPattern,
            unassignedPath: unassignedPath,
            jsonReportPath: jsonReportPath,
            infoFilePath: infoFilePath
        )

        // Symmetric long-read mode requires pass 2a 5' trimming before 3' validation.
        // Keep pass 1 as detection-only so the 5' barcode remains available for pass 2a.
        if isSymmetricLongRead,
           let actionIndex = args.firstIndex(of: "--action"),
           actionIndex + 1 < args.count {
            args[actionIndex + 1] = "none"
        }

        args.append(inputFASTQ.path)

        // Step 3: Run cutadapt (70% progress)
        progress(0.10, "Running cutadapt demultiplexing...")

        // The paired-key route searches read 1 and read 2 in step and joins each sample's mates (DETECT-INLINE-DUAL).
        let result = try await adapterConfig.secondaryForm?.pairedKey == nil
            ? runner.run(.cutadapt, arguments: args, workingDirectory: workDir, timeout: AnalysisTimeLimit.launchTimeout)
            : runPairedKeySearch(&args, &adapterConfig.secondaryForm, config: config, input: inputFASTQ, outputs: demuxOutputDir,
                                 infoFile: infoFilePath, workDirectory: workDir, progress: progress)
        guard result.isSuccess else {
            throw DemultiplexError.cutadaptFailed(
                exitCode: result.exitCode,
                stderr: result.stderr
            )
        }

        // A placed read stays only in the row whose lines fit it at the fewest errors (DEMUX-DUAL-OFFSET-SHIFT).
        let offsetShift = checksPlacedReadsByFewestErrors(config) ? try placeReadsByFewestErrors(
            of: inputFASTQ, in: demuxOutputDir, adapterFASTA: adapterConfig.adapterFASTA, config: config,
            keepsTrimPositions: infoFilePath != nil
        ) : nil

        // A run that places mates reads each orientation output on its own
        // and writes the sample's output in input order (review A S3).
        if !placesMates {
            try coalesceObservedOrientationOutputsIfNeeded(
                for: config,
                in: demuxOutputDir,
                temporaryFASTQExtension: temporaryFASTQExtension
            )
        }
        if usesPlainTemporaryOutputs && !placesMates {
            try gzipPlainDemuxOutputs(in: demuxOutputDir)
        }

        progress(0.75, "cutadapt complete, processing trim info...")

        // Step 4: Parse per-read trim positions from info file (if captured)
        // Key = barcode name, Value = array of (readID, trim5prime, trim3prime) tuples
        var trimPositionsByBarcode: [String: [DemuxTrimEntry]] = [:]
        if let infoFilePath, fm.fileExists(atPath: infoFilePath) {
            trimPositionsByBarcode = parseCutadaptInfoFile(URL(fileURLWithPath: infoFilePath))
            if let offsetShift { trimPositionsByBarcode = correctingTrims(trimPositionsByBarcode, by: offsetShift) }
        }

        // Step 4a: For inner steps of multi-step pipelines, chain trim positions from the
        // parent bundle. The parent's trim-positions.tsv records how much the outer step
        // trimmed each read relative to the root FASTQ. The inner step's trims are relative
        // to the parent's output. Cumulative = parent + inner.
        // Key: "readID\tmate" → (trim5p, trim3p)
        var parentTrimMap: [String: (trim5p: Int, trim3p: Int)] = [:]
        let lineageBundleURL = config.sourceBundleURL
        let needsLineagePropagation = (isVirtualMode || config.captureTrimsForChaining) && lineageBundleURL != nil
        if needsLineagePropagation, let lineageBundleURL {
            let parentTrimURL = lineageBundleURL.appendingPathComponent(FASTQBundle.trimPositionFilename)
            if let parentContent = try? String(contentsOf: parentTrimURL, encoding: .utf8) {
                for line in parentContent.split(separator: "\n") {
                    // Skip format headers and column headers
                    if line.hasPrefix("#") || line.hasPrefix("read_id") { continue }
                    let cols = line.split(separator: "\t")
                    if cols.count >= 4, let mate = Int(cols[1]),
                       let t5 = Int(cols[2]), let t3 = Int(cols[3]) {
                        // 4-column format: read_id, mate, trim_5p, trim_3p
                        parentTrimMap["\(cols[0])\t\(mate)"] = (t5, t3)
                    } else if cols.count >= 3, let t5 = Int(cols[1]), let t3 = Int(cols[2]) {
                        // Legacy 3-column format: read_id, trim_5p, trim_3p (mate=0)
                        parentTrimMap["\(cols[0])\t0"] = (t5, t3)
                    }
                }
                if !parentTrimMap.isEmpty {
                    logger.info("Loaded \(parentTrimMap.count) parent trim positions for chaining")
                }
            }
        }

        // Step 4b: If the input bundle has an orient map (parent was an orient step),
        // adjust trim positions so they are relative to the ROOT FASTQ orientation.
        // Cutadapt computed trims on oriented reads, but materialization reads from root.
        // For RC'd reads: swap trim_5p ↔ trim_3p to correct for the orientation flip.
        var parentOrientMap: [String: String] = [:]
        if needsLineagePropagation, let lineageBundleURL {
            let orientMapURL = lineageBundleURL.appendingPathComponent("orient-map.tsv")
            if let loaded = try? FASTQOrientMapFile.load(from: orientMapURL) {
                parentOrientMap = loaded
                logger.info("Loaded orient map with \(loaded.count) entries for trim adjustment")
            }
            // Note: If the orient map is not directly in config.inputURL, it means
            // the orient step is further up the lineage chain. In that case, the
            // intermediate bundle should have already propagated the orient map
            // to its per-barcode bundles. Multi-hop orient map resolution is not
            // yet implemented — the orient map must be in the immediate parent.
        }

        // Step 4c: For symmetric long-read kits, enforce both-end matching.
        // Pass 1 (above) used 5'-only specs with --revcomp, which assigns reads where
        // the barcode appears on ANY end. Pass 1 also normalizes all output reads to
        // forward orientation (cutadapt outputs RC'd reads in their matched orientation).
        // For symmetric mode, we filter each per-barcode file to keep only reads that
        // ALSO have the 3' adapter — i.e., both ends present.
        // Pass 2a trims/normalizes 5' with --revcomp first to avoid false positives
        // in pass 2b where RC(5') could mimic a 3' adapter hit.
        // Pass 2b then checks 3' with no --revcomp.
        if isSymmetricLongRead {
            progress(0.78, "Enforcing both-end barcode matching...")
            let ctx = config.demuxAdapterContext
            let pass2Dir = workDir.appendingPathComponent("symmetric-pass2", isDirectory: true)
            try fm.createDirectory(at: pass2Dir, withIntermediateDirectories: true)
            // Reads pass 1 assigned by one end but pass 2 rejects are not the
            // barcode's reads, but they are still the caller's reads. They are
            // collected here and appended to unassigned once every barcode has
            // been checked, so no read silently disappears from the run.
            var oneEndRejects: [URL] = []

            let barcodeOutputFiles = try fm.contentsOfDirectory(
                at: demuxOutputDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
            ).filter { $0.pathExtension == "gz" || $0.pathExtension == "fastq" }

            for outputFile in barcodeOutputFiles {
                let baseName = outputFile.deletingPathExtension().deletingPathExtension().lastPathComponent
                guard baseName != "unassigned" else { continue }
                guard fileSize(outputFile) > 20 else { continue }

                // Find the barcode sequence for this output file
                let barcodeSeq: String?
                if let barcode = config.barcodeKit.barcodes.first(where: { $0.id == baseName }) {
                    barcodeSeq = barcode.i7Sequence
                } else if let assignment = config.sampleAssignments.first(where: {
                    sanitizedSampleIdentifier($0.sampleID) == baseName
                }) {
                    barcodeSeq = resolveSequence(
                        explicitSequence: assignment.forwardSequence,
                        barcodeID: assignment.forwardBarcodeID,
                        kit: config.barcodeKit
                    )
                } else {
                    barcodeSeq = nil
                }
                guard let seq = barcodeSeq else { continue }

                let barcodeDir = pass2Dir.appendingPathComponent(baseName, isDirectory: true)
                try fm.createDirectory(at: barcodeDir, withIntermediateDirectories: true)

                // Pass 2a: Trim the 5' adapter with --revcomp to normalize orientation.
                // This prevents RC(5') from being misinterpreted as a 3' hit in pass 2b.
                let fivePrimeFASTA = barcodeDir.appendingPathComponent("5prime.fasta")
                try ">\(baseName)\n\(ctx.fivePrimeSpec(barcodeSequence: seq))\n"
                    .write(to: fivePrimeFASTA, atomically: true, encoding: .utf8)

                let trimmedFile = barcodeDir.appendingPathComponent("trimmed.fastq.gz")
                let rejectedAtFivePrime = barcodeDir.appendingPathComponent("rejected-5prime.fastq.gz")
                var pass2aArgs: [String] = [
                    "-g", "file:\(fivePrimeFASTA.path)",
                    "-e", String(config.effectiveErrorRate),
                    "--overlap", String(config.effectiveMinimumOverlap),
                    "--revcomp",
                    "--action", "trim",
                    "--untrimmed-output", rejectedAtFivePrime.path,
                    "-o", trimmedFile.path,
                    "--cores", "1",
                    outputFile.path
                ]
                if config.useNoIndels { pass2aArgs.insert("--no-indels", at: 6) }

                let p2aResult = try await runner.run(
                    .cutadapt, arguments: pass2aArgs, workingDirectory: workDir, timeout: AnalysisTimeLimit.launchTimeout
                )
                guard p2aResult.isSuccess, fm.fileExists(atPath: trimmedFile.path) else { continue }

                // Pass 2b: Check for 3' adapter to keep only both-end reads.
                let threePrimeFASTA = barcodeDir.appendingPathComponent("3prime.fasta")
                try ">\(baseName)\n\(ctx.threePrimeSpec(barcodeSequence: seq))\n"
                    .write(to: threePrimeFASTA, atomically: true, encoding: .utf8)

                let bothEndFile = barcodeDir.appendingPathComponent("both-end.fastq.gz")
                let rejectedAtThreePrimeTrimmed = barcodeDir.appendingPathComponent("rejected-3prime-trimmed.fastq.gz")
                var pass2bArgs: [String] = [
                    "-a", "file:\(threePrimeFASTA.path)",
                    "-e", String(config.effectiveErrorRate),
                    "--overlap", String(config.effectiveMinimumOverlap),
                    "--action", "none", "--untrimmed-output", rejectedAtThreePrimeTrimmed.path,
                    "-o", bothEndFile.path, "--cores", "1", trimmedFile.path
                ]
                if config.useNoIndels { pass2bArgs.insert("--no-indels", at: 6) }

                let p2bResult = try await runner.run(
                    .cutadapt, arguments: pass2bArgs, workingDirectory: workDir, timeout: AnalysisTimeLimit.launchTimeout
                )
                guard p2bResult.isSuccess else { continue }

                // Collect the one-end reads for unassigned before the per-barcode
                // file is replaced. Pass 2a rejects are untouched pass-1 reads.
                // Pass 2b saw 5'-trimmed reads, so its rejects are recovered by
                // read ID from the pass-1 output to keep them whole.
                if fileSize(rejectedAtFivePrime) > 20 {
                    oneEndRejects.append(rejectedAtFivePrime)
                }
                if fileSize(rejectedAtThreePrimeTrimmed) > 20 {
                    let recovered = barcodeDir.appendingPathComponent("rejected-3prime.fastq.gz")
                    if try await recoverReadsByID(
                        from: outputFile,
                        matching: rejectedAtThreePrimeTrimmed,
                        to: recovered,
                        workingDirectory: barcodeDir
                    ) {
                        oneEndRejects.append(recovered)
                    }
                }

                // Replace the original per-barcode output with only both-end reads.
                // Pass 2a trimmed their 5' construct whatever the setting, so a run
                // that keeps barcodes takes them whole from pass 1 (L5 item 2).
                var bothEndReads = bothEndFile
                if !config.trimBarcodes, fileSize(bothEndFile) > 20 {
                    let whole = barcodeDir.appendingPathComponent("both-end-whole.fastq.gz")
                    if try await recoverReadsByID(
                        from: outputFile,
                        matching: bothEndFile,
                        to: whole,
                        workingDirectory: barcodeDir,
                        idListFilename: "both-end-ids.txt"
                    ) {
                        bothEndReads = whole
                    }
                }
                try fm.removeItem(at: outputFile)
                if fm.fileExists(atPath: bothEndReads.path), fileSize(bothEndReads) > 20 {
                    try fm.moveItem(at: bothEndReads, to: outputFile)
                }
            }

            if !oneEndRejects.isEmpty {
                progress(0.79, "Routing one-end barcode reads to unassigned...")
                // Plain outputs were gzipped after pass 1, so the rejects join that file (DEMUX-SHARED-NAME-UNASSIGNED-TWO-FILES).
                try await appendReads(
                    oneEndRejects,
                    toUnassignedAt: URL(fileURLWithPath: unassignedPath + (usesPlainTemporaryOutputs && !placesMates ? ".gz" : "")),
                    workingDirectory: pass2Dir
                )
            }
        }

        // Both mates of each fragment follow the fragment's call (A9, D6).
        var mateCalls: DemultiplexMateCalls?
        var floorNull: (url: URL, reads: Int)?
        if placesMates {
            progress(0.79, "Placing both mates of each fragment by the fragment's barcode...")
            // The floor's null leaves out each fragment with a mate the check set aside (DEMUX-FLOOR-NULL-PAIRED-SET-ASIDE).
            let null: (cutadaptUnassigned: URL, output: URL)? = offsetShift?.cutadaptUnassigned
                .map { ($0, workDir.appendingPathComponent("floor-null.fastq")) }
            let calls = try placeMates(of: inputFASTQ, in: demuxOutputDir, config: config, null: null)
            mateCalls = calls.summary
            floorNull = null.map { ($0.output, calls.nullReads) }
            if !isVirtualMode {
                try gzipPlainDemuxOutputs(in: demuxOutputDir)
            }
        }

        progress(0.80, "Creating bundles...")

        // Step 5: Create virtual per-barcode .lungfishfastq bundles (15% progress)
        // Each bundle contains a read ID list and a small preview (first 1000 reads),
        // NOT a full copy of the barcode's FASTQ. The full cutadapt output stays in
        // workDir and is cleaned up by the defer block.
        let demuxOutputContents = try fm.contentsOfDirectory(
            at: demuxOutputDir,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ).filter { $0.pathExtension == "gz" || $0.pathExtension == "fastq" }

        var barcodeResults: [BarcodeResult] = []
        var bundleURLs: [URL] = []
        var unassignedBundleURL: URL?, unassignedReadsURL: URL?
        var assignedReadCount = 0
        var unassignedReadCount = 0
        var unassignedBaseCount: Int64 = 0
        let progressPerFile = 0.15 / max(1.0, Double(demuxOutputContents.count))

        // Collect non-empty output files for parallel processing
        struct DemuxOutputFile: Sendable {
            let url: URL
            let baseName: String
            let isUnassigned: Bool
            let fileBytes: Int64
        }
        let filesToProcess: [DemuxOutputFile] = demuxOutputContents.compactMap { outputFile in
            let baseName = outputFile.deletingPathExtension().deletingPathExtension().lastPathComponent
            let fileBytes = fileSize(outputFile)
            guard fileBytes > 20 else { return nil }
            return DemuxOutputFile(
                url: outputFile,
                baseName: baseName,
                isUnassigned: baseName == "unassigned",
                fileBytes: fileBytes
            )
        }

        // Process files with bounded concurrency (8 at a time)
        struct VirtualBundleResult: Sendable {
            let baseName: String
            let isUnassigned: Bool
            let bundleURL: URL
            /// Every read of the bundle, cutadapt's output where a virtual bundle keeps a preview (DEMUXNULL-SWIFT B1).
            let readsURL: URL
            let bundleName: String
            let statistics: FASTQDatasetStatistics
        }
        enum BundleOutcome: Sendable {
            case finished(VirtualBundleResult)
            /// The bundle's preview and statistics come from its group's pass over the root.
            case rebuildFromRoot(baseName: String, isUnassigned: Bool, bundleURL: URL, readsURL: URL, bundleName: String, VirtualBarcodeRebuild)
        }

        // Virtual mode: extract read IDs + preview (default for single-step and final multi-step)
        // Full mode: move entire cutadapt output into bundle (intermediate multi-step)
        // Every root file a virtual bundle's preview and statistics are rebuilt
        // from, resolved once, in manifest order (R3, final review B1).
        let rootFASTQURLs = isVirtualMode ? virtualRootSequenceURLs(config: config) : nil
        let rootDigestTask = startRootDigest(config: config)  // read beside the passes over the root (L8)
        defer { rootDigestTask.cancel() }

        let bundleResults: [VirtualBundleResult] = try await withThrowingTaskGroup(
            of: BundleOutcome?.self,
            returning: [VirtualBundleResult].self
        ) { group in
            var results: [VirtualBundleResult] = []
            var inFlight = 0
            let maxConcurrentBundles = (isVirtualMode || config.captureTrimsForChaining) ? 8 : 2
            // A bundle rebuilt from the root joins a group as soon as its task ends, so its
            // read list and tables are released. A full group of eight is rebuilt in one pass
            // over the root before another task starts (R3, 1z re-review SF1 and SF2).
            var rebuildGroup = VirtualRootRebuildGroup<VirtualBundleResult>(pipeline: self, rootFASTQs: rootFASTQURLs ?? [], capacity: maxConcurrentBundles)
            func collect(_ outcome: BundleOutcome?) async throws {
                switch outcome {
                case .finished(let result): results.append(result)
                case .rebuildFromRoot(let baseName, let isUnassigned, let bundleURL, let readsURL, let bundleName, let rebuild):
                    results += try await rebuildGroup.add(rebuild) {
                        VirtualBundleResult(baseName: baseName, isUnassigned: isUnassigned, bundleURL: bundleURL, readsURL: readsURL, bundleName: bundleName, statistics: $0)
                    }
                case nil: break
                }
            }

            for file in filesToProcess {
                // Keep full-output post-processing gentle on memory and disk I/O.
                if inFlight >= maxConcurrentBundles {
                    if let result = try await group.next() {
                        try await collect(result)
                        inFlight -= 1
                    }
                }

                let bundleName = "\(file.baseName).\(FASTQBundle.directoryExtension)"
                let bundleURL = config.outputDirectory
                    .appendingPathComponent(bundleName, isDirectory: true)
                try fm.createDirectory(at: bundleURL, withIntermediateDirectories: true)

                let capturedRunner = self.runner
                let capturedIsVirtual = isVirtualMode
                let capturedNeedsVirtualSidecars = isVirtualMode || config.captureTrimsForChaining
                let capturedTrimPositions = trimPositionsByBarcode[file.baseName]
                let capturedParentTrimMap = parentTrimMap
                let capturedParentOrientMap = parentOrientMap
                let capturedLineageBundleURL = lineageBundleURL
                let capturedInputFASTQ = inputFASTQ
                let capturedTrimBarcodes = config.trimBarcodes
                let capturedPlacesMates = placesMates
                group.addTask { [self] in
                    try Task.checkCancellation()

                    if !capturedNeedsVirtualSidecars {
                        let destURL = bundleURL.appendingPathComponent(file.url.lastPathComponent)
                        try FileManager.default.moveItem(at: file.url, to: destURL)

                        let statistics = try await self.computeMaterializedFASTQStatistics(
                            from: destURL,
                            runner: capturedRunner
                        )
                        return .finished(VirtualBundleResult(
                            baseName: file.baseName,
                            isUnassigned: file.isUnassigned,
                            bundleURL: bundleURL, readsURL: destURL,
                            bundleName: bundleName,
                            statistics: statistics
                        ))
                    }

                    let readIDsURL = bundleURL.appendingPathComponent("read-ids.txt")
                    let readIDResult = try await capturedRunner.run(
                        .seqkit,
                        arguments: ["seq", "--name", "--only-id", file.url.path, "-o", readIDsURL.path],
                        timeout: AnalysisTimeLimit.launchTimeout
                    )
                    guard readIDResult.isSuccess else {
                        logger.error("seqkit seq failed for \(file.baseName): \(readIDResult.stderr)")
                        return nil
                    }

                    let readIDContent = try String(contentsOf: readIDsURL, encoding: .utf8)
                    let orderedReadIDs = readIDContent.split(separator: "\n").map(String.init)
                    // A /1 or /2 mate is listed by its whole ID, while trims,
                    // orientations and the root rebuild key a read by its
                    // fragment (A9, D6).
                    let fragmentIDs = orderedReadIDs.map(Self.fragmentID(ofListedID:))

                    let cutadaptOrientMap = try await self.readCutadaptOrientations(from: file.url)
                    let finalOrientMap = self.composeFinalOrientMap(
                        parentOrientMap: capturedParentOrientMap,
                        cutadaptOrientMap: cutadaptOrientMap,
                        readIDs: orderedReadIDs
                    )

                    var allTrimEntries = self.rebaseTrimEntriesToRoot(
                        self.normalizeTrimEntriesToInputOrientation(
                            capturedTrimPositions ?? [],
                            cutadaptOrientMap: cutadaptOrientMap
                        ),
                        parentTrimMap: capturedParentTrimMap,
                        parentOrientMap: capturedParentOrientMap
                    )
                    if capturedPlacesMates {
                        // A mate placed with its fragment in another bundle leaves its barcode trim here.
                        let listedFragments = Set(fragmentIDs)
                        allTrimEntries = allTrimEntries.filter { listedFragments.contains($0.readID) }
                    }
                    var innerTrimKeys = Set(allTrimEntries.map { "\($0.readID)\t\($0.mate)" })

                    // A mate placed by its fragment's call has no barcode trim
                    // and needs none, so only a run that does not place mates
                    // looks for trims cutadapt's info file missed.
                    if capturedTrimBarcodes, !capturedPlacesMates, orderedReadIDs.count > allTrimEntries.count {
                        let derivedTrimEntries = try await self.deriveTrimEntriesByDiff(
                            originalFASTQ: capturedInputFASTQ,
                            trimmedFASTQ: file.url,
                            cutadaptOrientMap: cutadaptOrientMap
                        )
                        let rebasedTrimEntries = self.rebaseTrimEntriesToRoot(
                            derivedTrimEntries,
                            parentTrimMap: capturedParentTrimMap,
                            parentOrientMap: capturedParentOrientMap
                        )
                        for entry in rebasedTrimEntries {
                            let key = "\(entry.readID)\t\(entry.mate)"
                            if innerTrimKeys.insert(key).inserted {
                                allTrimEntries.append(entry)
                            }
                        }
                    }

                    // Add parent-only trims for reads in this barcode's output
                    // that weren't trimmed by the inner step's cutadapt
                    if !capturedParentTrimMap.isEmpty {
                        for readID in fragmentIDs {
                            // Try mate=0 (single-end) first, then mate 1 and 2 for PE
                            for mate in [0, 1, 2] {
                                let key = "\(readID)\t\(mate)"
                                if innerTrimKeys.insert(key).inserted,
                                   let parentTrim = capturedParentTrimMap[key] {
                                    allTrimEntries.append(DemuxTrimEntry(
                                        readID: readID,
                                        mate: mate,
                                        trim5p: parentTrim.trim5p,
                                        trim3p: parentTrim.trim3p,
                                        rootReadLength: nil
                                    ))
                                }
                            }
                        }
                    }
                    // cutadapt's info file lists every barcode match whatever
                    // --action was, so a run that keeps barcodes trims its reads
                    // only as its input was trimmed. The matches still annotate
                    // the barcodes (L5 item 2).
                    let bundleTrimEntries = capturedTrimBarcodes
                        ? allTrimEntries
                        : self.parentTrimEntries(for: fragmentIDs, parentTrimMap: capturedParentTrimMap)

                    if capturedIsVirtual {
                        // Virtual mode: create a small preview alongside the read ID list,
                        // from cutadapt's output here when there are no root files, else
                        // in its group's pass over the root files.
                        if rootFASTQURLs == nil {
                            let previewURL = bundleURL.appendingPathComponent("preview.fastq")
                            let previewResult = try await capturedRunner.run(
                                .seqkit,
                                arguments: ["head", "-n", "1000", file.url.path, "-o", previewURL.path],
                                timeout: 120
                            )
                            guard previewResult.isSuccess else {
                                logger.error("seqkit head failed for \(file.baseName): \(previewResult.stderr)")
                                return nil
                            }
                        }

                        try self.writeTrimPositions(bundleTrimEntries, to: bundleURL)
                        try self.writeOrientMap(finalOrientMap: finalOrientMap, orderedReadIDs: orderedReadIDs, to: bundleURL)

                        // Generate read-level annotations for barcode matches
                        var annotations: [ReadAnnotationFile.Annotation] = []
                        for entry in allTrimEntries {
                            if entry.trim5p > 0 {
                                annotations.append(ReadAnnotationFile.Annotation(
                                    readID: entry.readID,
                                    mate: entry.mate,
                                    annotationType: "barcode_5p",
                                    start: 0,
                                    end: entry.trim5p,
                                    label: file.baseName
                                ))
                            }
                            if entry.trim3p > 0, let rootReadLength = entry.rootReadLength {
                                let start = max(0, rootReadLength - entry.trim3p)
                                annotations.append(ReadAnnotationFile.Annotation(
                                    readID: entry.readID,
                                    mate: entry.mate,
                                    annotationType: "barcode_3p",
                                    start: start,
                                    end: rootReadLength,
                                    label: file.baseName
                                ))
                            }
                        }

                        // Propagate parent annotations and write combined file
                        if !annotations.isEmpty || finalOrientMap.isEmpty == false {
                            let parentAnnotURL: URL? = {
                                guard let capturedLineageBundleURL else { return nil }
                                let url = capturedLineageBundleURL.appendingPathComponent(ReadAnnotationFile.filename)
                                return FileManager.default.fileExists(atPath: url.path) ? url : nil
                            }()
                            let readIDsForBarcode: Set<String> = Set(orderedReadIDs).union(fragmentIDs)
                            let merged = try ReadAnnotationFile.mergeAndFilter(
                                parentURL: parentAnnotURL,
                                newAnnotations: annotations,
                                readIDs: readIDsForBarcode
                            )
                            if !merged.isEmpty {
                                let annotURL = bundleURL.appendingPathComponent(ReadAnnotationFile.filename)
                                try ReadAnnotationFile.write(merged, to: annotURL)
                            }
                        }
                    } else {
                        // Full mode: move cutadapt output file into bundle for downstream steps
                        let destFilename = file.url.lastPathComponent
                        let destURL = bundleURL.appendingPathComponent(destFilename)
                        try FileManager.default.moveItem(at: file.url, to: destURL)

                        try self.writeTrimPositions(bundleTrimEntries, to: bundleURL)
                        try self.writeOrientMap(finalOrientMap: finalOrientMap, orderedReadIDs: orderedReadIDs, to: bundleURL)
                    }

                    // Virtual bundles scan the canonical root-based reconstruction, otherwise
                    // cached lengths can disagree with the preview/materialized sequence when trim
                    // positions have been rebased to the root FASTQ. Each is rebuilt with its
                    // group in one pass over the root files (R3).
                    if capturedIsVirtual, rootFASTQURLs != nil {
                        return .rebuildFromRoot(
                            baseName: file.baseName,
                            isUnassigned: file.isUnassigned,
                            bundleURL: bundleURL, readsURL: file.url,
                            bundleName: bundleName,
                            VirtualBarcodeRebuild(
                                orderedReadIDs: orderedReadIDs,
                                previewReadIDs: Array(orderedReadIDs.prefix(1000)),
                                trimEntries: bundleTrimEntries,
                                orientMap: finalOrientMap,
                                previewURL: bundleURL.appendingPathComponent("preview.fastq"),
                                statisticsURL: workDir.appendingPathComponent("stats-\(file.baseName)-\(UUID().uuidString).fastq")
                            )
                        )
                    }
                    // Count every statistic with the native reader, for a moved file too, whose seqkit stats -T row
                    // stored median, N50, scores and GC as 0 (lane DEMUX-STATS).
                    let statsSource = capturedIsVirtual ? file.url : bundleURL.appendingPathComponent(file.url.lastPathComponent)
                    let statistics = try await FASTQReader(validateSequence: false)
                        .computeStatistics(from: statsSource, sampleLimit: 0).statistics

                    return .finished(VirtualBundleResult(
                        baseName: file.baseName,
                        isUnassigned: file.isUnassigned,
                        bundleURL: bundleURL, readsURL: statsSource,
                        bundleName: bundleName,
                        statistics: statistics
                    ))
                }
                inFlight += 1
            }

            // Collect remaining results, then rebuild the last group, however many it holds
            for try await result in group {
                try await collect(result)
            }
            results += try await rebuildGroup.flush()
            return results
        }

        // Process results and write derived manifests
        let placeholderScores = sourceCarriesPlaceholderScores(config)  // once a run (FLUIDIGM-DEMUX-PER-CHILD-READ)
        let rootDigest = await rootDigestTask.value
        for (i, result) in bundleResults.enumerated() {
            let stats = result.statistics
            if result.isUnassigned {
                unassignedReadCount = stats.readCount
                unassignedBaseCount = stats.baseCount
                unassignedReadsURL = result.readsURL
                guard config.unassignedDisposition == .keep else { continue }  // removed once the floor has read it
                unassignedBundleURL = result.bundleURL
            } else {
                assignedReadCount += stats.readCount
                let sequenceInfo = barcodeSequenceInfo(
                    for: result.baseName,
                    kit: config.barcodeKit,
                    sampleAssignments: config.sampleAssignments
                )
                barcodeResults.append(BarcodeResult(
                    barcodeID: result.baseName,
                    sampleName: sequenceInfo.sampleName,
                    forwardSequence: sequenceInfo.forward,
                    // The secondary sequence as the run searched it (DEMUX-MANIFEST-FORM-NOT-RECORDED).
                    reverseSequence: adapterConfig.secondaryForm?.form == .reverseComplemented
                        ? sequenceInfo.reverse.map { PlatformAdapters.reverseComplement($0.uppercased()) }
                        : sequenceInfo.reverse,
                    readCount: stats.readCount,
                    baseCount: stats.baseCount,
                    bundleRelativePath: result.bundleName
                ))
                bundleURLs.append(result.bundleURL)
            }

            // Write derived manifest if root bundle info is available
            if let rootBundleURL = config.rootBundleURL,
               let rootFASTQFilename = config.rootFASTQFilename {
                let anchorURL = manifestAnchorURL(for: result.bundleURL, config: config)
                let rootRelativePath = FASTQBundle.projectRelativePath(for: rootBundleURL, from: anchorURL)
                    ?? relativePath(from: anchorURL, to: rootBundleURL)
                let parentBundleURL = config.sourceBundleURL
                let parentRelativePath = parentBundleURL.flatMap {
                    FASTQBundle.projectRelativePath(for: $0, from: anchorURL)
                        ?? relativePath(from: anchorURL, to: $0)
                } ?? rootRelativePath
                let demuxOp = FASTQDerivativeOperation(
                    kind: .demultiplex,
                    toolUsed: "cutadapt",
                    toolVersion: cutadaptVersion
                )
                let derivedManifest = FASTQDerivedBundleManifest(
                    name: result.baseName,
                    parentBundleRelativePath: parentRelativePath,
                    rootBundleRelativePath: rootRelativePath,
                    rootFASTQFilename: rootFASTQFilename,
                    payload: .demuxedVirtual(
                        barcodeID: result.baseName,
                        readIDListFilename: "read-ids.txt",
                        previewFilename: "preview.fastq",
                        trimPositionsFilename: hasTrimPositionsFile(in: result.bundleURL) ? "trim-positions.tsv" : nil,
                        orientMapFilename: hasOrientMapFile(in: result.bundleURL) ? "orient-map.tsv" : nil
                    ),
                    lineage: [demuxOp],
                    operation: demuxOp,
                    cachedStatistics: placeholderScores ? stats.withoutQualities : stats,
                    pairingMode: config.inputPairingMode ?? inferredPairingMode(from: parentBundleURL ?? config.inputURL),
                    sequenceFormat: config.inputSequenceFormat,
                    qualityScoresArePlaceholders: placeholderScores ? true : nil,
                    rootDigest: rootDigest
                )
                try saveRequiredDerivedManifest(
                    derivedManifest,
                    in: result.bundleURL,
                    barcode: result.baseName
                )
            }

            progress(
                0.80 + Double(i + 1) * progressPerFile,
                "Created bundle for \(result.baseName)"
            )
        }

        // Sort barcode results by ID
        barcodeResults.sort { $0.barcodeID.localizedStandardCompare($1.barcodeID) == .orderedAscending }

        let elapsed = runClock.elapsed

        // Build BarcodeKit for manifest
        let usesExplicitAssignments = !config.sampleAssignments.isEmpty
        let kitForManifest = BarcodeKit(
            name: config.barcodeKit.displayName,
            vendor: config.barcodeKit.vendor,
            barcodeCount: usesExplicitAssignments ? config.sampleAssignments.count : config.barcodeKit.barcodes.count,
            isDualIndexed: config.symmetryMode == .singleEnd ? false : (usesExplicitAssignments ? true : config.barcodeKit.isDualIndexed),
            barcodeType: config.symmetryMode == .singleEnd ? .singleEnd : .asymmetric
        )

        let requireBothEnds: Bool
        switch config.symmetryMode {
        case .singleEnd:
            requireBothEnds = false
        case .symmetric:
            // Long-read symmetric kits always run the both-end pass (pass 2),
            // whatever the location setting says, so the manifest must say so.
            requireBothEnds = config.barcodeLocation == .bothEnds
                || (config.barcodeKit.platform.readsCanBeReverseComplemented && config.searchReverseComplement)
        case .asymmetric:
            requireBothEnds = config.barcodeKit.isDualIndexed || config.barcodeLocation == .bothEnds
        }

        let chanceFloor = try await requireBarcodesAboveChance(
            config: config, adapterFASTA: adapterConfig.adapterFASTA,
            counts: Dictionary(barcodeResults.map { ($0.barcodeID, $0.readCount) }, uniquingKeysWith: +),
            readsSearched: assignedReadCount + unassignedReadCount, unassigned: floorNull?.reads ?? unassignedReadCount, paired: placesMates,
            unassignedReadsURL: placesMates ? floorNull?.url ?? unassignedReadsURL : offsetShift?.cutadaptUnassigned ?? unassignedReadsURL,
            secondaryForm: adapterConfig.secondaryForm
        )
        if config.unassignedDisposition != .keep { bundleResults.filter(\.isUnassigned).forEach { try? fm.removeItem(at: $0.bundleURL) } }
        let manifest = DemultiplexManifest(
            barcodeKit: kitForManifest,
            parameters: DemultiplexParameters(
                tool: "cutadapt",
                toolVersion: cutadaptVersion,
                // The mismatches cutadapt allowed, at the rate it ran at (DEMUX-MANIFEST-MISMATCH-RATE, BIO-PROBES-A).
                maxMismatches: Int(config.effectiveErrorRate * Double(config.barcodeKit.barcodes[0].i7Sequence.count)),
                requireBothEnds: requireBothEnds,
                trimBarcodes: config.trimBarcodes,
                commandLine: "cutadapt \(args.joined(separator: " "))",
                wallClockSeconds: elapsed
            ),
            barcodes: barcodeResults,
            unassigned: UnassignedReadsSummary(
                readCount: unassignedReadCount,
                baseCount: unassignedBaseCount,
                disposition: config.unassignedDisposition,
                bundleRelativePath: unassignedBundleURL?.lastPathComponent
            ),
            outputDirectoryRelativePath: ".",
            inputReadCount: assignedReadCount + unassignedReadCount,
            mateCalls: mateCalls
        )

        // Save manifest to output directory
        try manifest.save(to: config.outputDirectory)

        // If input was a .lungfishfastq bundle, also save manifest to the bundle
        if FASTQBundle.isBundleURL(config.inputURL) {
            try? manifest.save(to: config.inputURL)
        }

        progress(1.0, "Demultiplexing complete: \(barcodeResults.count) barcodes, \(String(format: "%.0f%%", manifest.assignmentRate * 100)) assigned")

        logger.info("Demux complete: \(barcodeResults.count) barcodes, \(manifest.assignmentRate * 100)% assigned, \(String(format: "%.1f", elapsed))s")

        return DemultiplexResult(
            manifest: manifest,
            outputBundleURLs: bundleURLs,
            unassignedBundleURL: unassignedBundleURL,
            wallClockSeconds: elapsed,
            nativeCommand: result.arguments,
            chanceFloor: chanceFloor,
            engine: .cutadapt,
            secondaryForm: adapterConfig.secondaryForm,
            ambiguousReads: placesMates ? nil : offsetShift?.ambiguous,
            ambiguousReadsEnds: placesMates ? nil : offsetShift?.ends
        )
    }

    // MARK: - Exact Barcode Demux (Asymmetric)

    /// Runs the Swift-native exact barcode demux engine for asymmetric kits.
    ///
    /// Produces virtual bundles directly (read ID lists + previews) without
    /// writing intermediate FASTQ files. Used for PacBio asymmetric barcodes
    /// that require exact matching with internal barcode search.
    private func runExactBarcodeDemux(
        config: DemultiplexConfig,
        inputFASTQ: URL,
        runClock: ProvenanceRunClock,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> DemultiplexResult {
        try Self.requireNoUnmanifestedFileSet(config: config)
        let fm = FileManager.default
        try fm.createDirectory(at: config.outputDirectory, withIntermediateDirectories: true)
        // Build sample barcode pairs from assignments
        var sampleBarcodes: [ExactBarcodeDemuxConfig.SampleBarcodePair] = []
        for assignment in config.sampleAssignments {
            guard let fwdSeq = resolveSequence(
                explicitSequence: assignment.forwardSequence,
                barcodeID: assignment.forwardBarcodeID,
                kit: config.barcodeKit
            ), let revSeq = resolveSequence(
                explicitSequence: assignment.reverseSequence,
                barcodeID: assignment.reverseBarcodeID,
                kit: config.barcodeKit
            ) else { continue }

            let name = sanitizedSampleIdentifier(assignment.sampleID)
            sampleBarcodes.append(ExactBarcodeDemuxConfig.SampleBarcodePair(
                sampleName: name,
                forwardSequence: fwdSeq,
                reverseSequence: revSeq
            ))
        }

        guard !sampleBarcodes.isEmpty else {
            throw DemultiplexError.combinatorialRequiresSampleAssignments
        }

        // Resolve input FASTQ(s) — multi-file bundles have source-files.json
        let inputURLs: [URL]
        if let bundleURL = config.sourceBundleURL ?? (FASTQBundle.isBundleURL(config.inputURL) ? config.inputURL : nil),
           let allURLs = FASTQBundle.resolveAllFASTQURLs(for: bundleURL), allURLs.count > 1 {
            inputURLs = allURLs
        } else {
            inputURLs = [inputFASTQ]
        }

        // Run the exact barcode demux engine, the root's digest read beside it (L8)
        let rootDigestTask = startRootDigest(config: config)
        defer { rootDigestTask.cancel() }
        let demuxConfig = ExactBarcodeDemuxConfig(
            inputURLs: inputURLs,
            sampleBarcodes: sampleBarcodes,
            minimumInsert: config.minimumInsert
        )

        let demuxResult = try await ExactBarcodeDemux.run(
            config: demuxConfig,
            progress: progress
        )
        try requireSheetPlacesPairs(config, inputFASTQ, placed: demuxResult.sampleResults.reduce(0) { $0 + $1.readIDs.count })

        progress(0.80, "Creating virtual bundles...")

        // Create virtual bundles directly from demux results
        var barcodeResults: [BarcodeResult] = []
        var bundleURLs: [URL] = []
        var unassignedBundleURL: URL?
        var assignedReadCount = 0

        // Process each sample result
        let placeholderScores = sourceCarriesPlaceholderScores(config)  // once a run (FLUIDIGM-DEMUX-PER-CHILD-READ)
        let rootDigest = await rootDigestTask.value
        for (i, sampleResult) in demuxResult.sampleResults.enumerated() {
            let bundleName = "\(sampleResult.sampleName).\(FASTQBundle.directoryExtension)"
            let bundleURL = config.outputDirectory
                .appendingPathComponent(bundleName, isDirectory: true)
            try fm.createDirectory(at: bundleURL, withIntermediateDirectories: true)

            // Write read-ids.txt
            let readIDsURL = bundleURL.appendingPathComponent("read-ids.txt")
            let readIDContent = sampleResult.readIDs.joined(separator: "\n") + "\n"
            try readIDContent.write(to: readIDsURL, atomically: true, encoding: .utf8)

            // Write preview.fastq
            let previewURL = bundleURL.appendingPathComponent("preview.fastq")
            let previewContent = sampleResult.previewRecords.map(\.fastqString).joined()
            try previewContent.write(to: previewURL, atomically: true, encoding: .utf8)

            // Write derived manifest if root bundle info is available
            if let rootBundleURL = config.rootBundleURL,
               let rootFASTQFilename = config.rootFASTQFilename {
                let anchorURL = manifestAnchorURL(for: bundleURL, config: config)
                let rootRelativePath = FASTQBundle.projectRelativePath(for: rootBundleURL, from: anchorURL)
                    ?? relativePath(from: anchorURL, to: rootBundleURL)
                let parentBundleURL = config.sourceBundleURL
                let parentRelativePath = parentBundleURL.flatMap {
                    FASTQBundle.projectRelativePath(for: $0, from: anchorURL)
                        ?? relativePath(from: anchorURL, to: $0)
                } ?? rootRelativePath
                let demuxOp = FASTQDerivativeOperation(
                    kind: .demultiplex,
                    toolUsed: "exact-barcode-demux",
                    toolVersion: nil
                )
                let stats = sampleResult.statistics
                let derivedManifest = FASTQDerivedBundleManifest(
                    name: sampleResult.sampleName,
                    parentBundleRelativePath: parentRelativePath,
                    rootBundleRelativePath: rootRelativePath,
                    rootFASTQFilename: rootFASTQFilename,
                    payload: .demuxedVirtual(
                        barcodeID: sampleResult.sampleName,
                        readIDListFilename: "read-ids.txt",
                        previewFilename: "preview.fastq",
                        trimPositionsFilename: nil,
                        orientMapFilename: nil
                    ),
                    lineage: [demuxOp],
                    operation: demuxOp,
                    cachedStatistics: placeholderScores ? stats.withoutQualities : stats,
                    pairingMode: config.inputPairingMode ?? inferredPairingMode(from: config.sourceBundleURL ?? config.inputURL),
                    sequenceFormat: config.inputSequenceFormat,
                    qualityScoresArePlaceholders: placeholderScores ? true : nil,
                    rootDigest: rootDigest
                )
                try saveRequiredDerivedManifest(
                    derivedManifest,
                    in: bundleURL,
                    barcode: sampleResult.sampleName
                )
            }

            // Look up sample assignment for sequence info
            let sequenceInfo = barcodeSequenceInfo(
                for: sampleResult.sampleName,
                kit: config.barcodeKit,
                sampleAssignments: config.sampleAssignments
            )
            barcodeResults.append(BarcodeResult(
                barcodeID: sampleResult.sampleName,
                sampleName: sequenceInfo.sampleName,
                forwardSequence: sampleResult.forwardBarcodeSeq,
                reverseSequence: sampleResult.reverseBarcodeSeq,
                readCount: sampleResult.readCount,
                baseCount: sampleResult.baseCount,
                bundleRelativePath: bundleName
            ))
            bundleURLs.append(bundleURL)
            assignedReadCount += sampleResult.readCount

            progress(
                0.80 + 0.15 * Double(i + 1) / Double(demuxResult.sampleResults.count),
                "Created virtual bundle for \(sampleResult.sampleName)"
            )
        }

        // Handle unassigned reads
        if config.unassignedDisposition == .keep && demuxResult.unassignedReadCount > 0 {
            let unassignedBundleName = "unassigned.\(FASTQBundle.directoryExtension)"
            let bundleURL = config.outputDirectory
                .appendingPathComponent(unassignedBundleName, isDirectory: true)
            try fm.createDirectory(at: bundleURL, withIntermediateDirectories: true)

            let readIDsURL = bundleURL.appendingPathComponent("read-ids.txt")
            let readIDContent = demuxResult.unassignedReadIDs.joined(separator: "\n") + "\n"
            try readIDContent.write(to: readIDsURL, atomically: true, encoding: .utf8)

            let previewURL = bundleURL.appendingPathComponent("preview.fastq")
            let previewContent = demuxResult.unassignedPreview.map(\.fastqString).joined()
            try previewContent.write(to: previewURL, atomically: true, encoding: .utf8)

            if let rootBundleURL = config.rootBundleURL,
               let rootFASTQFilename = config.rootFASTQFilename {
                let anchorURL = manifestAnchorURL(for: bundleURL, config: config)
                let rootRelativePath = FASTQBundle.projectRelativePath(for: rootBundleURL, from: anchorURL)
                    ?? relativePath(from: anchorURL, to: rootBundleURL)
                let parentRelativePath = config.sourceBundleURL.flatMap {
                    FASTQBundle.projectRelativePath(for: $0, from: anchorURL)
                        ?? relativePath(from: anchorURL, to: $0)
                } ?? rootRelativePath
                let demuxOp = FASTQDerivativeOperation(
                    kind: .demultiplex,
                    toolUsed: "exact-barcode-demux",
                    toolVersion: nil
                )
                let stats = demuxResult.unassignedStatistics
                let derivedManifest = FASTQDerivedBundleManifest(
                    name: "unassigned",
                    parentBundleRelativePath: parentRelativePath,
                    rootBundleRelativePath: rootRelativePath,
                    rootFASTQFilename: rootFASTQFilename,
                    payload: .demuxedVirtual(
                        barcodeID: "unassigned",
                        readIDListFilename: "read-ids.txt",
                        previewFilename: "preview.fastq",
                        trimPositionsFilename: nil,
                        orientMapFilename: nil
                    ),
                    lineage: [demuxOp],
                    operation: demuxOp,
                    cachedStatistics: placeholderScores ? stats.withoutQualities : stats,
                    pairingMode: config.inputPairingMode ?? inferredPairingMode(from: config.sourceBundleURL ?? config.inputURL),
                    sequenceFormat: config.inputSequenceFormat,
                    qualityScoresArePlaceholders: placeholderScores ? true : nil,
                    rootDigest: rootDigest
                )
                try saveRequiredDerivedManifest(
                    derivedManifest,
                    in: bundleURL,
                    barcode: "unassigned"
                )
            }

            unassignedBundleURL = bundleURL
        }

        // Sort barcode results by ID
        barcodeResults.sort { $0.barcodeID.localizedStandardCompare($1.barcodeID) == .orderedAscending }

        let elapsed = runClock.elapsed

        // Build manifest
        let kitForManifest = BarcodeKit(
            name: config.barcodeKit.displayName,
            vendor: config.barcodeKit.vendor,
            barcodeCount: config.sampleAssignments.count,
            isDualIndexed: true,
            barcodeType: .asymmetric
        )

        let manifest = DemultiplexManifest(
            barcodeKit: kitForManifest,
            parameters: DemultiplexParameters(
                tool: "exact-barcode-demux",
                toolVersion: nil,
                maxMismatches: 0,
                requireBothEnds: true,
                trimBarcodes: false,
                commandLine: "exact-barcode-demux --min-insert \(config.minimumInsert)",
                wallClockSeconds: elapsed
            ),
            barcodes: barcodeResults,
            unassigned: UnassignedReadsSummary(
                readCount: demuxResult.unassignedReadCount,
                baseCount: demuxResult.unassignedBaseCount,
                disposition: config.unassignedDisposition,
                bundleRelativePath: unassignedBundleURL?.lastPathComponent
            ),
            outputDirectoryRelativePath: ".",
            inputReadCount: demuxResult.totalReads
        )

        try manifest.save(to: config.outputDirectory)

        if FASTQBundle.isBundleURL(config.inputURL) {
            try? manifest.save(to: config.inputURL)
        }

        progress(1.0, "Demultiplexing complete: \(barcodeResults.count) samples, \(String(format: "%.0f%%", manifest.assignmentRate * 100)) assigned")

        logger.info("Exact barcode demux complete: \(barcodeResults.count) samples, \(manifest.assignmentRate * 100)% assigned, \(String(format: "%.1f", elapsed))s")

        return DemultiplexResult(
            manifest: manifest,
            outputBundleURLs: bundleURLs,
            unassignedBundleURL: unassignedBundleURL,
            wallClockSeconds: elapsed,
            nativeCommand: nil
        )
    }

    // MARK: - Private Helpers

    /// Resolves the actual FASTQ file from a URL (handles .lungfishfastq bundles).
    func resolveInputFASTQ(_ url: URL) -> URL {
        if FASTQBundle.isBundleURL(url) {
            return FASTQBundle.resolvePrimaryFASTQURL(for: url) ?? url
        }
        return url
    }

    /// Whether the reads this run starts from carry placeholder scores no instrument measured, as the reads of a Fluidigm
    /// bundle do. Each child of such reads stores the statistics without qualities and the mark, since the `I`
    /// characters it holds were written and not measured (lane FLUIDIGM-CHILDREN F5, ruling BIO-FLUIDIGM-CHILDREN).
    func sourceCarriesPlaceholderScores(_ config: DemultiplexConfig) -> Bool {
        FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: config.sourceBundleURL ?? config.inputURL)
    }

    func inferredPairingMode(from url: URL) -> IngestionMetadata.PairingMode? {
        if FASTQBundle.isBundleURL(url) {
            if let manifest = FASTQBundle.loadDerivedManifest(in: url), let pairingMode = manifest.pairingMode {
                return pairingMode
            }
            if let fastqURL = FASTQBundle.resolvePrimaryFASTQURL(for: url) {
                return FASTQMetadataStore.load(for: fastqURL)?.ingestion?.pairingMode
            }
            return nil
        }
        return FASTQMetadataStore.load(for: url)?.ingestion?.pairingMode
    }

    struct AdapterConfiguration {
        let adapterFASTA: URL
        let adapterFlag: String
        var secondaryForm: SecondaryFormChoice? = nil
    }
}
extension DemultiplexingPipeline {
    /// `readsSecondaryForm` false writes a custom dual definition's lines as written and reads no read (DEMUX-DUAL-FORM).
    func createAdapterConfiguration(
        for config: DemultiplexConfig,
        workDirectory: URL,
        readsSecondaryForm: Bool = true, readsInPairs: Bool = false
    ) async throws -> AdapterConfiguration {
        let adapterFASTA = workDirectory.appendingPathComponent("adapters.fasta")

        if !config.sampleAssignments.isEmpty && config.symmetryMode == .singleEnd {
            let ctx = config.demuxAdapterContext
            let useRevcomp = config.searchReverseComplement
            var lines: [String] = []
            var entries: [(name: String, sequence: String)] = []
            for assignment in config.sampleAssignments {
                guard let sequence = resolveSequence(
                    explicitSequence: assignment.forwardSequence,
                    barcodeID: assignment.forwardBarcodeID,
                    kit: config.barcodeKit
                ) ?? resolveSequence(
                    explicitSequence: assignment.reverseSequence,
                    barcodeID: assignment.reverseBarcodeID,
                    kit: config.barcodeKit
                ) else { continue }
                let spec = useRevcomp
                    ? ctx.fivePrimeSpec(barcodeSequence: sequence)
                    : ctx.linkedSpec(barcodeSequence: sequence)
                let name = sanitizedSampleIdentifier(assignment.sampleID)
                lines.append(">\(name)")
                lines.append(spec)
                entries.append((name, contextualizedSequence(sequence, role: .i7, context: ctx)))
            }
            guard !lines.isEmpty else {
                throw DemultiplexError.combinatorialRequiresSampleAssignments
            }
            // A PacBio single-end kit searches the sheet's barcodes as its kit run does, each within its 5' window on either
            // strand (HIFI-PACBIO-SINGLE-END-ANYWHERE, ruling HIFI-R item 2).
            if let window = Self.pacBioSingleEndWindow(
                config.barcodeKit, searchReverseComplement: useRevcomp, typed: config.maxDistanceFrom5Prime, lines: entries.count
            ) {
                return try writePacBioSingleEndLines(entries, window: window, config: config, to: adapterFASTA)
            }
            // A kit read on one strand searches the sheet's barcodes as its kit run does, anchored at the run's location
            // and distances, and never as `X...rc(X)`, which places only reads that also carry the barcode's reverse
            // complement (DEMUX-ASSIGNMENTS-LINKED-LATENT, ruling BIO-a L3).
            if !useRevcomp && !config.barcodeKit.platform.readsCanBeReverseComplemented {
                try requireOneEndSearchLinesWithinCap(config: config, barcodes: entries.count, strands: entries.count)
                try writeSingleEndAdapterFASTA(
                    entries: entries, location: config.barcodeLocation, maxDistanceFrom5Prime: config.maxDistanceFrom5Prime,
                    maxDistanceFrom3Prime: config.maxDistanceFrom3Prime, to: adapterFASTA
                )
                try validateAdapterFASTA(at: adapterFASTA, kitName: config.barcodeKit.displayName)
                return AdapterConfiguration(adapterFASTA: adapterFASTA, adapterFlag: adapterFlag(for: config.barcodeLocation))
            }
            let content = lines.joined(separator: "\n") + "\n"
            try content.write(to: adapterFASTA, atomically: true, encoding: .utf8)
            try validateAdapterFASTA(at: adapterFASTA, kitName: config.barcodeKit.displayName)
            return AdapterConfiguration(adapterFASTA: adapterFASTA, adapterFlag: "-g")
        } else if !config.sampleAssignments.isEmpty
            && (config.barcodeKit.pairingMode == .combinatorialDual
                || config.barcodeKit.pairingMode == .fixedDual)
            && config.barcodeKit.platform.readsCanBeReverseComplemented {
            // A kit read on one strand takes the anchored linked writer below at the run's location
            // (DEMUX-SHEET-UNANCHORED, ruling BIO-a L3).
            // Asymmetric/combinatorial kits with sample assignments from scout:
            // Generate linked adapter pairs (5'...3') directly. For long-read platforms,
            // reads can arrive in either orientation, so we generate BOTH orientations
            // explicitly (fwd--rev AND rev--fwd) instead of using --revcomp (which is
            // incompatible with linked adapter syntax).
            let ctx = config.demuxAdapterContext
            var lines: [String] = []
            for assignment in config.sampleAssignments {
                guard let fwdSeq = resolveSequence(
                    explicitSequence: assignment.forwardSequence,
                    barcodeID: assignment.forwardBarcodeID,
                    kit: config.barcodeKit
                ), let revSeq = resolveSequence(
                    explicitSequence: assignment.reverseSequence,
                    barcodeID: assignment.reverseBarcodeID,
                    kit: config.barcodeKit
                ) else { continue }
                let name = sanitizedSampleIdentifier(assignment.sampleID)
                // Forward orientation: fwd barcode at 5', rev barcode (RC) at 3'
                let fwdSpec = ctx.fivePrimeSpec(barcodeSequence: fwdSeq)
                let revSpec = ctx.threePrimeSpec(barcodeSequence: revSeq)
                lines.append(">\(name)")
                lines.append("\(fwdSpec)...\(revSpec)")
                // Reverse orientation: rev barcode at 5', fwd barcode (RC) at 3'
                if fwdSeq != revSeq {
                    let revFwdSpec = ctx.fivePrimeSpec(barcodeSequence: revSeq)
                    let revRevSpec = ctx.threePrimeSpec(barcodeSequence: fwdSeq)
                    lines.append(">\(name)")
                    lines.append("\(revFwdSpec)...\(revRevSpec)")
                }
            }
            guard !lines.isEmpty else {
                throw DemultiplexError.combinatorialRequiresSampleAssignments
            }
            let content = lines.joined(separator: "\n") + "\n"
            try content.write(to: adapterFASTA, atomically: true, encoding: .utf8)
            try validateAdapterFASTA(at: adapterFASTA, kitName: config.barcodeKit.displayName)
            return AdapterConfiguration(adapterFASTA: adapterFASTA, adapterFlag: "-g")
        } else if !config.sampleAssignments.isEmpty
            && config.barcodeKit.pairingMode == .symmetric
            && config.barcodeKit.platform.readsCanBeReverseComplemented {
            // Symmetric long-read kits with sample assignments from scout:
            // Use 5'-only specs with --revcomp for pass 1 (barcode identity detection).
            // The actual demux enforces both-end matching via a second pass with 3' adapter.
            let ctx = config.demuxAdapterContext
            let useRevcomp = config.searchReverseComplement
            var lines: [String] = []
            for assignment in config.sampleAssignments {
                guard let sequence = resolveSequence(
                    explicitSequence: assignment.forwardSequence,
                    barcodeID: assignment.forwardBarcodeID,
                    kit: config.barcodeKit
                ) else { continue }
                let spec = useRevcomp
                    ? ctx.fivePrimeSpec(barcodeSequence: sequence)
                    : ctx.linkedSpec(barcodeSequence: sequence)
                let name = sanitizedSampleIdentifier(assignment.sampleID)
                lines.append(">\(name)")
                lines.append(spec)
            }
            guard !lines.isEmpty else {
                throw DemultiplexError.combinatorialRequiresSampleAssignments
            }
            let content = lines.joined(separator: "\n") + "\n"
            try content.write(to: adapterFASTA, atomically: true, encoding: .utf8)
            try validateAdapterFASTA(at: adapterFASTA, kitName: config.barcodeKit.displayName)
            return AdapterConfiguration(adapterFASTA: adapterFASTA, adapterFlag: "-g")
        } else if !config.sampleAssignments.isEmpty {
            let entries: [(name: String, first: String, second: String)] = config.sampleAssignments.compactMap { assignment in
                guard let forward = resolveSequence(
                    explicitSequence: assignment.forwardSequence,
                    barcodeID: assignment.forwardBarcodeID,
                    kit: config.barcodeKit
                ), let reverse = resolveSequence(
                    explicitSequence: assignment.reverseSequence,
                    barcodeID: assignment.reverseBarcodeID,
                    kit: config.barcodeKit
                ) else {
                    return nil
                }

                return (
                    name: sanitizedSampleIdentifier(assignment.sampleID),
                    first: contextualizedSequence(forward, role: .i7, context: config.demuxAdapterContext),
                    second: contextualizedSequence(reverse, role: .i5, context: config.demuxAdapterContext)
                )
            }

            guard !entries.isEmpty else {
                throw DemultiplexError.combinatorialRequiresSampleAssignments
            }

            // The sheet's pairs are bounded as the built-in dual route's are (DEMUX-ONEEND-INTMAX-CRASH).
            if config.barcodeLocation == .bothEnds {
                try requireSearchLinesWithinCap(config: config, pairs: entries.count, strands: Self.linkedStrandCount(of: entries))
            } else {
                try requireOneEndSearchLinesWithinCap(config: config, barcodes: entries.count, strands: Self.linkedStrandCount(of: entries))
            }
            try writeLinkedAdapterFASTA(
                entries: entries,
                location: config.barcodeLocation,
                maxDistanceFrom5Prime: config.maxDistanceFrom5Prime,
                maxDistanceFrom3Prime: config.maxDistanceFrom3Prime,
                to: adapterFASTA
            )
            try validateAdapterFASTA(at: adapterFASTA, kitName: config.barcodeKit.displayName)
            return AdapterConfiguration(adapterFASTA: adapterFASTA, adapterFlag: "-g")
        }

        switch config.barcodeKit.pairingMode {
        case .singleEnd, .symmetric:
            // For long-read platforms, use 5'-only adapter specs with --revcomp.
            // Pass 1 detects barcode identity; for symmetric mode, the demux pipeline
            // runs a second pass with 3' adapter to enforce both-end matching.
            if config.barcodeKit.platform.readsCanBeReverseComplemented {
                let ctx = config.demuxAdapterContext
                let useRevcomp = config.searchReverseComplement
                let barcodes = config.barcodeKit.barcodes
                if let window = Self.pacBioSingleEndWindow(
                    config.barcodeKit, searchReverseComplement: useRevcomp, typed: config.maxDistanceFrom5Prime, lines: barcodes.count
                ) {
                    let entries = barcodes.map { (name: $0.id, sequence: ctx.fivePrimeSpec(barcodeSequence: $0.i7Sequence)) }
                    return try writePacBioSingleEndLines(entries, window: window, config: config, to: adapterFASTA)
                }
                var lines: [String] = []
                for barcode in config.barcodeKit.barcodes {
                    let spec = useRevcomp
                        ? ctx.fivePrimeSpec(barcodeSequence: barcode.i7Sequence)
                        : ctx.linkedSpec(barcodeSequence: barcode.i7Sequence)
                    lines.append(">\(barcode.id)")
                    lines.append(spec)
                }
                let content = lines.joined(separator: "\n") + "\n"
                try content.write(to: adapterFASTA, atomically: true, encoding: .utf8)
                try validateAdapterFASTA(at: adapterFASTA, kitName: config.barcodeKit.displayName)
                return AdapterConfiguration(adapterFASTA: adapterFASTA, adapterFlag: "-g")
            }

            // For short-read platforms, use single-end adapter specs
            let entries: [(name: String, sequence: String)] = config.barcodeKit.barcodes.map { barcode in
                (
                    name: barcode.id,
                    sequence: contextualizedSequence(barcode.i7Sequence, role: .i7, context: config.demuxAdapterContext)
                )
            }
            // A line for each barcode and each distance of the end the writer reads (DEMUX-ONEEND-INTMAX-CRASH).
            try requireOneEndSearchLinesWithinCap(config: config, barcodes: entries.count, strands: entries.count)
            try writeSingleEndAdapterFASTA(
                entries: entries,
                location: config.barcodeLocation,
                maxDistanceFrom5Prime: config.maxDistanceFrom5Prime,
                maxDistanceFrom3Prime: config.maxDistanceFrom3Prime,
                to: adapterFASTA
            )
            try validateAdapterFASTA(at: adapterFASTA, kitName: config.barcodeKit.displayName)
            return AdapterConfiguration(
                adapterFASTA: adapterFASTA,
                adapterFlag: adapterFlag(for: config.barcodeLocation)
            )

        case .fixedDual:
            if usesObservedCustomBarcodePairs(config) {
                let entries: [(name: String, first: String, second: String)] = config.barcodeKit.barcodes.compactMap { barcode in
                    guard let second = barcode.i5Sequence else { return nil }
                    return (
                        name: barcode.id,
                        first: barcode.i7Sequence,
                        second: second
                    )
                }
                guard !entries.isEmpty else { throw DemultiplexError.noBarcodes }
                // Each pair of 5' and 3' distances is a line of its own on each of two strands, and the lines are bounded
                // before cutadapt starts (BIO-DUAL-ANCHOR item 5, Q3).
                try requireSearchLinesWithinCap(config: config, pairs: entries.count, strands: 2 * entries.count)
                // The first reads choose which way the secondary sequence is read (DEMUX-DUAL-FORM, BIO-DUAL-FORM item 2).
                let choice = readsSecondaryForm ? try await chooseSecondaryForm(of: entries, config: config, readsInPairs: readsInPairs) : nil
                if let choice, choice.pairedKey != nil { return try writePairedKeyAdapters(choice, to: adapterFASTA) }
                try writeObservedLinkedAdapterFASTA(
                    entries: choice?.oriented(entries) ?? entries,
                    maxDistanceFrom5Prime: config.maxDistanceFrom5Prime,
                    maxDistanceFrom3Prime: config.maxDistanceFrom3Prime,
                    to: adapterFASTA
                )
                try validateAdapterFASTA(at: adapterFASTA, kitName: config.barcodeKit.displayName)
                return AdapterConfiguration(adapterFASTA: adapterFASTA, adapterFlag: "-g", secondaryForm: choice)
            }

            let entries: [(name: String, first: String, second: String)] = config.barcodeKit.barcodes.compactMap { barcode in
                guard let i5 = barcode.i5Sequence else { return nil }
                return (
                    name: barcode.id,
                    first: contextualizedSequence(
                        barcode.i7Sequence,
                        role: .i7,
                        context: config.demuxAdapterContext
                    ),
                    second: contextualizedSequence(
                        i5,
                        role: .i5,
                        context: config.demuxAdapterContext
                    )
                )
            }
            guard !entries.isEmpty else { throw DemultiplexError.noBarcodes }
            // The built-in dual route is bounded as the custom route is, counted as its writer writes the lines. The
            // read-name and Exact Bare routes return before this in preflight and write no line (DEMUX-BUILTIN-DUAL-LINES).
            if config.barcodeLocation == .bothEnds {
                try requireSearchLinesWithinCap(config: config, pairs: entries.count, strands: Self.linkedStrandCount(of: entries))
            } else {
                try requireOneEndSearchLinesWithinCap(config: config, barcodes: entries.count, strands: Self.linkedStrandCount(of: entries))
            }
            try writeLinkedAdapterFASTA(
                entries: entries,
                location: config.barcodeLocation,
                maxDistanceFrom5Prime: config.maxDistanceFrom5Prime,
                maxDistanceFrom3Prime: config.maxDistanceFrom3Prime,
                to: adapterFASTA
            )
            try validateAdapterFASTA(at: adapterFASTA, kitName: config.barcodeKit.displayName)
            return AdapterConfiguration(adapterFASTA: adapterFASTA, adapterFlag: "-g")

        case .combinatorialDual:
            throw DemultiplexError.combinatorialRequiresSampleAssignments
        }
    }

    func usesObservedCustomBarcodePairs(_ config: DemultiplexConfig) -> Bool {
        config.sampleAssignments.isEmpty
            && config.barcodeKit.isDualIndexed
            && config.barcodeKit.pairingMode == .fixedDual
            && config.barcodeKit.kitType == .custom
            && config.barcodeKit.platform == .unknown
            && config.resolvedAdapterContext is BareAdapterContext
            && config.barcodeLocation == .bothEnds
    }

    /// Validates an adapter FASTA with the strict check the preflight makes
    /// (``requireAdapterSequences(in:kitName:)``).
    func validateAdapterFASTA(at url: URL, kitName: String) throws {
        try requireAdapterSequences(in: url, kitName: kitName)
    }

    private enum BarcodeRole {
        case i7
        case i5
    }

    /// Wraps a barcode sequence with platform-appropriate adapter context.
    ///
    /// For ONT native barcoding, this constructs the full
    /// Y-adapter + barcode + flank sequence. For Illumina, it adds
    /// P7/P5 flanking. For PacBio HiFi, returns bare barcode (CCS
    /// already removed SMRTbell adapters).
    private func contextualizedSequence(_ sequence: String, role: BarcodeRole, context: any PlatformAdapterContext) -> String {
        switch role {
        case .i7:
            return context.fivePrimeSpec(barcodeSequence: sequence)
        case .i5:
            return context.threePrimeSpec(barcodeSequence: sequence)
        }
    }

    private func adapterFlag(for location: BarcodeLocation) -> String {
        switch location {
        case .fivePrime:
            return "-g"
        case .threePrime:
            return "-a"
        case .bothEnds:
            return "-g"
        }
    }

    private func writeSingleEndAdapterFASTA(
        entries: [(name: String, sequence: String)],
        location: BarcodeLocation,
        maxDistanceFrom5Prime: Int,
        maxDistanceFrom3Prime: Int,
        to outputURL: URL
    ) throws {
        var lines: [String] = []
        let fivePrimeOffsets = Self.offsets(upTo: maxDistanceFrom5Prime)
        let threePrimeOffsets = Self.offsets(upTo: maxDistanceFrom3Prime)
        let perEntryPatternCount: Int
        switch location {
        case .fivePrime:
            perEntryPatternCount = fivePrimeOffsets.count
        case .threePrime:
            perEntryPatternCount = threePrimeOffsets.count
        case .bothEnds:
            // Single-end kits are matched as 5' barcodes by convention.
            perEntryPatternCount = fivePrimeOffsets.count
        }
        lines.reserveCapacity(max(1, entries.count * perEntryPatternCount * 2))

        for entry in entries {
            let sequence = entry.sequence.uppercased()
            switch location {
            case .fivePrime:
                for offset in fivePrimeOffsets {
                    lines.append(">\(entry.name)")
                    lines.append("^\(wildcardExact(offset))\(sequence)")
                }
            case .threePrime:
                for offset in threePrimeOffsets {
                    lines.append(">\(entry.name)")
                    lines.append("\(sequence)\(wildcardExact(offset))$")
                }
            case .bothEnds:
                for offset in fivePrimeOffsets {
                    lines.append(">\(entry.name)")
                    lines.append("^\(wildcardExact(offset))\(sequence)")
                }
            }
        }

        let content = lines.joined(separator: "\n") + "\n"
        try content.write(to: outputURL, atomically: true, encoding: .utf8)
    }

    /// Writes `^N{k}X` for each entry and k = 0 to `window` under `-g`, after the line cap counts them, for a PacBio
    /// single-end kit searched on both strands (``pacBioSingleEndWindow(_:searchReverseComplement:typed:lines:)``).
    /// `--revcomp` and `--times 2` stay, so a barcode is found within the window of either read end.
    private func writePacBioSingleEndLines(
        _ entries: [(name: String, sequence: String)], window: Int, config: DemultiplexConfig, to adapterFASTA: URL
    ) throws -> AdapterConfiguration {
        try requireOneEndSearchLinesWithinCap(
            config: config, barcodes: entries.count, strands: entries.count, fivePrimeDistance: window
        )
        try writeSingleEndAdapterFASTA(
            entries: entries, location: .fivePrime, maxDistanceFrom5Prime: window,
            maxDistanceFrom3Prime: config.maxDistanceFrom3Prime, to: adapterFASTA
        )
        try validateAdapterFASTA(at: adapterFASTA, kitName: config.barcodeKit.displayName)
        return AdapterConfiguration(adapterFASTA: adapterFASTA, adapterFlag: "-g")
    }

    /// The lines of a custom dual-index definition at Both Ends with no sample sheet: `^N{a}i7...i5N{b}$` for the strand
    /// as written and `^N{a}rc(i5)...rc(i7)N{b}$` for the other strand, for every `a` up to the 5' distance and `b` up to
    /// the 3' distance (BIO-DUAL-ANCHOR items 1 and 2). Cutadapt then needs both barcodes whole at the read ends, at those
    /// distances, and counts no N toward the error rate. A pair whose other strand reads as the pair itself writes one
    /// strand. `writeLinkedAdapterFASTA` writes the other strand by the same rule, without the strand suffixes, and wrote
    /// the swap `^i5...i7$`, which is no strand of the molecule, until BIO-BARE-REVERSE item 2.
    private func writeObservedLinkedAdapterFASTA(
        entries: [(name: String, first: String, second: String)],
        maxDistanceFrom5Prime: Int,
        maxDistanceFrom3Prime: Int,
        to outputURL: URL
    ) throws {
        let fivePrimeOffsets = 0...max(0, maxDistanceFrom5Prime)
        let threePrimeOffsets = 0...max(0, maxDistanceFrom3Prime)
        var lines: [String] = []
        lines.reserveCapacity(max(1, entries.count * fivePrimeOffsets.count * threePrimeOffsets.count * 4))

        for entry in entries {
            let first = entry.first.uppercased()
            let second = entry.second.uppercased()
            var strands = [(suffix: Self.observedForwardOrientationSuffix, front: first, back: second)]
            let reverseFirst = PlatformAdapters.reverseComplement(second)
            let reverseSecond = PlatformAdapters.reverseComplement(first)
            if reverseFirst != first || reverseSecond != second {
                strands.append((Self.observedReverseComplementOrientationSuffix, reverseFirst, reverseSecond))
            }
            for strand in strands {
                let name = observedOrientationAdapterName(entry.name, suffix: strand.suffix)
                for offset5 in fivePrimeOffsets {
                    for offset3 in threePrimeOffsets {
                        lines.append(">\(name)")
                        lines.append("^\(wildcardExact(offset5))\(strand.front)...\(strand.back)\(wildcardExact(offset3))$")
                    }
                }
            }
        }

        let content = lines.joined(separator: "\n") + "\n"
        try content.write(to: outputURL, atomically: true, encoding: .utf8)
    }

    private func observedOrientationAdapterName(_ sampleName: String, suffix: String) -> String {
        sampleName + suffix
    }

    private func coalesceObservedOrientationOutputsIfNeeded(
        for config: DemultiplexConfig,
        in demuxOutputDir: URL,
        temporaryFASTQExtension: String
    ) throws {
        guard usesObservedCustomBarcodePairs(config) else { return }

        let fm = FileManager.default
        for barcode in config.barcodeKit.barcodes {
            let sampleName = barcode.id
            let outputURL = demuxOutputDir.appendingPathComponent("\(sampleName).\(temporaryFASTQExtension)")
            let orientationURLs = [
                demuxOutputDir.appendingPathComponent(
                    "\(observedOrientationAdapterName(sampleName, suffix: Self.observedForwardOrientationSuffix)).\(temporaryFASTQExtension)"
                ),
                demuxOutputDir.appendingPathComponent(
                    "\(observedOrientationAdapterName(sampleName, suffix: Self.observedReverseComplementOrientationSuffix)).\(temporaryFASTQExtension)"
                ),
            ].filter { fm.fileExists(atPath: $0.path) }

            guard !orientationURLs.isEmpty else { continue }

            let minimumNonEmptyBytes: Int64 = temporaryFASTQExtension == "fastq.gz" ? 20 : 0
            let nonEmptyOrientationURLs = orientationURLs.filter { fileSize($0) > minimumNonEmptyBytes }
            if fm.fileExists(atPath: outputURL.path) {
                try fm.removeItem(at: outputURL)
            }

            if !nonEmptyOrientationURLs.isEmpty {
                for orientationURL in nonEmptyOrientationURLs {
                    try appendFileContents(from: orientationURL, to: outputURL)
                }
            }

            for orientationURL in orientationURLs {
                try? fm.removeItem(at: orientationURL)
            }
        }
    }

    func gzipPlainDemuxOutputs(in demuxOutputDir: URL) throws {
        let fm = FileManager.default
        let fastqURLs = try fm.contentsOfDirectory(
            at: demuxOutputDir,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ).filter { $0.pathExtension == "fastq" }

        // A cancel acts between files, and a cancel or a failure takes the plain temporaries and any part-written gzip
        // with it (DEMUX-PLAIN-OUTPUTS-DISK-AND-NO-CANCEL).
        var finished = false
        defer {
            for url in fastqURLs where !finished {
                try? fm.removeItem(at: url)
                try? fm.removeItem(atPath: url.path + ".gz.tmp")
            }
        }
        for fastqURL in fastqURLs {
            try Task.checkCancellation()
            guard fileSize(fastqURL) > 0 else {
                try? fm.removeItem(at: fastqURL)
                continue
            }

            let gzipURL = fastqURL.appendingPathExtension("gz")
            let tempGzipURL = fastqURL.deletingLastPathComponent()
                .appendingPathComponent("\(fastqURL.lastPathComponent).gz.tmp")
            if fm.fileExists(atPath: tempGzipURL.path) {
                try fm.removeItem(at: tempGzipURL)
            }
            let result: ToolProcessResult
            do {
                result = try ToolProcess.runBlocking(ToolProcessSpec(
                    executableURL: URL(fileURLWithPath: "/usr/bin/gzip"),
                    arguments: ["-c", fastqURL.path],
                    environment: ["PATH": "/usr/bin:/bin"],
                    stdout: .file(tempGzipURL),
                    label: "gzip -c"
                ))
            } catch {
                throw DemultiplexError.outputParsingFailed("Failed to launch gzip for \(fastqURL.lastPathComponent): \(error.localizedDescription)")
            }
            guard result.isSuccess else {
                let stderr = result.stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
                throw DemultiplexError.outputParsingFailed(
                    "gzip failed for \(fastqURL.lastPathComponent): \(stderr.isEmpty ? "exit \(result.status)" : stderr)"
                )
            }

            if fm.fileExists(atPath: gzipURL.path) {
                try fm.removeItem(at: gzipURL)
            }
            try fm.moveItem(at: tempGzipURL, to: gzipURL)
            try fm.removeItem(at: fastqURL)
        }
        finished = true
    }

    private func appendFileContents(from sourceURL: URL, to destinationURL: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceURL.path) else { return }
        try fm.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: destinationURL.path) {
            fm.createFile(atPath: destinationURL.path, contents: nil)
        }
        let input = try FileHandle(forReadingFrom: sourceURL)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: destinationURL)
        defer { try? output.close() }
        try output.seekToEnd()
        // A plain file's read hands back an autoreleased chunk, so each pass has a pool and its chunk dies with it.
        while try autoreleasepool(invoking: { () throws -> Bool in
            let data = input.readData(ofLength: 1_048_576)
            if data.isEmpty { return false }
            try output.write(contentsOf: data)
            return true
        }) {}
    }

    private func writeLinkedAdapterFASTA(
        entries: [(name: String, first: String, second: String)],
        location: BarcodeLocation,
        maxDistanceFrom5Prime: Int,
        maxDistanceFrom3Prime: Int,
        to outputURL: URL
    ) throws {
        var lines: [String] = []
        let fivePrimeOffsets = Self.offsets(upTo: maxDistanceFrom5Prime)
        let threePrimeOffsets = Self.offsets(upTo: maxDistanceFrom3Prime)
        let perOrientationPatternCount: Int
        switch location {
        case .fivePrime:
            perOrientationPatternCount = fivePrimeOffsets.count
        case .threePrime:
            perOrientationPatternCount = threePrimeOffsets.count
        case .bothEnds:
            perOrientationPatternCount = fivePrimeOffsets.count * threePrimeOffsets.count
        }
        lines.reserveCapacity(max(1, entries.count * perOrientationPatternCount * 4))

        for entry in entries {
            let first = entry.first.uppercased()
            let second = entry.second.uppercased()
            let forwardPatterns = linkedAdapterPatterns(
                first: first,
                second: second,
                location: location,
                fivePrimeOffsets: fivePrimeOffsets,
                threePrimeOffsets: threePrimeOffsets
            )
            for pattern in forwardPatterns {
                lines.append(">\(entry.name)")
                lines.append(pattern)
            }

            // The other strand of the molecule reads as the reverse complement of the pair as written, with the
            // location's anchors kept, and a pair whose other strand reads as the pair itself writes one strand
            // (BIO-BARE-REVERSE item 2). The swap `second...first` written until then is no strand of the molecule, so
            // reverse-strand reads were left unassigned and swapped reads were placed (Q3).
            if let reverse = Self.otherStrand(first: first, second: second) {
                let reversePatterns = linkedAdapterPatterns(
                    first: reverse.first,
                    second: reverse.second,
                    location: location,
                    fivePrimeOffsets: fivePrimeOffsets,
                    threePrimeOffsets: threePrimeOffsets
                )
                for pattern in reversePatterns {
                    lines.append(">\(entry.name)")
                    lines.append(pattern)
                }
            }
        }

        let content = lines.joined(separator: "\n") + "\n"
        try content.write(to: outputURL, atomically: true, encoding: .utf8)
    }

    private func linkedAdapterPatterns(
        first: String,
        second: String,
        location: BarcodeLocation,
        fivePrimeOffsets: [Int],
        threePrimeOffsets: [Int]
    ) -> [String] {
        var patterns: [String] = []
        switch location {
        case .fivePrime:
            patterns.reserveCapacity(fivePrimeOffsets.count)
            for offset in fivePrimeOffsets {
                patterns.append("^\(wildcardExact(offset))\(first)...\(second)")
            }
        case .threePrime:
            patterns.reserveCapacity(threePrimeOffsets.count)
            for offset in threePrimeOffsets {
                patterns.append("\(first)...\(second)\(wildcardExact(offset))$")
            }
        case .bothEnds:
            patterns.reserveCapacity(fivePrimeOffsets.count * threePrimeOffsets.count)
            for offset5 in fivePrimeOffsets {
                for offset3 in threePrimeOffsets {
                    patterns.append("^\(wildcardExact(offset5))\(first)...\(second)\(wildcardExact(offset3))$")
                }
            }
        }
        return patterns
    }

    private func wildcardExact(_ offset: Int) -> String {
        let distance = max(0, offset)
        guard distance > 0 else { return "" }
        return "N{\(distance)}"
    }

    func resolveSequence(
        explicitSequence: String?,
        barcodeID: String?,
        kit: BarcodeKitDefinition
    ) -> String? {
        if let explicitSequence, !explicitSequence.isEmpty {
            return explicitSequence.uppercased()
        }
        guard let barcodeID else { return nil }
        guard let barcode = kit.barcodes.first(where: { $0.id.caseInsensitiveCompare(barcodeID) == .orderedSame }) else {
            return nil
        }
        return barcode.i7Sequence.uppercased()
    }

    private func sanitizedSampleIdentifier(_ sampleID: String) -> String {
        ONTPacBioBarcodeSampleNameResolver.sanitizedSampleIdentifier(sampleID)
    }

    private func canonicalSampleID(_ value: String) -> String {
        sanitizedSampleIdentifier(value).lowercased()
    }

    func saveRequiredDerivedManifest(
        _ manifest: FASTQDerivedBundleManifest,
        in bundleURL: URL,
        barcode: String
    ) throws {
        do {
            try FASTQBundle.saveDerivedManifest(manifest, in: bundleURL)
        } catch {
            try? FileManager.default.removeItem(at: bundleURL)
            throw DemultiplexError.bundleCreationFailed(
                barcode: barcode,
                underlying: "Failed to save derived manifest: \(error.localizedDescription)"
            )
        }
    }

    private func sampleAssignmentLookup(
        _ assignments: [FASTQSampleBarcodeAssignment]
    ) -> [String: FASTQSampleBarcodeAssignment] {
        var lookup: [String: FASTQSampleBarcodeAssignment] = [:]
        for assignment in assignments {
            lookup[canonicalSampleID(assignment.sampleID)] = assignment
        }
        return lookup
    }

    private func sampleAssignment(
        for outputName: String,
        assignments: [FASTQSampleBarcodeAssignment]
    ) -> FASTQSampleBarcodeAssignment? {
        let lookup = sampleAssignmentLookup(assignments)
        return lookup[canonicalSampleID(outputName)]
    }

    private func assignmentSequence(_ explicit: String?, id: String?, kit: BarcodeKitDefinition) -> String? {
        resolveSequence(explicitSequence: explicit, barcodeID: id, kit: kit)
    }

    func barcodeSequenceInfo(
        for outputName: String,
        kit: BarcodeKitDefinition,
        sampleAssignments: [FASTQSampleBarcodeAssignment]
    ) -> (sampleName: String?, forward: String?, reverse: String?) {
        if let assignment = sampleAssignment(for: outputName, assignments: sampleAssignments) {
            let sampleLabel = assignment.sampleName ?? assignment.sampleID
            let forward = assignmentSequence(assignment.forwardSequence, id: assignment.forwardBarcodeID, kit: kit)
            let reverse = assignmentSequence(assignment.reverseSequence, id: assignment.reverseBarcodeID, kit: kit)
            return (sampleLabel, forward, reverse)
        }

        switch kit.pairingMode {
        case .singleEnd, .symmetric, .fixedDual:
            if let barcode = kit.barcodes.first(where: { $0.id == outputName }) {
                return (barcode.sampleName, barcode.i7Sequence, barcode.i5Sequence)
            }
            return (nil, nil, nil)

        case .combinatorialDual:
            let parts = outputName.components(separatedBy: "--")
            if parts.count == 2,
               let first = kit.barcodes.first(where: { $0.id == parts[0] }),
               let second = kit.barcodes.first(where: { $0.id == parts[1] }) {
                return (nil, first.i7Sequence, second.i7Sequence)
            }
            if let barcode = kit.barcodes.first(where: { $0.id == outputName }) {
                return (barcode.sampleName, barcode.i7Sequence, nil)
            }
            return (nil, nil, nil)
        }
    }

    /// Recovers the whole reads whose IDs appear in `trimmedRejects` from
    /// `source` (the untrimmed pass-1 output) into `destination`.
    ///
    /// - Returns: `true` when at least one read was written.
    private func recoverReadsByID(
        from source: URL,
        matching trimmedRejects: URL,
        to destination: URL,
        workingDirectory: URL,
        idListFilename: String = "rejected-3prime-ids.txt"
    ) async throws -> Bool {
        let idListURL = workingDirectory.appendingPathComponent(idListFilename)
        let idResult = try await runner.run(
            .seqkit,
            arguments: ["seq", "--name", "--only-id", trimmedRejects.path, "-o", idListURL.path],
            workingDirectory: workingDirectory,
            timeout: AnalysisTimeLimit.launchTimeout
        )
        guard idResult.isSuccess else {
            throw DemultiplexError.outputParsingFailed("seqkit seq (rejected read IDs) exited \(idResult.exitCode): \(idResult.stderr)")
        }
        guard fileSize(idListURL) > 0 else { return false }

        let grepResult = try await runner.run(
            .seqkit,
            arguments: ["grep", "-f", idListURL.path, source.path, "-o", destination.path],
            workingDirectory: workingDirectory,
            timeout: AnalysisTimeLimit.launchTimeout
        )
        guard grepResult.isSuccess else {
            throw DemultiplexError.outputParsingFailed("seqkit grep (rejected reads) exited \(grepResult.exitCode): \(grepResult.stderr)")
        }
        return fileSize(destination) > 20
    }

    /// Appends the reads in `sources` to the unassigned output, creating it
    /// when pass 1 left every read assigned. seqkit rewrites the result as one
    /// stream so the file stays a single gzip member (or plain FASTQ, following
    /// the unassigned path's extension).
    private func appendReads(
        _ sources: [URL],
        toUnassignedAt unassignedURL: URL,
        workingDirectory: URL
    ) async throws {
        let fm = FileManager.default
        var inputs: [URL] = []
        if fm.fileExists(atPath: unassignedURL.path), fileSize(unassignedURL) > 20 {
            inputs.append(unassignedURL)
        }
        inputs += sources
        guard !inputs.isEmpty else { return }

        let mergedURL = workingDirectory.appendingPathComponent("unassigned-merged." + unassignedURL.pathExtension)
        let mergeResult = try await runner.run(
            .seqkit,
            arguments: ["seq", "-o", mergedURL.path] + inputs.map(\.path),
            workingDirectory: workingDirectory,
            timeout: AnalysisTimeLimit.launchTimeout
        )
        guard mergeResult.isSuccess else {
            throw DemultiplexError.outputParsingFailed("seqkit seq (unassigned merge) exited \(mergeResult.exitCode): \(mergeResult.stderr)")
        }
        if fm.fileExists(atPath: unassignedURL.path) {
            try fm.removeItem(at: unassignedURL)
        }
        try fm.moveItem(at: mergedURL, to: unassignedURL)
    }

    /// Builds the cutadapt argument array.
    func buildCutadaptArguments(
        config: DemultiplexConfig,
        adapterFASTA: URL,
        adapterFlag: String,
        outputPattern: String,
        unassignedPath: String,
        jsonReportPath: String,
        infoFilePath: String? = nil
    ) -> [String] {
        var args: [String] = []

        // The JSON report carries structured results; quiet mode prevents large
        // adapter summaries from filling subprocess stdout pipes on big demux jobs.
        args += ["--quiet"]

        // Adapter specification.
        args += [adapterFlag, "file:\(adapterFASTA.path)"]

        // Error rate (cross-platform aware) and overlap
        args += ["-e", String(config.effectiveErrorRate)]
        args += ["--overlap", String(config.effectiveMinimumOverlap)]
        if config.useNoIndels {
            args += ["--no-indels"]
        }

        // Search both strand orientations for long-read platforms.
        // --revcomp is incompatible with linked adapter syntax (5'...3'), so skip it
        // for combinatorial/fixedDual kits that use linked pair adapters.
        let isLinkedPairMode = config.barcodeKit.pairingMode == .combinatorialDual
            || config.barcodeKit.pairingMode == .fixedDual
        if config.searchReverseComplement && !isLinkedPairMode {
            args += ["--revcomp"]
        }

        // A short-read single-end kit's lines are all `^`-anchored or all `$`-anchored, so a second search can only
        // find a barcode in the insert, and cutadapt names a read by its last match (BIO-DEMUX-PARITY, S1).
        if config.barcodeKit.pairingMode == .singleEnd && config.barcodeKit.platform.readsCanBeReverseComplemented {
            args += ["--times", "2"]
        }

        // Trim or retain barcode
        args += ["--action", config.trimBarcodes ? "trim" : "none"]

        // Output: cutadapt {name} pattern creates one file per adapter name
        args += ["-o", outputPattern]

        // Unassigned reads
        args += ["--untrimmed-output", unassignedPath]

        // Poly-G trimming for two-color chemistry platforms (NextSeq, Element AVITI)
        if let polyGQuality = config.polyGTrimQuality {
            args += ["--nextseq-trim=\(polyGQuality)"]
        }

        // JSON report
        args += ["--json", jsonReportPath]

        // Per-read adapter match info (for trim position capture)
        if let infoFilePath {
            args += ["--info-file", infoFilePath]
        }

        // Threading
        args += ["--cores", String(max(1, config.threads))]

        return args
    }

    private func computeMaterializedFASTQStatistics(
        from url: URL,
        runner: NativeToolRunner
    ) async throws -> FASTQDatasetStatistics {
        var lastParseFailure: String?
        let maxAttempts = fileSize(url) > 20 ? 3 : 1

        for attempt in 1...maxAttempts {
            let result = try await runner.run(
                .seqkit,
                arguments: ["stats", "-T", url.path],
                timeout: AnalysisTimeLimit.launchTimeout
            )
            guard result.isSuccess else {
                throw DemultiplexError.outputParsingFailed(
                    "seqkit stats failed for \(url.lastPathComponent): \(result.stderr)"
                )
            }

            do {
                return try parseSeqkitStats(result.stdout, source: url)
            } catch let error as DemultiplexError {
                guard case .outputParsingFailed(let message) = error,
                      message.contains("seqkit stats produced no data row"),
                      attempt < maxAttempts else {
                    throw error
                }
                lastParseFailure = message
                try await Task.sleep(nanoseconds: UInt64(attempt) * 100_000_000)
            }
        }

        throw DemultiplexError.outputParsingFailed(
            lastParseFailure ?? "seqkit stats produced no data row for \(url.lastPathComponent)"
        )
    }

    private func parseSeqkitStats(_ stdout: String, source: URL) throws -> FASTQDatasetStatistics {
        let lines = stdout.split(separator: "\n").filter {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard let headerLine = lines.first else {
            throw DemultiplexError.outputParsingFailed(
                "seqkit stats produced no data row for \(source.lastPathComponent)"
            )
        }

        let headers = headerLine.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard lines.count >= 2 else {
            throw DemultiplexError.outputParsingFailed(
                "seqkit stats produced no data row for \(source.lastPathComponent)"
            )
        }

        let values = lines[1].split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard headers.count == values.count else {
            throw DemultiplexError.outputParsingFailed(
                "seqkit stats header/value mismatch for \(source.lastPathComponent)"
            )
        }

        let row = Dictionary(uniqueKeysWithValues: zip(headers, values))
        func integerValue(_ key: String) throws -> Int {
            guard let raw = row[key] else {
                throw DemultiplexError.outputParsingFailed("seqkit stats missing \(key) for \(source.lastPathComponent)")
            }
            let normalized = raw.replacingOccurrences(of: ",", with: "")
            guard let value = Int(normalized) else {
                throw DemultiplexError.outputParsingFailed("seqkit stats invalid \(key)=\(raw) for \(source.lastPathComponent)")
            }
            return value
        }

        let readCount = try integerValue("num_seqs")
        let baseCount = Int64(try integerValue("sum_len"))
        guard readCount > 0 else { return .empty }

        // A -T row counts reads and bases and nothing this run uses beyond them. The record is never a bundle's
        // statistics, and its longest read stays 0 so `isMeasured` calls it unmeasured (lane DEMUX-STATS).
        return FASTQDatasetStatistics(
            readCount: readCount,
            baseCount: baseCount,
            meanReadLength: 0,
            minReadLength: 0,
            maxReadLength: 0,
            medianReadLength: 0,
            n50ReadLength: 0,
            meanQuality: 0,
            q20Percentage: 0,
            q30Percentage: 0,
            gcContent: 0,
            readLengthHistogram: [:],
            qualityScoreHistogram: [:],
            perPositionQuality: []
        )
    }

    /// Parses cutadapt's `--info-file` output to extract per-read trim positions.
    ///
    /// The info file is tab-separated with columns:
    /// 0: read_name, 1: errors, 2: adapter_start, 3: adapter_end,
    /// 4: sequence_before, 5: matched_sequence, 6: sequence_after,
    /// 7: adapter_name, 8: quality_before, 9: quality_of_match, 10: quality_after
    ///
    /// For linked adapters (5'...3'), each read produces two lines (one per arm).
    /// Returns: dictionary keyed by barcode name → array of (readID, trim5p, trim3p).
    /// trim5p = number of bases to trim from 5' end (adapter match end position).
    /// trim3p = number of bases to trim from 3' end (read length - adapter match start).
    ///
    /// Direction detection uses adapter_start/adapter_end positions (columns 2-3) rather
    /// than sequence length comparison, which is unreliable for symmetric barcodes or
    /// adapters near the read midpoint.
    private func parseCutadaptInfoFile(_ url: URL) -> [String: [DemuxTrimEntry]] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [:] }
        defer { try? handle.close() }

        // Accumulate per-read match info: (readID, mate) → (barcode, 5p trim end, 3p trim start)
        struct ReadTrimInfo {
            var barcode: String = ""
            var trim5p: Int = 0
            var trim3p: Int = 0  // stored as offset from read start where 3' adapter begins
            var readLength: Int = 0
        }

        // Key: "readID\tmate" to distinguish R1/R2 in interleaved PE data
        var readInfos: [String: ReadTrimInfo] = [:]

        // Stream line-by-line using a chunked buffer to avoid loading entire file into memory
        let chunkSize = 65536
        var buffer = Data()

        func processLine(_ line: String) {
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard cols.count >= 8 else { return }

            let rawReadName = String(cols[0])
            let errors = Int(cols[1]) ?? -1
            guard errors >= 0 else { return }  // -1 means no match

            let (readID, mate) = detectMate(rawReadName: rawReadName)

            let adapterStart = Int(cols[2]) ?? 0
            let adapterEnd = Int(cols[3]) ?? 0
            let adapterName = canonicalAdapterName(String(cols[7]))
            let seqBefore = cols[4]
            let matchedSeq = cols[5]
            let seqAfter = cols[6]

            let totalLen = seqBefore.count + matchedSeq.count + seqAfter.count

            let compositeKey = "\(readID)\t\(mate)"
            var info = readInfos[compositeKey] ?? ReadTrimInfo()
            info.barcode = adapterName
            info.readLength = max(info.readLength, totalLen)

            // Use adapter position to determine direction:
            // 5' adapter: starts near position 0, trim everything up to adapter_end
            // 3' adapter: starts in the second half, trim from adapter_start onward
            // For linked adapters, cutadapt reports two info lines per read — one for
            // each arm. The adapter_start position reliably distinguishes 5' from 3'.
            let readMidpoint = totalLen / 2
            if adapterStart < readMidpoint {
                info.trim5p = max(info.trim5p, adapterEnd)
            } else {
                if info.trim3p == 0 || adapterStart < info.trim3p {
                    info.trim3p = adapterStart
                }
            }
            readInfos[compositeKey] = info
        }

        while autoreleasepool(invoking: { () -> Bool in
            let chunk = handle.readData(ofLength: chunkSize)
            if chunk.isEmpty {
                // Process any remaining data in buffer
                if !buffer.isEmpty, let line = String(data: buffer, encoding: .utf8), !line.isEmpty {
                    processLine(line)
                }
                return false
            }
            buffer.append(chunk)
            // Process complete lines from buffer
            while let newlineRange = buffer.range(of: Data([0x0A])) {
                let lineData = buffer[buffer.startIndex..<newlineRange.lowerBound]
                if let line = String(data: lineData, encoding: .utf8), !line.isEmpty {
                    processLine(line)
                }
                buffer.removeSubrange(buffer.startIndex...newlineRange.lowerBound)
            }
            return true
        }) {}

        // Group by barcode and compute final trim positions
        var result: [String: [DemuxTrimEntry]] = [:]
        for (compositeKey, info) in readInfos {
            let parts = compositeKey.split(separator: "\t")
            let readID = String(parts[0])
            let mate = Int(parts[1]) ?? 0
            let finalTrim3p = info.trim3p > 0 ? info.readLength - info.trim3p : 0
            result[info.barcode, default: []].append(DemuxTrimEntry(
                readID: readID,
                mate: mate,
                trim5p: info.trim5p,
                trim3p: finalTrim3p,
                rootReadLength: info.readLength
            ))
        }

        return result
    }

    private func readCutadaptOrientations(from outputFASTQ: URL) async throws -> [String: String] {
        let reader = FASTQReader(validateSequence: false)
        var orientations: [String: String] = [:]

        for try await record in reader.records(from: outputFASTQ) {
            let rawReadName = record.description.map { "\(record.identifier) \($0)" } ?? record.identifier
            let (readID, _) = detectMate(rawReadName: rawReadName)
            let orientation = isReverseComplementDescription(record.description) ? "-" : "+"
            orientations[readID] = orientation
        }

        return orientations
    }

    private func composeFinalOrientMap(
        parentOrientMap: [String: String],
        cutadaptOrientMap: [String: String],
        readIDs: [String]
    ) -> [String: String] {
        // Keyed by fragment, the key the materializer and the root rebuild
        // look a read up by, so a /1 /2 mate is found (A9, D6).
        var result: [String: String] = [:]
        for readID in readIDs {
            let fragment = Self.fragmentID(ofListedID: readID)
            let parentOrientation = parentOrientMap[fragment] ?? parentOrientMap[readID] ?? "+"
            let cutadaptOrientation = cutadaptOrientMap[fragment] ?? "+"
            let finalOrientation: String = if cutadaptOrientation == "-" {
                parentOrientation == "-" ? "+" : "-"
            } else {
                parentOrientation
            }
            result[fragment] = finalOrientation
        }
        return result
    }

    private func normalizeTrimEntriesToInputOrientation(
        _ entries: [DemuxTrimEntry],
        cutadaptOrientMap: [String: String]
    ) -> [DemuxTrimEntry] {
        entries.map { entry in
            guard cutadaptOrientMap[entry.readID] == "-" else { return entry }
            return DemuxTrimEntry(
                readID: entry.readID,
                mate: entry.mate,
                trim5p: entry.trim3p,
                trim3p: entry.trim5p,
                rootReadLength: entry.rootReadLength
            )
        }
    }

    private func rebaseTrimEntriesToRoot(
        _ entries: [DemuxTrimEntry],
        parentTrimMap: [String: (trim5p: Int, trim3p: Int)],
        parentOrientMap: [String: String]
    ) -> [DemuxTrimEntry] {
        entries.map { entry in
            let key = "\(entry.readID)\t\(entry.mate)"
            let parentTrim = parentTrimMap[key]
            let rebased = DemuxTrimEntry(
                readID: entry.readID,
                mate: entry.mate,
                trim5p: entry.trim5p + (parentTrim?.trim5p ?? 0),
                trim3p: entry.trim3p + (parentTrim?.trim3p ?? 0),
                rootReadLength: entry.rootReadLength.map {
                    $0 + (parentTrim?.trim5p ?? 0) + (parentTrim?.trim3p ?? 0)
                }
            )
            guard parentOrientMap[entry.readID] == "-" else { return rebased }
            return DemuxTrimEntry(
                readID: rebased.readID,
                mate: rebased.mate,
                trim5p: rebased.trim3p,
                trim3p: rebased.trim5p,
                rootReadLength: rebased.rootReadLength
            )
        }
    }

    private func deriveTrimEntriesByDiff(
        originalFASTQ: URL,
        trimmedFASTQ: URL,
        cutadaptOrientMap: [String: String]
    ) async throws -> [DemuxTrimEntry] {
        let trimmedReader = FASTQReader(validateSequence: false)
        var trimmedByKey: [String: FASTQRecord] = [:]

        for try await record in trimmedReader.records(from: trimmedFASTQ) {
            let rawReadName = record.description.map { "\(record.identifier) \($0)" } ?? record.identifier
            let (readID, mate) = detectMate(rawReadName: rawReadName)
            trimmedByKey["\(readID)\t\(mate)"] = record
        }

        let originalReader = FASTQReader(validateSequence: false)
        var entries: [DemuxTrimEntry] = []

        for try await record in originalReader.records(from: originalFASTQ) {
            let rawReadName = record.description.map { "\(record.identifier) \($0)" } ?? record.identifier
            let (readID, mate) = detectMate(rawReadName: rawReadName)
            let key = "\(readID)\t\(mate)"
            guard let trimmedRecord = trimmedByKey[key], !trimmedRecord.sequence.isEmpty else { continue }

            let searchSequence = cutadaptOrientMap[readID] == "-"
                ? trimmedRecord.reverseComplement().sequence
                : trimmedRecord.sequence
            guard let range = record.sequence.range(of: searchSequence) else { continue }

            let trim5p = record.sequence.distance(from: record.sequence.startIndex, to: range.lowerBound)
            let trim3p = record.sequence.distance(from: range.upperBound, to: record.sequence.endIndex)
            entries.append(DemuxTrimEntry(
                readID: readID,
                mate: mate,
                trim5p: trim5p,
                trim3p: trim3p,
                rootReadLength: record.sequence.count
            ))
        }

        return entries
    }

    /// Detects mate number from a read name through the one read-name parser, ``FASTQReadNameIndex``.
    /// Returns (baseReadID, mate) where mate is 0 (single), 1 (R1), or 2 (R2), from a /1 /2 suffix or an
    /// Illumina " 1:N:0" " 2:N:0" comment.
    func detectMate(rawReadName: String) -> (readID: String, mate: Int) {
        let name = FASTQReadNameIndex(rawName: rawReadName)
        return (name.readID, name.mate)
    }

    func canonicalAdapterName(_ adapterName: String) -> String {
        for suffix in [
            Self.observedForwardOrientationSuffix,
            Self.observedReverseComplementOrientationSuffix,
        ] where adapterName.hasSuffix(suffix) {
            return String(adapterName.dropLast(suffix.count))
        }

        guard let semicolonIndex = adapterName.lastIndex(of: ";") else {
            return adapterName
        }
        let suffix = adapterName[adapterName.index(after: semicolonIndex)...]
        guard !suffix.isEmpty, suffix.allSatisfy(\.isNumber) else {
            return adapterName
        }
        return String(adapterName[..<semicolonIndex])
    }

    private func isReverseComplementDescription(_ description: String?) -> Bool {
        guard let description else { return false }
        if description == "rc" {
            return true
        }
        return description.split(separator: " ").last == "rc"
    }

    /// Returns true when a bundle has a trim-positions.tsv file.
    func hasTrimPositionsFile(in bundleURL: URL) -> Bool {
        FileManager.default.fileExists(
            atPath: bundleURL.appendingPathComponent(FASTQBundle.trimPositionFilename).path
        )
    }

    func hasOrientMapFile(in bundleURL: URL) -> Bool {
        FileManager.default.fileExists(
            atPath: bundleURL.appendingPathComponent("orient-map.tsv").path
        )
    }

    /// Returns file size in bytes.
    func fileSize(_ url: URL) -> Int64 {
        url.fileSizeBytes
    }

    /// Writes demux trim positions to a TSV file in the bundle.
    func writeTrimPositions(_ entries: [DemuxTrimEntry], to bundleURL: URL) throws {
        guard !entries.isEmpty else { return }
        let trimURL = bundleURL.appendingPathComponent("trim-positions.tsv")
        var trimContent = "#format lungfish-demux-trim-v1\nread_id\tmate\ttrim_5p\ttrim_3p\n"
        for entry in entries {
            trimContent += "\(entry.readID)\t\(entry.mate)\t\(entry.trim5p)\t\(entry.trim3p)\n"
        }
        try trimContent.write(to: trimURL, atomically: true, encoding: .utf8)
    }

    /// Writes orient map entries for a barcode bundle, filtering to only the read IDs present.
    private func writeOrientMap(
        finalOrientMap: [String: String],
        orderedReadIDs: [String],
        to bundleURL: URL
    ) throws {
        guard !finalOrientMap.isEmpty else { return }
        var barcodeOrientRecords: [(readID: String, orientation: String)] = []
        for readID in orderedReadIDs {
            let fragment = Self.fragmentID(ofListedID: readID)
            if let orient = finalOrientMap[fragment] {
                barcodeOrientRecords.append((fragment, orient))
            }
        }
        guard !barcodeOrientRecords.isEmpty else { return }
        let orientURL = bundleURL.appendingPathComponent("orient-map.tsv")
        try FASTQOrientMapFile.write(barcodeOrientRecords, to: orientURL)
    }

    /// Counts reads in a FASTQ file (gzipped or plain).
    func countReadsInFASTQ(url: URL) -> Int {
        let isGzipped = url.pathExtension.lowercased() == "gz"

        let reader = isGzipped ? "/usr/bin/gzcat" : "/bin/cat"
        logger.info("Running count helper: \(reader, privacy: .public) \(url.path, privacy: .public)")
        logger.info("Running count helper: /usr/bin/wc -l")

        // A reader that fails still lets wc count what it wrote, so the stages run to completion.
        let environment = ["PATH": "/usr/bin:/bin"]
        do {
            let run = try ToolProcess.startPipeline([
                ToolProcessSpec(
                    executableURL: URL(fileURLWithPath: reader),
                    arguments: [url.path],
                    environment: environment,
                    stderr: .discard,
                    label: URL(fileURLWithPath: reader).lastPathComponent
                ),
                ToolProcessSpec(
                    executableURL: URL(fileURLWithPath: "/usr/bin/wc"),
                    arguments: ["-l"],
                    environment: environment,
                    stderr: .discard,
                    label: "wc -l"
                ),
            ], failurePolicy: .runToCompletion)
            let result = try run.waitBlocking()

            if let str = result.stages.last?.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines),
               let lineCount = Int(str) {
                return lineCount / 4  // 4 lines per FASTQ record
            }
        } catch {
            logger.warning("Failed to count reads in \(url.lastPathComponent): \(error)")
        }

        return 0
    }

    /// Compute a relative path from one URL to another (e.g. "../../parent-bundle.fastqbundle").
    func relativePath(from baseURL: URL, to targetURL: URL) -> String {
        let baseComponents = baseURL.standardizedFileURL.pathComponents
        let targetComponents = targetURL.standardizedFileURL.pathComponents

        var common = 0
        while common < min(baseComponents.count, targetComponents.count),
              baseComponents[common] == targetComponents[common] {
            common += 1
        }

        let up = Array(repeating: "..", count: max(0, baseComponents.count - common))
        let down = Array(targetComponents.dropFirst(common))
        let parts = up + down
        return parts.isEmpty ? "." : parts.joined(separator: "/")
    }

}
