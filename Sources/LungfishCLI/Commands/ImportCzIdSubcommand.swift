// ImportCzIdSubcommand.swift - First-class CZ-ID project import command
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Darwin
import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow

extension ImportCommand {
    /// Import a hosted CZ-ID taxon report into a project classification bundle.
    ///
    /// The Import Center's CZ-ID row runs this command with `--format json` and shows its events (Phase 2.12
    /// lane 12.06). SIGTERM, the row's Cancel, cancels the import (decision S7 of Phase 2.11). A report file is
    /// read on a thread of its own first, so a cancel while it is read ends the run at once and writes nothing.
    /// Conversion checks cancellation between rows. A cancellation before the exclusive publication
    /// discards the private stage. A published bundle is never rolled back by name.
    struct CzIdSubcommand: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "cz-id",
            abstract: "Import hosted CZ-ID classification results into a project"
        )

        @Argument(help: "Path to a CZ-ID taxon report (CSV or TSV), ZIP archive, or extracted export folder")
        var inputPath: String

        @Option(name: .customLong("project"), help: "Lungfish project directory to import into")
        var projectPath: String

        @Option(name: .customLong("sample-name"), help: "Sample name for the imported .lungfishtax bundle")
        var sampleName: String

        @Option(name: .customLong("metadata"), help: "Optional CZ-ID metadata sidecar path to record in provenance")
        var metadataPath: String?

        @Option(name: .customLong("non-host-fastq"), help: "Optional non-host FASTQ path to record in provenance")
        var nonHostFastqPath: String?

        @OptionGroup var globalOptions: GlobalOptions

        func run() async throws {
            try await run(recheckVacancy: Self.requireVacantBundle)
        }

        func run(recheckVacancy: @escaping @Sendable (URL) throws -> Void) async throws {
            let fileManager = FileManager.default
            let inputURL = URL(fileURLWithPath: inputPath)
            let projectURL = URL(fileURLWithPath: projectPath).standardizedFileURL
            let eventsOn = globalOptions.outputFormat == .json
            let emitter = ImportCLIEventEmitter(enabled: eventsOn, quiet: globalOptions.quiet)
            emitter.emitStart(kind: BundleKindID.czIdResult.rawValue)

            guard fileManager.fileExists(atPath: inputURL.path) else {
                emitter.emitFailed("CZ-ID input not found: \(inputPath)")
                throw CLIExitCode.inputError.exitCode
            }

            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: projectURL.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                emitter.emitFailed("Project directory not found: \(projectURL.path)")
                throw CLIExitCode.inputError.exitCode
            }

            let trimmedSampleName = sampleName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedSampleName.isEmpty else {
                emitter.emitFailed("--sample-name cannot be empty")
                throw CLIExitCode.inputError.exitCode
            }

            let metadataURL = metadataPath.map(URL.init(fileURLWithPath:))
            if let metadataURL, !fileManager.fileExists(atPath: metadataURL.path) {
                emitter.emitFailed("Metadata sidecar not found: \(metadataURL.path)")
                throw CLIExitCode.inputError.exitCode
            }

            let nonHostFastqURL = nonHostFastqPath.map(URL.init(fileURLWithPath:))
            if let nonHostFastqURL, !fileManager.fileExists(atPath: nonHostFastqURL.path) {
                emitter.emitFailed("Non-host FASTQ not found: \(nonHostFastqURL.path)")
                throw CLIExitCode.inputError.exitCode
            }

            let classificationsURL = projectURL.appendingPathComponent("Classifications", isDirectory: true)
            let bundleURL = classificationsURL.appendingPathComponent(
                "\(CzIdProjectImportWorkflow.bundleFileName(for: trimmedSampleName)).lungfishtax",
                isDirectory: true
            )
            func refuse(_ conflict: CzIdProjectImportError) -> ExitCode {
                emitter.emitFailed(conflict.localizedDescription)
                return CLIExitCode.outputError.exitCode
            }
            do {
                try Self.requireVacantBundle(bundleURL)
            } catch let conflict as CzIdProjectImportError {
                throw refuse(conflict)
            }

            var command = [
                CLICommandIdentity.executableName,
                "import",
                "cz-id",
                inputURL.path,
                "--project",
                projectURL.path,
                "--sample-name",
                trimmedSampleName,
            ]
            if let metadataPath {
                command.append(contentsOf: ["--metadata", metadataPath])
            }
            if let nonHostFastqPath {
                command.append(contentsOf: ["--non-host-fastq", nonHostFastqPath])
            }

            let recordedCommand = command
            let readsReportFirst = Self.isReportFile(inputURL)
            let startedAt = Date()
            let outcome = await ImportCancellation.run { () async throws -> CzIdConversion in
                try FileManager.default.createDirectory(at: classificationsURL, withIntermediateDirectories: true)
                if readsReportFirst {
                    emitter.emitProgress(0.12, message: "Reading \(inputURL.lastPathComponent)...")
                    _ = try await ImportCancellation.blocking { try CzIdDataConverter.parseTaxonReport(at: inputURL) }
                }
                emitter.emitProgress(0.35, message: "Converting \(inputURL.lastPathComponent)...")
                return try await CzIdImportPreview.withResolvedReport(
                    from: inputURL,
                    checkCancellation: { try Task.checkCancellation() }
                ) { resolved in
                    try recheckVacancy(bundleURL)
                    try Task.checkCancellation()
                    let stage = CzIdImportStage(destination: bundleURL)
                    defer { stage.cleanup() }
                    let conversion = try CzIdDataConverter.convertTaxonReport(
                        at: resolved.reportURL,
                        outputDirectory: bundleURL,
                        command: recordedCommand,
                        sourceInputURL: resolved.selectedSourceURL,
                        sampleNameOverride: trimmedSampleName,
                        additionalInputURLs: [metadataURL, nonHostFastqURL].compactMap { $0 },
                        provenanceToolName: "lungfish import cz-id",
                        provenanceParameters: [
                            "project": .file(projectURL),
                            "sampleName": .string(trimmedSampleName),
                            "czIdSchemaVersion": .string(CzIdDataConverter.schemaVersion),
                            "sourcePath": .file(inputURL),
                            "outputBundle": .file(bundleURL),
                            "metadataPath": metadataURL.map(ParameterValue.file) ?? .null,
                            "nonHostFastqPath": nonHostFastqURL.map(ParameterValue.file) ?? .null,
                        ],
                        checkCancellation: { try Task.checkCancellation() },
                        staging: stage.payload, prepare: stage.prepare, verify: stage.verify
                    )
                    try stage.publish()
                    return conversion
                }
            }

            switch outcome {
            case .success(let conversion):
                emitter.emitComplete(bundle: bundleURL, kind: .czIdResult)
                if !globalOptions.quiet {
                    let formatter = TerminalFormatter(useColors: globalOptions.useColors)
                    printHumanLine(formatter.header("CZ-ID Import"), eventsOn: eventsOn)
                    printHumanLine("", eventsOn: eventsOn)
                    printHumanLine(formatter.keyValueTable([
                        ("Sample", conversion.manifest?.sampleName ?? trimmedSampleName),
                        ("Rows", String(conversion.parsed.rows.count)),
                        ("Pipeline", conversion.parsed.metadata.pipelineVersion ?? "unknown"),
                        ("NT database", conversion.parsed.metadata.ntDatabaseVersion ?? "unknown"),
                        ("NR database", conversion.parsed.metadata.nrDatabaseVersion ?? "unknown"),
                        ("Output", bundleURL.path),
                    ]), eventsOn: eventsOn)
                    printHumanLine("", eventsOn: eventsOn)
                    printHumanLine(formatter.success("Imported CZ-ID result into \(bundleURL.path)"), eventsOn: eventsOn)
                }
            case .failure(let error) where error is CancellationError:
                throw await ImportCancellation.finish(
                    emitter: emitter,
                    command: "import cz-id",
                    parameters: ["input": .file(inputURL), "project": .file(projectURL)],
                    recordDirectory: projectURL,
                    startedAt: startedAt
                )
            case .failure(let conflict as CzIdProjectImportError):
                throw refuse(conflict)
            case .failure(let exitCode as ExitCode):
                throw exitCode
            case .failure(let error as CzIdImportStage.Unavailable):
                emitter.emitFailed(CLIFailureWords.describe(error))
                throw CLIExitCode.outputError.exitCode
            case .failure(let error):
                emitter.emitFailed(CLIFailureWords.describe(error))
                throw CLIExitCode.formatError.exitCode
            }
        }

        static func requireVacantBundle(_ url: URL) throws {
            let files = FileManager.default
            guard !files.fileExists(atPath: url.path),
                  (try? files.destinationOfSymbolicLink(atPath: url.path)) == nil else {
                throw CzIdProjectImportError.bundleAlreadyExists(url)
            }
        }

        /// Whether `url` is a taxon report file, which the command reads on its own before the conversion,
        /// rather than a ZIP archive or an extracted export folder.
        private static func isReportFile(_ url: URL) -> Bool {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return false }
            return !isDirectory.boolValue && url.pathExtension.lowercased() != "zip"
        }
    }
}

