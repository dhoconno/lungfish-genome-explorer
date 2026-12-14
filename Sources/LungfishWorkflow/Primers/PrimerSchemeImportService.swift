import Foundation
import LungfishCore
import LungfishIO

public struct PrimerSchemeImportRequest: Sendable {
    public let bedURL: URL
    public let fastaURL: URL?
    public let attachments: [URL]
    public let outputURL: URL
    public let projectURL: URL?
    public let displayName: String?
    public let canonicalAccession: String?
    public let equivalentAccessions: [String]
    public let argv: [String]
    public let workflowName: String
    public let toolVersion: String
    /// Manifest description, for example which reference a designed scheme's coordinates belong to.
    public let description: String?
    /// Manifest source tag. Imports write "imported"; designs saved from an analysis write "designed".
    public let source: String?
    /// Attachment descriptions keyed by the attachment file name.
    public let attachmentDescriptions: [String: String]
    /// Present when the BED was derived from a saved primer analysis rather than supplied by the user.
    public let derivation: PrimerSchemeDerivation?
    /// The reference FASTA the primers sit on, kept in the bundle unchanged as `reference.fasta` (F10).
    public let referenceURL: URL?

    public init(
        bedURL: URL,
        fastaURL: URL?,
        attachments: [URL],
        outputURL: URL,
        projectURL: URL?,
        displayName: String?,
        canonicalAccession: String?,
        equivalentAccessions: [String],
        argv: [String],
        workflowName: String,
        toolVersion: String,
        description: String? = nil,
        source: String? = nil,
        attachmentDescriptions: [String: String] = [:],
        derivation: PrimerSchemeDerivation? = nil,
        referenceURL: URL? = nil
    ) {
        self.referenceURL = referenceURL
        self.description = description
        self.source = source
        self.attachmentDescriptions = attachmentDescriptions
        self.derivation = derivation
        self.bedURL = bedURL
        self.fastaURL = fastaURL
        self.attachments = attachments
        self.outputURL = outputURL
        self.projectURL = projectURL
        self.displayName = displayName
        self.canonicalAccession = canonicalAccession
        self.equivalentAccessions = equivalentAccessions
        self.argv = argv
        self.workflowName = workflowName
        self.toolVersion = toolVersion
    }
}

/// Where a designed scheme came from. Recorded in both provenance forms so the
/// bundle can be traced back to the exact saved result.
public struct PrimerSchemeDerivation: Sendable {
    public let analysisURL: URL
    public let resultID: UUID
    public let resultLabel: String
    public let engine: String
    public let referenceStatement: String
    /// Saved analysis files the BED and reference were derived from.
    public let sourceArtifactURLs: [URL]
    public let notes: [String]
    /// The design's own amplicon count, which outranks folding BED names.
    public let ampliconCount: Int

    public init(analysisURL: URL, resultID: UUID, resultLabel: String, engine: String, referenceStatement: String,
                sourceArtifactURLs: [URL], notes: [String], ampliconCount: Int) {
        self.analysisURL = analysisURL; self.resultID = resultID; self.resultLabel = resultLabel
        self.engine = engine; self.referenceStatement = referenceStatement
        self.sourceArtifactURLs = sourceArtifactURLs; self.notes = notes; self.ampliconCount = ampliconCount
    }
}

public struct PrimerSchemeImportResult: Sendable {
    public let bundleURL: URL
    /// Lines both import routes show, such as what primer trim does with a BED file that has no strand column
    /// (``PrimerSchemeResolver/strandNotice(forBEDAt:)``, PRIMER-BED-NO-STRAND-WRONG-TRIM).
    public var notices: [String] = []
}

public enum PrimerSchemeImportError: Error, LocalizedError, Sendable {
    case emptyName
    case missingBED(URL)
    case missingFASTA(URL)
    case unreadableBED(String)
    case emptyCanonicalAccession
    case bundleAlreadyExists(URL)
    case writeFailed(String)
    /// The downsampler's reader refused the BED, or its contigs are missing from the reference. The words name the file
    /// and the line.
    case refusedBED(String)
    case missingReference(URL)

