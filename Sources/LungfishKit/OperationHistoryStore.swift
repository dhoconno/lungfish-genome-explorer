// OperationHistoryStore.swift - The writer of each project's saved Operations list in .lungfish/operations/
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import Synchronization

/// Whether a project's Operations list is being saved, for the panel to show (plan H9, H14).
public enum OperationHistorySaveState: String, Sendable, Equatable {
    /// Each write lands in the project.
    case saving
    /// The project opened read-only, another process holds its lock, or this process no longer holds the writer
    /// lease. Nothing is written, and the rows stay in memory.
    case readOnly
    /// A check or a write failed: the project folder moved or went away, `.lungfish` or `operations/` is a link, a
    /// file of a newer version is in the way, or the disk refused a write. Nothing more is written for the row.
    case failed
}

extension Notification.Name {
    /// Posted on the main queue when ``OperationHistoryStore/saveState(projectRoot:)`` changes for a project. The
    /// `userInfo` holds the project root as `"projectRoot"`.
    public static let operationHistorySaveStateChanged = Notification.Name("operationHistorySaveStateChanged")
}

/// The one writer of the saved Operations list of each open project (docs/formats/operations-history.md).
///
/// It keeps the pending writes behind a `Mutex` and one serial queue that writes them about a second after the last
/// change, as `ViewMemoryStore` does. The queue sanitizes every text, builds each record and log, checks the write
/// gate and publishes through ``DurableReplace``, so the main actor only copies a row's `Sendable` fields. The queue
/// takes only record ids, never a live row id.
///
/// Before each write the queue checks that the project root exists and is writable, that this process holds its
/// writer lease, read on each call, that `.lungfish` and `operations/` are real folders and that no file of another
/// version is in the way. A failed check writes nothing, logs one line and sets ``saveState(projectRoot:)``. The
/// queue makes `.lungfish/operations/` only under a root that exists and whose lease it holds, and never calls
/// `createDirectory` on or above the root.
public final class OperationHistoryStore: Sendable {
    /// What the write gate asks of the project before each write. A test injects its own lease answer.
    public struct WriteGate: Sendable {
        /// Whether this process holds the project's writer lease, read on each call (`ProjectStore.ownsWriterLease`).
        public var holdsWriterLease: @Sendable (URL) -> Bool

        public init(holdsWriterLease: @escaping @Sendable (URL) -> Bool) {
            self.holdsWriterLease = holdsWriterLease
        }

        /// The app's gate, which reads the project's lock file on each call.
        public static let live = WriteGate { ProjectStore.ownsWriterLease(at: $0) }
    }

    /// One row's next write: its record alone, or its log and then its record.
    struct Pending: Sendable {
        var fields: PersistedOperationRecord.Fields
        var projectRoot: URL
        var withLog: Bool
    }

    struct Contents: Sendable {
        /// The next write of each row, by record id.
        var pending: [UUID: Pending] = [:]
        /// The save state of each project, by canonical root path.
        var states: [String: OperationHistorySaveState] = [:]
        var writeGeneration: UInt64 = 0
    }

    let debounce: TimeInterval
    let gate: WriteGate
    /// The system calls of each publication, so a test's simulation reaches this queue (EXTERNAL-VOLUMES.md).
    let operations: DurableReplace.Operations?
    /// The one sanitizer every text field passes through (H3), run on the queue only.
    let sanitize: @Sendable (String, PortablePath.Context) -> String
    let contents = Mutex(Contents())
    let writer = DispatchQueue(label: "com.lungfish.operation-history.writer", qos: .utility)

    /// The app's store: the live write gate, the real system calls and the shareable-text sanitizer.
    public convenience init(debounce: TimeInterval = 1) {
        self.init(debounce: debounce, gate: .live, operations: nil)
    }

    /// A store with an injected gate, system calls and sanitizer, as a test makes it.
    package init(
        debounce: TimeInterval = 1,
        gate: WriteGate,
        operations: DurableReplace.Operations?,
        sanitize: @escaping @Sendable (String, PortablePath.Context) -> String = OperationHistoryStore.shareable
    ) {
        self.debounce = debounce
        self.gate = gate
        self.operations = operations
        self.sanitize = sanitize
        // The first read of the host names asks SystemConfiguration, so it happens here and never on the main actor.
        writer.async { _ = PortablePath.defaultHostNames }
    }

    /// `PortablePath.sanitize(shareableText:context:)`, the sanitizer the app passes.
    public static let shareable: @Sendable (String, PortablePath.Context) -> String = { text, context in
        PortablePath.sanitize(shareableText: text, context: context)
    }

    /// The managed roots of this process, read once on the queue, so a conda or storage path reads as its placeholder.
    static let managedRoots = PortablePath.defaultManagedRoots

    /// The context every text and path of a project's files is written with: the project's own root, never
    /// `Context.forFile(at:)`, which misses a Finder copy named `P.lungfish copy`.
    static func context(projectRoot: URL) -> PortablePath.Context {
        PortablePath.Context(
            projectURL: projectRoot.standardizedFileURL,
            toolRootURL: managedRoots.toolRoot,
            storageRootURL: managedRoots.storageRoot
        )
    }

