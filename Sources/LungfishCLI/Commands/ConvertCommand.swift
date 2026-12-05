// ConvertCommand.swift - Format conversion command
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow

/// Convert between sequence file formats
struct ConvertCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "convert",
        abstract: "Convert between sequence file formats",
        discussion: """
            Convert sequences between FASTA, GenBank, GFF3, and other formats.
            Format is auto-detected from input file extension or can be specified.
            Input and output must be different files; in-place, symlink and hard-link aliases are rejected.
            Several inputs are written to one output, in the order given. --compress writes the output as gzip or zstd under the --to name as given, and publishes it only when the compressed file is whole.

            Examples:
              lungfish-cli convert input.gb --to output.fa --to-format fasta
              lungfish-cli convert input.fasta --to output.gb --to-format genbank
              lungfish-cli convert first.fa second.fa --to both.fa.gz --compress gzip
            """
    )

    @Argument(help: "Input file paths. Several inputs are written to one output, in the order given")
    var inputs: [String]

    @Option(
        name: .customLong("to-format"),
        help: "Output format: fasta, genbank, gff3, fastq"
    )
    var toFormat: String = "fasta"

    @Option(
        name: .customLong("to"),
        help: "Output file path (required)"
    )
    var outputFile: String

    @Flag(
        name: .customLong("include-annotations"),
        help: "Include annotations in output (if supported)"
    )
    var includeAnnotations: Bool = false

    @Flag(
        name: .customLong("force"),
        help: "Overwrite existing output file"
    )
    var force: Bool = false

    @Option(
        name: .customLong("compress"),
        help: "Compress the output with gzip or zstd (the --to name is used as given)"
    )
    var compress: ConvertCompression?

    @OptionGroup var globalOptions: GlobalOptions

    /// The words a cancelled run prints, unless `--quiet` is given.
    static let cancelledMessage = "Conversion cancelled. Nothing was published."

    /// Runs the conversion with SIGTERM, which is the Import Center's Cancel, turned into a cancel of its task
    /// (review A49-M3, fix F3). The checkpoints of the task reach the rollback of the publication transaction and
    /// the `defer` blocks that remove the stage entries, so a cancel keeps the earlier output and leaves no
    /// recovery folder in the temporary folder. A cancelled run exits 125. `convert` is a result leaf, so standard
    /// output holds the JSON result alone and a cancel prints no event line.
    func run() async throws {
        let pendingCancel = PendingTaskCancel<Result<Void, any Error>>()
        let termination = SIGTERMCancellation(cancelling: pendingCancel, secondSignalEndsProcess: true)
        let command = self
        let task = Task { () -> Result<Void, any Error> in
            do {
                try await command.convert()
                return .success(())
            } catch {
                // A tool stopped by the cancel fails with its own error, which is the cancel. A rollback that
                // could not restore keeps its error, which names the recovery folder.
                let restoreFailed = error is ScientificPublicationRecoveryRequired
                return .failure(Task.isCancelled && !restoreFailed ? CancellationError() : error)
            }
        }
        pendingCancel.attach(task)
        let outcome = await task.value
        termination.end()
        guard case .failure(let error) = outcome else { return }
        guard error is CancellationError else { throw error }
        if !globalOptions.quiet {
            printHumanLine(Self.cancelledMessage, eventsOn: globalOptions.outputFormat == .json)
        }
        throw CLIExitCode.cancelled.exitCode
    }

    /// The conversion, which `run()` runs as a task that a SIGTERM can cancel.
    private func convert() async throws {
        let runClock = ProvenanceRunClock()
        let formatter = TerminalFormatter(useColors: globalOptions.useColors)

        // Validate every input file exists
        for path in inputs where !FileManager.default.fileExists(atPath: path) {
            throw CLIError.inputFileNotFound(path: path)
        }
        // Refuse an input with no sequence before any input is read, in the words of the app's own refusal
        // "No sequences found in selected files." (2.13 row CONVERT-EMPTY-INPUT), so nothing is published.
        for path in inputs {
            let inputURL = URL(fileURLWithPath: path)
            if try Self.holdsOnlyWhiteSpace(inputURL) {
                throw CLIError.conversionFailed(reason: "No sequences found in \(inputURL.lastPathComponent).")
            }
        }

        let inputURLs = inputs.map { URL(fileURLWithPath: $0) }
        let outputURL = URL(fileURLWithPath: outputFile)
        let outputAlreadyExists = FileManager.default.fileExists(atPath: outputFile)
        if outputAlreadyExists, !force {
            throw CLIError.outputWriteFailed(
                path: outputFile,
                reason: OutputOptions.alreadyExistsWords(nil)  // The error names the path, so the words do not.
            )
        }
        let outputIdentity = try? FileManager.default.attributesOfItem(atPath: outputURL.resolvingSymlinksInPath().path)
        for inputURL in inputURLs {
            let inputIdentity = try FileManager.default.attributesOfItem(atPath: inputURL.resolvingSymlinksInPath().path)
            let sameInode = outputIdentity != nil
                && (inputIdentity[.systemNumber] as? NSNumber) == (outputIdentity?[.systemNumber] as? NSNumber)
                && (inputIdentity[.systemFileNumber] as? NSNumber) == (outputIdentity?[.systemFileNumber] as? NSNumber)
            guard inputURL.canonicalFilePath != outputURL.canonicalFilePath,
                  !sameInode else {
                throw CLIError.outputWriteFailed(path: outputFile,
                    reason: "Input and output must be different files. In-place, symlink and hard-link aliases are not supported.")
            }
        }

        // Show progress. Under `--format json` the text goes to standard error, so standard output
        // holds the JSON result alone (2.6 row 213).
        if !globalOptions.quiet {
            let source = inputURLs.count == 1 ? inputURLs[0].lastPathComponent : "\(inputURLs.count) files"
            printHumanLine(
                formatter.info("Converting \(source) to \(toFormat.uppercased())..."),
                eventsOn: globalOptions.outputFormat == .json
            )
        }

        // Read every input in the order given. Each keeps its own annotations beside its sequences.
        var sourced: [(sequence: Sequence, annotations: [SequenceAnnotation])] = []
        var allAnnotations: [SequenceAnnotation] = []
        var provenanceInputs: [FileRecord] = []
        var inputFormats: [String] = []
        var leftOut: [AnnotationDatabase.LeftOutTrack] = []
        // A FASTA or FASTQ file never holds annotations, so no track is missing from it. The app adds
        // `--include-annotations` to every bundle export, so `convert` reads the databases for these formats too and
        // names no track for them: not in the message, on standard error, in the record or in the JSON.
        let writesAnnotations = ["genbank", "gb", "gff3", "gff"].contains(toFormat.lowercased())
        for (position, inputURL) in inputURLs.enumerated() {
            let read = try await readInput(inputURL)
            provenanceInputs += read.records
            if writesAnnotations {
                // Two bundles can each lack a track of one name, so with several inputs each name carries its bundle.
                let bundleName = inputURL.deletingPathExtension().lastPathComponent
                leftOut += inputURLs.count > 1 ? read.leftOut.map { $0.named(inBundle: bundleName) } : read.leftOut
            }
            if !inputFormats.contains(read.format) { inputFormats.append(read.format) }
            let readAnnotations = read.annotations.map { Self.withInputTrackTag($0, input: position) }
            sourced += read.sequences.map { ($0, readAnnotations) }
            allAnnotations += readAnnotations
        }
        let sequences = sourced.map(\.sequence)
        let annotations = allAnnotations
        let ext = inputFormats.joined(separator: ",")

        // Validate the output format (and any format-specific preconditions,
        // e.g. GFF3 needing non-empty annotations) BEFORE touching the
        // existing --to file. This is the validation half of the
        // R3-R3H-7 fix: everything that can still fail must fail before any
        // destructive removeItem happens.
        let normalizedToFormat = toFormat.lowercased()
        switch normalizedToFormat {
        case "fasta", "fa", "genbank", "gb", "fastq", "fq":
            break
        case "gff3", "gff":
            guard !annotations.isEmpty else {
                // CONVERT-GFF3-ALL-MISSING-WORDS. A bundle whose listed databases could none be read has annotations, so
                // name the tracks and say none could be read, in the words of `bundle export-gff3`.
                guard leftOut.isEmpty else {
                    let source = inputURLs.count == 1
                        ? inputURLs[0].deletingPathExtension().lastPathComponent : "\(inputURLs.count) files"
                    throw CLIError.conversionFailed(
                        reason: AnnotationDatabase.LeftOutWords.noneCouldBeRead(sourceName: source, leftOut)
                    )
                }
                throw CLIError.conversionFailed(reason: "No annotations to write to GFF3")
            }
        default:
            throw CLIError.unsupportedFormat(format: toFormat)
        }

        let outputDirectory = outputURL.deletingLastPathComponent()
        // The file that is published. Without --compress the writers below fill it. With --compress they write
        // export.<ext> in a stage folder, the name the app's export gave it, and the compressor turns that into
        // this file, so a gzip header names export.<ext> as it did.
        let publishedStageURL = outputDirectory.appendingPathComponent(".\(outputURL.lastPathComponent).\(UUID()).convert.tmp")
        defer { try? FileManager.default.removeItem(at: publishedStageURL) }
        let rawStageDirectory = outputDirectory.appendingPathComponent(
            ".\(outputURL.lastPathComponent).\(UUID()).convert.d", isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: rawStageDirectory) }
        let stagedOutputURL = compress == nil
            ? publishedStageURL
            : rawStageDirectory.appendingPathComponent("export.\(Self.exportExtension(normalizedToFormat))")
        if compress != nil {
            try FileManager.default.createDirectory(at: rawStageDirectory, withIntermediateDirectories: true)
        }
        let rootArtifacts = ProvenancePublicationArtifacts.bundleRootArtifacts(for: outputDirectory)
        let fileArtifacts = ProvenancePublicationArtifacts.fileSidecarArtifacts(for: outputURL)
        let publication = try ScientificFilePublicationTransaction(
            protectedURLs: [outputURL] + rootArtifacts + fileArtifacts,
            fileDestinations: [outputURL] + Array(rootArtifacts.prefix(3)) + fileArtifacts)
        do {
        // Write output
        switch normalizedToFormat {
        case "fasta", "fa":
            let writer = FASTAWriter(url: stagedOutputURL)
            try writer.write(sequences)

        case "genbank", "gb":
            let writer = GenBankWriter(url: stagedOutputURL)
            let records = sourced.map { seq, sourceAnnotations in
                GenBankRecord(
                    sequence: seq,
                    annotations: includeAnnotations
                        ? sourceAnnotations.filter { $0.chromosome == seq.name }.map(Self.withoutTrackTag)
                        : [],
                    locus: LocusInfo(
                        name: seq.name,
                        length: seq.length,
                        moleculeType: seq.alphabet == .dna ? .dna : (seq.alphabet == .rna ? .rna : .protein),
                        topology: seq.isCircular ? .circular : .linear,
                        division: nil,
                        date: Self.currentDateString()
                    ),
                    definition: seq.description,
                    accession: nil,
                    version: nil,
                    // GFF3-GENBANK-FILE-HAS-NO-LOSS-MARK. A file that leaves a track out says so in a COMMENT line of each record.
                    recordFields: AnnotationGFF3Export.lossMarkText(leftOut, step: "convert")
                        .map { [GenBankRecordField(key: "COMMENT", value: $0, ordinal: 0)] } ?? []
                )
            }
            try writer.write(records)

        case "fastq", "fq":
            // Convert Sequence to FASTQRecord with default high quality scores
            let fastqRecords = sequences.map { seq in
                FASTQRecord(
                    identifier: seq.name,
                    description: seq.description,
                    sequence: seq.asString(),
                    qualityString: String(repeating: "I", count: seq.length),  // Q40 quality
                    encoding: .phred33
                )
            }
            try FASTQWriter.write(fastqRecords, to: stagedOutputURL)

        case "gff3", "gff":
            try await GFF3Writer.write(annotations, to: stagedOutputURL)
            try AnnotationGFF3Export.addLossMark(AnnotationGFF3Export.lossMarkText(leftOut, step: "convert"), toGFF3: stagedOutputURL)

        default:
            // Unreachable: normalizedToFormat was already validated above.
            throw CLIError.unsupportedFormat(format: toFormat)
        }
        var compressionReceipt: SequenceExportCompressor.Receipt?
        var compressionSeconds: TimeInterval = 0
        if let compress {
            let compressStartedAt = runClock.now
            compressionReceipt = try await SequenceExportCompressor.compress(
                source: stagedOutputURL, to: publishedStageURL, kind: compress.kind
            )
            compressionSeconds = runClock.now.timeIntervalSince(compressStartedAt)
        }
        let completedAt = runClock.now
        try Task.checkCancellation()
        try publication.publish(stagedURL: publishedStageURL, to: outputURL, replacingExisting: force)

        var recordedParameters: [String: ParameterValue] = [
            "input": .file(inputURLs[0]),
            "output": .file(outputURL),
            "inputFormat": .string(ext),
            "toFormat": .string(toFormat),
            "includeAnnotations": .boolean(includeAnnotations),
            "force": .boolean(force),
            "sequenceCount": .integer(sequences.count),
            "annotationCount": .integer(includeAnnotations ? annotations.count : 0)
        ]
        if inputURLs.count > 1 {
            recordedParameters["inputs"] = .array(inputURLs.map { .file($0) })
        }
        // ANNOT-EXPORT-MISSING-TRACK. Each listed track whose database could not be read, by name.
        if !leftOut.isEmpty {
            recordedParameters[AnnotationDatabase.LeftOutWords.provenanceKey] = .array(leftOut.map { .string($0.name) })
        }
        if let compress {
            recordedParameters["compress"] = .string(compress.rawValue)
        }
        try await CLIProvenanceSupport.recordSingleStepRun(
            name: "lungfish convert",
            parameters: recordedParameters,
            defaults: [
                "toFormat": .string("fasta"),
                "includeAnnotations": .boolean(false),
                "force": .boolean(false)
            ],
            resolved: recordedParameters,
            toolName: "lungfish convert",
            toolVersion: LungfishCLI.configuration.version,
            command: provenanceCommand(inputURLs: inputURLs, outputURL: outputURL),
            extraSteps: compressionReceipt.map {
                [SequenceExportCompressor.provenanceStep(for: $0, wallTimeSeconds: compressionSeconds)]
            } ?? [],
            inputs: provenanceInputs,
            outputs: [
                ProvenanceRecorder.fileRecord(url: outputURL, role: .output)
            ],
            consumedInputSnapshotPaths: Set(provenanceInputs.map { URL(fileURLWithPath: $0.path).canonicalFilePath }),
            exitCode: 0,
            wallTime: completedAt.timeIntervalSince(runClock.startedAt),
            stderr: nil,
            status: .completed,
            outputDirectory: outputDirectory,
            publicationArtifactDidWrite: { try publication.observe($0) }
        )
        try Task.checkCancellation()
        publication.commit()
        } catch {
            try publication.rollback(after: error)
        }

        AnnotationDatabase.LeftOutWords.writeStandardErrorLines(leftOut, notIn: "file")
        // Success message, on standard error under `--format json`
        if !globalOptions.quiet {
            printHumanLine(
                formatter.success(AnnotationDatabase.LeftOutWords.message(
                    "Converted \(sequences.count) sequence(s) to \(outputURL.lastPathComponent)",
                    leftOut: leftOut, notIn: "file", step: "convert"
                )),
                eventsOn: globalOptions.outputFormat == .json
            )
        }

        // JSON output
        if globalOptions.outputFormat == .json {
            let result = ConvertResult(
                inputFile: inputs[0],
                outputFile: outputFile,
                inputFormat: ext,
                outputFormat: toFormat,
                sequenceCount: sequences.count,
                annotationCount: includeAnnotations ? annotations.count : 0,
                inputFiles: inputs.count > 1 ? inputs : nil,
                compression: compress?.rawValue,
                leftOutTracks: leftOut.isEmpty ? nil : leftOut
            )
            let handler = JSONOutputHandler()
            handler.writeData(result, label: nil)
        }
    }

    /// Reads one input by its extension. The record names the files it read, and they are checked again after
    /// the read, so an input that changed while it was read fails the conversion.
    private func readInput(_ inputURL: URL) async throws -> (
        format: String, sequences: [Sequence], annotations: [SequenceAnnotation], records: [FileRecord],
        leftOut: [AnnotationDatabase.LeftOutTrack]
    ) {
        // Strip .gz extension for format detection
        var detectURL = inputURL
        if detectURL.pathExtension.lowercased() == "gz" {
            detectURL = detectURL.deletingPathExtension()
        }
        let ext = detectURL.pathExtension.lowercased()
        let provenanceInputs = try Self.provenanceInputFiles(inputURL: inputURL, inputFormat: ext,
            includeAnnotations: includeAnnotations)
        let sequences: [Sequence]
        let annotations: [SequenceAnnotation]
        var leftOut: [AnnotationDatabase.LeftOutTrack] = []
        switch ext {
        case "fa", "fasta", "fna", "faa":
            let reader = try FASTAReader(url: inputURL)
            sequences = try await reader.readAll()
            annotations = []

        case "gb", "gbk", "genbank", "gbff":
            // GENBANK-STRICT-READ-STOPS-ON-ONE-FEATURE. A feature whose location cannot be read is left out, as the
            // bundle import leaves it out, with one warning on standard error, and the other features are written.
            let recovery = try await GenBankReader(url: inputURL).readAllRecoveringAnnotations()
            for warning in recovery.warnings {
                FileHandle.standardError.write(Data("Warning: \(Self.genBankWarningLine(warning))\n".utf8))
            }
            let records = recovery.records
            sequences = records.map { $0.sequence }
            annotations = records.flatMap { $0.annotations }

        case "fastq", "fq":
            let reader = FASTQReader()
            let fastqRecords = try await reader.readAll(from: inputURL)
            // Convert FASTQRecord to Sequence
            sequences = try fastqRecords.map { record in
                try Sequence(
                    name: record.identifier,
                    description: record.description,
                    alphabet: .dna,
                    bases: record.sequence
                )
            }
            annotations = []

        case "lungfishref":
            (sequences, annotations, leftOut) = try await Self.readReferenceBundle(
                inputURL,
                includeAnnotations: includeAnnotations
            )

        default:
            throw CLIError.formatDetectionFailed(path: inputURL.path)
        }

        let observedInputs = try Self.provenanceInputFiles(inputURL: inputURL, inputFormat: ext,
            includeAnnotations: includeAnnotations)
        guard observedInputs == provenanceInputs else {
            throw CLIError.conversionFailed(reason: "Input files changed while conversion was reading them; retry with a stable source.")
        }
        return (ext, sequences, annotations, provenanceInputs, leftOut)
    }

    /// The bytes that count as white space in an input: tab, line feed, vertical tab, form feed, carriage
    /// return and space.
    private static let whiteSpaceBytes: Set<UInt8> = [0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x20]

    /// Whether `url` is a file of no bytes or only white space, which holds no sequence in any format `convert`
    /// reads. A folder, such as a `.lungfishref` bundle, is not checked here. The read stops at the first byte
    /// that is not white space, so a file that holds a sequence costs one short read.
    static func holdsOnlyWhiteSpace(_ url: URL) throws -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            return false
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        while let chunk = try handle.read(upToCount: 1 << 16), !chunk.isEmpty {
            if chunk.contains(where: { !whiteSpaceBytes.contains($0) }) { return false }
        }
        return true
    }

    /// The extension of the text file the writers fill before it is compressed.
    private static func exportExtension(_ normalizedToFormat: String) -> String {
        switch normalizedToFormat {
        case "genbank", "gb": return "gb"
        case "fastq", "fq": return "fastq"
        case "gff3", "gff": return "gff3"
        default: return "fa"
        }
    }

    private static func currentDateString() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd-MMM-yyyy"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: Date()).uppercased()
    }

    private func provenanceCommand(inputURLs: [URL], outputURL: URL) -> [String] {
        var command = [CLICommandIdentity.executableName, "convert"]
        command += inputURLs.map(\.path)
        command += ["--to", outputURL.path, "--to-format", toFormat]
        // The order is the order of the app's `SequenceExportRoute.arguments`, so the argv of the record, the
        // command of the row and the run are one (review A49-M3, fix F4).
        if includeAnnotations {
            command.append("--include-annotations")
        }
        if let compress {
            command += ["--compress", compress.rawValue]
        }
        if force {
            command.append("--force")
        }
        if globalOptions.outputFormat == .json {
            command += ["--format", "json"]
        }
        if globalOptions.quiet {
            command.append("--quiet")
        }
        return command
    }

    /// A left-out GenBank feature's warning in the bundle import's form, `<message> [record R, feature T, location L,
    /// line N]`, where N is the line of the feature key counted from the record's LOCUS line.
    static func genBankWarningLine(_ warning: GenBankParseWarning) -> String {
        let context = [
            warning.recordIdentifier.map { "record \($0)" }, warning.recordFieldKey.map { "field \($0)" },
            warning.featureType.map { "feature \($0)" }, warning.sourceLocation.map { "location \($0)" },
            warning.lineNumber.map { "line \($0)" },
        ].compactMap { $0 }
        return context.isEmpty ? warning.message : "\(warning.message) [\(context.joined(separator: ", "))]"
    }

    private static func provenanceInputFiles(
        inputURL: URL,
        inputFormat: String,
        includeAnnotations: Bool
    ) throws -> [FileRecord] {
        guard inputFormat == "lungfishref" else {
            return [ProvenanceRecorder.fileRecord(url: inputURL, role: .input)]
        }

        let manifest = try BundleManifest.load(from: inputURL)
        var urls: [(URL, FileRole)] = [
            (inputURL.appendingPathComponent("manifest.json"), .input)
        ]

        if let genome = manifest.genome {
            urls.append((inputURL.appendingPathComponent(genome.path), .input))
            urls.append((inputURL.appendingPathComponent(genome.indexPath), .index))
            if let gzipIndexPath = genome.gzipIndexPath {
                urls.append((inputURL.appendingPathComponent(gzipIndexPath), .index))
            }
        }

        if includeAnnotations {
            for track in manifest.annotations {
                guard let dbPath = track.databasePath else { continue }
                urls.append((inputURL.appendingPathComponent(dbPath), .input))
            }
        }

        var seen = Set<String>()
        return urls.compactMap { url, role -> FileRecord? in
            let standardizedURL = url.standardizedFileURL
            guard FileManager.default.fileExists(atPath: standardizedURL.path) else { return nil }
            guard seen.insert(standardizedURL.path).inserted else { return nil }
            return ProvenanceRecorder.fileRecord(url: standardizedURL, role: role)
        }
    }

    /// The annotation without the `annotation_db_track_id` a bundle's loader gives it. The tag lets the GFF3 writer tell
    /// the databases of a bundle apart, and the GenBank writer would print it as a qualifier (lane 13.20 M2, MD50).
    private static func withoutTrackTag(_ annotation: SequenceAnnotation) -> SequenceAnnotation {
        var untagged = annotation
        untagged.qualifiers.removeValue(forKey: GFF3ExportIdentifiers.trackIDKey)
        return untagged
    }

    /// The annotation with its `annotation_db_track_id` made unique across the inputs of one command. Two bundles can
    /// hold a track of one id, and the GFF3 writer takes the rows of one track id for one database. The first input
    /// keeps its tag, so a command with one input and the first input of a longer one write the same IDs.
    private static func withInputTrackTag(_ annotation: SequenceAnnotation, input: Int) -> SequenceAnnotation {
        guard input > 0, let tag = annotation.qualifiers[GFF3ExportIdentifiers.trackIDKey]?.values.first else {
            return annotation
        }
        var tagged = annotation
        tagged.qualifiers[GFF3ExportIdentifiers.trackIDKey] = AnnotationQualifier("input\(input + 1)-\(tag)")
        return tagged
    }

    private static func readReferenceBundle(
        _ bundleURL: URL,
        includeAnnotations: Bool
    ) async throws -> ([Sequence], [SequenceAnnotation], [AnnotationDatabase.LeftOutTrack]) {
        let manifest = try BundleManifest.load(from: bundleURL)
        guard let genome = manifest.genome else {
            throw CLIError.conversionFailed(reason: "Reference bundle has no genome sequence: \(bundleURL.path)")
        }

        let bundle = try await ReferenceBundle(url: bundleURL)
        let sequences = try await genome.chromosomes.mapAsync { chromosome in
            let region = GenomicRegion(chromosome: chromosome.name, start: 0, end: Int(chromosome.length))
            let bases = try await bundle.fetchSequence(region: region)
            return try Sequence(
                name: chromosome.name,
                description: chromosome.fastaDescription,
                alphabet: .dna,
                bases: bases
            )
        }

        guard includeAnnotations else {
            return (sequences, [], [])
        }

        // The shared reader (ANNOT-EXPORT-MISSING-TRACK) leaves out by name each track it could not read.
        let tracks = AnnotationDatabase.openBundleTracks(bundleURL: bundleURL, manifest: manifest)
        var annotations: [SequenceAnnotation] = []
        for track in tracks.opened {
            annotations.append(contentsOf: track.database.query(limit: Int.max).map { $0.toAnnotation(trackID: track.id) })
        }

        return (sequences, annotations, tracks.leftOut)
    }
}

private extension Array {
    func mapAsync<T>(_ transform: (Element) async throws -> T) async throws -> [T] {
        var values: [T] = []
        values.reserveCapacity(count)
        for element in self {
            let value = try await transform(element)
            values.append(value)
        }
        return values
    }
}

/// Result data for convert command
struct ConvertResult: Codable {
    let inputFile: String
    let outputFile: String
    let inputFormat: String
    let outputFormat: String
    let sequenceCount: Int
    let annotationCount: Int
    /// Every input, when there are several. The first is `inputFile`.
    var inputFiles: [String]? = nil
    /// The compressor of the output, when `--compress` was given.
    var compression: String? = nil
    /// The annotation tracks whose databases could not be read, left out of the output, in the manifest's order. The
    /// app's export reads this to name them in its completion (ANNOT-EXPORT-MISSING-TRACK).
    var leftOutTracks: [AnnotationDatabase.LeftOutTrack]? = nil
}

/// The compressors `convert --compress` offers.
enum ConvertCompression: String, CaseIterable, ExpressibleByArgument {
    case gzip
    case zstd

    var kind: SequenceExportCompressor.Kind {
        switch self {
        case .gzip: return .gzip
        case .zstd: return .zstd
        }
    }
}
