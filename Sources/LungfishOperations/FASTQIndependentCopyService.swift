// FASTQIndependentCopyService.swift - Save Independent Copy and Materialize in Place for derived FASTQ bundles
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow

/// Why a copy or an in-place materialization did not happen. Each description is the sentence the app shows, and it
/// says what was left as it was. A refusal of the shared materializer, such as a replaced root (L8), passes through
/// unchanged.
package enum FASTQIndependentCopyError: LocalizedError, Equatable {
    case notABundle(name: String)
    case holdsItsOwnReads(name: String)
    case noReadsOfItsOwn(name: String)
    case unsupportedPayload(name: String)
    case alreadyHoldsItsReads(name: String)
    case memberMissing(name: String, file: String)
    case destinationFolderMissing(folder: String)
    case destinationExists(name: String, folder: String)
    case insideSource(name: String)
    case readsFileExists(name: String, file: String)

    package var errorDescription: String? {
        switch self {
        case .notABundle(let name):
            return "“\(name)” is not a FASTQ bundle, so there are no reads to copy."
        case .holdsItsOwnReads(let name):
            return "“\(name)” is an imported bundle that already holds its own reads. Use Duplicate to copy it."
        case .noReadsOfItsOwn(let name):
            return "“\(name)” is a group of barcodes and holds no reads of its own. Save a copy of one barcode at a time."
        case .unsupportedPayload(let name):
            return "“\(name)” holds reads of several types, and a copy of those is not supported yet. "
                + "Use Export as FASTQ instead."
        case .alreadyHoldsItsReads(let name):
            return "“\(name)” already holds its reads, so there is nothing to materialize."
        case .memberMissing(let name, let file):
            return "“\(name)” is missing its reads file “\(file)”, so it cannot be copied."
        case .destinationFolderMissing(let folder):
            return "The folder “\(folder)” does not exist. Choose another folder."
        case .destinationExists(let name, let folder):
            return "A bundle named “\(name)” already exists in “\(folder)”. Choose another name or folder. "
                + "Nothing was replaced."
        case .insideSource(let name):
            return "A copy must be saved outside “\(name)”. Choose another folder."
        case .readsFileExists(let name, let file):
            return "“\(name)” already holds a file named “\(file)” that is not part of its reads, so its reads were "
                + "not written. Nothing was changed."
        }
    }
}