    public var errorDescription: String? {
        switch self {
        case .emptyName:
            return "Give the primer scheme a file-safe output name ending in .lungfishprimers."
        case .missingBED(let url):
            return "Primer BED file not found: \(url.path)"
        case .missingFASTA(let url):
            return "Primer FASTA file not found: \(url.path)"
        case .unreadableBED(let reason):
            return "Could not read the primer BED: \(reason)"
        case .emptyCanonicalAccession:
            return "Could not infer a reference accession from the BED. Pass --reference-accession explicitly."
        case .bundleAlreadyExists(let url):
            return "A primer scheme bundle already exists at \(url.path)."
        case .writeFailed(let reason):
            return "Failed to write the primer-scheme bundle: \(reason)"
        case .refusedBED(let words):
            return words
        case .missingReference(let url):
            return "Reference FASTA not found: \(url.path)"
        }
    }
}

public enum PrimerSchemeImportService {
    @discardableResult
    public static func importBundle(request: PrimerSchemeImportRequest) throws -> PrimerSchemeImportResult {
        let runClock = ProvenanceRunClock()
        let fm = FileManager.default
        guard fm.fileExists(atPath: request.bedURL.path) else {
            throw PrimerSchemeImportError.missingBED(request.bedURL)
        }
        if let fastaURL = request.fastaURL, !fm.fileExists(atPath: fastaURL.path) {
            throw PrimerSchemeImportError.missingFASTA(fastaURL)
        }
        if let referenceURL = request.referenceURL, !fm.fileExists(atPath: referenceURL.path) {
            throw PrimerSchemeImportError.missingReference(referenceURL)
        }

        let parsedBED: ParsedBED
        do {
            parsedBED = try parseBED(request.bedURL)
        } catch let error as PrimerSchemeImportError {
            throw error
        } catch {
            throw PrimerSchemeImportError.unreadableBED(error.localizedDescription)
        }
        // A file the person gives must be a scheme LGE can run. A design saved from a primer analysis is LGE's own output
        // and is kept for primer trim even when its names give the downsampler no amplicon (varVAMP's LEFT_1).
        if request.derivation == nil { try checkWithTheDownsamplerReader(request) }

        let bundleURL = try resolvedBundleURL(outputURL: request.outputURL, projectURL: request.projectURL)
        let safeName = bundleURL.deletingPathExtension().lastPathComponent
        guard !safeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PrimerSchemeImportError.emptyName
        }
        guard !fm.fileExists(atPath: bundleURL.path) else {
            throw PrimerSchemeImportError.bundleAlreadyExists(bundleURL)
        }

        let canonical = (request.canonicalAccession?.trimmingCharacters(in: .whitespacesAndNewlines))
            .flatMap { $0.isEmpty ? nil : $0 }
            ?? parsedBED.inferredReferenceAccession
        guard let canonical, !canonical.isEmpty else {
            throw PrimerSchemeImportError.emptyCanonicalAccession
        }

        do {
            try fm.createDirectory(at: bundleURL, withIntermediateDirectories: true)
            try fm.copyItem(at: request.bedURL, to: bundleURL.appendingPathComponent("primers.bed"))
            var referenceFasta: PrimerSchemeManifest.ReferenceFASTA?
            if let referenceURL = request.referenceURL {
                let copied = bundleURL.appendingPathComponent(PrimerSchemeBundle.referenceFilename)
                try fm.copyItem(at: referenceURL, to: copied)
                referenceFasta = try PrimerSchemeReferenceDescriber.describe(copied)
            }
            if let fastaURL = request.fastaURL {
                let primersFASTA = bundleURL.appendingPathComponent("primers.fasta")
                try fm.copyItem(at: fastaURL, to: primersFASTA)
                try ThymineAlphabet.normalizeFASTAFile(at: primersFASTA)
            }
            if !request.attachments.isEmpty {
                let attachmentsDir = bundleURL.appendingPathComponent("attachments", isDirectory: true)
                try fm.createDirectory(at: attachmentsDir, withIntermediateDirectories: true)
                for attachment in request.attachments {
                    try fm.copyItem(at: attachment, to: attachmentsDir.appendingPathComponent(attachment.lastPathComponent))
                }
            }

            let references = referenceAccessions(
                canonical: canonical,
                equivalents: request.equivalentAccessions
            )
            let manifest = PrimerSchemeManifest(
                schemaVersion: referenceFasta == nil ? 1 : 2,
                name: safeName,
                displayName: request.displayName?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? safeName,
                description: request.description?.nilIfEmpty,
                organism: nil,
                referenceAccessions: references,
                primerCount: parsedBED.primerCount,
                ampliconCount: request.derivation?.ampliconCount ?? parsedBED.ampliconCount,
                source: request.source?.nilIfEmpty ?? "imported",
                sourceURL: nil,
                version: nil,
                created: runClock.startedAt,
                imported: Date(),
                attachments: request.attachments.isEmpty
                    ? nil
                    : request.attachments.map {
                        .init(path: "attachments/\($0.lastPathComponent)",
                              description: request.attachmentDescriptions[$0.lastPathComponent])
                    },
                referenceFasta: referenceFasta
            )
            try writeJSON(manifest, to: bundleURL.appendingPathComponent("manifest.json"))
            try writeMarkdownProvenance(
                request: request,
                bundleURL: bundleURL,
                canonicalAccession: canonical,
                started: runClock.startedAt
            )
            try writeWorkflowProvenance(
                request: request,
                bundleURL: bundleURL,
                canonicalAccession: canonical,
                runClock: runClock
            )
        } catch let error as PrimerSchemeImportError {
            throw error
        } catch {
            try? fm.removeItem(at: bundleURL)
            throw PrimerSchemeImportError.writeFailed(error.localizedDescription)
        }

