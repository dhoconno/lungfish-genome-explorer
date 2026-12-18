// SPDX-License-Identifier: MIT
import ArgumentParser
import Foundation
import LungfishWorkflow

struct MapPangenomeCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "map-pangenome",
        abstract: "Map project FASTQ reads to a complete GBZ with vg Giraffe and summarize matching paths."
    )
    @Argument(help: "Project FASTQ files or bundles, R1 before R2.") var reads: [String]
    @Option(help: "Open .lungfish project folder.") var project: String
    @Option(help: "Imported .lungfishpan bundle in this project.") var graph: String
    @Option(help: "Name to show in the Read Mapping results.") var sample: String?
    @Option(help: "Read type (short, hifi, ont).") var preset = "short"
    @Flag(help: "Pair one interleaved FASTQ or matched R1 and R2 files.") var paired = false
    @OptionGroup var globalOptions: GlobalOptions

    mutating func run() async throws {
        let json = globalOptions.outputFormat == .json
        let events = CLIEventEmitter(enabled: json) { printEventLine($0) }
        let job = PangenomeReadMapping(project: URL(fileURLWithPath: project), graph: URL(fileURLWithPath: graph),
                                       reads: reads.map { URL(fileURLWithPath: $0) }, sample: sample,
                                       paired: paired, preset: preset, threads: globalOptions.effectiveThreads)
        let quiet = globalOptions.quiet
        events.emitStart("Map Reads to Pangenome")
        let outcome = await ImportCancellation.run {
            try await job.run { fraction, message in
                events.emitProgress(fraction, message: message)
                if !json, !quiet { printStatusLine(message) }
            }
        }
        switch outcome {
        case .success(let output):
            events.emitComplete(outputs: [output.path], message: "Saved pangenome read mapping")
            if !json, !quiet { print(output.path) }
        case .failure(let error):
            let message = error is CancellationError ? "Pangenome mapping cancelled." : error.localizedDescription
            events.emitFailed(message)
            if !json { printStatusLine("Error: \(message)") }
            throw ExitCode.failure
        }
    }
}
