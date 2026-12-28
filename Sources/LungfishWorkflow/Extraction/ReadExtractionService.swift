// ReadExtractionService.swift - Central actor for universal read extraction
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO
import os.log

private let logger = Logger(subsystem: "com.lungfish.workflow", category: "ReadExtractionService")

// MARK: - ReadExtractionService

/// Central actor providing three read extraction strategies and bundle creation.
///
/// Each strategy extracts reads from a different source type:
/// - **Read IDs** — extracts reads by name from FASTQ files via `seqkit grep`.
/// - **BAM region** — extracts reads from a BAM file by genomic region via `samtools`.
/// - **Database** — extracts reads stored in an NAO-MGS SQLite database.
///
/// After extraction, ``createBundle(from:sourceName:selectionDescription:metadata:in:runClock:)`` packages the output
/// into a `.lungfishfastq` bundle with provenance metadata.
///
/// ## Thread Safety
///
/// `ReadExtractionService` is an actor — all method calls are serialised and
/// safe from any isolation domain.
public actor ReadExtractionService {

    // MARK: - Properties

    private let toolRunner: NativeToolRunner

    // MARK: - Initialization

    /// Creates a new extraction service.
    ///
    /// - Parameter toolRunner: The tool runner to use for subprocess execution.
    ///   Defaults to ``NativeToolRunner/shared``.
    public init(toolRunner: NativeToolRunner = .shared) {
        self.toolRunner = toolRunner
    }

    // MARK: - Alignments of placeholder reads

    /// The file name of the first bundle whose reads, written scores and all, the alignment `bamURL` was mapped from, or nil
    /// (FLUIDIGM-CHILDREN review B1). A caller that must tell reads built from counts from measured reads asks `scoreOrigins`.
    package static func placeholderScoreSourceName(ofAlignment bamURL: URL) -> String? {
        scoreOrigins(ofAlignment: bamURL).counted.first
    }

    /// The bundles the alignment `bamURL` was mapped from, by file name, `counted` when their reads carry placeholder scores
    /// and `measured` when they do not (W4-8, ruling BIO-a L1). Mapping keeps the FASTQ quality string, so the BAM of mapped
    /// placeholder reads holds the written `I` on every base. The run records its inputs beside the alignment, in
    /// `mapping-provenance.json`, twice: `inputFASTQPaths` are the files the mapper ran on (the payload file inside a bundle
    /// with one, a file written for the run, outside every bundle, for a derived, chunked or concatenated bundle) and
    /// `inputFiles` are the inputs as the run found them (the bundle, its manifest, its payload). Both are asked, so a bundle
    /// is found whichever way its reads reached the mapper, and a file in no bundle is listed only as a mapper input whose
    /// own reads were measured. The record is the one beside the BAM, `<bam stem>.mapping-provenance.json`, which `bam adopt-mapping` keeps for each adopted track since
    /// 2.13, and failing that the folder's `mapping-provenance.json` that a mapping run leaves (FLUIDIGM-3 review B2). A
    /// folder with no record, or one that does not decode, gives empty lists. A recorded bundle not on disk is `unknown`.
    package static func scoreOrigins(ofAlignment bamURL: URL) -> (counted: [String], measured: [String], unknown: [String]) {
        let folder = bamURL.deletingLastPathComponent()
        let trackRecord = MappingProvenance.trackRecordURL(forAlignmentAt: bamURL)
        guard let provenance = MappingProvenance.load(fromFile: trackRecord) ?? folderRecord(ofAlignment: bamURL) else {
            return ([], [], [])
        }
        let recordedInputs = provenance.inputFiles.map { record in
            record.path.hasPrefix("/") ? URL(fileURLWithPath: record.path) : folder.appendingPathComponent(record.path)
        }
        let inputs = provenance.inputFASTQPaths.map { URL(fileURLWithPath: $0) } + recordedInputs
        let origins = scoreOrigins(of: inputs, looseFilesAreMeasured: false)
        // A file the mapper ran on that sits in no bundle stands for a counted bundle only when its scores are the written
        // `I` of counted reads, under any names (a staged file); a measured one (a plain FASTQ given to the run) is a measured
        // input. A missing one says nothing (W4-8 review B1, FLUIDIGM-STAGED-COUNTED-NAMES-MEASURED).
        let looseMeasured = provenance.inputFASTQPaths.map { URL(fileURLWithPath: $0) }.filter {
            SequenceInputResolver.enclosingFASTQBundleURL(for: $0) == nil
                && FileManager.default.fileExists(atPath: $0.path)
                && !qualityLinesAreWrittenQ40($0)
        }.map(\.lastPathComponent)
        var measured = origins.measured
        for name in looseMeasured where !measured.contains(name) { measured.append(name) }
        return (origins.counted, measured, origins.unknown)
    }

    /// The folder's `mapping-provenance.json` when it is the record of the run behind `bamURL`, or nil. A mapping run's own
    /// folder holds no adopt record. A bundle written before 2.13 holds one shared record that each adopt rewrote, which is
    /// this track's only when the adopt run whose outputs name the track gave it the digest it has now (lane 13.16). Another
    /// track's run says nothing of these reads, whose kind is then unknown, as with no record (FLUIDIGM-SHARED-RECORD-OLD-BUNDLE).
    private static func folderRecord(ofAlignment bamURL: URL) -> MappingProvenance? {
        let folder = bamURL.deletingLastPathComponent()
        let adoptRecord = bamURL.deletingPathExtension().appendingPathExtension(ProvenanceRecorder.adoptRecordExtension)
        let shared = folder.appendingPathComponent(MappingProvenance.filename).standardizedFileURL.path
        guard !FileManager.default.fileExists(atPath: adoptRecord.path)
            || ProvenanceRecorder.adoptedTrackMappingRecord(forAlignmentAt: bamURL)?.sidecarURL.standardizedFileURL.path == shared
        else { return nil }
        return MappingProvenance.load(from: folder)
    }

    /// Whether each of the first 4,096 records (every record of a shorter file) of `file` has a quality line of only `I`, the Q40 that `CountedFASTQMaterializer`
    /// writes on every base, whatever the names. An empty file, a file with no record and a read error give false.
    private static func qualityLinesAreWrittenQ40(_ file: URL) -> Bool {
        var lineIndex = 0
        var records = 0
        var written = true
        do {
            try file.forEachLineAutoDecompressing { line in
                defer { lineIndex += 1 }
                guard lineIndex % 4 == 3 else { return }
                guard line.utf8.allSatisfy({ $0 == UInt8(ascii: "I") }) else {
                    written = false
                    throw CancellationError()
                }
                records += 1
                if records >= 4_096 { throw CancellationError() }
            }
        } catch is CancellationError {
            // A bounded early exit.
        } catch {
            return false
        }
        return written && records > 0
    }

    /// `inputs` split by bundle, or by file for one in no bundle when `looseFilesAreMeasured`, into the names whose reads
    /// carry placeholder scores (`counted`, a bundle when any of its inputs does) and those whose reads do not (`measured`).
    /// A bundle or file not on disk, moved or deleted, says nothing of its reads, whose kind is `unknown`
    /// (FLUIDIGM-MOVED-COUNTED-BUNDLE-WORDS).
    package static func scoreOrigins(
        of inputs: [URL], looseFilesAreMeasured: Bool
    ) -> (counted: [String], measured: [String], unknown: [String]) {
        var isCounted: [String: Bool] = [:]
        var keys: [String] = []
        for input in inputs {
            let bundle = SequenceInputResolver.enclosingFASTQBundleURL(for: input)
            guard bundle != nil || looseFilesAreMeasured else { continue }
            let key = (bundle ?? input).standardizedFileURL.path
            if isCounted[key] == nil { keys.append(key) }
            // A file in no bundle whose own reads carry the counted names and written `I` is counted reads
            // (FLUIDIGM-LOOSE-COUNTED-REFUSED-AS-MIX).
            isCounted[key] = isCounted[key] == true || FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: input)
                || (bundle == nil && FASTQQualityScoreOrigin.fileHoldsCountedReads(input))
        }
        let name = { (key: String) in URL(fileURLWithPath: key).lastPathComponent }
        let present = keys.filter { FileManager.default.fileExists(atPath: $0) }
        let missing = keys.filter { !present.contains($0) }
        return (present.filter { isCounted[$0] == true }.map(name), present.filter { isCounted[$0] != true }.map(name), missing.map(name))
    }

    /// The refusal of an extraction from reads built from sequence counts together with reads whose scores were measured, or
    /// nil when every read is of one kind. The child of a mix is marked by its first 64 reads only, so the extraction is
    /// refused whole. Counted reads alone run, since the child keeps their `u000001;size=N` names and written `I` (W4-8).
    /// Reads of unknown kind beside counted reads are refused as measured ones are, and named apart from them.
    package static func mixedScoreRefusal(
        _ origins: (counted: [String], measured: [String], unknown: [String]), ofAlignment: Bool = false
    ) -> ExtractionError? {
        guard let bundleName = origins.counted.first, !(origins.measured + origins.unknown).isEmpty else { return nil }
        return .placeholderScores(
            bundleName: bundleName, measuredInputs: origins.measured, ofAlignment: ofAlignment, unknownInputs: origins.unknown
        )
    }

    /// The refusal of an extraction from the alignment `bamURL` whose mapping record mixes the two kinds, or nil.
    package static func mixedScoreRefusal(ofAlignment bamURL: URL) -> ExtractionError? {
        mixedScoreRefusal(scoreOrigins(ofAlignment: bamURL), ofAlignment: true)
    }

    // MARK: - Extract by Read IDs

    /// Extracts reads from FASTQ files by matching read IDs via `seqkit grep`.
    ///
    /// For each source FASTQ in the config, runs `seqkit grep` with the read ID
    /// set written to a temporary file. Paired-end data produces two output files.
    ///
    /// - Parameters:
    ///   - config: Configuration specifying source FASTQs, read IDs, and output location.
    ///   - progress: Optional callback reporting progress as `(fraction, message)`.
    /// - Returns: An ``ExtractionResult`` with output FASTQ URL(s) and read count.
    /// - Throws: ``ExtractionError`` on validation failure, tool errors, or empty output.
    public func extractByReadIDs(
        config: ReadIDExtractionConfig,
        matching: ReadIDMatching = .firstWord,
        progress: (@Sendable (Double, String) -> Void)? = nil
    ) async throws -> ExtractionResult {
        try await extractByReadIDs(config: config, ids: config.readIDs, matching: matching, progress: progress)
    }

    /// ``extractByReadIDs(config:matching:progress:)`` with the IDs given as `ids`, which a caller that keeps them in a
    /// table of its own passes so that no second copy of them is built (READ-IDENTITY-EXTRACT-MEMORY). `config.readIDs`
    /// is not read.
    func extractByReadIDs(
        config: ReadIDExtractionConfig,
        ids: some ReadIDCollection,
        matching: ReadIDMatching = .firstWord,
        progress: (@Sendable (Double, String) -> Void)? = nil
    ) async throws -> ExtractionResult {
        // Validate inputs
        guard !config.sourceFASTQs.isEmpty else {
            throw ExtractionError.noSourceFASTQ
        }
        guard ids.idCount > 0 else {
            throw ExtractionError.emptyReadIDSet
        }
        // The FASTQ child of an extraction is a plain bundle that no mark can sit on. Reads built from sequence counts keep their
        // names and written scores in it, which mark it, so they run, and a mix of them with measured reads is refused before
        // any folder or tool, since a view would measure the written Q40 as real (FLUIDIGM-CHILDREN F7, W4-8).
        let origins = Self.scoreOrigins(of: config.sourceFASTQs, looseFilesAreMeasured: true)
        if let refusal = Self.mixedScoreRefusal(origins) { throw refusal }

        let fm = FileManager.default
        try fm.createDirectory(at: config.outputDirectory, withIntermediateDirectories: true)

        // Write read IDs to a temporary file for seqkit grep -f
        let tempDir = try ProjectTempDirectory.createFromContext(
            prefix: "lungfish-extract-",
            contextURL: config.outputDirectory
        )
        defer { try? fm.removeItem(at: tempDir) }

        let readIDFile = tempDir.appendingPathComponent("read_ids.txt")
        try Self.writeReadIDFile(ids, to: readIDFile)

        progress?(0.1, "Wrote \(ids.idCount) read IDs to filter file")

        // Process each source FASTQ
        var outputURLs: [URL] = []
        let totalSources = config.sourceFASTQs.count

        for (index, sourceURL) in config.sourceFASTQs.enumerated() {
            try Task.checkCancellation()

            let suffix: String
            if totalSources == 1 {
                suffix = ""
            } else {
                suffix = "_R\(index + 1)"
            }
            let sanitizedBaseName = ExtractionBundleNaming.sanitizeFilename(config.outputBaseName)
            let outputName = "\(sanitizedBaseName)\(suffix).fastq.gz"
            let outputURL = config.outputDirectory.appendingPathComponent(outputName)

            let baseFraction = 0.1 + 0.7 * Double(index) / Double(totalSources)
            progress?(baseFraction, "Extracting reads from \(sourceURL.lastPathComponent)...")

            let args = ["grep"] + matching.seqkitArguments + [
                "-f", readIDFile.path,
                sourceURL.path,
                "-o", outputURL.path,
                "--threads", "4"
            ]

            // Note: we do NOT use -n (match by full name) because FASTQ headers
            // often have descriptions after the ID (e.g., "@READ1 instrument:run/1").
            // The default seqkit behavior matches by ID (first whitespace-separated
            // token), which correctly matches read IDs like "SRR123.456" against
            // headers like "@SRR123.456 description/1". The keepReadPairs logic is
            // handled upstream in buildReadIdSet by stripping /1 /2 suffixes.

            let result = try await toolRunner.run(.seqkit, arguments: args, timeout: AnalysisTimeLimit.launchTimeout)

            guard result.isSuccess else {
                throw ExtractionError.seqkitFailed(result.stderr)
            }

            // Verify the output file exists and is non-empty
            guard fm.fileExists(atPath: outputURL.path) else {
                throw ExtractionError.emptyExtraction
            }
            let attrs = try fm.attributesOfItem(atPath: outputURL.path)
            let fileSize = attrs[.size] as? UInt64 ?? 0
            if fileSize == 0 {
                throw ExtractionError.emptyExtraction
            }

            outputURLs.append(outputURL)
        }

        progress?(0.8, "Counting extracted reads...")
        // Count the reads of every output file, since a paired-end extraction writes one file per mate (PAIREDROOT).
        var readCount = 0
        for outputURL in outputURLs { readCount += try await countReads(in: outputURL) }

        guard readCount > 0 else {
            throw ExtractionError.emptyExtraction
        }

        progress?(1.0, "Extracted \(readCount) reads")
        logger.info("Read ID extraction complete: \(readCount) reads from \(ids.idCount) IDs")

        return ExtractionResult(
            fastqURLs: outputURLs,
            readCount: readCount,
            pairedEnd: config.isPairedEnd
        )
    }

    /// Writes `ids` to `url`, one to a line with no line break after the last, a chunk of about 4 MB at a time, so the
    /// text of every ID at once is never held (READ-IDENTITY-EXTRACT-MEMORY). seqkit grep takes the IDs in any order.
    static func writeReadIDFile(_ ids: some ReadIDCollection, to url: URL) throws {
        let chunkSize = 4 * 1_048_576
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        var buffer: [UInt8] = []
        buffer.reserveCapacity(chunkSize + 4096)
        var first = true
        try ids.forEachID { id in
            if !first { buffer.append(UInt8(ascii: "\n")) }
            first = false
            buffer.append(contentsOf: id.utf8)
            if buffer.count >= chunkSize {
                try handle.write(contentsOf: buffer)
                buffer.removeAll(keepingCapacity: true)
            }
        }
        if !buffer.isEmpty { try handle.write(contentsOf: buffer) }
    }

    // MARK: - Extract by Read IDs (BAM source)

    /// Extracts reads by QNAME directly from a BAM file, for callers that
    /// have no resolvable source FASTQ (e.g. a mapping-result viewport with
    /// no retained FASTQ bundle reference).
    ///
    /// Uses `samtools view -N <names.txt>` so mates return automatically by
    /// QNAME match — there is no equivalent of `extractByReadIDs`'
    /// `keepReadPairs` flag here because BAM name-filtering does not offer a
    /// "single mate only" mode to opt out of. The persisted name file is kept
    /// (not deleted) alongside the output so a CLI replay of this operation
    /// is faithful to what actually ran.
    ///
    /// - Parameters:
    ///   - config: Configuration specifying the BAM file, read IDs, filters, and output location.
    ///   - progress: Optional callback reporting progress as `(fraction, message)`.
    /// - Returns: A ``ReadIDBAMExtractionResult`` with output URL(s), the persisted
    ///   name file, and singleton routing.
    /// - Throws: ``ExtractionError`` on validation failure, tool errors, or empty output.
    public func extractByReadIDsFromBAM(
        config: ReadIDBAMExtractionConfig,
        progress: (@Sendable (Double, String) -> Void)? = nil
    ) async throws -> ReadIDBAMExtractionResult {
        let fm = FileManager.default

        guard fm.fileExists(atPath: config.bamURL.path) else {
            throw ExtractionError.bamFileNotFound(config.bamURL)
        }
        guard !config.readIDs.isEmpty else {
            throw ExtractionError.emptyReadIDSet
        }

        try fm.createDirectory(at: config.outputDirectory, withIntermediateDirectories: true)

        let sanitizedBaseName = ExtractionBundleNaming.sanitizeFilename(config.outputBaseName)

        // Persist (do not delete) the read-name file so a CLI replay of this
        // operation is faithful to what actually ran.
        let readNameFileURL = config.outputDirectory.appendingPathComponent("\(sanitizedBaseName)_read_names.txt")
        let readNameContent = config.readIDs.sorted().joined(separator: "\n")
        try readNameContent.write(to: readNameFileURL, atomically: true, encoding: .utf8)

        progress?(0.1, "Wrote \(config.readIDs.count) read names to filter file")

        // Filter by name (+ flag filter) into a temporary BAM first, so the
        // subsequent fastq/fasta conversion only ever sees the exact records
        // we asked for (and so read-counting is a simple `samtools view -c`).
        let tempDir = try ProjectTempDirectory.createFromContext(
            prefix: "lungfish-extract-bam-",
            contextURL: config.outputDirectory
        )
        defer { try? fm.removeItem(at: tempDir) }

        let filteredBAM = tempDir.appendingPathComponent("filtered.bam")
        var viewArgs = ["view", "-b", "-N", readNameFileURL.path]
        if config.flagFilter != 0 {
            viewArgs += ["-F", String(config.flagFilter)]
        }
        viewArgs += ["-o", filteredBAM.path, config.bamURL.path]

        let viewResult = try await toolRunner.run(.samtools, arguments: viewArgs, timeout: AnalysisTimeLimit.launchTimeout)
        guard viewResult.isSuccess else {
            throw ExtractionError.samtoolsFailed(viewResult.stderr)
        }

        progress?(0.4, "Filtered BAM by read name...")

        // A legitimately empty match set (e.g. every requested name's only
        // record was filtered out by `excludeDuplicates`) is a valid "0
        // results" outcome, not an error — short-circuit before running the
        // fastq/fasta conversion steps.
        let filteredRecordCount = try await countBAMRecords(filteredBAM)
        guard filteredRecordCount > 0 else {
            progress?(1.0, "No reads matched after filtering")
            logger.info("BAM read-ID extraction matched 0 records after flag filtering")
            return ReadIDBAMExtractionResult(
                outputURLs: [],
                readCount: 0,
                readNameFileURL: readNameFileURL,
                singletonsURL: nil
            )
        }

        // When --include-secondary is set, disambiguate any duplicate output
        // records (same QNAME appearing more than once, e.g. primary +
        // secondary/supplementary) with a /sup or /sec suffix so downstream
        // FASTQ/FASTA consumers don't silently collapse them.
        let conversionInputBAM: URL
        if config.includeSecondary {
            conversionInputBAM = try await disambiguateSecondaryRecordNames(
                inputBAM: filteredBAM,
                tempDir: tempDir
            )
        } else {
            conversionInputBAM = filteredBAM
        }

        // `samtools fastq`/`fasta` require name-collated input to correctly
        // pair mates and classify READ1/READ2/READ_OTHER; our filtered BAM is
        // still coordinate-sorted (inherited from the source BAM).
        progress?(0.5, "Collating filtered records by name...")
        let collatedBAM = tempDir.appendingPathComponent("collated.bam")
        let collateResult = try await toolRunner.run(
            .samtools,
            arguments: ["collate", "-o", collatedBAM.path, conversionInputBAM.path],
            timeout: AnalysisTimeLimit.launchTimeout
        )
        guard collateResult.isSuccess else {
            throw ExtractionError.samtoolsFailed(collateResult.stderr)
        }

        // `samtools fastq`/`fasta` write one record for two records of one name that carry neither READ1 nor READ2 (an
        // SRA-named read mapped as two single reads). Those records are cut out of the collated BAM as SAM text for the
        // converter's writer below, and the BAM keeps the records with a mate flag.
        let unflaggedSAM: URL
        do {
            unflaggedSAM = try await separateUnflaggedRecords(of: collatedBAM, flagFilter: 0, timeout: AnalysisTimeLimit.launchTimeout, toolRunner: toolRunner)
        } catch BAMToFASTQConversionError.samtoolsFailed(let stderr) {
            throw ExtractionError.samtoolsFailed(stderr)
        }

        let outputExtension = config.format == .fasta ? "fasta" : "fastq"
        let outputURL = config.outputDirectory.appendingPathComponent("\(sanitizedBaseName).\(outputExtension)")
        let singletonsURL = config.outputDirectory.appendingPathComponent("\(sanitizedBaseName)_singletons.\(outputExtension)")
        // READ_OTHER (both mate flags set) is NOT covered by `-o`; route it to its own sidecar and merge it below.
        let readOtherURL = tempDir.appendingPathComponent("read_other.\(outputExtension)")

        progress?(0.6, "Converting to \(outputExtension.uppercased())...")

        // `samtools fastq`/`fasta` apply their OWN default `-F 0x900` filter
        // independent of what `samtools view -N -F` already did upstream —
        // without an explicit override here, a secondary/supplementary
        // record we deliberately kept (includeSecondary) would be silently
        // dropped again at this step.
        let convertTool: String = config.format == .fasta ? "fasta" : "fastq"
        let convertResult = try await toolRunner.run(
            .samtools,
            arguments: [
                convertTool,
                "-F", "0",
                "-0", readOtherURL.path,
                "-s", singletonsURL.path,
                "-o", outputURL.path,
                collatedBAM.path,
            ],
            timeout: AnalysisTimeLimit.launchTimeout
        )
        guard convertResult.isSuccess else {
            throw ExtractionError.samtoolsFailed(convertResult.stderr)
        }

        // Merge READ_OTHER records, then the records with neither mate flag, into the main output file.
        try appendFileContents(of: readOtherURL, to: outputURL)
        try appendUnflaggedRecords(fromSAMText: unflaggedSAM, to: outputURL, format: config.format == .fasta ? .fasta : .fastq)

        let outputExists = fm.fileExists(atPath: outputURL.path)
        let outputSize = outputExists ? ((try? fm.attributesOfItem(atPath: outputURL.path)[.size] as? UInt64) ?? 0) : 0
        if outputSize == 0, outputExists {
            try? fm.removeItem(at: outputURL)
        }

        let singletonExists = fm.fileExists(atPath: singletonsURL.path)
        let singletonSize = singletonExists ? ((try? fm.attributesOfItem(atPath: singletonsURL.path)[.size] as? UInt64) ?? 0) : 0
        if singletonSize == 0, singletonExists {
            try? fm.removeItem(at: singletonsURL)
        }

        guard outputSize > 0 || singletonSize > 0 else {
            throw ExtractionError.emptyExtraction
        }

        progress?(0.9, "Counting extracted reads...")

        let readCount = try await countBAMRecords(conversionInputBAM)

        progress?(1.0, "Extracted \(readCount) reads from BAM by name")
        logger.info("BAM read-ID extraction complete: \(readCount) reads from \(config.readIDs.count) requested names")

        return ReadIDBAMExtractionResult(
            outputURLs: outputSize > 0 ? [outputURL] : [],
            readCount: readCount,
            readNameFileURL: readNameFileURL,
            singletonsURL: singletonSize > 0 ? singletonsURL : nil
        )
    }

    /// Renames duplicate-QNAME records in a BAM (produced when
    /// `includeSecondary` keeps primary + secondary/supplementary alignments
    /// of the same read) so FASTQ/FASTA conversion doesn't silently collapse
    /// them under one name. The first occurrence of a QNAME is left
    /// unchanged; subsequent occurrences are suffixed `/sup` (supplementary,
    /// flag 0x800) or `/sec` (secondary, flag 0x100).
    private func disambiguateSecondaryRecordNames(inputBAM: URL, tempDir: URL) async throws -> URL {
        let headerResult = try await toolRunner.run(.samtools, arguments: ["view", "-h", inputBAM.path], timeout: AnalysisTimeLimit.launchTimeout)
        guard headerResult.isSuccess else {
            throw ExtractionError.samtoolsFailed(headerResult.stderr)
        }

        var seenNames = Set<String>()
        var outputLines: [String] = []
        for line in headerResult.stdout.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("@") {
                outputLines.append(String(line))
                continue
            }
            guard !line.isEmpty else { continue }
            var fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count > 1, let flag = Int(fields[1]) else {
                outputLines.append(String(line))
                continue
            }

            let qname = fields[0]
            if seenNames.contains(qname) {
                if flag & 0x800 != 0 {
                    fields[0] = "\(qname)/sup"
                } else if flag & 0x100 != 0 {
                    fields[0] = "\(qname)/sec"
                }
            } else {
                seenNames.insert(qname)
            }
            outputLines.append(fields.joined(separator: "\t"))
        }

        let renamedSAM = tempDir.appendingPathComponent("renamed.sam")
        try outputLines.joined(separator: "\n").write(to: renamedSAM, atomically: true, encoding: .utf8)

        let renamedBAM = tempDir.appendingPathComponent("renamed.bam")
        let convertResult = try await toolRunner.run(
            .samtools,
            arguments: ["view", "-b", "-o", renamedBAM.path, renamedSAM.path],
            timeout: AnalysisTimeLimit.launchTimeout
        )
        guard convertResult.isSuccess else {
            throw ExtractionError.samtoolsFailed(convertResult.stderr)
        }

        return renamedBAM
    }

    /// Counts alignment records in a BAM via `samtools view -c`.
    private func countBAMRecords(_ bamURL: URL) async throws -> Int {
        let result = try await toolRunner.run(.samtools, arguments: ["view", "-c", bamURL.path], timeout: AnalysisTimeLimit.launchTimeout)
        guard result.isSuccess else { return 0 }
        return Int(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    // MARK: - Extract by BAM Region

    /// Extracts reads from a BAM file by genomic region via `samtools`.
    ///
    /// The method reads the BAM header, matches the requested regions against
    /// reference names using ``BAMRegionMatcher``, then extracts matching reads
    /// to FASTQ format.
    ///
    /// - Parameters:
    ///   - config: Configuration specifying the BAM file, regions, and output location.
    ///   - progress: Optional callback reporting progress as `(fraction, message)`.
    /// - Returns: An ``ExtractionResult`` with the output FASTQ URL and read count.
    /// - Throws: ``ExtractionError`` on validation failure, tool errors, or empty output.
    public func extractByBAMRegion(
        config: BAMRegionExtractionConfig,
        flagFilter: Int = 0x400,
        progress: (@Sendable (Double, String) -> Void)? = nil
    ) async throws -> ExtractionResult {
        let fm = FileManager.default

        // Validate BAM file exists
        guard fm.fileExists(atPath: config.bamURL.path) else {
            throw ExtractionError.bamFileNotFound(config.bamURL)
        }

        guard let indexURL = config.indexURL else {
            throw ExtractionError.explicitIndexRequired(config.bamURL)
        }
        guard fm.fileExists(atPath: indexURL.path) else {
            throw ExtractionError.bamNotIndexed(indexURL)
        }

        try fm.createDirectory(at: config.outputDirectory, withIntermediateDirectories: true)

        progress?(0.1, "Reading BAM header...")

        // Read BAM references and match regions
        let bamRefs = try await BAMRegionMatcher.readBAMReferences(
            bamURL: config.bamURL,
            runner: toolRunner
        )

        logger.info("BAM contains \(bamRefs.count) references: \(bamRefs.prefix(5).joined(separator: ", "))\(bamRefs.count > 5 ? "..." : "")")

        let matchResult: RegionMatchResult
        let useFallback: Bool

        if config.regions.isEmpty {
            if config.fallbackToAll {
                useFallback = true
                matchResult = RegionMatchResult(
                    matchedRegions: bamRefs,
                    unmatchedRegions: [],
                    strategy: .fallbackAll,
                    bamReferenceNames: bamRefs
                )
            } else {
                throw ExtractionError.noMatchingRegions([])
            }
        } else {
            matchResult = BAMRegionMatcher.match(
                regions: config.regions,
                againstReferences: bamRefs
            )

            switch matchResult.strategy {
            case .fallbackAll:
                if config.fallbackToAll {
                    useFallback = true
                    logger.warning("No regions matched BAM references; falling back to all reads")
                } else {
                    throw ExtractionError.noMatchingRegions(config.regions)
                }
            case .noBAM:
                throw ExtractionError.noMatchingRegions(config.regions)
            default:
                useFallback = false
                if !matchResult.unmatchedRegions.isEmpty {
                    logger.warning(
                        "Some regions did not match: \(matchResult.unmatchedRegions.joined(separator: ", "), privacy: .public)"
                    )
                }
            }
        }

        progress?(0.3, "Extracting reads from BAM...")

        let sanitizedBaseName = ExtractionBundleNaming.sanitizeFilename(config.outputBaseName)
        let outputName = "\(sanitizedBaseName).fastq"
        let outputURL = config.outputDirectory.appendingPathComponent(outputName)

        if useFallback {
            if config.deduplicateReads {
                // Deduplicate fallback: samtools view -b -F 1024 -> temp BAM -> samtools fastq
                let fallbackTempDir = try ProjectTempDirectory.createFromContext(
                    prefix: "lungfish-bam-dedup-",
                    contextURL: config.outputDirectory
                )
                defer { try? fm.removeItem(at: fallbackTempDir) }

                let dedupBAM = fallbackTempDir.appendingPathComponent("dedup.bam")
                let dedupViewResult = try await toolRunner.run(
                    .samtools,
                    arguments: ["view", "-b", "-F", String(flagFilter), "-o", dedupBAM.path, config.bamURL.path],
                    timeout: AnalysisTimeLimit.launchTimeout
                )
                guard dedupViewResult.isSuccess else {
                    throw ExtractionError.samtoolsFailed(dedupViewResult.stderr)
                }
                try await convertBAMToFASTQSingleFile(inputBAM: dedupBAM, outputFASTQ: outputURL)
            } else {
                // Extract all reads from source BAM.
                try await convertBAMToFASTQSingleFile(inputBAM: config.bamURL, outputFASTQ: outputURL)
            }
        } else {
            // First extract matching regions to a temporary BAM
            let tempDir = try ProjectTempDirectory.createFromContext(
                prefix: "lungfish-bam-extract-",
                contextURL: config.outputDirectory
            )
            defer { try? fm.removeItem(at: tempDir) }

            let tempBAM = tempDir.appendingPathComponent("extracted.bam")

            let explicitConfig = BAMRegionExtractionConfig(
                bamURL: config.bamURL,
                indexURL: indexURL,
                decodingReferenceURL: config.decodingReferenceURL,
                regions: matchResult.matchedRegions,
                fallbackToAll: false,
                minMapQ: config.minMapQ,
                excludedFlags: config.excludedFlags ?? (config.deduplicateReads ? flagFilter : 0),
                readGroups: config.readGroups,
                outputDirectory: config.outputDirectory,
                outputBaseName: config.outputBaseName,
                deduplicateReads: config.deduplicateReads
            )
            let viewArgs = explicitConfig.explicitViewArguments(outputBAM: tempBAM, mergingOverlappingRegions: !matchResult.coordinateRegions.isEmpty)

            let viewResult = try await toolRunner.run(
                .samtools,
                arguments: viewArgs,
                timeout: AnalysisTimeLimit.launchTimeout
            )
            guard viewResult.isSuccess else {
                throw ExtractionError.samtoolsFailed(viewResult.stderr)
            }

            // Check if the intermediate BAM is empty (just a header, typically ~70 bytes).
            // This happens when the region matched a reference name but no reads aligned there.
            let tempBAMSize = (try? fm.attributesOfItem(atPath: tempBAM.path)[.size] as? Int64) ?? 0

            if tempBAMSize < 100 {
                throw ExtractionError.emptyExtraction
            } else {
                progress?(0.6, "Converting BAM to FASTQ...")

                try await convertBAMToFASTQSingleFile(inputBAM: tempBAM, outputFASTQ: outputURL)
            }
        }

        // Verify non-empty output
        guard fm.fileExists(atPath: outputURL.path) else {
            throw ExtractionError.emptyExtraction
        }
        let attrs = try fm.attributesOfItem(atPath: outputURL.path)
        let fileSize = attrs[.size] as? UInt64 ?? 0
        if fileSize == 0 {
            throw ExtractionError.emptyExtraction
        }

        progress?(0.8, "Counting extracted reads...")

        let readCount = try await countReads(in: outputURL)

        guard readCount > 0 else {
            throw ExtractionError.emptyExtraction
        }

        progress?(1.0, "Extracted \(readCount) reads from BAM")
        logger.info(
            "BAM region extraction complete: \(readCount) reads, strategy=\(matchResult.strategy.rawValue, privacy: .public)"
        )

        return ExtractionResult(
            fastqURLs: [outputURL],
            readCount: readCount,
            pairedEnd: false
        )
    }

    // MARK: - Extract from Database

    /// Extracts reads from an NAO-MGS SQLite database by tax ID and/or accession.
    ///
    /// Queries the `virus_hits` table directly for read sequences and quality scores,
    /// then writes them as a FASTQ file. This avoids requiring the original source
    /// FASTQ when the database already stores complete read data.
    ///
    /// - Parameters:
    ///   - config: Configuration specifying the database, filters, and output location.
    ///   - progress: Optional callback reporting progress as `(fraction, message)`.
    /// - Returns: An ``ExtractionResult`` with the output FASTQ URL and read count.
    /// - Throws: ``ExtractionError`` on database errors, validation failure, or empty output.
    public func extractFromDatabase(
        config: DatabaseExtractionConfig,
        progress: (@Sendable (Double, String) -> Void)? = nil
    ) async throws -> ExtractionResult {
        let fm = FileManager.default

        guard fm.fileExists(atPath: config.databaseURL.path) else {
            throw ExtractionError.databaseQueryFailed("Database file not found: \(config.databaseURL.lastPathComponent)")
        }

        try fm.createDirectory(at: config.outputDirectory, withIntermediateDirectories: true)

        progress?(0.1, "Opening database...")

        // Open the database and query reads
        let database: NaoMgsDatabase
        do {
            database = try NaoMgsDatabase(at: config.databaseURL)
        } catch {
            throw ExtractionError.databaseQueryFailed("Failed to open database: \(error.localizedDescription)")
        }

        progress?(0.2, "Querying reads from database...")

        // Determine which sample to query — use config.sampleId or find the first sample
        let sampleId: String
        if let configSample = config.sampleId {
            sampleId = configSample
        } else {
            let samples = try database.fetchSamples()
            guard let first = samples.first else {
                throw ExtractionError.databaseQueryFailed("No samples found in database")
            }
            sampleId = first.sample
        }

        // Collect reads from the database matching tax IDs and/or accessions
        var allReads: [(seqId: String, sequence: String, quality: String)] = []
        var seenReadIDs = Set<String>()
        let maxReads = config.maxReads ?? Int.max

        // Query by tax IDs
        if !config.taxIds.isEmpty {
            for taxId in config.taxIds {
                if allReads.count >= maxReads { break }

                do {
                    // Get accession summaries for this taxon so we can fetch reads per accession
                    let accSummaries = try database.fetchAccessionSummaries(sample: sampleId, taxId: taxId)

                    for summary in accSummaries {
                        if allReads.count >= maxReads { break }

                        let remaining = maxReads - allReads.count
                        let reads = try database.fetchReadsForAccession(
                            sample: sampleId,
                            taxId: taxId,
                            accession: summary.accession,
                            maxReads: remaining
                        )

                        for read in reads {
                            guard allReads.count < maxReads else { break }
                            if seenReadIDs.insert(read.name).inserted {
                                // Reconstruct quality string from UInt8 array
                                let qualStr = String(read.qualities.map { Character(Unicode.Scalar(UInt32($0) + 33) ?? Unicode.Scalar(33)) })
                                allReads.append((seqId: read.name, sequence: read.sequence, quality: qualStr))
                            }
                        }
                    }
                } catch NaoMgsDatabaseError.queryFailed(let reason) {
                    // A failed query is an error and never an empty result (BIO 4). The words carry no colon (UX 7).
                    let message = reason.replacingOccurrences(of: ":", with: "")
                    logger.error("Failed to query tax ID \(taxId): \(reason, privacy: .public)")
                    throw ExtractionError.databaseQueryFailed("Tax ID \(taxId) could not be read (\(message))")
                }
            }
        }

        // Query by accessions (if specified and we haven't hit the limit)
        if !config.accessions.isEmpty && allReads.count < maxReads {
            // For accession-based queries, we need to find which taxIds contain these accessions.
            // Fetch taxon summaries, then check which have matching accessions.
            let taxonRows = try database.fetchTaxonSummaryRows(samples: [sampleId])

            for row in taxonRows {
                if allReads.count >= maxReads { break }

                for accession in config.accessions {
                    if allReads.count >= maxReads { break }

                    let remaining = maxReads - allReads.count
                    do {
                        let reads = try database.fetchReadsForAccession(
                            sample: sampleId,
                            taxId: row.taxId,
                            accession: accession,
                            maxReads: remaining
                        )

                        for read in reads {
                            guard allReads.count < maxReads else { break }
                            if seenReadIDs.insert(read.name).inserted {
                                let qualStr = String(read.qualities.map { Character(Unicode.Scalar(UInt32($0) + 33) ?? Unicode.Scalar(33)) })
                                allReads.append((seqId: read.name, sequence: read.sequence, quality: qualStr))
                            }
                        }
                    } catch {
                        // Accession may not exist under this taxon — silently skip
                        continue
                    }
                }
            }
        }

        guard !allReads.isEmpty else {
            throw ExtractionError.emptyExtraction
        }

        progress?(0.6, "Writing \(allReads.count) reads to FASTQ...")

        // Write reads to FASTQ file
        let sanitizedBaseName = ExtractionBundleNaming.sanitizeFilename(config.outputBaseName)
        let outputName = "\(sanitizedBaseName).fastq"
        let outputURL = config.outputDirectory.appendingPathComponent(outputName)

        var fastqContent = ""
        fastqContent.reserveCapacity(allReads.count * 300) // rough estimate
        for read in allReads {
            fastqContent += "@\(read.seqId)\n"
            fastqContent += "\(read.sequence)\n"
            fastqContent += "+\n"
            fastqContent += "\(read.quality)\n"
        }

        try fastqContent.write(to: outputURL, atomically: true, encoding: .utf8)

        progress?(1.0, "Extracted \(allReads.count) reads from database")
        logger.info("Database extraction complete: \(allReads.count) reads from \(config.databaseURL.lastPathComponent, privacy: .public)")

        return ExtractionResult(
            fastqURLs: [outputURL],
            readCount: allReads.count,
            pairedEnd: false
        )
    }

    // MARK: - Bundle Creation

    /// Packages extracted FASTQ file(s) into a `.lungfishfastq` bundle with provenance metadata.
    ///
    /// The bundle is created in ``outputDirectory`` with a name derived from the
    /// source and selection descriptors via ``ExtractionBundleNaming``.
    ///
    /// - Parameters:
    ///   - result: The extraction result containing FASTQ file URLs.
    ///   - metadata: Provenance metadata to write into the bundle.
    ///   - outputDirectory: The directory in which to create the bundle.
    /// - Returns: The URL of the created `.lungfishfastq` bundle directory.
    /// - Throws: ``ExtractionError/bundleCreationFailed(_:)`` on filesystem errors.
    /// - Parameters:
    ///   - result: The extraction result containing FASTQ file(s).
    ///   - sourceName: Human-readable source name (e.g., "SRR35520572") for bundle naming.
    ///   - selectionDescription: What was selected (e.g., "Human_coronavirus_OC43") for bundle naming.
    ///   - metadata: Provenance metadata for the extraction.
    ///   - outputDirectory: Parent directory where the bundle will be created.
    public func createBundle(
        from result: ExtractionResult,
        sourceName: String,
        selectionDescription: String,
        metadata: ExtractionMetadata,
        in outputDirectory: URL, runClock: ProvenanceRunClock? = nil
    ) throws -> URL {
        var prepared = try prepareExtraction(
            from: result, sourceName: sourceName, selectionDescription: selectionDescription,
            metadata: metadata, in: outputDirectory, runClock: runClock
        )
        do { try prepared.stage.publish() } catch { try prepared.stage.restore(after: error) }
        let destination = prepared.record.destination
        logger.info("Created extraction bundle: \(destination.lastPathComponent, privacy: .public)")
        return destination
    }

    func prepareExtraction(
        from result: ExtractionResult, sourceName: String, selectionDescription: String,
        metadata: ExtractionMetadata, in outputDirectory: URL, runClock: ProvenanceRunClock?
    ) throws -> (stage: StagedReadExtractionBundle, record: ExtractionBundleRecording) {
        let destination = try Self.availableBundleURL(
            sourceName: sourceName, selectionDescription: selectionDescription, in: outputDirectory
        )
        var stage = try StagedReadExtractionBundle(destination: destination)
        do {
            try stage.movePayloads(result.fastqURLs)
            let payloads = try prepareBundle(
                from: result, metadata: metadata, in: stage.directory,
                destination: destination, runClock: runClock
            )
            return (stage, ExtractionBundleRecording(
                directory: stage.directory, destination: destination, payloads: payloads
            ))
        } catch {
            try stage.restore(after: error)
        }
    }

    // All fallible work precedes the exclusive rename. Only descriptors name the public destination.
    private func prepareBundle(
        from result: ExtractionResult, metadata: ExtractionMetadata, in bundleURL: URL,
        destination: URL, runClock: ProvenanceRunClock?
    ) throws -> [FileRecord] {
        // Write extraction-metadata.json (provenance)
        let metadataURL = bundleURL.appendingPathComponent("extraction-metadata.json")
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let metadataData = try encoder.encode(metadata)
            try metadataData.write(to: metadataURL, options: .withoutOverwriting)
        } catch {
            throw ExtractionError.bundleCreationFailed(
                "Could not write extraction metadata: \(error.localizedDescription)"
            )
        }

        let payloads: [FileRecord]
        do {
            payloads = try writeExtractionProvenance(
                bundleURL: bundleURL, destination: destination,
                payloadURLs: result.fastqURLs.map { bundleURL.appendingPathComponent($0.lastPathComponent) },
                metadataURL: metadataURL,
                metadata: metadata,
                readCount: result.readCount, runClock: runClock
            )
        } catch {
            throw ExtractionError.bundleCreationFailed(
                "Could not write extraction provenance: \(error.localizedDescription)"
            )
        }

        // Write PersistedFASTQMetadata for the primary FASTQ
        if let primaryFASTQ = result.fastqURLs.first {
            let movedPrimaryName = primaryFASTQ.lastPathComponent
            let movedPrimaryURL = bundleURL.appendingPathComponent(movedPrimaryName)

            var persistedMeta = PersistedFASTQMetadata()
            persistedMeta.downloadSource = "read-extraction"
            persistedMeta.downloadDate = metadata.extractionDate
            persistedMeta.ingestion = IngestionMetadata(
                isCompressed: movedPrimaryName.hasSuffix(".gz"),
                pairingMode: result.pairingMode,
                originalFilenames: result.fastqURLs.map(\.lastPathComponent),
                ingestionDate: metadata.extractionDate
            )
            try FASTQMetadataStore.write(persistedMeta, for: movedPrimaryURL)
        }

        // A FASTA payload is not discoverable by FASTQBundle's physical-file
        // scan, so record a derived manifest pointing at it. Without this the
        // bundle appears in the sidebar but cannot be opened.
        if let primary = result.fastqURLs.first,
           SequenceFormat.from(url: primary) == .fasta {
            let fastaFilename = primary.lastPathComponent
            let manifest = FASTQDerivedBundleManifest(
                name: destination.deletingPathExtension().lastPathComponent,
                parentBundleRelativePath: ".",
                rootBundleRelativePath: ".",
                rootFASTQFilename: fastaFilename,
                payload: .fullFASTA(fastaFilename: fastaFilename),
                lineage: [],
                operation: FASTQDerivativeOperation(
                    kind: .searchText,
                    query: "classifier-read-extraction"
                ),
                cachedStatistics: try FASTQDatasetStatistics.measuringFASTA(
                    at: bundleURL.appendingPathComponent(fastaFilename)
                ),
                pairingMode: nil,
                sequenceFormat: .fasta
            )
            do {
                try FASTQBundle.saveDerivedManifest(manifest, in: bundleURL)
            } catch {
                throw ExtractionError.bundleCreationFailed(
                    "Could not write derived bundle manifest: \(error.localizedDescription)"
                )
            }
        }
        return payloads
    }

    private func writeExtractionProvenance(
        bundleURL: URL,
        destination: URL,
        payloadURLs: [URL],
        metadataURL: URL,
        metadata: ExtractionMetadata,
        readCount: Int, runClock: ProvenanceRunClock?
    ) throws -> [FileRecord] {
        let commandString = metadata.parameters["reproducibleCommand"]
        let command = commandString.map { ["sh", "-lc", $0] }
            ?? [CLICommandIdentity.executableName, "extract", "reads", "--by-classifier"]
        let reproducibleCommand = commandString ?? command.map(shellEscape).joined(separator: " ")
        let sourceURLs = metadata.sourceURLs
        let inputRecords: [FileRecord]
        if !sourceURLs.isEmpty {
            inputRecords = sourceURLs.map { ProvenanceRecorder.fileOrDirectoryRecord(url: $0, role: .input) }
        } else if let resultPath = metadata.parameters["resultPath"] {
            inputRecords = [
                ProvenanceRecorder.fileOrDirectoryRecord(url: URL(fileURLWithPath: resultPath), role: .input)
            ]
        } else {
            inputRecords = []
        }
        let outputRecords = try (payloadURLs + [metadataURL]).map { staged in
            let format: FileFormat = staged == metadataURL ? .json : extractionFormat(for: staged)
            let record = ProvenanceRecorder.fileRecord(url: staged, format: format, role: .output)
            guard record.sha256 != nil, record.sizeBytes != nil else { throw CocoaError(.fileReadUnknown) }
            return FileRecord(
                path: destination.appendingPathComponent(staged.lastPathComponent).path,
                sha256: record.sha256, sizeBytes: record.sizeBytes, format: format, role: .output
            )
        }
        let parameters = metadata.parameters.reduce(into: [String: ParameterValue]()) { partialResult, entry in
            partialResult[entry.key] = .string(entry.value)
        }
        let startedAt = runClock?.startedAt ?? metadata.extractionDate, completedAt = runClock?.now ?? Date()
        let inputs = inputRecords.map { ProvenanceFileDescriptor(fileRecord: $0) }
        let outputs = outputRecords.map { ProvenanceFileDescriptor(fileRecord: $0) }
        let wallTime = completedAt.timeIntervalSince(startedAt)
        let step = ProvenanceStep(
            toolName: metadata.toolName,
            toolVersion: WorkflowRun.currentAppVersion,
            argv: command,
            reproducibleCommand: reproducibleCommand,
            inputs: inputs,
            outputs: outputs,
            exitStatus: 0,
            wallTimeSeconds: wallTime,
            startedAt: startedAt,
            completedAt: completedAt
        )
        let outputFormat = payloadURLs.first.map { extractionFormat(for: $0).rawValue } ?? FileFormat.unknown.rawValue
        let envelope = ProvenanceEnvelope(
            createdAt: startedAt,
            workflowName: "Classifier Read Extraction",
            workflowVersion: WorkflowRun.currentAppVersion,
            toolName: metadata.toolName,
            toolVersion: WorkflowRun.currentAppVersion,
            tool: ProvenanceToolIdentity(name: metadata.toolName, version: WorkflowRun.currentAppVersion, kind: "app"),
            argv: command,
            reproducibleCommand: reproducibleCommand,
            options: ProvenanceOptions(
                explicit: parameters,
                resolvedDefaults: [
                    "readCount": .integer(readCount),
                    "sourceCount": .integer(inputRecords.count),
                    "outputFormat": .string(outputFormat),
                ]
            ),
            runtimeIdentity: ProvenanceRuntimeIdentity(),
            files: deduplicated(inputs + outputs),
            output: outputs.first,
            outputs: outputs,
            steps: [step],
            wallTimeSeconds: wallTime,
            exitStatus: 0
        )
        try ProvenanceWriter().write(envelope, to: bundleURL, bundleLayoutRoot: destination)
        // The command records the payloads, without the service's trailing metadata descriptor.
        return outputRecords.prefix(payloadURLs.count).map { output in
            FileRecord(
                path: output.path, sha256: output.sha256, sizeBytes: output.sizeBytes,
                format: FileFormat.inferred(fromPath: output.path), role: .output
            )
        }
    }

    private func extractionFormat(for url: URL) -> FileFormat {
        switch url.pathExtension.lowercased() {
        case "fa", "fasta", "fna":
            return .fasta
        case "fq", "fastq":
            return .fastq
        case "gz":
            let stemExtension = url.deletingPathExtension().pathExtension.lowercased()
            return ["fq", "fastq"].contains(stemExtension) ? .fastq : .unknown
        default:
            return .unknown
        }
    }

    private func deduplicated(_ descriptors: [ProvenanceFileDescriptor]) -> [ProvenanceFileDescriptor] {
        var seen = Set<String>()
        var result: [ProvenanceFileDescriptor] = []
        for descriptor in descriptors {
            let key = "\(descriptor.role.rawValue)\u{0}\(descriptor.path)"
            if seen.insert(key).inserted {
                result.append(descriptor)
            }
        }
        return result
    }

    // MARK: - Private Helpers

    /// Converts a BAM file into a single FASTQ by collecting all read classes.
    ///
    /// `samtools fastq -o` only writes READ1/READ2 and can silently drop unpaired
    /// READ_OTHER records (common in single-end metagenomics BAMs). We route
    /// READ_OTHER/READ1/READ2/singletons to separate temporary files and merge them.
    ///
    /// Delegates to the shared ``convertBAMToSingleFASTQ(...)`` helper so the
    /// 4-file-split logic has exactly one implementation across
    /// ``ReadExtractionService`` and ``ClassifierReadResolver``.
    private func convertBAMToFASTQSingleFile(inputBAM: URL, outputFASTQ: URL) async throws {
        let fm = FileManager.default
        let tempDir = try ProjectTempDirectory.createFromContext(
            prefix: "lungfish-fastq-merge-",
            contextURL: outputFASTQ.deletingLastPathComponent()
        )
        defer { try? fm.removeItem(at: tempDir) }

        do {
            try await convertBAMToSingleFASTQ(
                inputBAM: inputBAM,
                outputFASTQ: outputFASTQ,
                tempDir: tempDir,
                sidecarPrefix: "reads",
                // Preserve samtools fastq's historical default (0x900 = exclude
                // secondary + supplementary) for the service path. The upstream
                // `samtools view -b -F <flagFilter>` already applied the caller's
                // duplicate/QC filter, so this `-F` only controls the fastq step.
                flagFilter: 0x900,
                timeout: AnalysisTimeLimit.launchTimeout,
                toolRunner: toolRunner
            )
        } catch BAMToFASTQConversionError.samtoolsFailed(let stderr) {
            throw ExtractionError.samtoolsFailed(stderr)
        }
    }

    /// Counts reads in a FASTQ file via `seqkit stats -T`.
    ///
    /// Parses the tab-separated output to extract the `num_seqs` column.
    ///
    /// - Parameter url: URL of the FASTQ file.
    /// - Returns: The number of reads in the file.
    private func countReads(in url: URL) async throws -> Int {
        let result = try await toolRunner.run(
            .seqkit,
            arguments: ["stats", "-T", url.path],
            timeout: AnalysisTimeLimit.launchTimeout
        )

        guard result.isSuccess else {
            logger.warning("seqkit stats failed: \(result.stderr, privacy: .public)")
            return 0
        }

        // Parse tab-separated output: file\tformat\ttype\tnum_seqs\t...
        let lines = result.stdout.components(separatedBy: "\n")
        guard lines.count >= 2 else { return 0 }

        let headerFields = lines[0].components(separatedBy: "\t")
        let dataFields = lines[1].components(separatedBy: "\t")

        // Find the num_seqs column index
        if let numSeqsIndex = headerFields.firstIndex(of: "num_seqs"),
           numSeqsIndex < dataFields.count {
            let rawValue = dataFields[numSeqsIndex].replacingOccurrences(of: ",", with: "")
            return Int(rawValue) ?? 0
        }

        return 0
    }
}