        // The bundle keeps the BED file as given. Primer trim and Viral Recon stage strands from the names or refuse it.
        let notices = [PrimerSchemeResolver.strandNotice(forBEDAt: request.bedURL)].compactMap { $0 }
        return PrimerSchemeImportResult(bundleURL: bundleURL, notices: notices)
    }

    /// Refuses a BED the downsampler would refuse at run time, and one whose contigs the given reference lacks, with the
    /// reader's words, which name the file and the line (F10). A scheme in the project therefore always runs.
    private static func checkWithTheDownsamplerReader(_ request: PrimerSchemeImportRequest) throws {
        let name = request.bedURL.lastPathComponent
        do {
            if let referenceURL = request.referenceURL {
                _ = try AmpliconPrimerScheme.load(bed: request.bedURL, reference: referenceURL, bedName: name)
            } else {
                let text: String
                do { text = try String(contentsOf: request.bedURL, encoding: .utf8) } catch {
                    throw PrimerSchemeImportError.unreadableBED(error.localizedDescription)
                }
                _ = try AmpliconPrimerScheme(bedText: text, fileName: name)
            }
        } catch let refusal as AmpliconInputRefusal {
            throw PrimerSchemeImportError.refusedBED(refusal.message)
        }
    }

    public static func parseCounts(bedURL: URL) throws -> (primerCount: Int, ampliconCount: Int) {
        let parsed = try parseBED(bedURL)
        return (parsed.primerCount, parsed.ampliconCount)
    }

    private static func resolvedBundleURL(outputURL: URL, projectURL: URL?) throws -> URL {
        let output = outputURL.pathExtension == "lungfishprimers"
            ? outputURL
            : outputURL.appendingPathExtension("lungfishprimers")

        if let projectURL {
            let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
                .standardizedFileURL
            let parent = output.deletingLastPathComponent().standardizedFileURL
            if parent == cwd {
                let folder = try PrimerSchemesFolder.ensureFolder(in: projectURL)
                return folder.appendingPathComponent(output.lastPathComponent, isDirectory: true)
            }
        }

        if output.path.hasPrefix("/") {
            return output.standardizedFileURL
        }

        if let projectURL {
            let folder = try PrimerSchemesFolder.ensureFolder(in: projectURL)
            return folder.appendingPathComponent(output.lastPathComponent, isDirectory: true)
        }

        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(output.path, isDirectory: true)
            .standardizedFileURL
    }

    private static func referenceAccessions(
        canonical: String,
        equivalents: [String]
    ) -> [PrimerSchemeManifest.ReferenceAccession] {
        let cleanedEquivalents = equivalents
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != canonical }
        return [.init(accession: canonical, canonical: true, equivalent: false)]
            + cleanedEquivalents.map { .init(accession: $0, canonical: false, equivalent: true) }
    }

    private static func parseBED(_ bedURL: URL) throws -> ParsedBED {
        let content: String
        do {
            content = try String(contentsOf: bedURL, encoding: .utf8)
        } catch {
            throw PrimerSchemeImportError.unreadableBED(error.localizedDescription)
        }
        // A line ends at "\n", at "\r\n" (one Character in Swift, which "\n" does not match) or at a lone "\r" (Excel
        // for Mac's text save), so the recorded counts hold every primer (PRIMER-IMPORT-CRLF-COUNT).
        let lines = content
            .split(omittingEmptySubsequences: true, whereSeparator: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" })
            .map(String.init)
            .filter { line in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                return !trimmed.isEmpty && !trimmed.hasPrefix("#")
            }
        var ampliconNames = Set<String>()
        var inferredReference: String?

        for line in lines {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            if inferredReference == nil, let chrom = columns.first?.trimmingCharacters(in: .whitespacesAndNewlines), !chrom.isEmpty {
                inferredReference = chrom
            }
            guard columns.count >= 4 else { continue }
            ampliconNames.insert(normalizedAmpliconName(columns[3]))
        }

        return ParsedBED(
            primerCount: lines.count,
            ampliconCount: ampliconNames.count,
            inferredReferenceAccession: inferredReference
        )
    }

    /// Folds every oligo of one amplicon onto the amplicon name. The role tag
    /// (`_LEFT`, `_RIGHT`, `_PROBE`) and anything after it are dropped, so the
    /// designed variants `NAME_1_LEFT_1` and `NAME_1_LEFT_2`, and ARTIC spares
    /// such as `NAME_1_LEFT_alt1`, all count as amplicon `NAME_1`.
    private static let roleTagPattern = try! NSRegularExpression(
        pattern: "^(.*)_(LEFT|RIGHT|PROBE)(?:_[A-Za-z0-9]+)*$")

    static func normalizedAmpliconName(_ raw: String) -> String {
        var name = raw
        let range = NSRange(location: 0, length: (raw as NSString).length)
        if let match = roleTagPattern.firstMatch(in: raw, range: range) {
            name = (raw as NSString).substring(with: match.range(at: 1))
        }
        if let dashIndex = name.lastIndex(of: "-"),
           name.distance(from: dashIndex, to: name.endIndex) <= 3,
           name[name.index(after: dashIndex)...].allSatisfy(\.isNumber) {
            name = String(name[..<dashIndex])
        }
        return name
    }

    private static func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(value).write(to: url, options: .atomic)
    }

    private static func writeMarkdownProvenance(
        request: PrimerSchemeImportRequest,
        bundleURL: URL,
        canonicalAccession: String,
        started: Date
    ) throws {
        let command = request.argv.map(shellEscape).joined(separator: " ")
        var lines = [
            "# PROVENANCE", "",
            "Workflow: \(request.workflowName)",
            "Version: \(request.toolVersion)",
            "Command: \(command)",
            "Started: \(ISO8601DateFormatter().string(from: started))",
        ]
        if let derivation = request.derivation {
            lines += [
                "Source analysis: \(derivation.analysisURL.path)",
                "Source result: \(derivation.resultLabel) (\(derivation.resultID.uuidString))",
                "Design engine: \(derivation.engine)",
                "BED source: derived from the saved analysis result",
                "FASTA source: derived from the saved analysis result",
            ]
        } else {
            lines += [
                "BED source: \(request.bedURL.path)",
                "FASTA source: \(request.fastaURL?.path ?? "not provided")",
            ]
        }
        lines.append("Reference FASTA: \(request.referenceURL.map { "\($0.path), kept as reference.fasta" } ?? "not provided")")
        lines += [
            "Output bundle: \(bundleURL.path)",
            "Reference accession: \(canonicalAccession)",
        ]
        if let derivation = request.derivation {
            lines.append("Coordinate reference: \(canonicalAccession). \(derivation.referenceStatement)")
            lines += derivation.notes.map { "Note: \($0)" }
        }
        lines.append("Exit status: 0")
        let text = lines.joined(separator: "\n")
        try text.write(to: bundleURL.appendingPathComponent("PROVENANCE.md"), atomically: true, encoding: .utf8)
    }

    private static func writeWorkflowProvenance(
        request: PrimerSchemeImportRequest,
        bundleURL: URL,
        canonicalAccession: String,
        runClock: ProvenanceRunClock
    ) throws {
        let started = runClock.startedAt
        let now = runClock.now
        let copiedAttachmentURLs = request.attachments.map {
            bundleURL.appendingPathComponent("attachments/\($0.lastPathComponent)")
        }
        let outputURLs = [
            bundleURL.appendingPathComponent("manifest.json"),
            bundleURL.appendingPathComponent("primers.bed"),
            request.fastaURL == nil ? nil : bundleURL.appendingPathComponent("primers.fasta"),
            request.referenceURL == nil ? nil : bundleURL.appendingPathComponent(PrimerSchemeBundle.referenceFilename),
            bundleURL.appendingPathComponent("PROVENANCE.md"),
        ].compactMap { $0 } + copiedAttachmentURLs
        let inputURLs = request.derivation.map { derivation in
            [derivation.analysisURL.appendingPathComponent(PrimerAnalysisManifest.filename)] + derivation.sourceArtifactURLs
        } ?? [request.bedURL, request.fastaURL, request.referenceURL].compactMap { $0 } + request.attachments
        let inputDescriptors = try inputURLs.map {
            try ProvenanceFileDescriptor.file(
                url: $0,
                format: provenanceFormat(for: $0),
                role: .input
            )
        }
        let outputDescriptors = try outputURLs.map {
            try ProvenanceFileDescriptor.file(
                url: $0,
                format: provenanceFormat(for: $0),
                role: .output
            )
        }
        let displayName = request.displayName?.nilIfEmpty ?? bundleURL.deletingPathExtension().lastPathComponent
        let parameters: [String: ParameterValue] = [
            "bed": .file(request.bedURL),
            "fasta": request.fastaURL.map(ParameterValue.file) ?? .null,
            "reference": request.referenceURL.map(ParameterValue.file) ?? .null,
            "output": .file(bundleURL),
            "project": request.projectURL.map(ParameterValue.file) ?? .null,
            "referenceAccession": .string(canonicalAccession),
            "equivalentAccessions": .array(request.equivalentAccessions.map(ParameterValue.string)),
            "displayName": .string(displayName),
            "fastaIncluded": .boolean(request.fastaURL != nil),
            "attachmentCount": .integer(request.attachments.count),
            "sourceAnalysis": request.derivation.map { .file($0.analysisURL) } ?? .null,
            "sourceResultID": request.derivation.map { .string($0.resultID.uuidString) } ?? .null,
            "designEngine": request.derivation.map { .string($0.engine) } ?? .null,
            "coordinateReference": .string(request.derivation?.referenceStatement ?? "as supplied in the BED"),
        ]
        let defaults: [String: ParameterValue] = [
            "fasta": .null,
            "reference": .null,
            "project": .null,
            "equivalentAccessions": .array([]),
            "fastaIncluded": .boolean(false),
            "attachmentCount": .integer(0),
            "sourceAnalysis": .null,
            "sourceResultID": .null,
            "designEngine": .null,
            "coordinateReference": .string("as supplied in the BED"),
        ]
        let step = StepExecution(
            toolName: request.workflowName,
            toolVersion: request.toolVersion,
            command: request.argv,
            inputs: inputDescriptors.map(FileRecord.init(provenanceFile:)),
            outputs: outputDescriptors.map(FileRecord.init(provenanceFile:)),
            exitCode: 0,
            wallTime: now.timeIntervalSince(started),
            stderr: nil,
            startTime: started,
            endTime: now
        )
        var legacyRun = WorkflowRun(
            name: request.workflowName,
            startTime: started,
            endTime: now,
            status: .completed,
            parameters: parameters
        )
        legacyRun.steps = [step]

        let provenanceStep = ProvenanceStep(
            toolName: request.workflowName,
            toolVersion: request.toolVersion,
            argv: request.argv,
            inputs: inputDescriptors,
            outputs: outputDescriptors,
            exitStatus: 0,
            wallTimeSeconds: now.timeIntervalSince(started),
            stderr: nil,
            startedAt: started,
            completedAt: now
        )
        var builder = ProvenanceRunBuilder(
            workflowName: request.workflowName,
            workflowVersion: request.toolVersion,
            toolName: request.workflowName,
            toolVersion: request.toolVersion
        )
        .argv(request.argv)
        .durableReplayArgv(request.argv)
        .options(explicit: parameters, defaults: defaults, resolved: parameters)
        .runtime(ProvenanceRuntimeIdentity())
        .step(provenanceStep)

        for url in inputURLs {
            builder = try builder.input(url, format: provenanceFormat(for: url), role: .input)
        }
        for url in outputURLs {
            builder = try builder.output(url, format: provenanceFormat(for: url), role: .output)
        }

        let envelope = try builder.complete(
            exitStatus: 0,
            startedAt: started,
            endedAt: now,
            legacyWorkflowRun: legacyRun
        )
        try ProvenanceWriter().write(envelope, to: bundleURL)
    }

    private static func provenanceFormat(for url: URL) -> FileFormat {
        switch url.pathExtension.lowercased() {
        case "bed", "md", "txt":
            return .text
        case "fa", "fna", "fasta":
            return .fasta
        case "json":
            return .json
        default:
            return .unknown
        }
    }

    private static func shellEscape(_ argument: String) -> String {
        if argument.isEmpty { return "''" }
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_./:-=")
        if argument.unicodeScalars.allSatisfy({ safe.contains($0) }) {
            return argument
        }
        return "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

private struct ParsedBED {
    let primerCount: Int
    let ampliconCount: Int
    let inferredReferenceAccession: String?
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
