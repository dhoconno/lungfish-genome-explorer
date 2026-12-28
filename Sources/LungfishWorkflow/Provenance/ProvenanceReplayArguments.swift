// ProvenanceReplayArguments.swift - The argv a provenance export replays, read from one record
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Phase 2.13 lane 13.45 (SW2 R-REPLAY), ARCH-13.45 C2 to C5. A record keeps the argv it ran (R-B2, BIO 4), so after a
// rename, a Move or a Duplicate its argv names a folder that is gone or a source the replay must never write. The rule
// below runs once for each step, inside the exporter's one replay selection, so every format replays the same argv.
// For each path word, in this order:
// 1. An output word names an output descriptor of the record, or lies (after the relocation moves it) under the record's
//    own folder and names no input descriptor. It becomes the fresh-folder token plus its path relative to the record's
//    folder, or to the project when it lies outside that folder. A replay writes nothing anywhere else.
//    The FASTQ read-ID command declares one output base. Only its derived filenames appear in the descriptors.
// 2. An input word, moved by the relocation, names an input descriptor. It becomes that descriptor's path.
// 3. Any other word goes out as recorded (C4), such as a reference database, a managed tool or a file outside the project.
// The record is never written (D1). The function reads no file.

import Foundation
import LungfishCore

/// The replay argv rule of one record: its relocation, its descriptors and its folder.
public struct ProvenanceReplayArguments: Sendable, Equatable {
    /// The path a replay writes below its fresh output folder starts with this, and each renderer spells it as its
    /// output root (`$OUTDIR` in a shell script).
    public static let freshFolder = "<replay-output>"

    public let relocation: [ProvenanceFolderRename]
    /// The input descriptors' paths, each with its recorded SHA-256 or nil.
    public let inputs: [String: String?]
    public let outputs: Set<String>
    public let recordFolder: String?
    public let project: String?
    /// The quality binning the record's options state, which ``QualityBinningReplay`` names for a step that states none.
    public let qualityBinning: String?

    public init(
        relocation: [ProvenanceFolderRename],
        inputs: [String: String?],
        outputs: Set<String>,
        recordFolder: URL?,
        projectURL: URL?,
        qualityBinning: String? = nil
    ) {
        self.relocation = relocation
        self.inputs = inputs
        self.outputs = outputs
        self.recordFolder = recordFolder?.standardizedFileURL.path
        self.project = projectURL?.standardizedFileURL.path
        self.qualityBinning = qualityBinning
    }

    /// The rule of `envelope`, read at `recordURL` (its relocation and folder). With no record URL nothing moves and
    /// only the descriptors count.
    public init(envelope: ProvenanceEnvelope, recordURL: URL?) {
        let descriptors = envelope.files + envelope.outputs + [envelope.output].compactMap { $0 }
            + envelope.steps.flatMap { $0.inputs + $0.outputs }
        var inputs: [String: String?] = [:]
        for file in descriptors where file.role == .input { inputs[Self.standardized(file.path)] = file.checksumSHA256 }
        self.init(
            relocation: recordURL.map { ProvenanceCommandPresentation.folderRenames(of: envelope, recordURL: $0) } ?? [],
            inputs: inputs,
            outputs: Set(descriptors.filter { $0.role == .output }.map { Self.standardized($0.path) }),
            recordFolder: recordURL?.deletingLastPathComponent(),
            projectURL: recordURL.flatMap { PortablePath.anchors(for: $0).project },
            qualityBinning: QualityBinningReplay.statedValue(in: envelope.options.resolvedDefaults)
                ?? QualityBinningReplay.statedValue(in: envelope.options.explicit)
        )
    }

    /// `argv` as the replay runs it. A word that holds no absolute or project path is left as it is.
    public func arguments(_ argv: [String]) -> [String] {
        var replayed = argv.map { word in
            guard let part = Self.pathPart(of: word), let path = resolved(part.path) else { return word }
            switch place(of: path) {
            case .output(let relative): return part.prefix + Self.freshFolder + (relative.isEmpty ? "" : "/" + relative)
            case .input(let moved): return part.prefix + moved
            case .recorded: return word
            }
        }

        // ReadExtractionService derives x.fastq.gz (or one file per mate) from --output x.fastq.
        // A copied record can still name the original folder in that one operand. Keep the requested
        // leaf so the CLI derives the names itself. Leave the other operands to the ordinary rule.
        guard recordFolder != nil, !outputs.isEmpty, let index = Self.readIDOutputIndex(in: argv),
              !replayed[index].hasPrefix(Self.freshFolder), resolved(argv[index]) != nil,
              let leaf = argv[index].split(separator: "/", omittingEmptySubsequences: false).last,
              !leaf.isEmpty, leaf != ".", leaf != ".." else { return replayed }
        replayed[index] = Self.freshFolder + "/" + String(leaf)
        return replayed
    }