// MARK: - Mapping Annotation Region Helpers

public extension ReadExtractionService {
    static func samtoolsRegions(for annotation: SequenceAnnotation) -> [String] {
        guard let chromosome = annotation.chromosome else { return [] }
        let blocks = canonicalBlocks(for: annotation.intervals)
        return blocks.map { block in
            "\(chromosome):\(block.start + 1)-\(block.end)"
        }
    }

    static func samtoolsRegion(
        chromosome: String,
        interval: AnnotationInterval
    ) -> String {
        "\(chromosome):\(interval.start + 1)-\(interval.end)"
    }

    static func canonicalBlocks(for intervals: [AnnotationInterval]) -> [AnnotationInterval] {
        let sorted = intervals
            .filter { $0.length > 0 }
            .sorted()
        guard let first = sorted.first else { return [] }

        var merged: [AnnotationInterval] = []
        var currentStart = first.start
        var currentEnd = first.end

        for interval in sorted.dropFirst() {
            if interval.start <= currentEnd {
                currentEnd = max(currentEnd, interval.end)
            } else {
                merged.append(AnnotationInterval(start: currentStart, end: currentEnd))
                currentStart = interval.start
                currentEnd = interval.end
            }
        }

        merged.append(AnnotationInterval(start: currentStart, end: currentEnd))
        return merged
    }
}
