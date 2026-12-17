// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow

extension ImportCommand {
    struct PangenomeSubcommand: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "pangenome",
            abstract: "Import a GBZ, GFA, Rtab, cohort VCF or pangenome bundle into a project",
            discussion: """
            Validates the input and creates a new .lungfishpan bundle in the project's Imports folder.
            The original source stays unchanged. Use --format json for progress and the published bundle path.
            """
        )

        @Argument(help: "GBZ archive, GFA file (plain, gzip or BGZF), binary Rtab, sorted multisample VCF (plain or BGZF) or .lungfishpan bundle")
        var source: String

        @Option(name: .long, help: "Existing writable Lungfish project directory")
        var project: String

        @OptionGroup var globalOptions: GlobalOptions

        func run() async throws {
            let startedAt = Date()
            let input = URL(fileURLWithPath: source).standardizedFileURL
            let root = URL(fileURLWithPath: project, isDirectory: true).standardizedFileURL
            let eventsOn = globalOptions.outputFormat == .json
            let emitter = ImportCLIEventEmitter(enabled: eventsOn, quiet: globalOptions.quiet)
            emitter.emitStart(kind: BundleKindID.pangenome.rawValue)
            let outcome = await ImportCancellation.run {
                emitter.emitProgress(0.1, message: "Checking the pangenome before adding it to Imports.")
                return try PangenomeImport.run(source: input, project: root)
            }
            switch outcome {
            case .success(let url):
                emitter.emitComplete(bundle: url, kind: .pangenome)
                if !globalOptions.quiet { printHumanLine("Imported \(url.path)", eventsOn: eventsOn) }
            case .failure(let error) where error is CancellationError:
                throw await ImportCancellation.finish(
                    emitter: emitter, command: "import pangenome",
                    parameters: ["source": .file(input), "project": .file(root)],
                    recordDirectory: root, startedAt: startedAt
                )
            case .failure(let error):
                emitter.emitFailed(CLIFailureWords.describe(error))
                throw CLIExitCode.inputError.exitCode
            }
        }
    }
}
