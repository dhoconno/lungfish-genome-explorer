// FastqInterleaveSubcommand.swift - Interleave separate R1/R2 files into one FASTQ
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow
import LungfishPortable

// MARK: - Interleave

struct FastqInterleaveSubcommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "interleave",
        abstract: "Interleave separate R1/R2 files into one FASTQ"
    )

    @Option(name: .customLong("in1"), help: "Input R1 file (required)")
    var in1: String

    @Option(name: .customLong("in2"), help: "Input R2 file (required)")
    var in2: String

    @OptionGroup var output: OutputOptions

    /// A plain writer, so `--compress` is refused before any file or record is written.
    func validate() throws {
        try output.rejectCompress(subcommand: "interleave")
    }

    func run() async throws {
        guard FileManager.default.fileExists(atPath: in1) else {
            throw CLIError.inputFileNotFound(path: in1)
        }
        guard FileManager.default.fileExists(atPath: in2) else {
            throw CLIError.inputFileNotFound(path: in2)
        }
        try output.validateOutput()
        // BIO-ROUTES-2 item 2. reformat pairs the two files by position, so files out of step came out as a file
        // of wrong pairs with exit 0. Both are read whole first, and nothing is written when they do not pair.
        if let words = try LooseMatePairCheck.interleaveRefusal(r1: URL(fileURLWithPath: in1), r2: URL(fileURLWithPath: in2)) {
            throw CLIError.validationFailed(errors: [words])
        }
        let runner = NativeToolRunner.shared

        let args = BBToolsPairArguments.interleave(r1: in1, r2: in2, output: output.output)

        let env = await bbToolsEnvironment(runner: runner)
        let runClock = ProvenanceRunClock()
        let result = try await runner.run(.reformat, arguments: args, environment: env, timeout: AnalysisTimeLimit.launchTimeout)
        guard result.isSuccess else {
            throw CLIError.conversionFailed(reason: Self.reformatFailureWords(in1: in1, in2: in2, stderr: result.stderr))
        }
        let in1URL = URL(fileURLWithPath: in1)
        let in2URL = URL(fileURLWithPath: in2)
        let outputURL = URL(fileURLWithPath: output.output)
        var cliArguments = ["interleave", "--in1", in1, "--in2", in2, "--output", output.output]
        if output.force {
            cliArguments.append("--force")
        }
        if output.compress {
            cliArguments.append("--compress")
        }
        try await recordFASTQNativeToolProvenance(
            workflowName: "lungfish fastq interleave",
            nativeTool: .reformat,
            cliArguments: cliArguments,
            nativeArguments: args,
            result: result,
            inputURLs: [in1URL, in2URL],
            outputURLs: [outputURL],
            parameters: [
                "in1": .file(in1URL),
                "in2": .file(in2URL),
                "output": .file(outputURL),
                "force": .boolean(output.force),
                "compress": .boolean(output.compress)
            ],
            defaults: [
                "force": .boolean(false),
                "compress": .boolean(false)
            ],
            runClock: runClock
        )
        FileHandle.standardError.write(Data("Interleaved reads written to \(output.output)\n".utf8))
    }

    /// The words of an interleave that reformat could not finish. The pair check reads both files whole, but a record cut
    /// short or a gzip file that does not decompress reaches reformat, which stops with Java words. These lead, name the two
    /// files and say what to check, and end on the one line of the tool's message that says what it found.
    static func reformatFailureWords(in1: String, in2: String, stderr: String) -> String {
        let names = [in1, in2].map { URL(fileURLWithPath: $0).lastPathComponent }
        var words = "The reads of \(names[0]) and \(names[1]) could not be interleaved. "
            + "A record may be cut short or a gzip file may be damaged, so check that both files are complete. "
            + "Any output file left behind is incomplete, so delete it before you run this again."
        // Reformat prints a Java exception. Its message follows the line that names the exception and its stack frames follow
        // the message, so the last line is a frame and the line after the name is the one that says what it found. A line that
        // starts with "Error:" comes first, since for a truncated gzip file it names the cause and the file, and the lines
        // after it only describe the pairing that broke.
        let lines = stderr.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("at ") }
        let errorLine = lines.first { $0.hasPrefix("Error:") }
        let named = lines.firstIndex { $0.contains("Exception") }.flatMap { lines.indices.contains($0 + 1) ? lines[$0 + 1] : nil }
        if let found = errorLine ?? named ?? lines.last {
            words += " BBTools reformat said \"\(found.trimmingCharacters(in: CharacterSet(charactersIn: ". ")))\"."
        }
        return words
    }
}
