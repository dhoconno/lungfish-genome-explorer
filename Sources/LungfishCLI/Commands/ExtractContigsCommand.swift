// ExtractContigsCommand.swift - Extract selected assembly contigs
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow

struct ExtractContigsSubcommand: AsyncParsableCommand {
    enum SelectionInput: Equatable {
        case contig(String)
        case contigFile(String)
    }

    static let configuration = CommandConfiguration(
        commandName: "contigs",
        abstract: "Extract selected contigs from an assembly FASTA or managed assembly result"
    )

    @Option(name: .customLong("assembly"), help: "Managed assembly output directory containing assembly-result.json")
    var assemblyPath: String?

    @Option(name: .customLong("contigs"), help: "Contigs FASTA path")
    var contigsPath: String?

    @Option(name: .customLong("contig"), parsing: .upToNextOption, help: "Contig name to extract (repeatable)")
    var contigs: [String] = []

    @Option(name: .customLong("contig-file"), help: "Text file with one contig name per line (repeatable)")
    var contigFiles: [String] = []

    @Option(name: [.customLong("output"), .customShort("o")], help: "Output FASTA path")
    var output: String?

    @Flag(name: .customLong("bundle"), help: "Create a derived .lungfishref bundle in the project")
    var bundle: Bool = false

    @Option(name: .customLong("bundle-name"), help: "Bundle display name for --bundle mode")
    var bundleName: String?

    @Option(name: .customLong("project-root"), help: "Project root directory for --bundle mode")
    var projectRoot: String?

    @Option(name: .customLong("line-width"), help: "FASTA line width")
    var lineWidth: Int = 60

    @OptionGroup var globalOptions: GlobalOptions

    var rawSelectionArguments: [String]?

    func validate() throws {
        let sourceCount = [assemblyPath, contigsPath].compactMap { $0 }.count
        guard sourceCount == 1 else {
            throw ValidationError("Specify exactly one of --assembly or --contigs")
        }
        if let contigsPath, let words = Self.folderWords(forContigsPath: contigsPath) {
            throw ValidationError(words)
        }

        guard lineWidth >= 0 else {
            throw ValidationError("--line-width must be >= 0")
        }

        let selectedContigs = try requestedContigs()
        guard !selectedContigs.isEmpty else {
            throw ValidationError("Specify at least one --contig or provide --contig-file")
        }

        if bundle {
            guard projectRoot != nil else {
                throw ValidationError("--project-root is required with --bundle")
            }
        }
    }

    /// The words for `--contigs` given a folder, which holds no FASTA to read (EXTRACTBUNDLE). Read as a file, a folder
    /// said "The file ... doesn't exist." A reference bundle's words name the genome FASTA its manifest names and the
    /// command that extracts from the bundle itself. Nil for anything that is not a folder.
    static func folderWords(forContigsPath path: String) -> String? {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue else { return nil }
        let url = URL(fileURLWithPath: path)
        let name = url.lastPathComponent
        guard url.pathExtension.lowercased() == "lungfishref" else {
            return "--contigs takes a FASTA file, and \(name) is a folder. Pass a FASTA file instead."
        }
        let genome = (try? BundleManifest.load(from: url))?.genome
            .map { "its genome FASTA, \(url.appendingPathComponent($0.path).path)," } ?? "the genome FASTA inside it"
        return "--contigs takes a FASTA file, and \(name) is a reference bundle folder. Pass \(genome) to extract whole "
            + "sequences, or run lungfish-cli extract sequence \(name) <region> --bundle to extract a region."
    }

