// SPDX-License-Identifier: MIT

import CryptoKit
import Darwin
import Foundation
import LungfishCore

extension PangenomeBundle {
    /// Members copied byte for byte. Capture the bytes read by the importer
    /// so recording provenance never has to reopen a mutable source path.
    package struct AnnotationMember: Sendable {
        package let relativePath: String
        package let sha256: String
        package let size: UInt64
    }

    /// The guide picker needs only the catalog. Import checks every member.
    package static func annotationCatalog(in bundle: URL) throws -> Data? {
        try PanBundleAnnotations.withCatalog(in: bundle) { _, data in data }
    }
}

enum PanBundleAnnotations {
    struct Staged {
        let catalogSHA256: String
        var members: [PangenomeBundle.AnnotationMember]
    }

    private struct Binding: Decodable {
        let annotationIndexSHA256: String?
    }

    private struct Catalog: Decodable {
        let schemaVersion: Int
        let graphSHA256: String
        let assemblies: [Assembly]
    }

    private struct Assembly: Decodable {
        let assembly: String
        let manifest: String
        let manifestSHA256: String
        let tracks: [Track]
    }

    private struct Track: Decodable {
        let id: String
        let path: String
        let sha256: String
    }

    private static let directoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC

    /// A GBZ may predate the optional root binding. Once bound, a missing
    /// catalog or checksum mismatch must never silently drop the annotations.
    static func withCatalog<T>(in bundle: URL, _ body: (Int32, Data) throws -> T) throws -> T? {
        try Task.checkCancellation()
        let parent = try NoFollowFileSystem.openDirectoryHierarchy(bundle)
        defer { close(parent) }
        let root = try NoFollowFileSystem.readRegularFile(
            named: "manifest.json", inDirectory: parent, displayPath: bundle.path)
        let expected = try JSONDecoder().decode(Binding.self, from: root).annotationIndexSHA256
        let source = openat(parent, "Annotations", directoryFlags)
        guard source >= 0 else {
            if errno == ENOENT && expected == nil { return nil }
            throw PanError("Missing or invalid embedded annotation folder.")
        }
        defer { close(source) }
        let data = try NoFollowFileSystem.readRegularFile(
            named: "index.json", inDirectory: source, displayPath: bundle.path, maximumSize: 16 << 20)
        if let expected, PanCohort.hash(data) != expected {
            throw PanError("The embedded annotation catalog has changed.")
        }
        return try body(source, data)
    }

    /// Copy only cataloged manifests and databases into the existing hidden
    /// import stage. No directory enumeration or external reference files.
    static func stage(from bundle: URL, into stage: Int32, graph: PanGBZ, digest: String) throws -> Staged? {
        try withCatalog(in: bundle) { source, data in
            let catalog = try JSONDecoder().decode(Catalog.self, from: data)
            guard catalog.schemaVersion == 1, catalog.graphSHA256 == digest, !catalog.assemblies.isEmpty else {
                throw PanError("The annotation catalog does not match this graph.")
            }
            let destination = try directory("Annotations", in: stage, create: true)
            defer { close(destination) }
            let references = Set(graph.tracks.map(\.reference))
            let hash = PanCohort.hash(data)
            var staged = Staged(catalogSHA256: hash, members: [
                .init(relativePath: "Annotations/index.json", sha256: hash, size: UInt64(data.count))
            ])
            var seen = Set<String>()
            var remaining = 256 << 30
            for entry in catalog.assemblies {
                try Task.checkCancellation()
                guard references.contains(entry.assembly), seen.insert(entry.assembly).inserted else {
                    throw PanError("Unknown or repeated annotation assembly.")
                }
                try copy(entry, from: source, to: destination, remaining: &remaining, staged: &staged)
            }
            try write(data, name: "index.json", in: destination)
            return staged
        }
    }

