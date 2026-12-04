// ProjectTempDirectory.swift - Project-local temp directory utility
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import Darwin
import os.log
import LungfishCore

private let logger = Logger(subsystem: LogSubsystem.io, category: "ProjectTempDirectory")

// MARK: - TempScopePolicy

/// Policy controlling where temporary directories are created.
public enum TempScopePolicy: String, Sendable, Codable {
    /// Must create temp in project `.tmp/`. Throws if no project context found.
    case requireProjectContext
    /// Prefer project `.tmp/`, fall back to system temp if no project found.
    case preferProjectContext
    /// Always use system temp directory.
    case systemOnly
}

// MARK: - ProjectTempError

/// Errors from project temp directory operations.
public enum ProjectTempError: Error, LocalizedError {
    /// A `requireProjectContext` policy could not resolve a `.lungfish` project root.
    case projectContextRequired(contextURL: URL?)

    public var errorDescription: String? {
        switch self {
        case .projectContextRequired(let url):
            let place = url.map { "No project folder holds \($0.path)" } ?? "No project folder was named"
            let what = url.map { $0.path } ?? "the input file or the output folder"
            return place + ", and this step keeps its work files in a project, so nothing was run. A project is a folder whose name ends in .lungfish. Make one (File > New Project in the app, or mkdir MyProject.lungfish on the command line), put \(what) inside it, and run again."
        }
    }
}

// MARK: - ProjectTempDirectory

/// Utility for creating and managing project-scoped temporary directories.
///
/// All temp files are written to `<project>.lungfish/.tmp/` so they stay
/// co-located with the project and are never confused with system temp files.
/// A system-temp fallback is provided when no project context is available.
///
/// ## Directory Layout
///
/// ```
/// myproject.lungfish/
///   .tmp/
///     classify-<UUID>/     ← one sub-dir per operation
///     map-<UUID>/
/// ```
///
/// ## Usage
///
/// ```swift
/// // Create a temp dir for a classifier run
/// let tmp = try ProjectTempDirectory.create(prefix: "classify-", in: projectURL)
/// defer { try? FileManager.default.removeItem(at: tmp) }
///
/// // Or resolve project root automatically from any URL inside the project
/// let tmp = try ProjectTempDirectory.createFromContext(prefix: "map-", contextURL: bundleURL)
/// ```
public enum ProjectTempDirectory {

    struct CleanupOperations: Sendable {
        typealias Detacher = @Sendable (Int32, String, String) -> Int32
        typealias Synchronizer = @Sendable (Int32) -> Int32
        typealias CandidateOpener = @Sendable (Int32, String) -> Int32
        typealias FinalInspector =
            @Sendable (Int32, String, UnsafeMutablePointer<stat>) -> Int32
        typealias DirectoryRemover = @Sendable (Int32, String) -> Int32

        static let defaultDetach: Detacher = { descriptor, source, destination in
            source.withCString { sourcePointer in
                destination.withCString { destinationPointer in
                    PortableRename.renameatxNP(
                        descriptor,
                        sourcePointer,
                        descriptor,
                        destinationPointer,
                        UInt32(RENAME_EXCL)
                    )
                }
            }
        }
        static let defaultOpenCandidate: CandidateOpener = { descriptor, name in
            name.withCString {
                Darwin.openat(
                    descriptor,
                    $0,
                    O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
                )
            }
        }
        static let defaultFinalInspector: FinalInspector = { descriptor, name, info in
            name.withCString {
                Darwin.fstatat(descriptor, $0, info, AT_SYMLINK_NOFOLLOW)
            }
        }
        static let defaultRemoveQuarantine: DirectoryRemover = { descriptor, name in
            name.withCString { Darwin.unlinkat(descriptor, $0, AT_REMOVEDIR) }
        }

        var detach: Detacher
        var syncParent: Synchronizer
        var openCandidate: CandidateOpener
        var inspectFinalQuarantine: FinalInspector
        var beforeFinalInspection: @Sendable (URL) throws -> Void
        var removeQuarantine: DirectoryRemover