    func run() async throws {
        let runClock = ProvenanceRunClock()
        let source = try await loadSource()
        defer {
            if let temporaryDirectory = source.temporaryDirectory {
                try? FileManager.default.removeItem(at: temporaryDirectory)
            }
        }
        let selectedContigs = try requestedContigs()
        _ = try await source.catalog.selectionSummary(for: selectedContigs)

        if bundle {
            let projectRootURL = URL(fileURLWithPath: projectRoot ?? "")
            let bundleURL = try await buildBundle(
                source: source,
                selectedContigs: selectedContigs,
                projectRootURL: projectRootURL
            )
            do {
                try await recordProvenance(
                    source: source,
                    selectedContigs: selectedContigs,
                    outputURL: nil,
                    bundleURL: bundleURL,
                    runClock: runClock
                )
            } catch {
                try? FileManager.default.removeItem(at: bundleURL)
                throw error
            }
            FileHandle.standardOutput.write(Data("\(bundleURL.path)\n".utf8))
            if !globalOptions.quiet {
                let formatter = TerminalFormatter(useColors: globalOptions.useColors)
                FileHandle.standardError.write(
                    Data("\(formatter.success("Created bundle \(bundleURL.lastPathComponent)"))\n".utf8)
                )
            }
            return
        }

        let fasta = try await selectedContigsFASTA(selectedContigs, from: source.catalog)
        if let output {
            let outputURL = URL(fileURLWithPath: output)
            try fasta.write(to: outputURL, atomically: true, encoding: .utf8)
            try await recordProvenance(
                source: source,
                selectedContigs: selectedContigs,
                outputURL: outputURL,
                bundleURL: nil,
                runClock: runClock
            )
        } else {
            FileHandle.standardOutput.write(Data(fasta.utf8))
        }
    }

    private func recordProvenance(
        source: SourceAssembly,
        selectedContigs: [String],
        outputURL: URL?,
        bundleURL: URL?,
        runClock: ProvenanceRunClock
    ) async throws {
        let outputRecords = outputFileRecords(outputURL: outputURL, bundleURL: bundleURL)
        guard !outputRecords.isEmpty else { return }

        var parameters: [String: ParameterValue] = [
            "source": .file(source.sourceURL),
            "selectedContigs": .array(selectedContigs.map(ParameterValue.string)),
            "lineWidth": .integer(lineWidth),
            "bundle": .boolean(bundle),
            "bundleName": bundleName.map(ParameterValue.string) ?? .null
        ]
        if let outputURL {
            parameters["output"] = .file(outputURL)
        }
        if let bundleURL {
            parameters["outputBundle"] = .file(bundleURL)
        }

        try await CLIProvenanceSupport.recordSingleStepRun(
            name: "lungfish extract contigs",
            parameters: parameters,
            defaults: [
                "lineWidth": .integer(60),
                "bundle": .boolean(false),
                "bundleName": .null
            ],
            resolved: parameters,
            toolName: "lungfish extract contigs",
            toolVersion: WorkflowRun.currentAppVersion,
            command: provenanceCommand(outputURL: outputURL),
            inputs: provenanceInputRecords(for: source),
            outputs: outputRecords,
            exitCode: 0,
            wallTime: runClock.elapsed,
            stderr: nil,
            status: .completed,
            outputDirectory: bundleURL ?? outputURL?.deletingLastPathComponent() ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        )
    }

    private func outputFileRecords(outputURL: URL?, bundleURL: URL?) -> [FileRecord] {
        if let bundleURL {
            return referenceBundlePayloadURLs(in: bundleURL)
                .map { ProvenanceRecorder.fileRecord(url: $0, role: .output) }
        }

        return [outputURL]
            .compactMap { $0 }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .map { ProvenanceRecorder.fileRecord(url: $0, role: .output) }
    }

    private func referenceBundlePayloadURLs(in bundleURL: URL) -> [URL] {
        CLIProvenanceSupport.bundlePayloadURLs(in: bundleURL)
    }

    private func requestedContigs() throws -> [String] {
        let selectionInputs = resolvedSelectionInputs()
        if !selectionInputs.isEmpty {
            return try materializeContigs(from: selectionInputs)
        }

        return try materializeContigs(
            from: contigs.map(SelectionInput.contig) + contigFiles.map(SelectionInput.contigFile)
        )
    }

