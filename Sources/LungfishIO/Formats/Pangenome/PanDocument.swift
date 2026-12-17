// SPDX-License-Identifier: MIT
import Foundation
import CryptoKit
import LungfishCore

/// A single portable file contains a bounded JSON session and the exact original bytes.
/// Always derive graph indexes from the source. Never follow a path in foreign metadata.
package struct PanDocument: Sendable {
    package enum Content: Sendable {
        case graph(GFAGraph)
        case matrix(GeneMatrix)
        case cohort(PanCohort)
        case gbz(PanGBZ)
    }

    package struct Session: Codable, Sendable, Equatable {
        package var selection: PanSelection?
        package var bookmarks: [PanSelection] = []
        package var delimiter: String?
        package var family = ""
        package var sample = ""
        package var threshold = 100
        package var pinned: [Int] = []
        package var coreOnly = false
        package var pinnedOnly = false
        package var sort = 0
        package init() {}
    }

    private struct Manifest: Codable {
        let version: Int
        let sourceSHA256: String
        let sourceName: String
        let session: Session
    }
    private static let magic = Data("LGEPAN01".utf8)
    private static let maxSource = 512 << 20
    private static let maxManifest = 1 << 20

    package let sourceName: String
    // Large project datasets stay on disk. Access them through their checked readers.
    package var sourceSize: Int {
        if case .cohort(let cohort) = content { return cohort.size }
        if case .gbz(let archive) = content { return archive.index.size }
        return source.count
    }
    package let source: Data
    package let digest: String
    package let content: Content
    package let session: Session
    package let location: URL
    package let projectHash: String?
    package var isProject: Bool { projectHash != nil }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    package static func read(_ url: URL) throws -> Self {
        try Task.checkCancellation()
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw PanError("Choose a local GFA, binary Rtab or .lungfishpan file.")
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try read(url, from: file)
    }

    package static func read(_ url: URL, from file: FileHandle) throws -> Self {
        let extent = try file.seekToEnd()
        try file.seek(toOffset: 0)
        guard extent <= UInt64(maxSource + maxManifest + 44) else {
            throw PanError("This graph or matrix exceeds the 512 MiB limit. Use a regional GFA, or import a sorted multisample VCF to browse variant sites.")
        }
        var data = Data()
        while let block = try file.read(upToCount: 1 << 20), !block.isEmpty {
            try Task.checkCancellation()
            guard data.count + block.count <= maxSource + maxManifest + 44 else {
                throw PanError("This Preview accepts files up to 512 MB. Export a smaller region and try again.")
            }
            data.append(block)
        }
        var session = Session()
        var name = url.lastPathComponent.components(separatedBy: .controlCharacters).joined(separator: "_")
        var checksum: String?
        var projectHash: String?
        if data.starts(with: magic) {
            projectHash = digest(data)
            guard data.count >= 44 else { throw PanError("Incomplete Pangenome Explorer header.") }
            let length = data[8..<12].reduce(0) { $0 * 256 + Int($1) }
            guard length <= maxManifest, 44 + length < data.count,
                  Data(SHA256.hash(data: data[44..<(44 + length)])) == data[12..<44] else {
                throw PanError("The saved session is incomplete or damaged.")
            }
            let info = try JSONDecoder().decode(Manifest.self, from: data[44..<(44 + length)])
            guard info.version == 1, info.sourceName.utf8.count < 4096,
                  !info.sourceName.contains("/"), !info.sourceName.isEmpty,
                  info.sourceName.rangeOfCharacter(from: .controlCharacters) == nil else {
                throw PanError("Unrecognized project version or source name.")
            }
            name = info.sourceName
            checksum = info.sourceSHA256
            session = info.session
            data = Data(data.dropFirst(44 + length))
        }
        guard !data.isEmpty, data.count <= maxSource else { throw PanError("Select a nonempty file up to 512 MB.") }
        let hash = digest(data)
        guard checksum == nil || hash == checksum else { throw PanError("The stored source checksum does not match. Reopen the original input.") }
        return try load(data, name: name, hash: hash, session: session, location: url, projectHash: projectHash)
    }

    package func remap(_ session: Session) throws -> Self {
        if case .cohort = content { return self }
        if case .gbz = content { return self }
        return try Self.load(source, name: sourceName, hash: digest, session: session, location: location, projectHash: projectHash)
    }

    private static func load(_ data: Data, name: String, hash: String, session: Session, location: URL, projectHash: String?) throws -> Self {
        try Task.checkCancellation()
        var restored = session
        let content: Content
        if data.starts(with: "Gene\t".utf8) || name.lowercased().hasSuffix(".rtab") {
            let table = try GeneMatrix(data: data)
            guard (1...100).contains(session.threshold), (0...2).contains(session.sort),
                  session.pinned.allSatisfy(table.samples.indices.contains),
                  Set(session.pinned).count == session.pinned.count else { throw PanError("Invalid saved matrix filters.") }
            content = .matrix(table)
        } else {
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gfa")
            try data.write(to: temporary, options: .withoutOverwriting)
            defer { try? FileManager.default.removeItem(at: temporary) }
            if let delimiter = session.delimiter, delimiter.utf8.count != 1 || delimiter.first?.isWhitespace == true {
                throw PanError("Choose a single ASCII separator for PanSN names.")
            }
            let graph = try GFAGraph.read(temporary, panSNDelimiter: session.delimiter)
            let selection = session.selection ?? graph.initialSelection
            guard graph.accepts(selection), session.bookmarks.allSatisfy(graph.accepts) else {
                throw PanError("A saved selection falls outside this graph. Open the original GFA.")
            }
            restored.selection = selection
            content = .graph(graph)
        }
        try Task.checkCancellation()
        return Self(sourceName: name, source: data, digest: hash, content: content, session: restored, location: location, projectHash: projectHash)
    }

    package func portable(_ state: Session) throws -> Data {
        if case .gbz = content { throw PanError("Copy the entire GBZ bundle to keep its index.") }
        if case .cohort = content { throw PanError("Copy the entire cohort bundle to keep its index.") }
        let manifest = Manifest(version: 1, sourceSHA256: digest, sourceName: sourceName, session: state)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let header = try encoder.encode(manifest)
        guard header.count <= Self.maxManifest else { throw PanError("Session exceeds 1 MB. Remove some bookmarks.") }
        var bytes = Self.magic
        withUnsafeBytes(of: UInt32(header.count).bigEndian) { bytes.append(contentsOf: $0) }
        bytes.append(contentsOf: SHA256.hash(data: header))
        bytes.append(header)
        bytes.append(source)
        return bytes
    }

    /// Only a portable document can replace itself. Reject stale saves from a second window.
    package func saveProject(_ state: Session, to destination: URL) throws -> Self {
        let target = destination.resolvingSymlinksInPath().standardizedFileURL
        let bytes = try portable(state)
        let version = Self.digest(bytes)
        if target == location.resolvingSymlinksInPath().standardizedFileURL {
            guard let projectHash else { throw PanError("Use a new filename to preserve the open input.") }
            let input = try FileHandle(forReadingFrom: target)
            defer { try? input.close() }
            var hash = SHA256()
            var count = 0
            while let block = try input.read(upToCount: 1 << 20), !block.isEmpty {
                try Task.checkCancellation()
                count += block.count
                guard count <= Self.maxSource + Self.maxManifest + 44 else { throw PanError("File changed. Use Save As.") }
                hash.update(data: block)
            }
            guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == projectHash else {
                throw PanError("Another window or application changed this project. Use Save As.")
            }
        }
        try Task.checkCancellation()
        try DurableReplace.replace(bytes, named: target.lastPathComponent,
                                   in: target.deletingLastPathComponent(),
                                   beforePublish: { _ in try Task.checkCancellation() })
        return Self(sourceName: sourceName, source: source, digest: digest, content: content,
                    session: state, location: target, projectHash: version)
    }

    package func save(_ bytes: Data, to destination: URL) throws {
        guard location.resolvingSymlinksInPath().standardizedFileURL != destination.resolvingSymlinksInPath().standardizedFileURL else {
            throw PanError("Use a new filename to preserve the open input.")
        }
        try Task.checkCancellation()
        try DurableReplace.replace(bytes, named: destination.lastPathComponent,
                                   in: destination.deletingLastPathComponent(),
                                   beforePublish: { _ in try Task.checkCancellation() })
    }
}
