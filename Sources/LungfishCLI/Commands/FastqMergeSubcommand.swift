// FastqMergeSubcommand.swift - Merge overlapping paired-end reads using bbmerge
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow

// MARK: - PE Merge

struct FastqMergeSubcommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "merge",
        abstract: "Merge overlapping paired-end reads using bbmerge"
    )

    @Argument(help: "Input interleaved FASTQ file or .lungfishfastq bundle")
    var input: String

    @Option(name: .customLong("min-overlap"), help: "Minimum overlap")
    var minOverlap: Int = 12

    @Flag(name: .customLong("strict"), help: "Use strict merge mode")
    var strict: Bool = false

    @Flag(name: .customLong("count-duplicates"), help: "Collapse identical reads into one record each, named u<number>;size=<reads>. The written scores are Q40 placeholders, not measured. The command stops and writes nothing when any pair does not merge, since counting would break that pair.")
    var countDuplicates: Bool = false

    @OptionGroup var output: GzipOutputOptions

    func run() async throws {
        let resolvedInput = try await FASTQSubcommandInput.resolve(input, operationName: "merge", output: output)
        defer { resolvedInput.cleanup() }
        let inputURL = resolvedInput.executionURL
        guard minOverlap > 0 else { throw ValidationError("--min-overlap must be > 0") }
        let runner = NativeToolRunner.shared

        let tempDir = try ProjectTempDirectory.createFromContext(
            prefix: "bbmerge-",
            contextURL: URL(fileURLWithPath: output.output)
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mergedURL = tempDir.appendingPathComponent("merged.fastq")
        let unmergedURL = tempDir.appendingPathComponent("unmerged.fastq")

        // bbmerge interleaved=t pairs records by position, so only strictly
        // interleaved pairs reach it. A file that already mixes merged reads
        // with pairs (a merge recipe's output) is first split by NAME: the
        // pairs go to bbmerge and the merged reads pass through untouched.
        let resolution = FASTQInputLayoutResolver.resolve(fastqURL: inputURL, metadataFrom: resolvedInput.pairingMetadataURL)
        var bbmergeInputURL = inputURL
        var passthroughURL: URL?
        var passthroughReadCount = 0
        switch resolution.layout {
        case .strictlyInterleaved:
            break
        case .mixedMergedAndPairs:
            let partition = try IlluminaAmpliconPairMerger.partitionMixedInput(
                fastqURL: inputURL, workingDirectory: tempDir, stem: "input"
            )
            bbmergeInputURL = partition.pairsURL
            passthroughURL = partition.unpairedURL
            passthroughReadCount = partition.counts.unpaired
            FileHandle.standardError.write(Data(
                "Warning: \(inputURL.lastPathComponent) mixes merged reads with pairs (\(resolution.reason)) Merging the \(partition.counts.pairs) pairs; the \(partition.counts.unpaired) reads without a mate pass through unchanged.\n".utf8
            ))
        case .singleEnd, .pairedFiles:
            throw ValidationError("The input holds no interleaved pairs to merge (\(resolution.reason)) Nothing was written.")
        }

        let args = Self.bbmergeArguments(
            input: bbmergeInputURL, merged: mergedURL, unmerged: unmergedURL, minOverlap: minOverlap, strict: strict)
        let outputSources = [mergedURL, unmergedURL] + (passthroughURL.map { [$0] } ?? [])

        let env = await bbToolsEnvironment(runner: runner)
        let runClock = ProvenanceRunClock()
        let result = try await runner.run(.bbmerge, arguments: args, environment: env, timeout: AnalysisTimeLimit.launchTimeout)
        guard result.isSuccess else {
            throw CLIError.conversionFailed(reason: "bbmerge failed: \(result.stderr)")
        }

        let outputURL = URL(fileURLWithPath: output.output)
        var countedResult: CountedFASTQMaterializationResult?
        var gzipResult: FASTQGzipProvenanceResult?
        var concatenateWallTime: TimeInterval = 0
        // Counting writes one `u<number>;size=<reads>` record with Q40 on every base for each sequence it is given, so
        // a pair bbmerge left unmerged would lose its mate and its measured scores (MERGE-COUNTED-FLAG-PAIRS).
        if countDuplicates, let refusal = try await Self.unmergedPairsRefusal(unmerged: unmergedURL) {
            throw ValidationError(refusal)
        }
        if countDuplicates {
            let countedInputs = outputSources.filter {
                FileManager.default.fileExists(atPath: $0.path)
            }
            if countedInputs.isEmpty {
                countedResult = try CountedFASTQMaterializer().write(
                    counts: [:],
                    outputURL: outputURL,
                    compress: output.compress,
                    inputRecordCount: 0,
                    totalReadCount: 0
                )
            } else {
                countedResult = try await CountedFASTQMaterializer().materialize(
                    inputs: countedInputs,
                    outputURL: outputURL,
                    compress: output.compress,
                    normalization: .uppercase
                )
            }
        } else {
            // Concatenate merged + unmerged.
            let concatenateClock = ProvenanceRunClock()
            let concatenatedURL = output.compress
                ? tempDir.appendingPathComponent("merged-and-unmerged.fastq")
                : outputURL
            FileManager.default.createFile(atPath: concatenatedURL.path, contents: nil)
            let outputHandle = try FileHandle(forWritingTo: concatenatedURL)
            for url in outputSources {
                guard FileManager.default.fileExists(atPath: url.path) else { continue }
                let inputHandle = try FileHandle(forReadingFrom: url)
                defer { try? inputHandle.close() }
                // A plain file's read hands back an autoreleased chunk, so each pass has a pool and its chunk dies with it.
                while try autoreleasepool(invoking: { () throws -> Bool in
                    let chunk = inputHandle.readData(ofLength: 1_048_576)
                    if chunk.isEmpty { return false }
                    outputHandle.write(chunk)
                    return true
                }) {}
            }
            try outputHandle.close()
            concatenateWallTime = concatenateClock.elapsed
            if output.compress {
                gzipResult = try gzipCompress(
                    sourceURL: concatenatedURL,
                    outputURL: outputURL
                )
            }
        }
        var cliArguments = ["merge", resolvedInput.originalURL.path]
        if minOverlap != 12 {
            cliArguments += ["--min-overlap", String(minOverlap)]
        }
        if strict {
            cliArguments.append("--strict")
        }
        if countDuplicates {
            cliArguments.append("--count-duplicates")
        }
        cliArguments += ["--output", output.output]
        if output.force {
            cliArguments.append("--force")
        }
        if output.compress {
            cliArguments.append("--compress")
        }
        let countedOutputRecords: ParameterValue = countedResult
            .map { ParameterValue.integer($0.uniqueSequenceCount) } ?? .string("not counted")
        let countedOutputReadCount: ParameterValue = countedResult
            .map { ParameterValue.integer($0.totalReadCount) } ?? .string("not counted")
        let provenanceParameters: [String: ParameterValue] = [
            "input": .file(resolvedInput.originalURL),
            "output": .file(outputURL),
            "minOverlap": .integer(minOverlap),
            "strict": .boolean(strict),
            "countDuplicatesAfterMerge": .boolean(countDuplicates),
            "duplicateCountEncoding": .string(countDuplicates ? "size=N" : "none"),
            "countedOutputRecords": countedOutputRecords,
            "countedOutputReadCount": countedOutputReadCount,
            "readLayout": .string(resolution.layout.rawValue),
            "readLayoutReason": .string(resolution.reason),
            "scannedRecords": resolution.scannedRecordsProvenanceValue,
            "scannedWholeFile": resolution.scannedWholeFileProvenanceValue,
            "pairs": resolution.pairsProvenanceValue,
            "unpairedReads": resolution.unpairedReadsProvenanceValue,
            "unpairedPassthroughReads": .integer(passthroughReadCount),
            "force": .boolean(output.force),
            "compress": .boolean(output.compress)
        ]
        let provenanceDefaults: [String: ParameterValue] = [
            "minOverlap": .integer(12),
            "strict": .boolean(false),
            "readLayout": .string(FASTQInputLayout.strictlyInterleaved.rawValue),
            "unpairedPassthroughReads": .integer(0),
            "countDuplicatesAfterMerge": .boolean(false),
            "duplicateCountEncoding": .string("none"),
            "force": .boolean(false),
            "compress": .boolean(false)
        ]
        if countDuplicates {
            guard let countedResult else {
                throw CLIError.conversionFailed(reason: "Counted merge did not produce an output for provenance recording")
            }
            try await recordFASTQCountedMergeProvenance(
                cliArguments: cliArguments,
                nativeArguments: args,
                bbmergeResult: result,
                inputURL: resolvedInput.originalURL,
                bbmergeOutputURLs: [mergedURL, unmergedURL],
                countedResult: countedResult,
                finalOutputURL: outputURL,
                parameters: provenanceParameters,
                defaults: provenanceDefaults,
                inputRecords: try resolvedInput.inputRecords(),
                materializationSteps: try resolvedInput.materializationSteps(),
                runClock: runClock
            )
        } else {
            try await recordFASTQMergeProvenance(
                cliArguments: cliArguments,
                nativeArguments: args,
                bbmergeResult: result,
                gzipResult: gzipResult,
                inputURL: resolvedInput.originalURL,
                bbmergeOutputURLs: outputSources,
                finalOutputURL: outputURL,
                parameters: provenanceParameters,
                defaults: provenanceDefaults,
                inputRecords: try resolvedInput.inputRecords(),
                materializationSteps: try resolvedInput.materializationSteps(),
                concatenateWallTime: concatenateWallTime,
                runClock: runClock
            )
        }

        FileHandle.standardError.write(Data("Merged reads written to \(output.output)\n".utf8))
    }

    /// The words that refuse `--count-duplicates` when `unmerged` holds pairs bbmerge could not merge, and nil when it
    /// holds none. Nothing has been written when the command throws them.
    static func unmergedPairsRefusal(unmerged: URL) async throws -> String? {
        guard FileManager.default.fileExists(atPath: unmerged.path) else { return nil }
        var records = 0
        for try await _ in FASTQReader(validateSequence: false).records(from: unmerged) { records += 1 }
        guard records > 0 else { return nil }
        let pairs = (records + 1) / 2
        let count = pairs == 1 ? "1 pair did not merge" : "\(pairs) pairs did not merge"
        return "\(count), and --count-duplicates would collapse their reads into counted records, which breaks each "
            + "pair and writes Q40 scores that no instrument measured. Nothing was written. Run the merge again "
            + "without --count-duplicates to keep each unmerged pair whole with its own scores."
    }

    private func gzipCompress(sourceURL: URL, outputURL: URL) throws -> FASTQGzipProvenanceResult {
        try gzipCompressFASTQ(
            sourceURL: sourceURL,
            outputURL: outputURL,
            failureDescription: "merged FASTQ"
        )
    }
}