/// A private sibling holds the unpublished directory. Only payload moves into the public namespace.
private final class CzIdImportStage {
    struct Unavailable: LocalizedError {
        var errorDescription: String? =
            "Could not publish the CZ-ID result. Check the Classifications folder and its permissions."

        static let lockOccupied = Unavailable(
            errorDescription: "A CZ-ID import lock already exists for this sample. "
                + "Wait for other imports to finish, then retry. "
                + "If the lock persists, keep this project intact and import into a new project."
        )
    }

    let payload: URL
    private let destination: URL
    private let name = ".cz-id-\(UUID().uuidString)"
    private var parent: Int32 = -1
    private var stage: Int32 = -1
    private var content: Int32 = -1
    private var published = false

    init(destination: URL) {
        self.destination = destination
        payload = destination.deletingLastPathComponent()
            .appendingPathComponent(name, isDirectory: true)
            .appendingPathComponent("payload", isDirectory: true)
    }

    /// Called only after the report has parsed. The eventual bundle follows the ordinary directory
    /// umask, while the enclosing directory stays private for the duration of the conversion.
    func prepare() throws {
        guard let directory = try? NoFollowFileSystem.openDirectoryHierarchy(destination.deletingLastPathComponent())
        else { throw Unavailable() }
        parent = directory
        stage = try createDirectory(parent, name, 0o700)
        content = try createDirectory(stage, "payload", 0o777)
        try verify()
    }