        init(
            detach: @escaping Detacher = Self.defaultDetach,
            syncParent: @escaping Synchronizer = { Darwin.fsync($0) },
            openCandidate: @escaping CandidateOpener = Self.defaultOpenCandidate,
            inspectFinalQuarantine: @escaping FinalInspector = Self.defaultFinalInspector,
            beforeFinalInspection: @escaping @Sendable (URL) throws -> Void = { _ in },
            removeQuarantine: @escaping DirectoryRemover = Self.defaultRemoveQuarantine
        ) {
            self.detach = detach
            self.syncParent = syncParent
            self.openCandidate = openCandidate
            self.inspectFinalQuarantine = inspectFinalQuarantine
            self.beforeFinalInspection = beforeFinalInspection
            self.removeQuarantine = removeQuarantine
        }
    }

    // MARK: - Private Constants

    private static let tmpDirName = ".tmp"

    // MARK: - findProjectRoot

    /// Walks up the directory tree from `url` to find the enclosing project directory, the nearest folder that
    /// ``ProjectRootTest`` takes for a project, as `P.lungfish` or Finder's copy `P.lungfish copy`.
    ///
    /// Returns `nil` if no project ancestor is found before reaching the filesystem root.
    public static func findProjectRoot(_ url: URL) -> URL? {
        var current = url.standardizedFileURL
        // If url points to a file, start from its parent directory
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: current.path, isDirectory: &isDir), !isDir.boolValue {
            current = current.deletingLastPathComponent()
        }