    /// Exactly the loose FASTQ route emitted by ExtractReadsSubcommand.provenanceCommand.
    /// No BAM, bundle, other strategy or arbitrary tool's --output gets this exception.
    private static func readIDOutputIndex(in argv: [String]) -> Int? {
        guard argv.count >= 10,
              argv.starts(with: [CLICommandIdentity.executableName, "extract", "reads", "--by-id", "--ids"]),
              !argv[5].isEmpty, !argv[5].hasPrefix("--") else { return nil }
        var i = 6
        while i + 1 < argv.count, argv[i] == "--source" {
            guard !argv[i + 1].isEmpty, !argv[i + 1].hasPrefix("--") else { return nil }
            i += 2
        }
        guard i > 6 else { return nil }
        if i < argv.count, ["--keep-read-pairs", "--no-keep-read-pairs"].contains(argv[i]) { i += 1 }
        guard i + 1 < argv.count, argv[i] == "--output" else { return nil }
        if i + 2 != argv.count {
            guard i + 4 == argv.count, argv[i + 2] == AnalysisTimeLimit.optionName,
                  let minutes = Int(argv[i + 3]), AnalysisTimeLimit(minutes: minutes) != nil else { return nil }
        }
        return i + 1
    }

    /// The inputs the replay of `argv` reads, each with the SHA-256 its descriptor recorded or nil for a legacy record,
    /// in argv order, once each (C3).
    public func checkedInputs(_ argv: [String]) -> [(path: String, sha256: String?)] {
        var seen = Set<String>()
        return argv.compactMap { word in
            guard let part = Self.pathPart(of: word), let path = resolved(part.path),
                  case .input(let moved) = place(of: path), seen.insert(moved).inserted else { return nil }
            return (moved, inputs[moved] ?? nil)
        }
    }

    enum Place: Equatable {
        case output(String)
        case input(String)
        case recorded
    }

    func place(of path: String) -> Place {
        let moved = relocation.lazy.compactMap { $0.moving(path) }.first ?? path
        if outputs.contains(moved) || outputs.contains(path) {
            return .output(freshTail(of: moved))
        }
        if let folder = recordFolder, moved == folder || moved.hasPrefix(folder + "/"), inputs[moved] == nil {
            return .output(freshTail(of: moved))
        }
        return inputs[moved] != nil ? .input(moved) : .recorded
    }

    /// What a replay writes below its fresh folder for `path`: `path` below the record's folder, or below the project,
    /// or its last name. The cut below a root is `GUIImportedProvenanceRehydrator.relativePath(for:under:)`, a string
    /// function that reads no file.
    private func freshTail(of path: String) -> String {
        for root in [recordFolder, project].compactMap({ $0 }) {
            if path == root { return "" }
            if let tail = GUIImportedProvenanceRehydrator.relativePath(for: path, under: root) { return tail }
        }
        return URL(fileURLWithPath: path).lastPathComponent
    }

    private func resolved(_ path: String) -> String? {
        if path.hasPrefix(PortablePath.projectPrefix) {
            guard let project else { return nil }
            return Self.standardized(project + "/" + path.dropFirst(PortablePath.projectPrefix.count))
        }
        return path.hasPrefix("/") ? Self.standardized(path) : nil
    }

    private static func standardized(_ path: String) -> String {
        path.hasPrefix("/") ? URL(fileURLWithPath: path).standardizedFileURL.path : path
    }

    // MARK: - The input check (C3)

