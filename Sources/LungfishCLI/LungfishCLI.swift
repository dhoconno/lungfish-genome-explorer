// LungfishCLI.swift - Main CLI entry point
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Darwin
import Foundation
import LungfishCore
import LungfishWorkflow

/// Lungfish Genome Explorer Command-Line Interface
///
/// Provides headless access to Lungfish functionality for:
/// - File format conversion
/// - Sequence analysis and statistics
/// - Sequence translation, search, and extraction
/// - Workflow execution (containerised steps through Docker Desktop)
/// - Debugging and troubleshooting
struct LungfishCLI: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: CLICommandIdentity.executableName,
        abstract: "\(LungfishAppIdentity.current.fullName) CLI - Bioinformatics tools for sequence analysis",
        discussion: """
            The `\(CLICommandIdentity.executableName)` command provides headless access to the \(LungfishAppIdentity.current.fullName)'s
            bioinformatics capabilities. Use it for scripting, automation, pipeline
            integration, and debugging workflows.

            Nextflow pipelines (Viral Recon, TaxTriage) run their tool containers
            through Docker Desktop (-profile docker). Run `\(CLICommandIdentity.executableName) debug container`
            to check that the Docker daemon is reachable before launching one.

            \(LungfishAppIdentity.current.cliInformationURL.map { "For more information, see: \($0.absoluteString)" } ?? "")
            """,
        version: LungfishAppVersion.short,
        subcommands: [
            VersionCommand.self,
            ConvertCommand.self,
            AnalyzeCommand.self,
            TranslateCommand.self,
            SequenceCommand.self,
            SearchCommand.self,
            UniversalSearchCommand.self,
            ExtractCommand.self,
            FastqCommand.self,
            WorkflowCommand.self,
            RunHeadlessSubcommand.self,
            FetchCommand.self,
            BundleCommand.self,
            ProjectCommand.self,
            ToolsCommand.self,
            CondaCommand.self,
            BlastCommand.self,
            Kraken2Command.self,
            EsVirituCommand.self,
            TaxTriageCommand.self,
            AlignCommand.self,
            MSACommand.self,
            TreeCommand.self,
            AssembleCommand.self,
            OrientCommand.self,
            MapCommand.self,
            MapPangenomeCommand.self,
            ImportCommand.self,
            ImportFastqCommand.self,
            RNASeqCommand.self,
            OpsCommand.self,
            ProvenanceCommand.self,
            BAMCommand.self,
            VariantsCommand.self,
            GATKCLICommand.self,
            NaoMgsCommand.self,
            FreyjaCommand.self,
            NvdCommand.self,
            CzIdCommand.self,
            MetadataCommand.self,
            HaplotypeDefinitionsCommand.self,
            BuildDbCommand.self,
            MarkdupCommand.self,
            PrimerCommand.self,
            GenotypeCommandGroup.self,
            StorageCommand.self,
            DemoCommand.self,
            DebugCommand.self,
        ],
        defaultSubcommand: nil
    )

    @OptionGroup var globalOptions: GlobalOptions

    /// Rewrites `--format` to `--export-format` for the subcommands that
    /// have an export format of their own. The program-wide `--format`
    /// (text, json, tsv) is parsed first and would otherwise take the value,
    /// which is why those subcommands declare `--export-format`.
    static func normalizedArgumentsForParsing(_ arguments: [String]) -> [String] {
        if arguments.starts(with: ["fastq", "12s-export"]) {
            return rewriteExportFormatFlag(in: arguments, startingAt: 2)
        }
        if arguments.starts(with: ["bundle", "export"]) {
            return rewriteExportFormatFlag(in: arguments, startingAt: 2)
        }
        guard let provenanceIndex = arguments.firstIndex(of: "provenance") else {
            return arguments
        }
        let exportIndex = arguments.index(after: provenanceIndex)
        guard arguments.indices.contains(exportIndex),
              arguments[exportIndex] == "export" else {
            return arguments
        }

        return rewriteExportFormatFlag(in: arguments, startingAt: arguments.index(after: exportIndex))
    }

    private static func rewriteExportFormatFlag(in arguments: [String], startingAt startIndex: Int) -> [String] {
        var normalized = arguments
        var index = startIndex
        while normalized.indices.contains(index) {
            if normalized[index] == "--" {
                break
            }
            if normalized[index] == "--format" {
                normalized[index] = "--export-format"
            } else if normalized[index].hasPrefix("--format=") {
                normalized[index] = "--export-format=" + String(normalized[index].dropFirst("--format=".count))
            }
            index += 1
        }
        return normalized
    }
}