        // Walk up to filesystem root — no artificial depth limit
        while true {
            if ProjectRootTest.isProjectRoot(current) {
                return current
            }
            let parent = current.deletingLastPathComponent()
            // Stop when we reach filesystem root
            if parent.standardizedFileURL == current {
                break
            }
            current = parent
        }
        return nil
    }

    // MARK: - pathInsideRecordedProject

    /// What follows the first folder of `recordedPath` named as a project or as Finder's copy of one, `P.lungfish`,
    /// `P.lungfish copy` or `P.lungfish copy 2`. It is nil when no folder is named so, or when nothing follows it.
    /// A path a project recorded about its own files names the folder it was written in, so after the project is
    /// copied, renamed or moved only this part still means something, and the reader puts it under the project that
    /// holds the file now. The home folder's `~/.lungfish` never matches, since a project name has a stem.
    public static func pathInsideRecordedProject(_ recordedPath: String) -> String? {
        let components = recordedPath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard let index = components.firstIndex(where: isProjectFolderName),
              index + 1 < components.count else { return nil }
        return components[(index + 1)...].joined(separator: "/")
    }

    private static func isProjectFolderName(_ name: String) -> Bool {
        name.range(of: #"^.+\.lungfish( copy( \d+)?)?$"#, options: .regularExpression) != nil
    }

    // MARK: - tempRoot

    /// Returns the `.tmp/` directory URL inside the given project directory.
    ///
    /// The directory is not created by this method.
    public static func tempRoot(for projectURL: URL) -> URL {
        projectURL.appendingPathComponent(tmpDirName, isDirectory: true)
    }

    // MARK: - create

    /// Creates a new uniquely-named subdirectory inside the project's `.tmp/` directory.
    ///
    /// If `projectURL` is `nil`, falls back to the system temporary directory.
    ///
    /// - Parameters:
    ///   - prefix: A string prepended to the UUID-based directory name.
    ///   - projectURL: The `.lungfish` project directory, or `nil` for system fallback.
    ///   - keepIntermediates: Whether the marker says the folder is kept for debugging, which no sweep removes.
    /// - Returns: URL of the newly created directory.
    public static func create(prefix: String, in projectURL: URL?, keepIntermediates: Bool = false) throws -> URL {
        guard !prefix.isEmpty,
              DurableAtomicFileStore.isSinglePathComponent(prefix + "x") else {
            throw DurableAtomicFileStore.StoreError.invalidFileName(prefix)
        }
        if let projectURL {
            let base = tempRoot(for: projectURL)
            let projectDescriptor: Int32
            do {
                projectDescriptor = try NoFollowFileSystem.openDirectoryHierarchy(projectURL)
            } catch {
                // MISSING-PROJECT-SAYS-UNSAFE-OTHER-COMMANDS. A folder that is not there, not even as a link, is missing.
                var status = stat()
                if Darwin.lstat(projectURL.path, &status) != 0, errno == ENOENT {
                    throw OwnedWorkDirectoryMarkerError.missingPath(projectURL.path)
                }
                throw OwnedWorkDirectoryMarkerError.unsafePath(projectURL.path)
            }
            defer { Darwin.close(projectDescriptor) }
            let createStatus = tmpDirName.withCString {
                Darwin.mkdirat(
                    projectDescriptor,
                    $0,
                    S_IRWXU | S_IRGRP | S_IXGRP
                )
            }
            if createStatus != 0, errno != EEXIST {
                throw OwnedWorkDirectoryMarkerError.systemFailure(
                    path: base.path,
                    operation: "create project temporary root",
                    code: errno
                )
            }
            guard Darwin.fsync(projectDescriptor) == 0 else {
                throw OwnedWorkDirectoryMarkerError.systemFailure(
                    path: projectURL.path,
                    operation: "fsync project temporary root",
                    code: errno
                )
            }
            let request = OwnedWorkDirectoryCreationRequest(
                projectURL: projectURL,
                parentDirectoryURL: base,
                prefix: prefix,
                runID: UUID(),
                processIdentity: try OwnedProcessIdentity.current(),
                state: .active,
                lockRelativePath: nil,
                keepIntermediates: keepIntermediates,
                toolName: "ProjectTempDirectory",
                toolVersion: currentToolVersion
            )
            let directory = try OwnedWorkDirectoryMarkerStore.createDirectory(request)
            logger.debug("Created attested project temp directory: \(directory.path, privacy: .public)")
            return directory
        }

        return try SystemTempScratchSweep.createMarkedDirectory(prefix: prefix, in: systemTemporaryDirectory(), toolVersion: currentToolVersion, keepIntermediates: keepIntermediates)
    }

    /// The system scratch root for a run with no project context.
    ///
    /// `FileManager.temporaryDirectory` ignores `TMPDIR` on macOS (it always
    /// answers the per-user `/var/folders/.../T`), while the managed tools
    /// this scratch feeds (micromamba, samtools, the variant callers) are
    /// launched with the caller's `TMPDIR`. Honouring the variable here keeps
    /// every workspace of one CLI run under the directory the user pointed
    /// at, which is what `variants call` and the other `.systemOnly` callers
    /// document. An unset, empty, or unusable `TMPDIR` falls back to the
    /// per-user directory.
    public static func systemTemporaryDirectory(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let raw = environment["TMPDIR"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            let candidate = URL(fileURLWithPath: raw, isDirectory: true).standardizedFileURL
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory),
               isDirectory.boolValue,
               FileManager.default.isWritableFile(atPath: candidate.path) {
                return candidate
            }
        }
        return FileManager.default.temporaryDirectory
    }

    // MARK: - TempOriginMarker

    /// Provenance metadata written to each managed temp directory.
    public struct TempOriginMarker: Codable, Sendable {
        public let version: Int
        public let prefix: String
        public let policy: TempScopePolicy
        public let contextPath: String?
        public let resolvedProjectPath: String?
        public let pid: Int32
        public let createdAt: Date
        public let caller: String

        public static let fileName = ".lungfish-temp-origin.json"
        public static let currentVersion = 1
    }

    // MARK: - create (policy-aware)

    /// Creates a temp directory with explicit policy and provenance tracking.
    ///
    /// - Parameters:
    ///   - prefix: A string prepended to the UUID-based directory name.
    ///   - contextURL: Any URL inside a project (used to resolve project root). Can be nil for `systemOnly`.
    ///   - policy: Controls where the temp directory is created.
    ///   - keepIntermediates: Whether the marker says the folder is kept for debugging, which no sweep removes.
    ///   - caller: Auto-captured source location for provenance.
    ///   - line: Auto-captured source line for provenance.
    /// - Returns: URL of the newly created directory.
    public static func create(
        prefix: String,
        contextURL: URL?,
        policy: TempScopePolicy,
        keepIntermediates: Bool = false,
        caller: StaticString = #fileID,
        line: UInt = #line
    ) throws -> URL {
        let projectURL: URL?

        switch policy {
        case .requireProjectContext:
            guard let ctx = contextURL else {
                throw ProjectTempError.projectContextRequired(contextURL: nil)
            }
            guard let root = findProjectRoot(ctx) else {
                throw ProjectTempError.projectContextRequired(contextURL: ctx)
            }
            projectURL = root

        case .preferProjectContext:
            if let ctx = contextURL {
                projectURL = findProjectRoot(ctx)
                if projectURL == nil {
                    logger.warning("create(policy: preferProjectContext): no .lungfish root above \(ctx.path, privacy: .public) — falling back to system temp")
                }
            } else {
                projectURL = nil
            }

        case .systemOnly:
            projectURL = nil
        }

        let dirURL = try create(prefix: prefix, in: projectURL, keepIntermediates: keepIntermediates)

        // Write provenance marker
        let marker = TempOriginMarker(
            version: TempOriginMarker.currentVersion,
            prefix: prefix,
            policy: policy,
            contextPath: contextURL?.path,
            resolvedProjectPath: projectURL?.path,
            pid: ProcessInfo.processInfo.processIdentifier,
            createdAt: Date(),
            caller: "\(caller):\(line)"
        )
        writeMarker(marker, to: dirURL)

        return dirURL
    }

    /// Reads the provenance marker from a temp directory, if present.
    public static func readMarker(from dirURL: URL) -> TempOriginMarker? {
        guard let descriptor = try? NoFollowFileSystem.openDirectoryHierarchy(dirURL) else {
            return nil
        }
        defer { Darwin.close(descriptor) }
        guard let data = try? NoFollowFileSystem.readRegularFile(
            named: TempOriginMarker.fileName,
            inDirectory: descriptor,
            displayPath: dirURL.path
        ) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(TempOriginMarker.self, from: data)
    }

    // MARK: - createFromContext

    /// Resolves the project root from any URL inside a project tree, then calls `create`.
    ///
    /// Falls back to system temp when `contextURL` is not inside a `.lungfish` project.
    ///
    /// - Parameters:
    ///   - prefix: A string prepended to the UUID-based directory name.
    ///   - contextURL: Any URL inside (or at) a `.lungfish` project.
    /// - Returns: URL of the newly created directory.
    public static func createFromContext(prefix: String, contextURL: URL) throws -> URL {
        try create(prefix: prefix, contextURL: contextURL, policy: .preferProjectContext)
    }

    // MARK: - Private Helpers

    private static func writeMarker(_ marker: TempOriginMarker, to dirURL: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(marker) else { return }
        _ = try? DurableAtomicFileStore().create(
            data,
            named: TempOriginMarker.fileName,
            in: dirURL, mode: DurableAtomicFileStore.privateMode
        )
    }

    private static var currentToolVersion: String {
        let version = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String
        return version?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? version!
            : "debug"
    }

    // MARK: - cleanAll

    /// Removes only terminal, attested children of the project `.tmp/`.
    ///
    /// This compatibility entry point intentionally leaves the root, active
    /// work, explicitly retained work, and unmarked legacy children untouched.
    @available(
        *,
        deprecated,
        message: "Use ProjectStorageAutomaticCleanupService for proven, audited cleanup."
    )
    public static func cleanAll(in projectURL: URL) throws {
        try cleanAll(in: projectURL, beforeDetach: { _ in })
    }

    /// Internal synchronization point used to verify that cleanup remains safe
    /// when a directory entry is replaced after it has been inspected.
    static func cleanAll(
        in projectURL: URL,
        beforeDetach: (URL) throws -> Void
    ) throws {
        try cleanAll(
            in: projectURL,
            beforeDetach: beforeDetach,
            operations: .init()
        )
    }

    static func cleanAll(
        in projectURL: URL,
        beforeDetach: (URL) throws -> Void,
        operations: CleanupOperations
    ) throws {
        try cleanCandidates(
            in: projectURL,
            beforeDetach: beforeDetach,
            operations: operations
        )
    }

    /// Opens, attests, and detaches each eligible child while bound to the
    /// `.tmp` directory descriptor. Deletion is performed only after the
    /// quarantined entry is proven to have the inode that was inspected.
    private static func cleanCandidates(
        in projectURL: URL,
        beforeDetach: (URL) throws -> Void,
        operations: CleanupOperations
    ) throws {
        let root = tempRoot(for: projectURL)
        guard FileManager.default.fileExists(atPath: root.path) else { return }
        let rootDescriptor: Int32
        do {
            rootDescriptor = try NoFollowFileSystem.openDirectoryHierarchy(root)
        } catch {
            throw OwnedWorkDirectoryMarkerError.unsafePath(root.path)
        }
        defer { Darwin.close(rootDescriptor) }

        let names = try directoryEntryNames(
            descriptor: rootDescriptor,
            displayedAt: root
        )
        for name in names {
            guard DurableAtomicFileStore.isSinglePathComponent(name) else { continue }
            let entryURL = root.appendingPathComponent(name, isDirectory: true)
            let candidateDescriptor = operations.openCandidate(rootDescriptor, name)
            guard candidateDescriptor >= 0 else {
                let code = errno
                if code == ENOENT { continue }
                throw OwnedWorkDirectoryMarkerError.systemFailure(
                    path: entryURL.path,
                    operation: "open owned temp cleanup candidate",
                    code: code
                )
            }
            do {
                defer { Darwin.close(candidateDescriptor) }

                var candidateInfo = stat()
                guard Darwin.fstat(candidateDescriptor, &candidateInfo) == 0,
                      candidateInfo.st_mode & S_IFMT == S_IFDIR else {
                    continue
                }
                let expectedIdentity = FileSystemObjectIdentity(candidateInfo)
                guard let marker = try? OwnedWorkDirectoryMarkerStore.load(
                    fromOpenDirectory: candidateDescriptor,
                    displayedAt: entryURL,
                    expectedProjectURL: projectURL
                ),
                marker.directoryIdentity == expectedIdentity,
                marker.state != .active,
                !marker.keepIntermediates else {
                    continue
                }

                try beforeDetach(entryURL)
                let quarantineName = ".lungfish-cleanup-pending-\(UUID().uuidString.lowercased())"
                let quarantineURL = root.appendingPathComponent(
                    quarantineName,
                    isDirectory: true
                )
                let renameStatus = operations.detach(
                    rootDescriptor,
                    name,
                    quarantineName
                )
                guard renameStatus == 0 else {
                    let code = errno
                    if code == ENOENT {
                        // A missing source is benign substitution: it is no
                        // longer the object that was authorized.
                        continue
                    }
                    throw OwnedWorkDirectoryMarkerError.systemFailure(
                        path: entryURL.path,
                        operation: "detach owned temp directory for cleanup",
                        code: code
                    )
                }

                var quarantinedInfo = stat()
                let inspectStatus = quarantineName.withCString {
                    Darwin.fstatat(
                        rootDescriptor,
                        $0,
                        &quarantinedInfo,
                        AT_SYMLINK_NOFOLLOW
                    )
                }
                guard inspectStatus == 0,
                      FileSystemObjectIdentity(quarantinedInfo) == expectedIdentity else {
                    // The source name was substituted after validation. Restore
                    // that unrelated object if the original name remains free.
                    let restoreStatus = CleanupOperations.defaultDetach(
                        rootDescriptor,
                        quarantineName,
                        name
                    )
                    guard restoreStatus == 0 else {
                        throw OwnedWorkDirectoryMarkerError.systemFailure(
                            path: quarantineURL.path,
                            operation: "restore substituted temp cleanup entry",
                            code: errno
                        )
                    }
                    guard Darwin.fsync(rootDescriptor) == 0 else {
                        throw OwnedWorkDirectoryMarkerError.systemFailure(
                            path: entryURL.path,
                            operation: "fsync restored temp cleanup entry",
                            code: errno
                        )
                    }
                    continue
                }
                guard operations.syncParent(rootDescriptor) == 0 else {
                    // Keep the detached directory recoverable if its rename cannot
                    // be made durable; never guess which pathname survived.
                    throw OwnedWorkDirectoryMarkerError.cleanupQuarantineRetained(
                        path: quarantineURL.path,
                        operation: "fsync cleanup quarantine parent",
                        code: errno
                    )
                }

                do {
                    try removeDirectoryContentsNoFollow(
                        descriptor: candidateDescriptor,
                        displayedAt: entryURL
                    )
                    try operations.beforeFinalInspection(quarantineURL)
                    var finalInfo = stat()
                    let finalStatus = operations.inspectFinalQuarantine(
                        rootDescriptor,
                        quarantineName,
                        &finalInfo
                    )
                    guard finalStatus == 0 else {
                        throw OwnedWorkDirectoryMarkerError.cleanupQuarantineLocationUncertain(
                            lastKnownPath: quarantineURL.path,
                            operation: "inspect partially cleaned temp cleanup quarantine",
                            code: errno
                        )
                    }
                    guard FileSystemObjectIdentity(finalInfo) == expectedIdentity else {
                        throw OwnedWorkDirectoryMarkerError.cleanupQuarantineLocationUncertain(
                            lastKnownPath: quarantineURL.path,
                            operation: "revalidate partially cleaned temp cleanup quarantine",
                            code: ESTALE
                        )
                    }
                    let removeStatus = operations.removeQuarantine(
                        rootDescriptor,
                        quarantineName
                    )
                    guard removeStatus == 0 else {
                        if errno == ENOENT {
                            throw OwnedWorkDirectoryMarkerError.cleanupQuarantineLocationUncertain(
                                lastKnownPath: quarantineURL.path,
                                operation: "remove partially cleaned temp cleanup quarantine",
                                code: errno
                            )
                        }
                        throw OwnedWorkDirectoryMarkerError.cleanupQuarantineRetained(
                            path: quarantineURL.path,
                            operation: "remove partially cleaned temp cleanup quarantine",
                            code: errno
                        )
                    }
                    guard operations.syncParent(rootDescriptor) == 0 else {
                        throw OwnedWorkDirectoryMarkerError.cleanupRemovalDurabilityUncertain(
                            path: quarantineURL.path,
                            operation: "fsync removed temp cleanup entry",
                            code: errno
                        )
                    }
                    logger.info(
                        "Removed attested terminal temp child \(entryURL.path, privacy: .public)"
                    )
                } catch {
                    // The quarantine name intentionally remains recoverable if
                    // descriptor-relative removal cannot complete safely.
                    if error is OwnedWorkDirectoryMarkerError {
                        throw error
                    }
                    if let posix = error as? POSIXError {
                        throw OwnedWorkDirectoryMarkerError.cleanupQuarantineRetained(
                            path: quarantineURL.path,
                            operation: "remove contents from temp cleanup quarantine",
                            code: posix.code.rawValue
                        )
                    }
                    throw OwnedWorkDirectoryMarkerError.cleanupQuarantineRetained(
                        path: quarantineURL.path,
                        operation: "complete temp cleanup quarantine removal",
                        code: EIO
                    )
                }
            }
        }
    }

    private static func directoryEntryNames(
        descriptor: Int32,
        displayedAt url: URL
    ) throws -> [String] {
        let enumerationDescriptor = Darwin.dup(descriptor)
        guard enumerationDescriptor >= 0,
              let stream = Darwin.fdopendir(enumerationDescriptor) else {
            if enumerationDescriptor >= 0 { Darwin.close(enumerationDescriptor) }
            throw OwnedWorkDirectoryMarkerError.systemFailure(
                path: url.path,
                operation: "enumerate directory",
                code: errno
            )
        }
        defer { Darwin.closedir(stream) }
        var names: [String] = []
        while let entry = Darwin.readdir(stream) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { pointer in
                pointer.withMemoryRebound(
                    to: CChar.self,
                    capacity: Int(MAXNAMLEN) + 1
                ) {
                    String(cString: $0)
                }
            }
            if name != ".", name != ".." {
                names.append(name)
            }
        }
        return names
    }

    /// Recursively unlinks directory entries relative to already-open
    /// descriptors. Symbolic links and special files are unlinked as entries;
    /// they are never traversed.
    private static func removeDirectoryContentsNoFollow(
        descriptor: Int32,
        displayedAt url: URL
    ) throws {
        for name in try directoryEntryNames(descriptor: descriptor, displayedAt: url) {
            guard DurableAtomicFileStore.isSinglePathComponent(name) else { continue }
            var info = stat()
            let inspectStatus = name.withCString {
                Darwin.fstatat(descriptor, $0, &info, AT_SYMLINK_NOFOLLOW)
            }
            guard inspectStatus == 0 else {
                if errno == ENOENT { continue }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            if info.st_mode & S_IFMT == S_IFDIR {
                let childDescriptor = name.withCString {
                    Darwin.openat(
                        descriptor,
                        $0,
                        O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
                    )
                }
                guard childDescriptor >= 0 else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                defer { Darwin.close(childDescriptor) }
                var openedInfo = stat()
                guard Darwin.fstat(childDescriptor, &openedInfo) == 0,
                      FileSystemObjectIdentity(openedInfo) == FileSystemObjectIdentity(info) else {
                    throw POSIXError(.ESTALE)
                }
                try removeDirectoryContentsNoFollow(
                    descriptor: childDescriptor,
                    displayedAt: url.appendingPathComponent(name, isDirectory: true)
                )
                var currentInfo = stat()
                let currentStatus = name.withCString {
                    Darwin.fstatat(
                        descriptor,
                        $0,
                        &currentInfo,
                        AT_SYMLINK_NOFOLLOW
                    )
                }
                guard currentStatus == 0,
                      FileSystemObjectIdentity(currentInfo) == FileSystemObjectIdentity(info),
                      name.withCString({
                          Darwin.unlinkat(descriptor, $0, AT_REMOVEDIR)
                      }) == 0 else {
                    throw POSIXError(.ESTALE)
                }
            } else {
                guard name.withCString({
                    Darwin.unlinkat(descriptor, $0, 0)
                }) == 0 else {
                    if errno == ENOENT { continue }
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
            }
        }
        guard Darwin.fsync(descriptor) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    // MARK: - diskUsage

    /// Returns the total number of bytes consumed by all files inside `.tmp/`.
    ///
    /// Returns `0` when `.tmp/` does not exist.
    public static func diskUsage(in projectURL: URL) -> UInt64 {
        let root = tempRoot(for: projectURL)
        guard FileManager.default.fileExists(atPath: root.path) else {
            return 0
        }

        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }

        var total: UInt64 = 0
        for case let fileURL as URL in enumerator {
            let attrs = try? fileURL.resourceValues(forKeys: [.fileSizeKey])
            total += UInt64(attrs?.fileSize ?? 0)
        }
        return total
    }
}
