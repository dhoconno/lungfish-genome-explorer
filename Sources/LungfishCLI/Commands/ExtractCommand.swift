// ExtractCommand.swift - Sequence region extraction command
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow

/// Extract data from genomic files — subsequences from FASTA or reads from FASTQ/BAM/database.
struct ExtractCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "extract",
        abstract: "Extract subsequences or reads from genomic files",
        discussion: """
            Subcommands:
              sequence  Extract subsequences from FASTA files by region
              reads     Extract reads from FASTQ, BAM, or database sources
              contigs   Extract selected contigs from assemblies
              taxa-collection  Extract each taxon of a collection from a Kraken2 result
            """,
        subcommands: [
            ExtractSequenceSubcommand.self,
            ExtractReadsSubcommand.self,
            ExtractContigsSubcommand.self,
            ExtractTaxaCollectionSubcommand.self,
        ],
        defaultSubcommand: ExtractSequenceSubcommand.self
    )
}

/// Extract subsequences from FASTA files by region.
///
/// This subcommand is also the default when running `lungfish extract` directly
/// to preserve backward compatibility.
struct ExtractSequenceSubcommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "sequence",
        abstract: "Extract subsequences from FASTA files",
        discussion: """
            Extract a subsequence from a FASTA file by specifying a region in the
            format chr:start-end (1-based, inclusive coordinates, matching samtools
            faidx convention). Output is in FASTA format.

            When the input contains multiple sequences, specify the sequence name
            as the chromosome. If omitted and the file contains a single sequence,
            that sequence is used.

            With --bundle the input is a .lungfishref bundle, and -o names the new
            .lungfishref, which keeps the annotation and variant tracks in the region.
            Without --bundle, -o <name>.lungfishref builds a bundle of the FASTA's region
            or feature, and --source-document names the file the FASTA was written from.
            A GenBank document's annotations are not carried, and the record says so.

            With --format json, standard output holds event lines: one start line,
            progress lines with --bundle or a .lungfishref output, and one complete or
            failed line. The text goes to standard error, and -o is required.

            With no region, --sequence names a whole sequence to write as stored, and
            --selection names a file the app wrote that lists them. The input is a
            plain FASTA file, the records come in the order asked, -o is required, and
            an existing -o file is refused without --force. With --line-width the
            sequence lines are wrapped to that width.

            Examples:
              lungfish-cli extract sequence genome.fasta chr1:1000-2000
              lungfish-cli extract sequence genome.fasta chr1:1000-2000 --reverse-complement
              lungfish-cli extract sequence genome.fasta chr1:1-500 --flank 100
              lungfish-cli extract sequence genome.fasta seq1:1-100 -o region.fasta
              lungfish-cli extract sequence genome.lungfishref chr1:1000-2000 --bundle -o region.lungfishref
              lungfish-cli extract sequence genome.fasta --sequence chr1 --sequence chr2 -o two.fasta
            """
    )

    @Argument(help: "Input file (FASTA format)")
    var input: String

    @Argument(help: ArgumentHelp(
        "Region to extract (format: name:start-end, 1-based inclusive). Leave it out with --sequence or --selection",
        valueName: "region"
    ))
    var regionArgument: String?

    /// The region, empty when the run names whole sequences and not a region.
    var region: String {
        get { regionArgument ?? "" }
        set { regionArgument = newValue }
    }

    @Flag(
        name: .customLong("reverse-complement"),
        help: "Reverse complement the extracted sequence"
    )
    var reverseComplement: Bool = false

    @Option(
        name: .customLong("flank"),
        help: "Add N bases of flanking sequence on each side"
    )
    var flank: Int = 0

    @Option(
        name: .customLong("flank-5"),
        help: "Add N bases of 5' (upstream) flanking sequence"
    )
    var flank5: Int?

    @Option(
        name: .customLong("flank-3"),
        help: "Add N bases of 3' (downstream) flanking sequence"
    )
    var flank3: Int?

    @Option(
        name: .shortAndLong,
        help: "Output file path (default: stdout). Required with --format json"
    )
    var output: String?

    @Option(
        name: .customLong("line-width"),
        help: "FASTA line width (default: 70). With --sequence or --selection, a record is wrapped to this width only when it is given"
    )
    var lineWidthArgument: Int?

    /// The width the FASTA and bundle runs wrap at.
    var lineWidth: Int {
        get { lineWidthArgument ?? 70 }
        set { lineWidthArgument = newValue }
    }

    @Flag(
        name: .customLong("bundle"),
        help: "Build a reference bundle of the region from a .lungfishref input, keeping its annotation and variant tracks in the region. Needs -o <name>.lungfishref"
    )
    var bundle: Bool = false

    @Option(
        name: .customLong("name"),
        help: "With --bundle or a .lungfishref output, the bundle's name the record keeps (default: the region or the feature name)"
    )
    var name: String?

    @Option(
        name: .customLong("source-document"),
        help: "With a FASTA input and a .lungfishref output, the document the FASTA was written from, which the record names"
    )
    var sourceDocument: String?

    @Option(
        name: .customLong("samples"),
        help: "With --bundle, keep the variant calls of this sample. Give it once for each sample to keep. A name may hold commas, dots and spaces"
    )
    var samples: [String] = []

    @Flag(name: .customLong("no-samples"), help: "With --bundle, keep the variant calls of no sample")
    var noSamples: Bool = false

    @Flag(
        name: .customLong("next-free-name"),
        help: "With --bundle or a .lungfishref output, when a bundle holds the name -o gives, publish under the next free name (_1, _2 and so on) and replace nothing"
    )
    var nextFreeName: Bool = false

    @Option(
        name: .customLong("feature-name"),
        help: "With --bundle or a .lungfishref output, extract this feature, whose parts the region lists in order as name:start-end,start-end"
    )
    var featureName: String?

    @Option(name: .customLong("feature-type"), help: "With --feature-name, the feature's type, such as gene, CDS or mRNA (default: region)")
    var featureType: String?

    @Option(
        name: .customLong("strand"),
        help: "With --feature-name, the feature's strand, + or -. A minus-strand feature keeps its plus-strand bases, tagged [plus-strand bases] in the header, unless you add --reverse-complement"
    )
    var strand: String?

    @Flag(name: .customLong("concatenate-exons"), help: "With --feature-name, join the feature's parts into one sequence")
    var concatenateExons: Bool = false

    @Option(
        name: .customLong("sequence"),
        help: "With no region, write this whole sequence as stored. Give it once for each sequence. A name is a header line or its first word"
    )
    var sequenceNames: [String] = []

    @Option(
        name: .customLong("selection"),
        help: "With no region, the selection file the app wrote that lists the sequences to write"
    )
    var selection: String?

    @Flag(name: .customLong("force"), help: "With --sequence or --selection, overwrite an existing -o file")
    var force: Bool = false

    @OptionGroup var globalOptions: GlobalOptions

    func run() async throws {
        // Whole sequences by name and no region, the viewers' FASTA records export (2.12 lane 12.34, A11).
        if regionArgument == nil || !sequenceNames.isEmpty || selection != nil {
            try validateRecordsRun()
            return try await runRecords()
        }
        if bundle {
            return try await runBundle(fromFASTA: false)
        }
        // A FASTA region to a new bundle, the route of a viewer with no reference bundle (2.12 lane 12.12).
        if let output, URL(fileURLWithPath: output).pathExtension.lowercased() == "lungfishref" {
            return try await runBundle(fromFASTA: true)
        }
        // The FASTA run would drop these, so a run that names one is refused (review A48-M2 Fix 6).
        if name != nil || !samples.isEmpty || noSamples || featureName != nil || featureType != nil || strand != nil
            || concatenateExons || nextFreeName || sourceDocument != nil {
            throw CLIError.validationFailed(errors: [
                "--name, --samples, --no-samples, --feature-name, --feature-type, --strand, --concatenate-exons, "
                    + "--next-free-name and --source-document describe a bundle. Add --bundle or -o <name>.lungfishref, "
                    + "or leave them out."
            ])
        }
        let runClock = ProvenanceRunClock()
        let formatter = TerminalFormatter(useColors: globalOptions.useColors)

        // Under --format json the events take standard output, so the FASTA needs a file (2.6 row 213).
        if globalOptions.outputFormat == .json && output == nil {
            throw CLIError.validationFailed(errors: [
                "--format json prints events on standard output, so the FASTA needs a file. Add -o <file>, or leave out --format json to print the FASTA."
            ])
        }
        // With --format json a run speaks CLIEvent lines, as `--bundle` does (2.11 A48 M2). It
        // printed one `extract-sequence` result document before.
        let events = CLIEventEmitter(enabled: globalOptions.outputFormat == .json, emit: printEventLine)
        events.emitStart("Extracting \(region) from \(URL(fileURLWithPath: input).lastPathComponent)")
        do {
            try await extractToFASTA(events: events, runClock: runClock, formatter: formatter)
        } catch {
            events.emitFailed(CLIFailureWords.describe(error))
            throw error
        }
    }

    /// The FASTA run after its `start` line. A run that throws here ends with one `failed` line.
    private func extractToFASTA(
        events: CLIEventEmitter,
        runClock: ProvenanceRunClock,
        formatter: TerminalFormatter
    ) async throws {
        // Validate input file exists
        guard FileManager.default.fileExists(atPath: input) else {
            throw CLIError.inputFileNotFound(path: input)
        }

        // Parse region
        let parsed = try parseRegion(region)

        let inputURL = URL(fileURLWithPath: input)

        // Detect format - strip .gz for format detection
        var detectURL = inputURL
        if detectURL.pathExtension.lowercased() == "gz" {
            detectURL = detectURL.deletingPathExtension()
        }
        let ext = detectURL.pathExtension.lowercased()

        guard ["fa", "fasta", "fna", "faa"].contains(ext) else {
            throw CLIError.unsupportedFormat(
                format: "\(ext) (extract requires FASTA input)"
            )
        }

        if !globalOptions.quiet {
            // stderr: without -o the FASTA goes to stdout and must stay clean.
            printStatusLine(formatter.info(
                "Extracting \(region) from \(inputURL.lastPathComponent)..."
            ))
        }

        let reader = try FASTAReader(url: inputURL)
        let sequences = try await reader.readAll()

        // Find the target sequence
        let targetSequence: Sequence
        if let name = parsed.chromosome {
            // Try exact match first, then case-insensitive
            if let found = sequences.first(where: { $0.name == name }) {
                targetSequence = found
            } else if let found = sequences.first(where: { $0.name.lowercased() == name.lowercased() }) {
                targetSequence = found
            } else {
                let available = sequences.map { $0.name }.joined(separator: ", ")
                throw CLIError.conversionFailed(
                    reason: "Sequence '\(name)' not found. Available: \(available)"
                )
            }
        } else if sequences.count == 1 {
            targetSequence = sequences[0]
        } else {
            let available = sequences.map { $0.name }.joined(separator: ", ")
            throw CLIError.conversionFailed(
                reason: "Multiple sequences in file. Specify which one: \(available)"
            )
        }

        // Convert from 1-based inclusive to 0-based half-open
        let start0 = parsed.start - 1
        let end0 = parsed.end

        // Validate coordinates
        guard start0 >= 0 else {
            throw CLIError.conversionFailed(reason: "Start position must be >= 1")
        }
        guard end0 <= targetSequence.length else {
            throw CLIError.conversionFailed(
                reason: "End position \(parsed.end) exceeds sequence length \(targetSequence.length)"
            )
        }
        guard start0 < end0 else {
            // A region never wraps, even on a circular sequence, so the words name the two pieces to ask for.
            let name = targetSequence.name, length = targetSequence.length
            throw CLIError.conversionFailed(reason: "Start must be less than end. A region cannot wrap across the origin "
                + "of a circular sequence, so extract \(name):\(parsed.start)-\(length) and \(name):1-\(parsed.end) instead.")
        }

        // Calculate flanking
        let effectiveFlank5 = flank5 ?? flank
        let effectiveFlank3 = flank3 ?? flank

        // Build extraction using SequenceExtractor
        let seqStr = targetSequence.asString()

        let request = ExtractionRequest(
            source: .region(
                chromosome: targetSequence.name,
                start: start0,
                end: end0
            ),
            flank5Prime: effectiveFlank5,
            flank3Prime: effectiveFlank3,
            reverseComplement: reverseComplement
        )

        let provider: SequenceExtractor.SequenceProvider = { _, reqStart, reqEnd in
            let clampedStart = max(0, reqStart)
            let clampedEnd = min(seqStr.count, reqEnd)
            guard clampedStart < clampedEnd else { return nil }
            let startIdx = seqStr.index(seqStr.startIndex, offsetBy: clampedStart)
            let endIdx = seqStr.index(seqStr.startIndex, offsetBy: clampedEnd)
            return String(seqStr[startIdx..<endIdx])
        }

        let result = try SequenceExtractor.extract(
            request: request,
            sequenceProvider: provider,
            chromosomeLength: targetSequence.length
        )

        let fastaOutput = SequenceExtractor.formatFASTA(result, lineWidth: lineWidth)

        // Write output
        if let outputPath = output {
            let outputURL = URL(fileURLWithPath: outputPath)
            let effectiveFlank5 = flank5 ?? flank
            let effectiveFlank3 = flank3 ?? flank
            let parameters: [String: ParameterValue] = [
                "input": .file(inputURL),
                "output": .file(outputURL),
                "region": .string(region),
                "chromosome": .string(targetSequence.name),
                "requestedStart": .integer(parsed.start),
                "requestedEnd": .integer(parsed.end),
                "effectiveStart": .integer(result.effectiveStart),
                "effectiveEnd": .integer(result.effectiveEnd),
                "reverseComplement": .boolean(reverseComplement),
                "flank": .integer(flank),
                "flank5": flank5.map(ParameterValue.integer) ?? .null,
                "flank3": flank3.map(ParameterValue.integer) ?? .null,
                "lineWidth": .integer(lineWidth),
                "extractedLength": .integer(result.nucleotideSequence.count)
            ]
            let defaults: [String: ParameterValue] = [
                "reverseComplement": .boolean(false),
                "flank": .integer(0),
                "flank5": .null,
                "flank3": .null,
                "lineWidth": .integer(70)
            ]
            let resolved: [String: ParameterValue] = [
                "input": .file(inputURL),
                "output": .file(outputURL),
                "region": .string(region),
                "chromosome": .string(targetSequence.name),
                "requestedStart": .integer(parsed.start),
                "requestedEnd": .integer(parsed.end),
                "effectiveStart": .integer(result.effectiveStart),
                "effectiveEnd": .integer(result.effectiveEnd),
                "coordinate_system": .string("0-based half-open"),
                "headerRegion": .string(result.headerRegion),
                "headerCoordinateSystem": .string("\(ExtractionResult.headerCoordinateSystem) inclusive"),
                "reverseComplement": .boolean(reverseComplement),
                "flank5": .integer(effectiveFlank5),
                "flank3": .integer(effectiveFlank3),
                "lineWidth": .integer(lineWidth),
                "extractedLength": .integer(result.nucleotideSequence.count)
            ]

            try fastaOutput.write(
                to: outputURL,
                atomically: true,
                encoding: .utf8
            )
            let completedAt = runClock.now
            try await CLIProvenanceSupport.recordSingleStepRun(
                name: "lungfish extract sequence",
                parameters: parameters,
                defaults: defaults,
                resolved: resolved,
                toolName: "lungfish extract sequence",
                toolVersion: LungfishCLI.configuration.version,
                command: provenanceCommand(inputURL: inputURL, outputURL: outputURL),
                inputs: [
                    ProvenanceRecorder.fileRecord(url: inputURL, format: .fasta, role: .input)
                ],
                outputs: [
                    ProvenanceRecorder.fileRecord(url: outputURL, format: .fasta, role: .output)
                ],
                exitCode: 0,
                wallTime: completedAt.timeIntervalSince(runClock.startedAt),
                stderr: nil,
                status: .completed,
                outputDirectory: outputURL.deletingLastPathComponent()
            )
            if !globalOptions.quiet {
                printHumanLine(
                    formatter.success("Extracted \(result.nucleotideSequence.count) bp to \(outputPath)"),
                    eventsOn: globalOptions.outputFormat == .json
                )
            }
        } else {
            if !globalOptions.quiet && globalOptions.outputFormat == .text {
                printStatusLine(formatter.info("Extracted \(result.nucleotideSequence.count) bp:"))
            }
            print(fastaOutput, terminator: "")
        }

        if let output {
            events.emitComplete(output: output, message: "Extracted \(result.nucleotideSequence.count) bp")
        }
    }

    private func provenanceCommand(inputURL: URL, outputURL: URL) -> [String] {
        var command = [CLICommandIdentity.executableName, "extract", "sequence", inputURL.path, region]
        if reverseComplement {
            command.append("--reverse-complement")
        }
        if flank != 0 {
            command += ["--flank", String(flank)]
        }
        if let flank5 {
            command += ["--flank-5", String(flank5)]
        }
        if let flank3 {
            command += ["--flank-3", String(flank3)]
        }
        command += ["--output", outputURL.path]
        if lineWidth != 70 {
            command += ["--line-width", String(lineWidth)]
        }
        return command
    }

    // MARK: - Region Parsing

    /// Parsed region components
    private struct ParsedRegion {
        let chromosome: String?
        let start: Int
        let end: Int
    }

    /// Parses a region string in the format `name:start-end` (1-based inclusive).
    /// The chromosome name is optional if the file has a single sequence.
    private func parseRegion(_ region: String) throws -> ParsedRegion {
        // Try format: chr:start-end
        if let colonIndex = region.lastIndex(of: ":") {
            let name = String(region[region.startIndex..<colonIndex])
            let coords = String(region[region.index(after: colonIndex)...])
            let (start, end) = try parseCoordinates(coords)
            return ParsedRegion(chromosome: name.isEmpty ? nil : name, start: start, end: end)
        }

        // Try format: start-end (no chromosome)
        let (start, end) = try parseCoordinates(region)
        return ParsedRegion(chromosome: nil, start: start, end: end)
    }

    /// Parses `start-end` coordinate pair.
    private func parseCoordinates(_ coords: String) throws -> (Int, Int) {
        let parts = coords.split(separator: "-")
        guard parts.count == 2,
              let start = Int(parts[0]),
              let end = Int(parts[1]) else {
            throw CLIError.conversionFailed(
                reason: "Invalid region format '\(coords)'. Expected: name:start-end (e.g., chr1:1000-2000)"
            )
        }
        return (start, end)
    }
}