public enum LungfishCLIMain {
    public static func main() async {
        // Ctrl-C, SIGTERM and SIGHUP stop the tools this run starts before
        // the CLI ends, because each tool runs in a process group of its own.
        CLITerminationSignals.install()
        let arguments = LungfishCLI.normalizedArgumentsForParsing(Array(CommandLine.arguments.dropFirst()))
        // At half of the Mac's memory the CLI stops its work and says why, before the Mac runs out.
        CLIMemoryGuard.install(arguments: arguments)
        do {
            var command = try LungfishCLI.parseAsRoot(arguments)
            if var asyncCommand = command as? AsyncParsableCommand {
                try await asyncCommand.run()
            } else {
                try command.run()
            }
            Darwin.exit(CLIExitCode.success.rawValue)
        } catch let error as CLIError {
            LungfishCLI.exit(withCLIError: error)
        } catch let exitCode as ExitCode {
            LungfishCLI.endBySIGINTIfItCancelled(exitStatus: exitCode.rawValue)
            Darwin.exit(exitCode.rawValue)
        } catch {
            LungfishCLI.exitWithNormalizedError(error)
        }
    }
}

// MARK: - Exit Codes

/// Standard exit codes for CLI operations
enum CLIExitCode: Int32 {
    case success = 0
    case failure = 1
    case usage = 2
    case inputError = 3
    case outputError = 4
    case formatError = 5
    /// `tools update --plan`: work is pending.
    ///
    /// Distinct from a failure: the command did its job and wrote a plan to stdout. Scripts
    /// branch on this to decide whether to schedule an update window.
    case updatesPending = 10
    case workflowError = 64
    case containerError = 65
    case networkError = 66
    /// The work goes on without this process, as a BLAST search waiting at NCBI does (sysexits' EX_TEMPFAIL).
    case parked = 75
    case timeout = 124
    case cancelled = 125
    case dependency = 126
    case notFound = 127

    var exitCode: ExitCode {
        ExitCode(rawValue: rawValue)
    }
}

// MARK: - CLI Error

/// Errors thrown by CLI commands
enum CLIError: Error, LocalizedError {
    case inputFileNotFound(path: String)
    case outputWriteFailed(path: String, reason: String)
    case formatDetectionFailed(path: String)
    case unsupportedFormat(format: String)
    case conversionFailed(reason: String)
    case validationFailed(errors: [String])
    case workflowFailed(reason: String)
    /// A required external tool is not installed (documented exit status 126).
    case missingTool(reason: String)
    case containerUnavailable
    case networkError(reason: String)
    case cancelled

    /// The `CLIError` for a failure thrown by a pipeline: a
    /// ``MissingToolError`` with a named tool becomes ``missingTool(reason:)``
    /// (exit status 126, the documented "a required tool is missing"), and
    /// anything else stays a generic ``workflowFailed(reason:)`` (64). Both
    /// keep the pipeline's own message, which is printed with or without
    /// `--debug`.
    static func wrapping(_ error: Error) -> CLIError {
        if let cliError = error as? CLIError {
            return cliError
        }
        if let missing = error as? MissingToolError, missing.missingToolName != nil {
            return .missingTool(reason: error.localizedDescription)
        }
        return .workflowFailed(reason: error.localizedDescription)
    }