    /// The shell lines that stop the replay of `steps` before its output folder is made when an input it reads is
    /// missing or holds another SHA-256 than the record's. An input with no recorded digest gets a comment instead.
    func shellInputCheck(_ steps: [StepExecution]) -> String {
        let inputs = checkedInputs(steps.flatMap { $0.durableReplayArgv ?? $0.command })
        guard !inputs.isEmpty else { return "" }
        var s = "# Each input is checked against the SHA-256 the record holds before any tool runs.\n"
        s += "lge_check_input() {\n"
        s += "  [ -f \"$1\" ] || { printf 'Input %s is missing. The record holds SHA-256 %s.\\n' \"$1\" \"$2\" >&2; exit 1; }\n"
        s += "  actual=\"$(shasum -a 256 < \"$1\" | cut -d ' ' -f 1)\"\n"
        s += "  [ \"$actual\" = \"$2\" ] || { printf 'Input %s has SHA-256 %s. The record holds %s.\\n' \"$1\" \"$actual\" \"$2\" >&2; exit 1; }\n"
        s += "}\n"
        for input in inputs {
            s += input.sha256.map { "lge_check_input \(shellWord(input.path)) \($0)\n" }
                ?? "# \(Self.commentSafe(input.path)) was not checked. The record holds no SHA-256 for it.\n"
        }
        return s
    }

    /// `path` as one shell word that expands nothing but `$PROJECT`, as `"$PROJECT/tail"` below the project (or
    /// `"$PROJECT"/'tail'` when the tail needs quoting) and quoted as needed outside it.
    private func shellWord(_ path: String) -> String {
        guard let project, path.hasPrefix(project + "/") else { return shellEscape(path) }
        let tail = String(path.dropFirst(project.count + 1))
        let quoted = shellEscape(tail)
        return quoted == tail ? "\"$PROJECT/\(tail)\"" : "\"$PROJECT\"/" + quoted
    }

    /// `value` with its line breaks spelt out, so it stays inside one comment line.
    private static func commentSafe(_ value: String) -> String {
        value.replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\r", with: "\\r")
    }

    /// `value` as a Python string literal in double quotes.
    private static func pythonLiteral(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t") + "\""
    }

    /// The Python lines of ``shellInputCheck(_:)``.
    func pythonInputCheck(_ steps: [StepExecution]) -> String {
        let inputs = checkedInputs(steps.flatMap { $0.durableReplayArgv ?? $0.command })
        guard !inputs.isEmpty else { return "" }
        var s = "# Each input is checked against the SHA-256 the record holds before any tool runs.\nimport hashlib\n"
        s += "def lge_sha256(path):\n    digest = hashlib.sha256()\n    with open(path, \"rb\") as handle:\n        for chunk in iter(lambda: handle.read(1 << 20), b\"\"):\n            digest.update(chunk)\n    return digest.hexdigest()\n"
        for input in inputs {
            let relative = spelled(input.path, root: "")
            let quoted = Self.pythonLiteral(relative)
            let path = relative.hasPrefix("/") ? "Path(\(quoted))" : "PROJECT / \(quoted)"
            guard let sha = input.sha256 else {
                s += "# \(quoted) was not checked. The record holds no SHA-256 for it.\n"
                continue
            }
            s += "if not (\(path)).is_file():\n"
            s += "    sys.exit(\"Input \" + str(\(path)) + \" is missing. The record holds SHA-256 \(sha).\")\n"
            s += "lge_actual = lge_sha256(\(path))\n"
            s += "if lge_actual != \"\(sha)\":\n"
            s += "    sys.exit(\"Input \" + str(\(path)) + \" has SHA-256 \" + lge_actual + \". The record holds \(sha).\")\n"
        }
        return s
    }

    /// `path` below the project as `root/tail`, or as it is outside the project.
    private func spelled(_ path: String, root: String) -> String {
        guard let project, path.hasPrefix(project + "/") else { return path }
        let tail = String(path.dropFirst(project.count + 1))
        return root.isEmpty ? tail : root + "/" + tail
    }

    /// A whole path word, or the path after the first `=` of an option such as `--out=/path`.
    private static func pathPart(of word: String) -> (prefix: String, path: String)? {
        if word.hasPrefix("/") || word.hasPrefix(PortablePath.projectPrefix) { return ("", word) }
        guard word.hasPrefix("-"), let equals = word.firstIndex(of: "=") else { return nil }
        let value = String(word[word.index(after: equals)...])
        guard value.hasPrefix("/") || value.hasPrefix(PortablePath.projectPrefix) else { return nil }
        return (String(word[...equals]), value)
    }
}
