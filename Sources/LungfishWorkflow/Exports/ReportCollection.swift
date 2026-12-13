import Foundation
import LungfishCore

/// A named set of artifact slots. Sources are relative to the chosen folder
/// and can be rebound explicitly for a different sample.
package struct ReportCollection: Codable, Sendable, Identifiable {
    package struct Item: Codable, Sendable, Identifiable {
        package let id: UUID
        package var source: String
        package var name: String
        package var format: String
        package var layout: ReportPreset

        package init(source: String, name: String, format: String, layout: ReportPreset) {
            id = UUID()
            self.source = source
            self.name = name
            self.format = format
            self.layout = layout
        }

        package var fileName: String {
            name + "." + (format == "original" ? (source as NSString).pathExtension : format)
        }
    }

    package struct File: Codable, Sendable {
        package let slot: UUID
        package let fileName: String
        package let sourceSHA256: String
        package let outputSHA256: String
        package let columns: [ReportPreset.Column]?
    }

    package struct Manifest: Codable, Sendable {
        package let collection: ReportCollection
        package let files: [File]
    }

    package struct Result: Sendable {
        package let sources: [URL]
        package let outputs: [URL]
        package let steps: [ProvenanceStep]
    }

    package struct Issue: LocalizedError {
        let message: String
        package var errorDescription: String? { message }
    }

    package let id: UUID
    package let version: Int
    package var name: String
    package var items: [Item]

    package init(name: String, items: [Item]) {
        id = UUID()
        version = 1
        self.name = name
        self.items = items
    }

    /// Keep the slots and layouts when applying a template to another sample.
    /// Every file must be chosen again so an earlier sample cannot leak in.
    package func unbound() -> Self {
        var result = self
        for i in result.items.indices { result.items[i].source = "" }
        return result
    }

    package static let extensions: Set<String> = ["csv", "tsv", "xlsx", "xls", "bed", "fa", "fna", "fasta", "txt", "pdf", "html"]

    package func json() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }

    private static func digest(_ url: URL) throws -> String {
        try ProvenanceFileHasher.sha256(of: url, cancellationCheck: { try Task.checkCancellation() })
    }

    private static func member(_ path: String, in root: URL) throws -> URL {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !components.isEmpty, components.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") }),
              !path.contains("\\"), !path.contains("\0") else {
            throw Issue(message: "Choose a visible file inside the source folder.")
        }
        let base = root.resolvingSymlinksInPath().standardizedFileURL
        let url = base.appendingPathComponent(path)
        guard url.resolvingSymlinksInPath().path == url.path,
              (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
            throw Issue(message: "Missing or linked report file — \(path)")
        }
        return url
    }

    private func validate() throws {
        guard version == 1, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !items.isEmpty, Set(items.map(\.id)).count == items.count else {
            throw Issue(message: "Choose a named report selection with at least one file.")
        }
        var names = Set<String>()
        for item in items {
            let ext = (item.source as NSString).pathExtension.lowercased()
            guard Self.extensions.contains(ext),
                  !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !item.name.hasPrefix("."),
                  item.name.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:").union(.controlCharacters)) == nil,
                  names.insert(item.fileName.lowercased()).inserted else {
                throw Issue(message: "Use a unique file name and supported source for each output — \(item.fileName)")
            }
            if item.format == "original" {
                guard item.layout == .original else { throw ReportTableError.invalidPreset }
            } else {
                guard ["tsv", "csv"].contains(ext), ["csv", "tsv", "xlsx"].contains(item.format),
                      item.layout == .original || item.layout == .ryan ||
                      (UUID(uuidString: item.layout.id) != nil && !item.layout.columns.isEmpty) else {
                    throw Issue(message: "Choose a CSV or TSV table to apply a layout — \(item.name)")
                }
            }
        }
    }

    package static func open(in root: URL) throws -> Manifest {
        let url = try member("collection.json", in: root)
        let saved = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: url))
        try saved.collection.validate()
        guard saved.files.count == saved.collection.items.count else { throw CocoaError(.fileReadCorruptFile) }
        for (item, file) in zip(saved.collection.items, saved.files) {
            guard item.id == file.slot, item.fileName == file.fileName,
                  try digest(member(file.fileName, in: root)) == file.outputSHA256 else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        return saved
    }

    /// The caller owns an unpublished directory. Validate every slot before
    /// creating the first output and discard this whole directory on error.
    package func write(from root: URL, into stage: URL, progress: (Double, String) -> Void) throws -> Result {
        try validate()
        let sources = try items.map { try Self.member($0.source, in: root) }
        let hashes = try sources.map(Self.digest)
        for (item, url) in zip(items, sources) where item.format != "original" {
            try Task.checkCancellation()
            _ = try item.layout.resolved(for: ReportTable(contentsOf: url))
        }
        var files = [File]()
        var outputs = [URL]()
        var steps = [ProvenanceStep]()
        for (i, item) in items.enumerated() {
            try Task.checkCancellation()
            progress(Double(i) / Double(items.count), item.fileName)
            let source = sources[i]
            let target = stage.appendingPathComponent(item.fileName)
            var columns: [ReportPreset.Column]?
            if item.format == "original" {
                try FileManager.default.copyItem(at: source, to: target)
            } else {
                guard let format = ScientificTableFormat(rawValue: item.format) else { throw ReportTableError.invalidPreset }
                let table = try ReportTable(contentsOf: source)
                columns = try item.layout.resolved(for: table)
                let projection = try item.layout.project(table, forWorkbook: format == .xlsx)
                let clock = ProvenanceRunClock()
                let write = try ScientificTableWriter.writeWithReport(
                    projection, format: format, to: target, shouldCancel: { Task.isCancelled }
                )
                if let argv = write.archiveArgv {
                    guard let version = write.archiveToolVersion else { throw Issue(message: "Cannot verify zip version.") }
                    steps.append(ProvenanceStep(
                        toolName: "zip", toolVersion: version, argv: argv, runtimeIdentity: ProvenanceRuntimeIdentity(),
                        inputs: [try .file(url: source)], outputs: [try .file(url: target, role: .output)],
                        exitStatus: 0, wallTimeSeconds: clock.elapsed, startedAt: clock.startedAt, completedAt: clock.now
                    ))
                }
            }
            let hash = try Self.digest(Self.member(item.fileName, in: stage))
            guard item.format != "original" || hash == hashes[i] else { throw CocoaError(.fileReadCorruptFile) }
            outputs.append(target)
            files.append(File(slot: item.id, fileName: item.fileName, sourceSHA256: hashes[i],
                              outputSHA256: hash, columns: columns))
        }
        guard try sources.map(Self.digest) == hashes else { throw Issue(message: "The source changed during export.") }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let bytes = try encoder.encode(Manifest(collection: self, files: files))
        _ = try DurableReplace.replace(bytes, named: "collection.json", in: stage)
        outputs.append(stage.appendingPathComponent("collection.json"))
        return Result(sources: sources, outputs: outputs, steps: steps)
    }
}
