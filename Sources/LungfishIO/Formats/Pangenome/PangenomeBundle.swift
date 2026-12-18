// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Darwin
import Foundation
import LungfishCore

/// v1 stores a bounded snapshot. v2 (VCF) and v3 (GBZ) preserve original bytes in dataset.pan
/// plus a checksummed, rebuildable loci.json. No imported filename is followed.
package enum PangenomeBundle {
    private static let suffix = "lungfishpan"
    private static let manifestName = "manifest.json"
    private static let dataName = "dataset.pan"

    private enum Kind: String, Codable {
        case graph, geneMatrix, cohort, gbz
    }

    private struct Facts: Codable, Equatable {
        let type: Kind
        let sourceName: String
        let sourceSHA256: String
        let sourceBytes: Int
        let segments: Int?
        let pathRecords: Int?
        let families: Int?
        let samples: Int?
        var sites: Int?

        init(_ document: PanDocument) {
            sourceName = document.sourceName
            sourceSHA256 = document.digest
            sourceBytes = document.sourceSize
            switch document.content {
            case .graph(let graph):
                type = .graph
                segments = graph.segments.count
                pathRecords = graph.paths.count
                families = nil
                // P name mappings can change with the session. Count only explicit W samples.
                samples = Set(graph.paths.lazy.filter(\.isWalk).compactMap(\.sample)).count
            case .gbz(let archive):
                type = .gbz
                segments = archive.graph.nodeCount
                pathRecords = archive.graph.paths.count
                families = nil
                samples = archive.graph.samples.count
            case .cohort(let cohort):
                type = .cohort
                families = nil
                segments = nil
                pathRecords = nil
                sites = cohort.count
                samples = cohort.samples.count
            case .matrix(let table):
                type = .geneMatrix
                families = table.families.count
                samples = table.samples.count
                segments = nil
                pathRecords = nil
            }
        }
    }

    private struct Manifest: Codable {
        enum Origin: String, Codable {
            case standalone, portable, bundle
        }

        let version: Int
        let id: UUID
        let createdAt: Date
        let importedFrom: Origin
        let importer: String
        let source: Facts

        let indexSHA256: String?
        let annotationIndexSHA256: String?

        init(_ document: PanDocument, origin: Origin, indexSHA256: String?, annotationIndexSHA256: String?) {
            self.annotationIndexSHA256 = annotationIndexSHA256
            self.indexSHA256 = indexSHA256
            if case .gbz = document.content { version = 3 }
            else { version = indexSHA256 == nil ? 1 : 2 }
            id = UUID()
            createdAt = Date()
            importedFrom = origin
            importer = "LGE Pangenome Explorer"
            source = Facts(document)
        }
    }

    /// An inexpensive membership test for sidebar routing. Full verification happens on read.
    package static func contains(_ bundle: URL, in project: URL) -> Bool {
        guard validPath(bundle), validPath(project), bundle.pathExtension.lowercased() == suffix,
              bundle.standardizedFileURL.pathComponents.count > project.standardizedFileURL.pathComponents.count,
              bundle.standardizedFileURL.pathComponents.starts(with: project.standardizedFileURL.pathComponents),
              ProjectRootTest.isProjectRoot(project),
              let root = try? openFolder(project) else { return false }
        defer { Darwin.close(root) }
        guard isRegular(ProjectRootTest.metadataFileName, in: root),
              let directory = try? openFolder(bundle) else { return false }
        defer { Darwin.close(directory) }
        return isRegular(manifestName, in: directory) && isRegular(dataName, in: directory)
    }

    /// Candidates for the Mapping reference picker. Inspect the small manifests and
    /// file sizes here. Opening and verifying the selected archive belongs to the run.
    package static func indexedGBZs(in project: URL) throws -> [URL] {
        try Task.checkCancellation()
        guard validPath(project), ProjectRootTest.isProjectRoot(project) else {
            throw PanError("Open a Lungfish project to choose a pangenome.")
        }
        let root = try openFolder(project)
        defer { Darwin.close(root) }
        guard isRegular(ProjectRootTest.metadataFileName, in: root) else {
            throw PanError("The project metadata is missing or unreadable.")
        }
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        let imports = Darwin.openat(root, "Imports", flags)
        guard imports >= 0 else {
            if errno == ENOENT { return [] }
            throw PanError("Imports must be a readable project folder without symbolic links.")
        }

        var candidates = [URL]()
        // The stream takes ownership of the directory descriptor. Open each
        // child relative to it, never following a link even during a rename.
        func scan(_ directory: Int32, at folder: URL) throws {
            guard let stream = Darwin.fdopendir(directory) else {
                let error = failure()
                Darwin.close(directory)
                throw error
            }
            defer { Darwin.closedir(stream) }
            while true {
                try Task.checkCancellation()
                errno = 0
                guard let entry = Darwin.readdir(stream) else {
                    if errno != 0 { throw failure() }
                    break
                }
                let length = Int(entry.pointee.d_namlen)
                let name = withUnsafeBytes(of: entry.pointee.d_name) {
                    String(bytes: $0.prefix(length), encoding: .utf8)
                }
                guard let name, !name.hasPrefix(".") else { continue }
                let url = folder.appendingPathComponent(name, isDirectory: true)
                let isBundle = url.pathExtension.lowercased() == suffix
                guard isBundle || BundleKindRegistry.descriptor(forLowercasedExtensionOf: url) == nil else { continue }
                let child = Darwin.openat(directory, name, flags)
                guard child >= 0 else { continue }
                if isBundle {
                    defer { Darwin.close(child) }
                    if isIndexedGBZ(child, at: url) { candidates.append(url) }
                } else {
                    try scan(child, at: url)
                }
            }
        }
        try scan(imports, at: project.appendingPathComponent("Imports", isDirectory: true))
        return candidates.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    private static func isIndexedGBZ(_ directory: Int32, at bundle: URL) -> Bool {
        guard let manifest = try? readManifest(directory, at: bundle),
              manifest.version == 3, manifest.source.type == .gbz,
              manifest.indexSHA256?.count == 64, manifest.source.sourceBytes > 0 else { return false }
        var data = stat(), index = stat()
        return Darwin.fstatat(directory, dataName, &data, AT_SYMLINK_NOFOLLOW) == 0
            && data.st_mode & S_IFMT == S_IFREG && data.st_size == manifest.source.sourceBytes
            && Darwin.fstatat(directory, "loci.json", &index, AT_SYMLINK_NOFOLLOW) == 0
            && index.st_mode & S_IFMT == S_IFREG && index.st_size > 0 && index.st_size <= 96 << 20
    }

    private static func readManifest(_ directory: Int32, at bundle: URL) throws -> Manifest {
        let bytes = try NoFollowFileSystem.readRegularFile(
            named: manifestName, inDirectory: directory, displayPath: bundle.path
        )
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Manifest.self, from: bytes)
    }

    /// External bundles can be inspected before copying them into a project.
    /// The source hash covers the original data, independent of view state.
    package static func read(_ bundle: URL) throws -> PanDocument {
        try Task.checkCancellation()
        guard validPath(bundle), bundle.pathExtension.lowercased() == suffix else {
            throw PanError("Choose a .lungfishpan bundle.")
        }
        let directory = try openFolder(bundle)
        defer { Darwin.close(directory) }
        let manifest: Manifest
        do {
            manifest = try readManifest(directory, at: bundle)
        } catch {
            throw PanError("Missing or unreadable pangenome manifest. Import the original source again.")
        }
        if manifest.version == 3, manifest.source.type == .gbz {
            let bytes = try NoFollowFileSystem.readRegularFile(
                named: "loci.json", inDirectory: directory, displayPath: bundle.path, maximumSize: 96 << 20)
            let name = manifest.source.sourceName
            guard PanCohort.hash(bytes) == manifest.indexSHA256,
                  !name.isEmpty, !name.contains("/"), name.utf8.count <= 4096,
                  name.rangeOfCharacter(from: .controlCharacters) == nil else {
                throw PanError("Invalid GBZ index or source name. Reimport the original archive.")
            }
            let index = try JSONDecoder().decode(PanGBZ.Index.self, from: bytes)
            let archive = try PanGBZ(file: PanCohort.open(dataName, in: directory), index: index)
            let doc = PanDocument(sourceName: name, source: Data(), digest: index.digest, content: .gbz(archive),
                                  session: .init(), location: bundle.appendingPathComponent(dataName), projectHash: index.digest)
            guard manifest.source == Facts(doc) else { throw PanError("The GBZ source and manifest disagree.") }
            return doc
        }
        if manifest.version == 2, manifest.source.type == .cohort {
            let bytes = try NoFollowFileSystem.readRegularFile(
                named: "loci.json", inDirectory: directory, displayPath: bundle.path, maximumSize: 96 << 20)
            guard PanCohort.hash(bytes) == manifest.indexSHA256 else {
                throw PanError("The cohort index was modified. Import the VCF again.")
            }
            let index = try JSONDecoder().decode(PanCohort.Index.self, from: bytes)
            let file = try PanCohort.open(dataName, in: directory)
            let cohort = try PanCohort(file: file, index: index)
            let name = manifest.source.sourceName
            let doc = PanDocument(sourceName: name, source: Data(), digest: index.digest, content: .cohort(cohort),
                                  session: .init(), location: bundle.appendingPathComponent(dataName), projectHash: index.digest)
            guard manifest.source == Facts(doc), !name.isEmpty, !name.contains("/"), name.utf8.count <= 4096,
                  name.rangeOfCharacter(from: .controlCharacters) == nil else {
                throw PanError("The cohort manifest and index disagree.")
            }
            return doc
        }
        guard manifest.version == 1 else { throw PanError("Unsupported pangenome bundle version.") }
        let document = try readFile(bundle.appendingPathComponent(dataName), named: dataName, in: directory)
        guard document.isProject, manifest.source == Facts(document) else {
            throw PanError("The pangenome source and manifest disagree. Import the original source again.")
        }
        return document
    }

    /// Validate in a private staging folder under Imports
    /// and publish by exclusive rename on the same volume, including on ExFAT.
    package static func importFile(_ source: URL, into project: URL) throws -> URL {
        try importFile(source, into: project, beforePublish: nil)
    }

    /// Write provenance inside staging, recording paths relative to the final bundle.
    /// A competing publisher may win the name and cause a retry with another destination.
    package static func importFile(
        _ source: URL, into project: URL,
        beforePublish: ((_ staging: URL, _ destination: URL, _ document: PanDocument,
                         _ annotations: [AnnotationMember]) throws -> Void)?
    ) throws -> URL {
        try Task.checkCancellation()
        guard validPath(project), ProjectRootTest.isProjectRoot(project), validPath(source) else {
            throw PanError("Choose a local source and an open Lungfish project.")
        }
        let root = try openFolder(project)
        defer { Darwin.close(root) }
        let metadata = try NoFollowFileSystem.readRegularFile(
            named: ProjectRootTest.metadataFileName, inDirectory: root, displayPath: project.path,
            maximumSize: 16 << 20
        )
        guard (try? JSONSerialization.jsonObject(with: metadata)) is [String: Any] else {
            throw PanError("This folder has invalid project metadata. Open a Lungfish project first.")
        }

        // Resolve and validate ordinary inputs before making a project folder.
        // Cohort indexes are built over the private staged copy.
        let folder = source.deletingLastPathComponent()
        let parent = NoFollowFileSystem.trustedAnchor(for: folder) == nil ? AT_FDCWD : try openFolder(folder)
        defer { if parent != AT_FDCWD { Darwin.close(parent) } }
        let item = parent == AT_FDCWD ? source.path : source.lastPathComponent
        let prepared: PanDocument?
        let origin: Manifest.Origin
        if isRegular(item, in: parent) {
            if PanCohort.recognizes(source) || source.pathExtension.lowercased() == "gbz" {
                prepared = nil
                origin = .standalone
            } else {
                let raw = try readFile(source, named: item, in: parent)
                if source.pathExtension.lowercased() == suffix && !raw.isProject {
                    throw PanError("This .lungfishpan file is not a portable project. Check the source format.")
                }
                prepared = raw
                origin = raw.isProject ? .portable : .standalone
            }
        } else {
            prepared = try read(source).restoringView()
            origin = .bundle
        }
        let imports = project.appendingPathComponent("Imports", isDirectory: true)
        guard Darwin.mkdirat(root, "Imports", 0o755) == 0 || errno == EEXIST else { throw failure() }
        let destination = Darwin.openat(root, "Imports", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard destination >= 0 else { throw PanError("Imports must be a project folder, without symbolic links.") }
        defer { Darwin.close(destination) }

        let name = ".pangenome-\(UUID().uuidString)"
        let hidden = imports.appendingPathComponent(name, isDirectory: true)
        guard Darwin.mkdirat(destination, name, 0o700) == 0 else { throw failure() }
        let stage = Darwin.openat(destination, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard stage >= 0 else {
            let error = failure()
            Darwin.unlinkat(destination, name, AT_REMOVEDIR)
            throw error
        }
        var published = false
        defer {
            if !published {
                // The writer can leave a record, detached signatures and a provenance subtree.
                // Remove only the private staging directory we opened, never a replacement.
                var opened = stat(), current = stat()
                if Darwin.fstat(stage, &opened) == 0,
                   Darwin.fstatat(destination, name, &current, AT_SYMLINK_NOFOLLOW) == 0,
                   opened.st_dev == current.st_dev, opened.st_ino == current.st_ino {
                    Darwin.removefileat(destination, name, nil, UInt32(REMOVEFILE_RECURSIVE))
                }
            }
            Darwin.close(stage)
        }
        let document: PanDocument
        var annotations: PanBundleAnnotations.Staged?
        if let prepared {
            if case .cohort(let cohort) = prepared.content {
                document = try PanCohort.stage(input: cohort.file, at: stage, original: prepared.location,
                                               name: prepared.sourceName, prior: cohort)
            } else if case .gbz(let archive) = prepared.content {
                document = try PanGBZ.stage(input: archive.file, at: stage, original: prepared.location,
                                            name: prepared.sourceName, prior: archive)
                annotations = try PanBundleAnnotations.stage(from: source, into: stage,
                                                             graph: archive, digest: document.digest)
            } else { document = prepared }
        } else {
            let file = try PanCohort.open(item, in: parent)
            let clean = source.lastPathComponent.components(separatedBy: .controlCharacters).joined(separator: "_")
            if source.pathExtension.lowercased() == "gbz" {
                document = try PanGBZ.stage(input: file, at: stage, original: source, name: clean)
            } else {
                document = try PanCohort.stage(input: file, at: stage, original: source, name: clean)
            }
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let store = DurableAtomicFileStore()
        var indexHash: String?
        if case .cohort(let cohort) = document.content {
            let bytes = try JSONEncoder().encode(cohort.index)
            guard bytes.count <= 96 << 20 else { throw PanError("Cohort index exceeds 96 MiB. Split by contig.") }
            indexHash = PanCohort.hash(bytes)
            try store.create(bytes, named: "loci.json", inOpenDirectory: stage, displayedAt: hidden)
        } else if case .gbz(let archive) = document.content {
            let bytes = try JSONEncoder().encode(archive.index)
            guard bytes.count <= 96 << 20 else { throw PanError("GBZ reference index exceeds 96 MiB.") }
            indexHash = PanCohort.hash(bytes)
            try store.create(bytes, named: "loci.json", inOpenDirectory: stage, displayedAt: hidden)
        } else {
            let snapshot = try document.portable(document.session)
            try store.create(snapshot, named: dataName, inOpenDirectory: stage, displayedAt: hidden)
        }
        try Task.checkCancellation()
        let manifest = try encoder.encode(Manifest(document, origin: origin, indexSHA256: indexHash,
                                                   annotationIndexSHA256: annotations?.catalogSHA256))
        try store.create(manifest, named: manifestName, inOpenDirectory: stage, displayedAt: hidden)

        let stem = filenameStem(source)
        for number in 1...10_000 {
            try Task.checkCancellation()
            let leaf = stem + (number == 1 ? "" : " \(number)") + "." + suffix
            let result = imports.appendingPathComponent(leaf, isDirectory: true)
            if let beforePublish {
                var info = stat()
                if Darwin.fstatat(destination, leaf, &info, AT_SYMLINK_NOFOLLOW) == 0 { continue }
                guard errno == ENOENT else { throw failure() }
                try beforePublish(hidden, result, document, annotations?.members ?? [])
                try Task.checkCancellation()
            }
            let status = name.withCString { from in
                leaf.withCString { to in
                    PortableRename.renameatxNP(destination, from, destination, to, UInt32(RENAME_EXCL))
                }
            }
            if status == 0 {
                published = true
                return result
            }
            guard errno == EEXIST || errno == ENOTEMPTY else { throw failure() }
        }
        throw PanError("Too many pangenomes share this name. Rename the source and try again.")
    }

    private static func validPath(_ url: URL) -> Bool {
        url.isFileURL && !url.pathComponents.contains("..") && !url.path.contains("\0")
            && !url.lastPathComponent.contains("/") && !url.lastPathComponent.isEmpty
    }

    private static func openFolder(_ folder: URL) throws -> Int32 {
        try NoFollowFileSystem.openDirectoryHierarchy(folder)
    }

    private static func isRegular(_ name: String, in folder: Int32) -> Bool {
        var info = stat()
        return Darwin.fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 && info.st_mode & S_IFMT == S_IFREG
    }

    private static func readFile(_ url: URL, named item: String, in parent: Int32) throws -> PanDocument {
        let fd = Darwin.openat(parent, item, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw PanError("The pangenome data file is missing or is a symbolic link.") }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard Darwin.fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            throw PanError("Select a regular GFA, Rtab or portable pangenome file.")
        }
        return try PanDocument.read(url, from: file)
    }

    private static func filenameStem(_ input: URL) -> String {
        var file = input
        if ["gz", "bgz"].contains(file.pathExtension.lowercased()) { file.deletePathExtension() }
        let forbidden = CharacterSet(charactersIn: "\\/:*?\"<>|").union(.controlCharacters)
        var stem = file.deletingPathExtension().lastPathComponent.components(separatedBy: forbidden)
            .joined(separator: "_").trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        while stem.utf8.count > 180 { stem.removeLast() }
        return stem.isEmpty ? "Pangenome" : stem
    }

    private static func failure() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