    private func createDirectory(
        _ directory: Int32, _ leaf: String, _ mode: mode_t, onExists: Unavailable = Unavailable()
    ) throws -> Int32 {
        guard Darwin.mkdirat(directory, leaf, mode) == 0 else {
            if errno == EEXIST { throw onExists }
            throw Unavailable()
        }
        var created = stat()
        guard Darwin.fstatat(directory, leaf, &created, AT_SYMLINK_NOFOLLOW) == 0,
              created.st_mode & S_IFMT == S_IFDIR else { throw Unavailable() }
        let fd = Darwin.openat(directory, leaf, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw Unavailable() }
        var held = stat()
        guard Darwin.fstat(fd, &held) == 0, held.st_dev == created.st_dev, held.st_ino == created.st_ino else {
            Darwin.close(fd)
            throw Unavailable()
        }
        return fd
    }

    private func matches(_ fd: Int32, in directory: Int32, named leaf: String) -> Bool {
        var held = stat(), current = stat()
        return fd >= 0 && Darwin.fstat(fd, &held) == 0
            && Darwin.fstatat(directory, leaf, &current, AT_SYMLINK_NOFOLLOW) == 0
            && current.st_mode & S_IFMT == S_IFDIR
            && held.st_dev == current.st_dev && held.st_ino == current.st_ino
    }

    func verify() throws {
        guard let visible = try? NoFollowFileSystem.openDirectoryHierarchy(destination.deletingLastPathComponent())
        else { throw Unavailable() }
        defer { Darwin.close(visible) }
        guard matches(stage, in: visible, named: name), matches(stage, in: parent, named: name),
              matches(content, in: stage, named: "payload") else { throw Unavailable() }
    }

    func publish() throws {
        try verify()
        let finalName = destination.lastPathComponent
        // The last cancellation checkpoint precedes the exclusive name reservation. Once the
        // move succeeds the import is committed, even if SIGTERM arrives during the syscall.
        try Task.checkCancellation()
        var code = "payload".withCString { from in
            finalName.withCString { to -> Int32 in
                let status = PortableRename.nativeRenameatx(stage, from, parent, to, UInt32(RENAME_EXCL))
                return status == 0 ? 0 : errno
            }
        }
        if PortableRename.isUnsupportedExclusiveRename(code) {
            // Serialize the reservation fallback per destination without lengthening its leaf name.
            let lockName = ".cz-id-" + destination.deletingPathExtension().lastPathComponent + ".lock"
            let lock = try createDirectory(parent, lockName, 0o700, onExists: .lockOccupied)
            defer {
                if matches(lock, in: parent, named: lockName) {
                    Darwin.unlinkat(parent, lockName, AT_REMOVEDIR)
                }
                Darwin.close(lock)
            }
            try verify()
            guard matches(lock, in: parent, named: lockName) else { throw Unavailable() }
            try Task.checkCancellation()
            code = "payload".withCString { from in
                finalName.withCString { to -> Int32 in
                    let status = PortableRename.fallbackExclusiveRename(stage, from, parent, to)
                    return status == 0 ? 0 : errno
                }
            }
        }
        guard code == 0 else {
            if code == EEXIST || code == ENOTEMPTY {
                throw CzIdProjectImportError.bundleAlreadyExists(destination)
            }
            throw Unavailable()
        }
        published = true
    }

    func cleanup() {
        defer {
            if content >= 0 { Darwin.close(content) }
            if stage >= 0 { Darwin.close(stage) }
            if parent >= 0 { Darwin.close(parent) }
        }
        guard matches(stage, in: parent, named: name) else { return }
        if !published && matches(content, in: stage, named: "payload") {
            Darwin.removefileat(stage, "payload", nil, UInt32(REMOVEFILE_RECURSIVE))
        }
        if matches(stage, in: parent, named: name) {
            Darwin.unlinkat(parent, name, AT_REMOVEDIR)
        }
    }
}