/// Makes a derived FASTQ bundle independent of its source (bundle panel L9).
///
/// Both actions rebuild the reads through ``FASTQCLIMaterializer``, the one reader of a virtual child, so a virtual
/// barcode passes the root digest check of L8 first and a replaced root is refused in its words. Neither action
/// needs a `lungfish-cli` command. A copy is a copy (`docs/contracts/CLI-EQUIVALENCE.md`), and Materialize in Place
/// writes the bytes `fastq materialize` already writes, so the reads are the same and only where they are stored
/// changes.
package struct FASTQIndependentCopyService: Sendable {
    private let materializer: FASTQCLIMaterializer

    package init(runner: NativeToolRunner = .shared) {
        materializer = FASTQCLIMaterializer(runner: runner)
    }

    /// The bundle's name as the sidebar shows it, without the `.lungfishfastq` extension.
    package static func displayName(of bundle: URL) -> String {
        bundle.deletingPathExtension().lastPathComponent
    }

    /// True for the payloads that take their reads from a source and are rebuilt each time they are read.
    package static func isVirtual(_ payload: FASTQDerivativePayload) -> Bool {
        switch payload {
        case .subset, .trim, .demuxedVirtual, .orientMap: return true
        default: return false
        }
    }

    // MARK: - Save Independent Copy

    /// Writes a full bundle at `destination`, outside `source`, that reads with the source gone.
    ///
    /// The reads are written in private staging beside the destination, so the volume is the destination's, then
    /// synced, then the manifest is published durably and the folder is published with `PortableRename.exclusive`,
    /// which never replaces an entry. A failure or a cancel removes the staging and leaves nothing at `destination`.
    /// The copy is rooted at itself (L5), keeps the lineage, the platform and the quality-score origin, and records
    /// the source in its provenance record only.
    @discardableResult
    package func saveIndependentCopy(
        of source: URL, to destination: URL, progress: (@Sendable (String) -> Void)? = nil
    ) async throws -> URL {
        let fileManager = FileManager.default
        let source = source.standardizedFileURL
        let destination = destination.standardizedFileURL
        let sourceName = Self.displayName(of: source)
        guard FASTQBundle.isBundleURL(source), fileManager.fileExists(atPath: source.path) else {
            throw FASTQIndependentCopyError.notABundle(name: sourceName)
        }
        guard let manifest = FASTQBundle.loadDerivedManifest(in: source) else {
            throw FASTQIndependentCopyError.holdsItsOwnReads(name: sourceName)
        }
        switch manifest.payload {
        case .demuxGroup: throw FASTQIndependentCopyError.noReadsOfItsOwn(name: sourceName)
        case .fullMixed: throw FASTQIndependentCopyError.unsupportedPayload(name: sourceName)
        default: break
        }
        let folder = destination.deletingLastPathComponent()
        try Self.checkDestination(destination, outside: source)
        let startedAt = Date()

        let staging = folder.appendingPathComponent(".lungfish-copy-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: staging) }
        let staged = staging.appendingPathComponent(destination.lastPathComponent, isDirectory: true)
        try fileManager.createDirectory(at: staged, withIntermediateDirectories: false)

        // The mark and the platform are asked of the source before anything is written, since a copy that has lost its
        // source cannot ask. A copy that reads with no ancestor must say what its ancestors would have said.
        let placeholderScores = FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: source)
        let metadata = Self.effectiveMetadata(of: source, manifest: manifest)

        let written = try await writeReads(
            of: source, manifest: manifest, into: staged, scratch: staging.appendingPathComponent("rebuild", isDirectory: true),
            progress: progress
        )
        try Task.checkCancellation()
        var checksums: [String: String] = [:]
        for member in written.members {
            let url = staged.appendingPathComponent(member)
            checksums[member] = try PayloadChecksum.sha256Hex(fileAt: url)
            try Self.syncFile(url)
        }
        let root = FASTQDerivedPayloadRoot.fullChildRoot(of: written.payload) ?? (".", written.members[0])
        let readClassification = Self.manifestRoles(of: manifest, namedFor: written.members[0])
        Self.saveSidecar(metadata, roles: readClassification ?? written.roles, beside: staged.appendingPathComponent(written.members[0]))
        let copyName = Self.displayName(of: destination)
        let copy = FASTQDerivedBundleManifest(
            name: copyName, parentBundleRelativePath: ".", rootBundleRelativePath: root.0, rootFASTQFilename: root.1,
            payload: written.payload, lineage: manifest.lineage, operation: manifest.operation,
            cachedStatistics: manifest.cachedStatistics, pairingMode: manifest.pairingMode,
            readClassification: readClassification, sequenceFormat: manifest.sequenceFormat,
            provenance: manifest.provenance, payloadChecksums: PayloadChecksum(checksums: checksums),
            materializationState: .materialized(checksum: checksums[written.members[0]] ?? ""),
            qualityScoresArePlaceholders: placeholderScores
        )
        Self.syncFolder(staged)
        try FASTQBundle.publishDerivedManifest(copy, in: staged)
        Self.syncFolder(staged)
        try Task.checkCancellation()

        progress?("Saving “\(copyName)”\u{2026}")
        do {
            _ = try PortableRename.exclusive(staged, to: destination)
        } catch let error as POSIXError where error.code == .EEXIST {
            throw FASTQIndependentCopyError.destinationExists(name: destination.lastPathComponent, folder: folder.lastPathComponent)
        }
        Self.syncFolder(folder)
        do {
            try Self.writeRecord(
                source: source, manifest: manifest, copy: destination, members: written.members, startedAt: startedAt
            )
        } catch {
            // The bundle is ours and new, so a copy that cannot record itself is removed whole, not left unrecorded.
            try? fileManager.removeItem(at: destination)
            throw error
        }
        return destination
    }

    // MARK: - Materialize in Place

    /// Gives a virtual bundle its own full reads, in the bundle it already is.
    ///
    /// The manifest moves from virtual to `.materializing` and then to `.materialized`, each state published
    /// durably, and the reads are synced before the last one. A failure or a cancel puts the manifest back as it was
    /// and removes the reads it wrote, so the virtual child is as it was. The child keeps its place, its parent
    /// pointer and its lineage, and is rooted at itself afterwards.
    @discardableResult
    package func materializeInPlace(_ bundle: URL, progress: (@Sendable (String) -> Void)? = nil) async throws -> URL {
        let fileManager = FileManager.default
        let bundle = bundle.standardizedFileURL
        let name = Self.displayName(of: bundle)
        guard FASTQBundle.isBundleURL(bundle), fileManager.fileExists(atPath: bundle.path) else {
            throw FASTQIndependentCopyError.notABundle(name: name)
        }
        guard let manifest = FASTQBundle.loadDerivedManifest(in: bundle) else {
            throw FASTQIndependentCopyError.holdsItsOwnReads(name: name)
        }
        if case .demuxGroup = manifest.payload { throw FASTQIndependentCopyError.noReadsOfItsOwn(name: name) }
        guard Self.isVirtual(manifest.payload) else { throw FASTQIndependentCopyError.alreadyHoldsItsReads(name: name) }

        // As for a copy, the mark and the platform are asked before anything is written: the child keeps its parent
        // pointer, but its run may be moved or deleted later and must not take the platform with it.
        let placeholderScores = FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: bundle)
        let metadata = Self.effectiveMetadata(of: bundle, manifest: manifest)
        let scratch = bundle.appendingPathComponent(".materialize-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: scratch) }

        var started = manifest
        started.materializationState = .materializing(taskID: UUID())
        try FASTQBundle.publishDerivedManifest(started, in: bundle)
        var target: URL?
        do {
            let rebuilt = try await materializer.materialize(bundleURL: bundle, tempDirectory: scratch, progress: progress)
            try Task.checkCancellation()
            let isFASTA = manifest.sequenceFormat == .fasta || ["fasta", "fa", "fna"].contains(rebuilt.pathExtension.lowercased())
            let filename = isFASTA ? "reads.fasta" : "reads.fastq"
            let destination = bundle.appendingPathComponent(filename)
            // The roles the materializer recorded beside the rebuilt file name that file, so they are read before the move.
            let rebuiltRoles = Self.roles(FASTQMetadataStore.load(for: rebuilt)?.readClassification, namedFor: filename)
            do {
                _ = try PortableRename.exclusive(rebuilt, to: destination)
            } catch let error as POSIXError where error.code == .EEXIST {
                throw FASTQIndependentCopyError.readsFileExists(name: name, file: filename)
            }
            target = destination
            let readClassification = Self.manifestRoles(of: manifest, namedFor: filename)
            Self.saveSidecar(metadata, roles: readClassification ?? rebuiltRoles, beside: destination)
            let checksum = try PayloadChecksum.sha256Hex(fileAt: destination)
            try Self.syncFile(destination)
            Self.syncFolder(bundle)
            let payload: FASTQDerivativePayload = isFASTA ? .fullFASTA(fastaFilename: filename) : .full(fastqFilename: filename)
            let materialized = FASTQDerivedBundleManifest(
                id: manifest.id, name: manifest.name, createdAt: manifest.createdAt,
                parentBundleRelativePath: manifest.parentBundleRelativePath,
                rootBundleRelativePath: FASTQDerivedPayloadRoot.selfRootPath, rootFASTQFilename: filename,
                payload: payload, lineage: manifest.lineage, operation: manifest.operation,
                cachedStatistics: manifest.cachedStatistics, pairingMode: manifest.pairingMode,
                readClassification: readClassification, batchOperationID: manifest.batchOperationID,
                sequenceFormat: manifest.sequenceFormat, provenance: manifest.provenance,
                payloadChecksums: PayloadChecksum(checksums: [filename: checksum]),
                materializationState: .materialized(checksum: checksum),
                qualityScoresArePlaceholders: placeholderScores || manifest.qualityScoresArePlaceholders == true
            )
            try FASTQBundle.publishDerivedManifest(materialized, in: bundle)
            Self.syncFolder(bundle)
        } catch {
            // The virtual child as it was: its manifest back, and none of the reads or the sidecar this run wrote.
            if let target {
                try? fileManager.removeItem(at: target)
                FASTQMetadataStore.delete(for: target)
            }
            try? FASTQBundle.publishDerivedManifest(manifest, in: bundle)
            throw error
        }
        return bundle
    }

    // MARK: - Reads

    /// The reads of `source` as files of `staged`, the payload that names them, and the read roles recorded beside the
    /// first of them. A virtual source is rebuilt by the materializer, which checks its root and records the roles of
    /// a child of a mixed bundle beside the rebuilt file. A full source is copied as it is, member by member.
    private func writeReads(
        of source: URL, manifest: FASTQDerivedBundleManifest, into staged: URL, scratch: URL,
        progress: (@Sendable (String) -> Void)?
    ) async throws -> (payload: FASTQDerivativePayload, members: [String], roles: ReadClassification?) {
        let fileManager = FileManager.default
        let name = Self.displayName(of: source)
        /// The roles beside a member of a full source, which keeps its name in the copy.
        func memberRoles(_ filename: String) -> ReadClassification? {
            FASTQMetadataStore.load(for: source.appendingPathComponent(filename))?.readClassification
        }
        switch manifest.payload {
        case .full(let filename):
            try Self.copyMember(filename, of: source, to: staged, progress: progress)
            return (manifest.payload, [filename], memberRoles(filename))
        case .fullFASTA(let filename):
            try Self.copyMember(filename, of: source, to: staged, progress: progress)
            return (manifest.payload, [filename], memberRoles(filename))
        case .fullPaired(let r1, let r2):
            try Self.copyMember(r1, of: source, to: staged, progress: progress)
            try Self.copyMember(r2, of: source, to: staged, progress: progress)
            return (manifest.payload, [r1, r2], memberRoles(r1))
        case .subset, .trim, .demuxedVirtual, .orientMap:
            try fileManager.createDirectory(at: scratch, withIntermediateDirectories: true)
            progress?("Rebuilding the reads of “\(name)”\u{2026}")
            let rebuilt = try await materializer.materialize(bundleURL: source, tempDirectory: scratch, progress: progress)
            try Task.checkCancellation()
            let isFASTA = manifest.sequenceFormat == .fasta || ["fasta", "fa", "fna"].contains(rebuilt.pathExtension.lowercased())
            let filename = isFASTA ? "reads.fasta" : "reads.fastq"
            // The roles name the scratch file, so they are read before the move and named for the copy's file.
            let roles = Self.roles(FASTQMetadataStore.load(for: rebuilt)?.readClassification, namedFor: filename)
            try fileManager.moveItem(at: rebuilt, to: staged.appendingPathComponent(filename))
            return (isFASTA ? .fullFASTA(fastaFilename: filename) : .full(fastqFilename: filename), [filename], roles)
        case .fullMixed:
            throw FASTQIndependentCopyError.unsupportedPayload(name: name)
        case .demuxGroup:
            throw FASTQIndependentCopyError.noReadsOfItsOwn(name: name)
        }
    }

    private static func copyMember(
        _ filename: String, of source: URL, to staged: URL, progress: (@Sendable (String) -> Void)?
    ) throws {
        let fileManager = FileManager.default
        let from = source.appendingPathComponent(filename).standardizedFileURL
        guard from.path.hasPrefix(source.path + "/"), fileManager.fileExists(atPath: from.path) else {
            throw FASTQIndependentCopyError.memberMissing(name: displayName(of: source), file: filename)
        }
        progress?("Copying \(from.lastPathComponent)\u{2026}")
        let to = staged.appendingPathComponent(filename)
        try fileManager.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileManager.copyItem(at: from, to: to)
    }

    // MARK: - Destination

    private static func checkDestination(_ destination: URL, outside source: URL) throws {
        let fileManager = FileManager.default
        let folder = destination.deletingLastPathComponent()
        let sourcePath = source.resolvingSymlinksInPath().path
        let destinationPath = folder.resolvingSymlinksInPath().appendingPathComponent(destination.lastPathComponent).path
        guard destinationPath != sourcePath, !destinationPath.hasPrefix(sourcePath + "/") else {
            throw FASTQIndependentCopyError.insideSource(name: displayName(of: source))
        }
        var isFolder: ObjCBool = false
        guard fileManager.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else {
            throw FASTQIndependentCopyError.destinationFolderMissing(folder: folder.lastPathComponent)
        }
        // lstat, so a dangling link also counts as an entry that is there.
        var status = stat()
        if lstat(destination.path, &status) == 0 {
            throw FASTQIndependentCopyError.destinationExists(name: destination.lastPathComponent, folder: folder.lastPathComponent)
        }
    }

    // MARK: - Metadata and durability

    /// The sidecar facts the new reads file takes: the first of the bundle, its parents and its root that records a
    /// platform, else the first that has a sidecar.
    ///
    /// A sidecar beside the bundle's own reads travels whole, since a person's own choices there outrank the scan. The
    /// sidecar of a parent or the root describes another file (its download, its size, how it was stored), so only its
    /// platform facts travel (BIO review SF1). Parents are walked as ``FASTQLongReadRule/recordedPlatform(of:)`` walks
    /// them, so the platform a reader finds today is the one the new file keeps.
    private static func effectiveMetadata(of source: URL, manifest: FASTQDerivedBundleManifest) -> PersistedFASTQMetadata? {
        var bundles = [source] + FASTQLongReadRule.ancestors(of: source)
        let root = FASTQBundle.resolveBundle(relativePath: manifest.rootBundleRelativePath, from: source).standardizedFileURL
        if !bundles.contains(where: { $0.standardizedFileURL.path == root.path }) { bundles.append(root) }
        var first: PersistedFASTQMetadata?
        for (index, bundle) in bundles.enumerated() {
            guard let fastq = FASTQBundle.resolvePrimarySequenceURL(for: bundle),
                  let found = FASTQMetadataStore.load(for: fastq),
                  let metadata = index == 0 ? found : platformFacts(of: found) else { continue }
            if metadata.sequencingPlatform != nil { return metadata }
            first = first ?? metadata
        }
        return first
    }

    /// The facts of another file's sidecar that say how the reads were sequenced, or nil when it records none.
    private static func platformFacts(of found: PersistedFASTQMetadata) -> PersistedFASTQMetadata? {
        var facts = PersistedFASTQMetadata()
        facts.sequencingPlatform = found.sequencingPlatform
        facts.platformAssignment = found.platformAssignment
        facts.assemblyReadType = found.assemblyReadType
        facts.sequencerInstrument = found.sequencerInstrument
        let recordsNone = facts.sequencingPlatform == nil && facts.platformAssignment == nil
            && facts.assemblyReadType == nil && facts.sequencerInstrument == nil
        return recordsNone ? nil : facts
    }

    /// `roles` with every entry naming `filename`, the one file a rebuilt virtual child is stored in.
    private static func roles(_ roles: ReadClassification?, namedFor filename: String) -> ReadClassification? {
        guard let roles else { return nil }
        return ReadClassification(files: roles.files.map { .init(filename: filename, role: $0.role, readCount: $0.readCount) })
    }

    /// The manifest's roles for the bundle's new manifest. A full source keeps its members' names, so its roles stay as
    /// they are. A virtual source's reads become the one file `filename`, so its roles are named for it.
    private static func manifestRoles(of manifest: FASTQDerivedBundleManifest, namedFor filename: String) -> ReadClassification? {
        isVirtual(manifest.payload) ? roles(manifest.readClassification, namedFor: filename) : manifest.readClassification
    }

    /// Writes the sidecar of a new reads file: the facts that travel, with the statistics and counts cleared (they
    /// describe the source's reads, and the new file is measured when it is opened), and the read roles. Nothing is
    /// written when there is neither.
    private static func saveSidecar(_ metadata: PersistedFASTQMetadata?, roles: ReadClassification?, beside fastq: URL) {
        guard var sidecar = metadata ?? (roles == nil ? nil : PersistedFASTQMetadata()) else { return }
        sidecar.computedStatistics = nil
        sidecar.seqkitStats = nil
        sidecar.recordedReadCount = nil
        sidecar.readClassification = roles
        FASTQMetadataStore.save(sidecar, for: fastq)
    }

    private static func syncFile(_ url: URL) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.synchronize()
    }

    /// Flushes a folder's entries, with `F_FULLFSYNC` where the volume takes it and `fsync` where it refuses.
    private static func syncFolder(_ url: URL) {
        let descriptor = open(url.path, O_RDONLY)
        guard descriptor >= 0 else { return }
        defer { close(descriptor) }
        if fcntl(descriptor, F_FULLFSYNC) != 0 { _ = fsync(descriptor) }
    }

    // MARK: - The copy's record

    /// The copy's own record, written at its final place. The source is named as an input for provenance only, and no
    /// reader of the copy follows it.
    private static func writeRecord(
        source: URL, manifest: FASTQDerivedBundleManifest, copy: URL, members: [String], startedAt: Date
    ) throws {
        let argv = ["lungfish", "save-independent-copy", source.path, "--output", copy.path]
        let equivalent = ["lungfish-cli", "fastq", "materialize", source.path, "--output", copy.appendingPathComponent(members[0]).path]
        let settings: [String: ParameterValue] = [
            "source": .file(source),
            "output": .file(copy),
            "sourceStorage": .string(isVirtual(manifest.payload) ? "virtual" : "materialized"),
            "rootDigestChecked": .boolean(manifest.rootDigest != nil),
        ]
        var builder = ProvenanceRunBuilder(
            workflowName: "lungfish save-independent-copy", workflowVersion: WorkflowRun.currentAppVersion,
            toolName: "lungfish", toolVersion: WorkflowRun.currentAppVersion
        )
        .argv(argv)
        .options(explicit: settings, defaults: [:], resolved: settings)
        .runtime(ProvenanceRuntimeIdentity(executablePath: argv[0], condaEnvironment: nil))
        // `fastq materialize` writes one file, so it is the copy's command only when the copy holds one. A paired copy
        // keeps R1 and R2 as they were, which no command of its own writes (BIO review SF2).
        if members.count == 1 {
            builder = builder.reproducibleCommand(equivalent.map(shellQuoted).joined(separator: " "))
        }
        builder = try builder.input(source.appendingPathComponent(FASTQBundle.derivedManifestFilename), format: nil, role: .input)
        for member in members {
            let format: FileFormat = member.contains(".fa") ? .fasta : .fastq
            builder = try builder.output(copy.appendingPathComponent(member), format: format, role: .output)
        }
        let endedAt = max(Date(), startedAt)
        builder = builder.step(ProvenanceStep(
            toolName: "lungfish", toolVersion: WorkflowRun.currentAppVersion, argv: argv, exitStatus: 0,
            wallTimeSeconds: endedAt.timeIntervalSince(startedAt), stderr: nil, startedAt: startedAt, completedAt: endedAt
        ))
        let envelope = try builder.complete(exitStatus: 0, stderr: nil, startedAt: startedAt, endedAt: endedAt)
        _ = try ProvenanceWriter().write(envelope, to: copy)
    }

    private static func shellQuoted(_ argument: String) -> String {
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_./=:,+@%"))
        if !argument.isEmpty, argument.unicodeScalars.allSatisfy({ safe.contains($0) }) { return argument }
        return "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