    private func resolvedSelectionInputs() -> [SelectionInput] {
        let rawArguments = rawSelectionArguments ?? ProcessInfo.processInfo.arguments
        return Self.selectionInputs(from: rawArguments)
    }

    private func materializeContigs(from selectionInputs: [SelectionInput]) throws -> [String] {
        var requested: [String] = []

        for selectionInput in selectionInputs {
            switch selectionInput {
            case .contig(let contig):
                let trimmed = contig.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    requested.append(trimmed)
                }
            case .contigFile(let contigFile):
                let fileURL = URL(fileURLWithPath: contigFile)
                let fileContents = try String(contentsOf: fileURL, encoding: .utf8)
                requested.append(
                    contentsOf: fileContents
                        .split(whereSeparator: \.isNewline)
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                )
            }
        }

        return requested
    }

    static func selectionInputs(from rawArguments: [String]) -> [SelectionInput] {
        let relevantArguments = relevantSelectionArguments(from: rawArguments)
        let contigPrefix = "--contig="
        let contigFilePrefix = "--contig-file="
        var selectionInputs: [SelectionInput] = []
        var index = relevantArguments.startIndex

        while index < relevantArguments.endIndex {
            let argument = relevantArguments[index]

            if argument == "--contig" {
                let valueIndex = relevantArguments.index(after: index)
                if valueIndex < relevantArguments.endIndex {
                    selectionInputs.append(.contig(relevantArguments[valueIndex]))
                    index = relevantArguments.index(after: valueIndex)
                    continue
                }
            } else if argument.hasPrefix(contigPrefix) {
                selectionInputs.append(.contig(String(argument.dropFirst(contigPrefix.count))))
            } else if argument == "--contig-file" {
                let valueIndex = relevantArguments.index(after: index)
                if valueIndex < relevantArguments.endIndex {
                    selectionInputs.append(.contigFile(relevantArguments[valueIndex]))
                    index = relevantArguments.index(after: valueIndex)
                    continue
                }
            } else if argument.hasPrefix(contigFilePrefix) {
                selectionInputs.append(.contigFile(String(argument.dropFirst(contigFilePrefix.count))))
            }

            index = relevantArguments.index(after: index)
        }

        return selectionInputs
    }

    private static func relevantSelectionArguments(from rawArguments: [String]) -> ArraySlice<String> {
        guard !rawArguments.isEmpty else {
            return []
        }

        if let contigsIndex = rawArguments.lastIndex(of: "contigs"),
           contigsIndex < rawArguments.index(before: rawArguments.endIndex) {
            return rawArguments[rawArguments.index(after: contigsIndex)...]
        }

        if let extractIndex = rawArguments.lastIndex(of: "extract"),
           extractIndex < rawArguments.index(before: rawArguments.endIndex) {
            return rawArguments[rawArguments.index(after: extractIndex)...]
        }

        return ArraySlice(rawArguments)
    }

    private func writeSelectedContigs(
        _ selectedContigs: [String],
        from catalog: AssemblyContigCatalog,
        to outputURL: URL
    ) async throws {
        let fasta = try await selectedContigsFASTA(selectedContigs, from: catalog)
        try fasta.write(to: outputURL, atomically: true, encoding: .utf8)
    }

    private func selectedContigsFASTA(
        _ selectedContigs: [String],
        from catalog: AssemblyContigCatalog
    ) async throws -> String {
        let fastas = try await catalog.sequenceFASTAs(for: selectedContigs, lineWidth: lineWidth)
        return fastas.joined()
    }

    private func buildBundle(
        source: SourceAssembly,
        selectedContigs: [String],
        projectRootURL: URL
    ) async throws -> URL {
        let refsDirectory = try ReferenceSequenceFolder.ensureFolder(in: projectRootURL)
        let tempDirectory = try ProjectTempDirectory.create(prefix: "extract-contigs-", in: projectRootURL)
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        let subsetFASTAURL = tempDirectory.appendingPathComponent("subset.fa")
        try await writeSelectedContigs(selectedContigs, from: source.catalog, to: subsetFASTAURL)

        let summary = try await source.catalog.selectionSummary(for: selectedContigs)
        let baseName = resolvedBundleName(from: source)
        let finalBundleName = makeUniqueBundleName(base: baseName, in: refsDirectory)
        let assembler = source.result.map(assemblerDisplayName(for:)) ?? "Unknown"
        let metadata = AssemblySubsetBundleMetadata.makeGroups(
            assembler: assembler,
            sourceAssemblyName: source.sourceName,
            selectedContigs: selectedContigs,
            selectionSummary: summary
        )

        let configuration = BuildConfiguration(
            name: finalBundleName,
            identifier: "org.lungfish.cli.extract-contigs.\(UUID().uuidString.lowercased())",
            fastaURL: subsetFASTAURL,
            outputDirectory: refsDirectory,
            source: SourceInfo(
                organism: finalBundleName,
                assembly: finalBundleName,
                database: "Derived Contig Subset",
                sourceURL: source.sourceURL,
                downloadDate: Date(),
                notes: "Derived from \(source.sourceName)"
            ),
            compressFASTA: false,
            metadata: metadata
        )

        return try await ReferenceBundleBuilder().build(configuration: configuration)
    }

    private func resolvedBundleName(from source: SourceAssembly) -> String {
        if let bundleName {
            let trimmed = bundleName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return "\(source.sourceName)-subset"
    }

    private func makeUniqueBundleName(base: String, in directory: URL) -> String {
        let fm = FileManager.default
        var candidate = base
        var index = 2

        while fm.fileExists(atPath: bundleURL(for: candidate, in: directory).path) {
            candidate = "\(base) \(index)"
            index += 1
        }

        return candidate
    }

    private func bundleURL(for bundleName: String, in directory: URL) -> URL {
        let safeName = bundleName
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "/", with: "-")
        return directory.appendingPathComponent("\(safeName).lungfishref", isDirectory: true)
    }

    private func provenanceInputRecords(for source: SourceAssembly) -> [FileRecord] {
        let sourceRecords = provenanceRecords(for: source.sourceURL, role: .input)
        let selectionFileRecords = resolvedSelectionInputs().flatMap { input -> [FileRecord] in
            guard case .contigFile(let path) = input else { return [] }
            return provenanceRecords(for: URL(fileURLWithPath: path), format: .text, role: .input)
        }
        return sourceRecords + selectionFileRecords
    }

    private func provenanceCommand(outputURL: URL?) -> [String] {
        var command = [CLICommandIdentity.executableName, "extract", "contigs"]
        if let assemblyPath {
            command += ["--assembly", assemblyPath]
        }
        if let contigsPath {
            command += ["--contigs", contigsPath]
        }
        let selectionInputs = resolvedSelectionInputs().isEmpty
            ? contigs.map(SelectionInput.contig) + contigFiles.map(SelectionInput.contigFile)
            : resolvedSelectionInputs()
        for input in selectionInputs {
            switch input {
            case .contig(let contig):
                command += ["--contig", contig]
            case .contigFile(let path):
                command += ["--contig-file", path]
            }
        }
        if let outputURL {
            command += ["--output", outputURL.path]
        }
        if bundle {
            command.append("--bundle")
        }
        if let bundleName {
            command += ["--bundle-name", bundleName]
        }
        if let projectRoot {
            command += ["--project-root", projectRoot]
        }
        if lineWidth != 60 {
            command += ["--line-width", "\(lineWidth)"]
        }
        return command
    }

    private func assemblerDisplayName(for result: AssemblyResult) -> String {
        if let version = result.assemblerVersion, !version.isEmpty {
            return "\(result.tool.displayName) \(version)"
        }
        return result.tool.displayName
    }

    private func loadSource() async throws -> SourceAssembly {
        if let assemblyPath {
            let assemblyURL = URL(fileURLWithPath: assemblyPath)
            let result = try AssemblyResult.load(from: assemblyURL)
            let prepared = try prepareFASTA(at: result.contigsPath, contextURL: assemblyURL)
            do {
                let catalogResult = result.replacingContigsPath(with: prepared.url)
                let catalog = try await AssemblyContigCatalog(result: catalogResult)
                return SourceAssembly(
                    result: result,
                    catalog: catalog,
                    sourceURL: assemblyURL,
                    sourceName: assemblyURL.lastPathComponent,
                    temporaryDirectory: prepared.temporaryDirectory
                )
            } catch {
                if let temporaryDirectory = prepared.temporaryDirectory {
                    try? FileManager.default.removeItem(at: temporaryDirectory)
                }
                throw error
            }
        }

        let contigsURL = URL(fileURLWithPath: contigsPath ?? "")
        let prepared = try prepareFASTA(at: contigsURL, contextURL: contigsURL)
        do {
            if !FileManager.default.fileExists(atPath: prepared.url.appendingPathExtension("fai").path) {
                try FASTAIndexBuilder.buildAndWrite(for: prepared.url)
            }
            let statistics = try AssemblyStatisticsCalculator.compute(from: prepared.url)
            let result = AssemblyResult(
                tool: .spades,
                readType: .illuminaShortReads,
                contigsPath: prepared.url,
                graphPath: nil,
                logPath: nil,
                assemblerVersion: nil,
                commandLine: "extract contigs",
                outputDirectory: contigsURL.deletingLastPathComponent(),
                statistics: statistics,
                wallTimeSeconds: 0
            )
            let catalog = try await AssemblyContigCatalog(result: result)
            return SourceAssembly(
                result: nil,
                catalog: catalog,
                sourceURL: contigsURL,
                sourceName: contigsURL.deletingPathExtension().lastPathComponent,
                temporaryDirectory: prepared.temporaryDirectory
            )
        } catch {
            if let temporaryDirectory = prepared.temporaryDirectory {
                try? FileManager.default.removeItem(at: temporaryDirectory)
            }
            throw error
        }
    }

    private func prepareFASTA(at url: URL, contextURL: URL) throws -> PreparedFASTA {
        guard url.pathExtension.lowercased() == "gz" else {
            return PreparedFASTA(url: url, temporaryDirectory: nil)
        }

        let temporaryDirectory = try ProjectTempDirectory.createFromContext(
            prefix: "extract-contigs-fasta-",
            contextURL: contextURL
        )
        let plainURL = temporaryDirectory.appendingPathComponent("contigs.fa")

        do {
            let reader = try FASTAReader(url: url)
            let writer = FASTAWriter(url: plainURL)
            try reader.forEachSequenceSync { sequence in
                try writer.append(sequence)
            }
            try FASTAIndexBuilder.buildAndWrite(for: plainURL)
            return PreparedFASTA(url: plainURL, temporaryDirectory: temporaryDirectory)
        } catch {
            try? FileManager.default.removeItem(at: temporaryDirectory)
            throw error
        }
    }
}

private struct PreparedFASTA {
    let url: URL
    let temporaryDirectory: URL?
}

private struct SourceAssembly {
    let result: AssemblyResult?
    let catalog: AssemblyContigCatalog
    let sourceURL: URL
    let sourceName: String
    let temporaryDirectory: URL?
}

private extension AssemblyResult {
    func replacingContigsPath(with path: URL) -> AssemblyResult {
        AssemblyResult(
            tool: tool,
            readType: readType,
            outcome: outcome,
            contigsPath: path,
            graphPath: graphPath,
            logPath: logPath,
            assemblerVersion: assemblerVersion,
            commandLine: commandLine,
            outputDirectory: outputDirectory,
            statistics: statistics,
            wallTimeSeconds: wallTimeSeconds,
            scaffoldsPath: scaffoldsPath,
            paramsPath: paramsPath
        )
    }
}
