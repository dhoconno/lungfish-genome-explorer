import ArgumentParser
import Foundation
import LungfishCore
import LungfishWorkflow

struct ProvenanceCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "provenance",
        abstract: "Inspect provenance recorded in Lungfish bundles",
        subcommands: [
            BibliographySubcommand.self,
            ExportSubcommand.self,
            VerifySubcommand.self,
        ]
    )

    static func resolveProvenanceURL(_ url: URL) throws -> URL {
        try resolveProvenanceSource(url).sidecarURL
    }

    static func resolveProvenanceSource(_ url: URL) throws -> (sidecarURL: URL, envelope: ProvenanceEnvelope) {
        let resolved = try resolveProvenanceReading(url)
        return (resolved.sidecarURL, resolved.reading.envelope)
    }

    /// A record can have any name. Avoid passing a FASTQ, alignment or other non-JSON
    /// payload to the whole-document reader just to discover its adjacent record.
    private static func mayBeRecord(_ url: URL) throws -> Bool {
        do {
            guard try url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                return false
            }
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            return try hasJSONObjectPrefix(file)
        } catch let cancellation as CancellationError {
            throw cancellation
        } catch {
            // Direct reading has always been best effort. The normal finder can still succeed.
            return false
        }
    }

    /// Every shape the reader accepts starts with an object. Allow the Unicode byte order
    /// marks and up to three zero padding bytes between ASCII characters in UTF-16/32.
    /// Only rule out impossible records here. The reader still decides whether JSON is valid.
    static func hasJSONObjectPrefix(_ file: FileHandle) throws -> Bool {
        var bytes = Data()
        while bytes.count < 4 {
            try Task.checkCancellation()
            guard let chunk = try file.read(upToCount: 4 - bytes.count), !chunk.isEmpty else { break }
            bytes.append(chunk)
        }
        let marks = [
            Data([0x00, 0x00, 0xfe, 0xff]), Data([0xff, 0xfe, 0x00, 0x00]),
            Data([0xef, 0xbb, 0xbf]), Data([0xfe, 0xff]), Data([0xff, 0xfe]),
        ]
        if let mark = marks.first(where: { bytes.starts(with: $0) }) {
            bytes.removeFirst(mark.count)
        }
        var zeros = 0
        while true {
            for byte in bytes {
                switch byte {
                case 0 where zeros < 3: zeros += 1
                case 9, 10, 13, 32: zeros = 0
                default: return byte == 0x7b // opening brace
                }
            }
            try Task.checkCancellation()
            guard let chunk = try file.read(upToCount: 4096), !chunk.isEmpty else { return false }
            bytes = chunk
        }
    }

    /// The record for a sidecar, data file, bundle or folder, with the shape the reader decoded it in.
    ///
    /// A possible JSON object is read as a sidecar first, as `ProvenanceRecorder.loadEnvelope(fromSidecar:)` reads it,
    /// and otherwise found by `ProvenanceRecorder.findProvenanceReading(for:)`. A typed mapping record
    /// goes to the finder first, because only the finder converts it and reads it as a typed record,
    /// which is never the Older record format (plan decision V6).
    static func resolveProvenanceReading(_ url: URL) throws -> (sidecarURL: URL, reading: ProvenanceEnvelopeReader.Reading) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw CLIError.inputFileNotFound(path: url.path)
        }
        guard isDirectory.boolValue else {
            if MappingProvenance.isRecordFilename(url.lastPathComponent),
               let resolved = ProvenanceRecorder.findProvenanceReading(for: url) {
                return resolved
            }
            if try mayBeRecord(url),
               let reading = (try? ProvenanceEnvelopeReader.read(fromSidecar: url)) ?? nil {
                // Any JSON object reads as a primitive record, so a data file such as
                // `<reads>.lungfish-meta.json` gives way to the record that lists it as an output.
                if reading.shape == .primitive, let resolved = ProvenanceRecorder.findProvenanceReading(for: url) {
                    return resolved
                }
                return (url, reading)
            }
            if let resolved = ProvenanceRecorder.findProvenanceReading(for: url) {
                return resolved
            }
            throw CLIError.inputFileNotFound(path: ProvenanceRecorder.fileSidecarURL(for: url).path)
        }

        if let resolved = ProvenanceRecorder.findProvenanceReading(for: url) {
            return resolved
        }
        throw CLIError.inputFileNotFound(
            path: url.appendingPathComponent(ProvenanceRecorder.provenanceFilename).path
        )
    }

    static func resolveVerifiableURL(
        _ url: URL,
        signatureURL: URL? = nil,
        publicKeyURL: URL? = nil
    ) throws -> URL {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw CLIError.inputFileNotFound(path: url.path)
        }
        guard !isDirectory.boolValue else {
            return try resolveProvenanceURL(url)
        }
        if isProvenanceSidecarURL(url)
            || signatureURL != nil
            || publicKeyURL != nil
            || hasDefaultSigningArtifacts(for: url) {
            return url
        }
        return try resolveProvenanceURL(url)
    }

    private static func isProvenanceSidecarURL(_ url: URL) -> Bool {
        url.lastPathComponent == ProvenanceRecorder.provenanceFilename
            || url.lastPathComponent.hasSuffix(".lungfish-provenance.json")
    }

    private static func hasDefaultSigningArtifacts(for url: URL) -> Bool {
        FileManager.default.fileExists(atPath: ProvenanceSigningConfiguration.signatureURL(for: url).path)
            && FileManager.default.fileExists(atPath: ProvenanceSigningConfiguration.publicKeyURL(for: url).path)
    }

    struct VerifySubcommand: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "verify",
            abstract: "Verify a signed Lungfish provenance sidecar"
        )

        @Argument(help: "Provenance sidecar file, bundle, or output directory")
        var file: String

        @Option(name: .customLong("signature"), help: "Signature artifact path; defaults to <sidecar>.signature.json")
        var signature: String?

        @Option(name: .customLong("public-key"), help: "Public key artifact path; defaults to <sidecar>.pub")
        var publicKey: String?

        func run() async throws {
            let signatureURL = signature.map { URL(fileURLWithPath: $0) }
            let publicKeyURL = publicKey.map { URL(fileURLWithPath: $0) }
            let provenanceURL = try ProvenanceCommand.resolveVerifiableURL(
                URL(fileURLWithPath: file),
                signatureURL: signatureURL,
                publicKeyURL: publicKeyURL
            )
            do {
                let result = try ProvenanceSignatureVerifier.verify(
                    provenanceURL: provenanceURL,
                    signatureURL: signatureURL,
                    publicKeyURL: publicKeyURL
                )
                print("Signature valid")
                print("Provider: \(result.provider)")
                print("Provenance SHA-256: \(result.provenanceSHA256)")
                print("Signature: \(result.signatureURL.path)")
                print("Public key: \(result.publicKeyURL.path)")
            } catch ProvenanceSignatureVerificationError.signatureMissing(_) where signature == nil {
                // A record with no signature file is not a failed workflow, so it gets its own words and the input error
                // exit code (3) of the CLI exit-code contract, the code of a request the command cannot do with the file it
                // was given. A tampered or malformed signature keeps the workflow error code (64). Phase 3.3 lane P3WORDS,
                // row P3-PV. The exit code was 64 before, and a script that tests for 64 now sees 3 for this case.
                let words = Self.unsignedRecordWords(for: provenanceURL).joined(separator: "\n") + "\n"
                FileHandle.standardError.write(Data(words.utf8))
                throw CLIExitCode.inputError.exitCode
            } catch {
                throw CLIError.wrapping(error)
            }
        }

        /// What the command says about a record with no signature file beside it, one line each. It says that there is
        /// nothing to verify, names the record and the signature file it looked for, says when Lungfish signs a record and
        /// what to do, and names the bundle
        /// whose signed record states the folder of an unsigned copy, such as the copy a Viral Recon run keeps in its
        /// results folder on purpose.
        static func unsignedRecordWords(for provenanceURL: URL) -> [String] {
            var lines = [
                "This record carries no signature, so there is nothing to verify.",
                "Record \(provenanceURL.path)",
                "Looked for the signature file "
                    + "\(ProvenanceSigningConfiguration.signatureURL(for: provenanceURL).path) and did not find it.",
                "Lungfish signs a record only when LUNGFISH_PROVENANCE_SIGNING_KEY or LUNGFISH_PROVENANCE_SIGNING_KEY_FILE "
                    + "is set as the record is written. The first holds the key and the second holds the path of a file "
                    + "that holds the key. To get a signed record, set one of them and run the analysis again. Some records, "
                    + "such as a database install receipt, are never signed.",
            ]
            let workflowName = ((try? ProvenanceEnvelopeReader.read(fromSidecar: provenanceURL)) ?? nil)?.envelope.workflowName
            // The run bundle's own record comes from the same run, so it matches by name too, and it is not the copy.
            let inRunBundle = provenanceURL.deletingLastPathComponent().pathExtension == NFCoreRunBundleStore.directoryExtension
            let isViralRecon = !inRunBundle
                && (workflowName?.lowercased().filter(\.isLetter).contains("viralrecon") ?? false)
            let bundle = signedRecordFolder(statingTheFolderOf: provenanceURL)
            if isViralRecon {
                lines.append("A Viral Recon run keeps an unsigned copy of its record in its results folder on purpose, and "
                    + "the record in its run bundle states the digest of this folder.")
            }
            if let bundle {
                // Quoted for a shell, so a bundle in `My Project.lungfish` pastes as one word.
                let quoted = "'" + bundle.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
                lines.append("The signed record is in the bundle \(bundle.path). To check its signature, run this command.")
                lines.append("  lungfish-cli provenance verify \(quoted)")
            } else if isViralRecon {
                lines.append("When the run had a signing key, its run bundle holds the signed record. To check its "
                    + "signature, run lungfish-cli provenance verify on that bundle.")
            }
            return lines
        }

        /// The folder near the one that holds `sidecarURL` whose signed record states that folder, or a file in it, as an
        /// output. It looks in the two folders above, and in the folders beside, the one that holds the record.
        static func signedRecordFolder(statingTheFolderOf sidecarURL: URL) -> URL? {
            let fileManager = FileManager.default
            let folder = sidecarURL.deletingLastPathComponent().standardizedFileURL
            let parent = folder.deletingLastPathComponent()
            let beside = ((try? fileManager.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)) ?? [])
                .sorted { $0.path < $1.path }
            for candidate in [parent, parent.deletingLastPathComponent()] + beside
            where candidate.standardizedFileURL.path != folder.path {
                let record = candidate.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
                guard fileManager.fileExists(atPath: ProvenanceSigningConfiguration.signatureURL(for: record).path),
                      let reading = (try? ProvenanceEnvelopeReader.read(fromSidecar: record)) ?? nil else { continue }
                let stated = reading.envelope.outputs + reading.envelope.steps.flatMap(\.outputs)
                let statesFolder = stated.contains { descriptor in
                    let path = URL(fileURLWithPath: descriptor.path).standardizedFileURL.path
                    return path == folder.path || path.hasPrefix(folder.path + "/")
                }
                if statesFolder { return candidate }
            }
            return nil
        }
    }

    struct ExportSubcommand: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "export",
            abstract: "Export reproducible reports from a Lungfish provenance sidecar"
        )

        @Argument(help: "Provenance sidecar file, bundle, or output directory")
        var input: String

        @Option(
            name: [.customLong("format"), .customLong("export-format"), .customShort("f")],
            help: "Export format: shell, python, nextflow, snakemake, methods, json"
        )
        var exportFormat: String

        @Option(name: .customLong("output"), help: "Output directory for the export bundle")
        var output: String

        @Flag(
            name: .customLong("allow-unpinned"),
            help: "Write a shell, Python, Nextflow or Snakemake export even when LGE cannot pin a step's tool version, and name each such step in the script and its export record"
        )
        var allowUnpinned = false

        func run() async throws {
            let request = ExportRequest(
                input: input, exportFormat: exportFormat, output: output, allowUnpinned: allowUnpinned,
                processArguments: CommandLine.arguments
            )
            // The first SIGTERM cancels the export. The report is built in a staging folder, so a cancel stops at the
            // checkpoint before anything reaches the output, removes the staging folder and exits 125 (decision
            // MGR-12.38-B9, item 4). `--format` names the report format here, so the leaf has no `GlobalOptions` and
            // cannot run under `ViewerExportLeaf.run`.
            let outcome = await runCancellingOnSIGTERM { try Self.exportReport(request) }
            switch outcome {
            case .success(let lines):
                for line in lines {
                    print(line)
                }
            case .failure(let error) where error is CancellationError:
                print(ViewerExportLeaf.cancelledMessage)
                throw CLIExitCode.cancelled.exitCode
            case .failure(let error as CLIError):
                throw error
            case .failure(let error):
                throw CLIError.wrapping(error)
            }
        }

        /// What `run()` hands the SIGTERM scope, which holds only values that can cross to its task.
        struct ExportRequest: Sendable {
            let input: String
            let exportFormat: String
            let output: String
            let allowUnpinned: Bool
            let processArguments: [String]
        }

        /// Resolves the source, runs the pin gate before anything is written, builds the report in a staging folder and
        /// publishes it. Returns the lines the command prints.
        static func exportReport(_ request: ExportRequest) throws -> [String] {
            let inputURL = URL(fileURLWithPath: request.input)
            let outputURL = URL(fileURLWithPath: request.output)
            let candidate = try ProvenanceCommand.resolveProvenanceReading(inputURL)
            let selectedExportFormat = try ProvenanceExportFormat.cliValue(request.exportFormat)
            let provenanceSource = try checkedSource(input: inputURL, candidate: candidate)
            let exporter = ProvenanceExporter()
            // Plan decision S7. The gate runs before anything is written, never inside exportBundle.
            let gate = exporter.pinGate(
                for: provenanceSource.reading.envelope,
                shape: provenanceSource.reading.shape,
                format: selectedExportFormat,
                sourceSidecarURL: provenanceSource.sidecarURL,
                sourceRootURL: inputURL
            )
            guard gate.permitsExport(allowUnpinned: request.allowUnpinned) else {
                throw CLIError.validationFailed(errors: gate.refusalLines)
            }
            // Decision P6-1. A Nextflow pipeline tells files apart by name alone, so a run whose files of one name
            // lie in several folders is refused before anything is written. `--allow-unpinned` never waives it.
            if selectedExportFormat == .nextflow {
                let sharedNames = exporter.nextflowSharedNameRefusal(
                    for: provenanceSource.reading.envelope,
                    sourceSidecarURL: provenanceSource.sidecarURL,
                    sourceRootURL: inputURL
                )
                guard sharedNames.isEmpty else { throw CLIError.validationFailed(errors: sharedNames) }
            }
            var fallbackArgv = [
                CLICommandIdentity.executableName, "provenance", "export",
                request.input,
                "--export-format", request.exportFormat,
                "--output", request.output
            ]
            if request.allowUnpinned {
                fallbackArgv.append(ProvenanceExporter.allowUnpinnedFlag)
            }
            let exportArgv = Self.exportArgv(processArguments: request.processArguments, fallback: fallbackArgv)
            let bundle = try stageAndPublish(
                outputURL: outputURL, beforePublish: provenanceSource.beforePublish
            ) { stagingURL in
                try exporter.exportBundle(
                    provenanceSource.reading.envelope,
                    format: selectedExportFormat,
                    to: stagingURL,
                    sourceSidecarURL: provenanceSource.sidecarURL,
                    sourceRootURL: inputURL,
                    exportArgv: exportArgv,
                    allowUnpinned: request.allowUnpinned,
                    recordedAs: outputURL
                )
            }
            return ["Exported provenance \(selectedExportFormat.rawValue) to \(bundle.primaryArtifactURL.path)"]
                + bundle.signedReportArtifactURLs.map { "Wrote signed report artifact to \($0.path)" }
                + bundle.copiedSidecarURLs.map { "Wrote provenance artifact to \($0.path)" }
        }

        /// A directory or explicit record requests history. A data file requests the
        /// record of that file's current bytes. Check before staging and guard both
        /// generations again after staging without hashing the payload twice.
        static func checkedSource(
            input: URL, candidate: (sidecarURL: URL, reading: ProvenanceEnvelopeReader.Reading)
        ) throws -> (sidecarURL: URL, reading: ProvenanceEnvelopeReader.Reading, beforePublish: () throws -> Void) {
            let record = candidate.sidecarURL
            guard input.standardizedFileURL.path != record.standardizedFileURL.path else {
                return (record, candidate.reading, {})
            }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: input.path, isDirectory: &isDirectory) else {
                throw CLIError.inputFileNotFound(path: input.path)
            }
            guard !isDirectory.boolValue else { return (record, candidate.reading, {}) }

            let refusal = CLIError.validationFailed(errors: [
                "Could not verify this file against the output SHA-256 and size in its provenance record.",
                "Restore the matching file and record or repeat the operation in a new location.",
                "To inspect the historical record alone, give the sidecar file as the input."
            ])
            // Discovery already decoded a candidate before we knew which record to stamp.
            // Read it again between stamps and use only this reading for validation, the
            // pin gate and rendering. The finder preserves typed mappings and avoids
            // probing the data file itself as JSON again.
            try Task.checkCancellation()
            guard let recordStamp = ProvenanceFileStamp(url: record),
                  let source = ProvenanceRecorder.findProvenanceReading(for: input),
                  source.sidecarURL.standardizedFileURL.path == record.standardizedFileURL.path,
                  ProvenanceFileStamp(url: record) == recordStamp else { throw refusal }
            let fileStamp: ProvenanceFileStamp
            do {
                fileStamp = try source.reading.envelope.validateOutputFile(at: input, recordURL: record) {
                    try Task.checkCancellation()
                }
            } catch let cancellation as CancellationError {
                throw cancellation
            } catch {
                throw refusal
            }
            return (record, source.reading, {
                guard ProvenanceFileStamp(url: input) == fileStamp,
                      ProvenanceFileStamp(url: record) == recordStamp else {
                    throw CLIError.validationFailed(errors: [
                        "The selected file or its record changed during export. Check both files and try again."
                    ])
                }
            })
        }

        /// Builds in a hidden sibling of a new `outputURL`, or in a hidden folder inside an existing one, named as the
        /// shared export code names its temporary files, reaches the cancel checkpoint, then publishes (decision
        /// MGR-12.38-B9, items 2 and 3). A new folder takes one exclusive rename. An existing folder keeps today's
        /// merge, so the files the report does not write stay. The staging folder is removed on every end.
        static func stageAndPublish<Staged>(outputURL: URL, stage: (URL) throws -> Staged) throws -> Staged {
            try stageAndPublish(outputURL: outputURL, beforePublish: {}, stage: stage)
        }

        static func stageAndPublish<Staged>(
            outputURL: URL, beforePublish: () throws -> Void, stage: (URL) throws -> Staged
        ) throws -> Staged {
            let fileManager = FileManager.default
            var isDirectory: ObjCBool = false
            let exists = fileManager.fileExists(atPath: outputURL.path, isDirectory: &isDirectory)
            if exists, !isDirectory.boolValue {
                throw CLIError.validationFailed(errors: ["The output \(outputURL.path) is a file. Choose a folder."])
            }
            // A new folder stages beside itself, so that one rename publishes it. An existing folder stages inside
            // itself, on the volume the files land on and where the user could already write, so a parent that is not
            // writable (a volume root, the home folder) or a symlink to another volume works as it did when the leaf
            // wrote straight into the folder.
            let stagingName = ".\(outputURL.lastPathComponent).\(UUID().uuidString).export.tmp"
            let stagingURL = (exists ? outputURL : outputURL.deletingLastPathComponent())
                .appendingPathComponent(stagingName, isDirectory: true)
            defer { try? fileManager.removeItem(at: stagingURL) }
            let staged = try stage(stagingURL)
            try ViewerExportLeaf.checkpointAfterStaging()
            try beforePublish()
            if exists {
                try publishMerging(stagingURL, into: outputURL)
            } else {
                _ = try PortableRename.exclusive(stagingURL, to: outputURL)
            }
            return staged
        }

        /// Moves each staged file to its relative path in the existing folder `outputURL`, replacing a file of the same
        /// name and creating folders as needed, with the export record last. A staged folder against a file of the
        /// same name in `outputURL`, or the reverse, fails before anything in `outputURL` changes.
        static func publishMerging(_ stagingURL: URL, into outputURL: URL) throws {
            let fileManager = FileManager.default
            var folders: [String] = []
            var files: [String] = []
            for relative in try fileManager.subpathsOfDirectory(atPath: stagingURL.path).sorted() {
                let attributes = try fileManager.attributesOfItem(atPath: stagingURL.appendingPathComponent(relative).path)
                if (attributes[.type] as? FileAttributeType) == .typeDirectory {
                    folders.append(relative)
                } else {
                    files.append(relative)
                }
            }
            func isFolder(_ relative: String) -> Bool? {
                var isDirectory: ObjCBool = false
                guard fileManager.fileExists(atPath: outputURL.appendingPathComponent(relative).path, isDirectory: &isDirectory) else {
                    return nil
                }
                return isDirectory.boolValue
            }
            for relative in folders where isFolder(relative) == false {
                throw CLIError.workflowFailed(reason: "The output holds a file named \(relative), where the export needs a folder.")
            }
            for relative in files where isFolder(relative) == true {
                throw CLIError.workflowFailed(reason: "The output holds a folder named \(relative), where the export needs a file.")
            }
            let recordURL = stagingURL.appendingPathComponent("provenance", isDirectory: true)
                .appendingPathComponent(ProvenanceRecorder.provenanceFilename)
            let last = [
                ProvenanceSigningConfiguration.signatureURL(for: recordURL),
                ProvenanceSigningConfiguration.publicKeyURL(for: recordURL),
                recordURL,
            ].map { "provenance/" + $0.lastPathComponent }
            for relative in folders {
                try fileManager.createDirectory(
                    at: outputURL.appendingPathComponent(relative, isDirectory: true), withIntermediateDirectories: true
                )
            }
            for relative in files.filter({ !last.contains($0) }) + last.filter({ files.contains($0) }) {
                let source = stagingURL.appendingPathComponent(relative).path
                let destination = outputURL.appendingPathComponent(relative).path
                guard rename(source, destination) == 0 else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
            }
        }

        static func exportArgv(processArguments: [String], fallback: [String]) -> [String] {
            guard let provenanceIndex = processArguments.firstIndex(of: "provenance"),
                  processArguments.indices.contains(processArguments.index(after: provenanceIndex)),
                  processArguments[processArguments.index(after: provenanceIndex)] == "export" else {
                return fallback
            }
            // Every export leaf records `lungfish-cli` first (`ViewerExportInvocation.canonicalArgv()`), whatever path
            // launched it, so a replay line reads the same on every machine.
            return [CLICommandIdentity.executableName] + processArguments.dropFirst()
        }
    }

    struct BibliographySubcommand: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "bibliography",
            abstract: "Generate a citation list from a bundle's provenance"
        )

        @Argument(help: "Bundle or output directory containing Lungfish provenance")
        var bundle: String

        func run() async throws {
            let bundleURL = URL(fileURLWithPath: bundle)
            guard FileManager.default.fileExists(atPath: bundleURL.path) else {
                throw CLIError.inputFileNotFound(path: bundle)
            }

            guard let provenance = loadProvenance(from: bundleURL) else {
                throw CLIError.workflowFailed(
                    reason: "No Lungfish provenance sidecar found in \(bundleURL.path)"
                )
            }

            let bibliography = ToolBibliographyCatalog.bibliography(for: provenance)
            printBibliography(bibliography, bundleURL: bundleURL)
        }

        private func loadProvenance(from bundleURL: URL) -> WorkflowRun? {
            if let rootSidecar = ProvenanceRecorder.load(from: bundleURL) {
                return rootSidecar
            }

            for candidate in provenanceCandidates(for: bundleURL) {
                if let run = decodeWorkflowRun(at: candidate) {
                    return run
                }
            }

            return nil
        }

        private func provenanceCandidates(for bundleURL: URL) -> [URL] {
            let provenanceDirectory = bundleURL.appendingPathComponent("provenance", isDirectory: true)
            var candidates = [
                provenanceDirectory.appendingPathComponent("bundle.lungfish-provenance.json"),
                bundleURL.appendingPathComponent("bundle.lungfish-provenance.json"),
            ]

            guard let contents = try? FileManager.default.contentsOfDirectory(
                at: provenanceDirectory,
                includingPropertiesForKeys: nil
            ) else {
                return candidates
            }

            let sidecars = contents
                .filter { url in
                    url.pathExtension == "json" || url.lastPathComponent.hasSuffix(".lungfish-provenance.json")
                }
                .sorted { $0.path < $1.path }

            for sidecar in sidecars where !candidates.contains(sidecar) {
                candidates.append(sidecar)
            }

            return candidates
        }

        private func decodeWorkflowRun(at url: URL) -> WorkflowRun? {
            return (try? ProvenanceEnvelopeReader.load(fromSidecar: url))??.legacyWorkflowRun()
        }

        private func printBibliography(_ bibliography: ProvenanceBibliographyResult, bundleURL: URL) {
            print("Bibliography for bundle: \(bundleURL.path)")
            print("")

            if bibliography.citations.isEmpty {
                print("No known tool citations were matched from this provenance record.")
            } else {
                for citation in bibliography.citations {
                    print("- \(citation.displayName): \(citation.citation)\(citationSuffix(for: citation))")
                }
            }

            guard !bibliography.unmatchedTools.isEmpty else { return }

            print("")
            print("Tools without known citations")
            for tool in bibliography.unmatchedTools {
                print("- \(tool.toolName) \(tool.toolVersion)")
            }
        }

        private func citationSuffix(for citation: ToolCitation) -> String {
            var parts: [String] = []
            if let doi = citation.doi {
                parts.append("DOI: \(doi)")
            }
            if let url = citation.url {
                parts.append(url)
            }
            return parts.isEmpty ? "" : " " + parts.joined(separator: " ")
        }
    }
}