    /// The key of a project in the store and in the recorder, as `ProjectSessionRegistry.canonicalProjectURL` gives it.
    public static func canonicalKey(_ projectRoot: URL) -> String {
        projectRoot.standardizedFileURL.resolvingSymlinksInPath().path
    }

    // MARK: - Reading, off the main actor

    /// The records of the project, read on the queue after every write queued before it. Each file is decoded alone
    /// up to its 64 KB cap, and no log is read. An open whose gate passes also removes each log that has no record and
    /// the stages a stopped write left, and an open that may not write changes no byte and makes no folder.
    public func load(projectRoot: URL) async -> [PersistedOperationRecord] {
        await withCheckedContinuation { continuation in
            writer.async { [self] in
                continuation.resume(returning: readRecords(projectRoot: projectRoot))
            }
        }
    }

    /// The saved log of one row, read only when a person opens it, under its own 2 MB cap. Nil when the file is
    /// missing, over its cap, of another version or of another row.
    public func loadLog(recordID: UUID, projectRoot: URL) async -> PersistedOperationLog? {
        await withCheckedContinuation { continuation in
            writer.async { [self] in
                continuation.resume(returning: readLog(recordID: recordID, projectRoot: projectRoot))
            }
        }
    }

    // MARK: - Writes, queued

    /// Queues the record of a row that began, waits or was stamped by a flush. A later write of the same row replaces
    /// it, so a row that begins and ends within one debounce is written once.
    public func recordBegan(_ fields: PersistedOperationRecord.Fields, projectRoot: URL) {
        enqueue(Pending(fields: fields, projectRoot: projectRoot, withLog: false))
    }

    /// Queues the log and then the record of a row that ended. The record, written second, is the commit point.
    public func recordEnded(_ fields: PersistedOperationRecord.Fields, projectRoot: URL) {
        enqueue(Pending(fields: fields, projectRoot: projectRoot, withLog: true))
    }

    /// Deletes each row's record, then its log, on the queue, after any write of the row already in flight. A pending
    /// write of the row is dropped first.
    public func forget(recordIDs: [UUID], projectRoot: URL) {
        guard !recordIDs.isEmpty else { return }
        contents.withLock { contents in
            for id in recordIDs { contents.pending[id] = nil }
        }
        writer.async { [self] in removeFiles(of: recordIDs, projectRoot: projectRoot) }
    }

    /// Writes every pending row now and joins the queue, so a write in flight ends first. It only joins the queue:
    /// the main actor encodes and sanitizes nothing. The quit and each project close call it.
    public func flushSynchronously() {
        writer.sync { writePending() }
    }

    /// Join only this project's pending ends. The normal debounce still owns every other write.
    package func flushPendingEnds(for projectRoot: URL) {
        writer.sync {
            let key = Self.canonicalKey(projectRoot)
            let roots = contents.withLock { Set($0.pending.values.filter(\.withLog).map(\.projectRoot)) }
            // Resolve aliases outside the lock. Recheck each current pending value when taking it.
            writePending(endedIn: Set(roots.filter { Self.canonicalKey($0) == key }))
        }
    }

    func enqueue(_ write: Pending) {
        let generation = contents.withLock { contents -> UInt64 in
            contents.pending[write.fields.recordID] = write
            contents.writeGeneration &+= 1
            return contents.writeGeneration
        }
        writer.asyncAfter(deadline: .now() + debounce) { [weak self] in
            guard let self, contents.withLock({ $0.writeGeneration == generation }) else { return }
            writePending()
        }
    }

    /// Runs on the queue. It takes the pending writes under the lock and releases it before any file work.
    func writePending(endedIn roots: Set<URL>? = nil) {
        let writes = contents.withLock { contents -> [Pending] in
            if let roots {
                let matches = contents.pending.filter { $0.value.withLog && roots.contains($0.value.projectRoot) }
                for id in matches.keys { contents.pending[id] = nil }
                return Array(matches.values)
            }
            let writes = Array(contents.pending.values)
            contents.pending.removeAll()
            return writes
        }
        for write in writes.sorted(by: { $0.fields.startedAt < $1.fields.startedAt }) {
            self.write(write)
        }
    }

    // MARK: - Save state

    /// Whether the project's list is being saved. A project the store has not read or written reads as saving.
    public func saveState(projectRoot: URL) -> OperationHistorySaveState {
        let key = Self.canonicalKey(projectRoot)
        return contents.withLock { $0.states[key] } ?? .saving
    }

    func setSaveState(_ state: OperationHistorySaveState, projectRoot: URL) {
        let key = Self.canonicalKey(projectRoot)
        let changed = contents.withLock { contents -> Bool in
            guard contents.states[key] != state else { return false }
            contents.states[key] = state
            return true
        }
        guard changed else { return }
        DispatchQueue.main.async { [self] in
            NotificationCenter.default.post(
                name: .operationHistorySaveStateChanged, object: self, userInfo: ["projectRoot": projectRoot])
        }
    }
}