    var errorDescription: String? {
        switch self {
        case .inputFileNotFound(let path):
            return "Input file not found: \(path)"
        case .outputWriteFailed(let path, let reason):
            return "Failed to write output file '\(path)': \(reason)"
        case .formatDetectionFailed(let path):
            return "Could not detect format for file: \(path)"
        case .unsupportedFormat(let format):
            return "Unsupported format: \(format)"
        case .conversionFailed(let reason):
            return "Conversion failed: \(reason)"
        case .validationFailed(let errors):
            return "Validation failed:\n" + errors.map { "  - \($0)" }.joined(separator: "\n")
        case .workflowFailed(let reason):
            return "Workflow execution failed: \(reason)"
        case .missingTool(let reason):
            return "Required tool is missing: \(reason)"
        case .containerUnavailable:
            return "Docker daemon unreachable. Nextflow pipelines (Viral Recon, TaxTriage) run through Docker Desktop; start Docker Desktop and retry."
        case .networkError(let reason):
            return "Network error: \(reason)"
        case .cancelled:
            return "Operation cancelled"
        }
    }

    var exitCode: CLIExitCode {
        switch self {
        case .inputFileNotFound:
            return .inputError
        case .outputWriteFailed:
            return .outputError
        case .formatDetectionFailed, .unsupportedFormat:
            return .formatError
        case .conversionFailed:
            return .failure
        case .validationFailed:
            return .inputError
        case .workflowFailed:
            return .workflowError
        case .missingTool:
            return .dependency
        case .containerUnavailable:
            return .containerError
        case .networkError:
            return .networkError
        case .cancelled:
            return .cancelled
        }
    }
}

extension LungfishCLI {
    static func exitWithNormalizedError(_ error: Error) -> Never {
        if let cliError = validationCLIError(in: error) {
            exit(withCLIError: cliError)
        }
        // A pipeline's "tool not installed" error that reached the top level
        // unwrapped still exits with the documented status 126 and its own
        // message, whether or not --debug was given.
        if let missing = error as? MissingToolError, missing.missingToolName != nil {
            exit(withCLIError: .missingTool(reason: error.localizedDescription))
        }
        endBySIGINTIfItCancelled(exitStatus: exitCode(for: error).rawValue, message: fullMessage(for: error))
        LungfishCLI.exit(withError: error)
    }

    /// Ends the process by SIGINT when a SIGINT began the run's cancel and the run did not succeed
    /// (CLI-SIGINT-NOT-CANCEL). The cancel's cleanup is over by the time the command exits. A program that catches
    /// SIGINT must end by it, so a shell sees status 130 and a loop that runs the command stops. A cancel that SIGTERM
    /// began keeps its exit status, 125, which the app's Cancel reads. It writes `message` to standard error first,
    /// and flushes standard output, which an end by signal would not.
    static func endBySIGINTIfItCancelled(exitStatus: Int32, message: @autoclosure () -> String = "") {
        guard exitStatus != CLIExitCode.success.rawValue, SIGTERMCancellation.cancellingSignal == SIGINT else { return }
        let text = message()
        if !text.isEmpty {
            FileHandle.standardError.write(Data((text + "\n").utf8))
        }
        fflush(stdout)
        CLITerminationSignals.end(by: SIGINT)
    }

    private static func validationCLIError(in error: Error) -> CLIError? {
        findValidationCLIError(in: error)
    }

    private static func findValidationCLIError(in value: Any, depth: Int = 0) -> CLIError? {
        if let cliError = value as? CLIError,
           case .validationFailed = cliError {
            return cliError
        }

        guard depth < 8 else {
            return nil
        }

        for child in Mirror(reflecting: value).children {
            if let cliError = findValidationCLIError(in: child.value, depth: depth + 1) {
                return cliError
            }
        }
        return nil
    }

    static func exit(withCLIError error: CLIError) -> Never {
        let fullText = fullMessage(for: error)
        if !fullText.isEmpty {
            FileHandle.standardError.write(Data((fullText + "\n").utf8))
        }
        endBySIGINTIfItCancelled(exitStatus: error.exitCode.rawValue)
        Darwin.exit(error.exitCode.exitCode.rawValue)
    }
}