    private static func copy(_ entry: Assembly, from source: Int32, to destination: Int32,
                             remaining: inout Int, staged: inout Staged) throws {
        let path = entry.manifest.components(separatedBy: "/")
        guard path.count == 2, safeName(path[0], suffix: ".lungfishref"), path[1] == BundleManifest.filename else {
            throw PanError("Invalid path to an embedded annotation manifest.")
        }
        let origin = try directory(path[0], in: source)
        defer { close(origin) }
        let data = try NoFollowFileSystem.readRegularFile(
            named: BundleManifest.filename, inDirectory: origin, displayPath: entry.manifest,
            maximumSize: min(remaining, 64 << 20))
        remaining -= data.count
        let manifestHash = PanCohort.hash(data)
        guard manifestHash == entry.manifestSHA256 else {
            throw PanError("The embedded annotation manifest has changed.")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(BundleManifest.self, from: data)
        guard manifest.source.assembly == entry.assembly, manifest.genome?.chromosomes.isEmpty == false,
              !entry.tracks.isEmpty, entry.tracks.count == manifest.annotations.count else {
            throw PanError("Embedded annotation tracks disagree with the catalog.")
        }
        var listed = [String: Track]()
        for track in entry.tracks {
            guard !track.id.isEmpty, listed.updateValue(track, forKey: track.id) == nil else {
                throw PanError("Missing or repeated embedded annotation track identifier.")
            }
        }
        let target = try directory(path[0], in: destination, create: true)
        defer { close(target) }
        let databases = try directory("annotations", in: origin)
        defer { close(databases) }
        let output = try directory("annotations", in: target, create: true)
        defer { close(output) }
        for annotation in manifest.annotations {
            try Task.checkCancellation()
            let parts = annotation.path.components(separatedBy: "/")
            guard let track = listed.removeValue(forKey: annotation.id),
                  annotation.databasePath == track.path, annotation.path == track.path,
                  parts.count == 2, parts[0] == "annotations", safeName(parts[1], suffix: ".db") else {
                throw PanError("Invalid embedded annotation track or database path.")
            }
            let size = try copyDatabase(parts[1], sha256: track.sha256, from: databases,
                                        to: output, remaining: &remaining)
            // copyDatabase has compared the streaming digest against this catalog entry.
            staged.members.append(.init(relativePath: "Annotations/" + path[0] + "/" + annotation.path,
                                        sha256: track.sha256, size: size))
        }
        try write(data, name: BundleManifest.filename, in: target)
        staged.members.append(.init(relativePath: "Annotations/" + entry.manifest,
                                    sha256: manifestHash, size: UInt64(data.count)))
    }

    private static func safeName(_ name: String, suffix: String) -> Bool {
        let forbidden = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:"))
        return !name.hasPrefix(".") && name.utf8.count <= 255 && name.hasSuffix(suffix)
            && name.rangeOfCharacter(from: forbidden) == nil
    }

    private static func directory(_ name: String, in parent: Int32, create: Bool = false) throws -> Int32 {
        if create && mkdirat(parent, name, 0o700) != 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let fd = openat(parent, name, directoryFlags)
        guard fd >= 0 else { throw PanError("Missing or linked annotation folder.") }
        return fd
    }

    private static func newFile(_ name: String, in directory: Int32) throws -> FileHandle {
        let fd = openat(directory, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    private static func write(_ data: Data, name: String, in directory: Int32) throws {
        let output = try newFile(name, in: directory)
        defer { try? output.close() }
        try output.write(contentsOf: data)
        try output.synchronize()
    }

    private static func copyDatabase(_ name: String, sha256: String, from source: Int32, to target: Int32,
                                     remaining: inout Int) throws -> UInt64 {
        // A live journal could contain edits outside the checksummed database.
        for suffix in ["-wal", "-shm", "-journal"] {
            var info = stat()
            guard fstatat(source, name + suffix, &info, AT_SYMLINK_NOFOLLOW) != 0, errno == ENOENT else {
                throw PanError("Close the annotation database before importing this pangenome.")
            }
        }
        let input = try PanCohort.open(name, in: source)
        defer { try? input.close() }
        let size = Int(try input.seekToEnd())
        guard size >= 100, size <= remaining else { throw PanError("Invalid or oversized annotation database.") }
        remaining -= size
        try input.seek(toOffset: 0)
        let output = try newFile(name, in: target)
        defer { try? output.close() }
        var hash = SHA256()
        for offset in stride(from: 0, to: size, by: 1 << 20) {
            try Task.checkCancellation()
            try autoreleasepool {
                let length = min(1 << 20, size - offset)
                guard let part = try input.read(upToCount: length), part.count == length,
                      offset != 0 || part.starts(with: "SQLite format 3\0".utf8) else {
                    throw PanError("Invalid or incomplete embedded annotation database.")
                }
                hash.update(data: part)
                try output.write(contentsOf: part)
            }
        }
        let actual = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard actual == sha256, try input.seekToEnd() == size else {
            throw PanError("An embedded annotation database has changed.")
        }
        try output.synchronize()
        return UInt64(size)
    }
}
