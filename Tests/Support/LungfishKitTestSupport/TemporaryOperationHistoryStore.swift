// TemporaryOperationHistoryStore.swift - A saved-Operations store for tests: a lease switch, counted and failed writes
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import CryptoKit
import Darwin
import Foundation
import LungfishCore
import LungfishKit

/// The writer lease answer of a test store, which a test turns off to stand for a closed project or another process.
public final class OperationHistoryLeaseSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private var held: Bool

    public init(held: Bool = true) {
        self.held = held
    }

    public var isHeld: Bool {
        get { lock.withLock { held } }
        set { lock.withLock { held = newValue } }
    }
}

/// Counts the events of the publications a store makes through its injected system calls, and fails one of them.
/// Events are the `DurableReplace` steps by name and each rename, `"rename"`, as the durability suites count them.
public final class OperationHistoryWriteEvents: @unchecked Sendable {
    public struct Fault: Error {}

    private let lock = NSLock()
    private var seen: [String] = []
    private let target: Int?

    /// `target` is the index of the event to fail, or nil to fail none.
    public init(failing target: Int? = nil) {
        self.target = target
    }

    public var names: [String] { lock.withLock { seen } }

    public func count(_ name: String) -> Int {
        lock.withLock { seen.filter { $0 == name }.count }
    }

    private func note(_ name: String) -> Bool {
        lock.withLock {
            seen.append(name)
            return seen.count - 1 == target
        }
    }

    func step(_ step: DurableReplace.Step) throws {
        if note(step.rawValue) { throw Fault() }
    }

    func rename(_ perform: () -> Int32) -> Int32 {
        if lock.withLock({ seen.count == target }) {
            _ = note("rename refused")
            errno = EIO
            return -1
        }
        let status = perform()
        let code = errno
        if status == 0 { _ = note("rename") }
        errno = code
        return status
    }

    /// The system calls that count into these events. `simulatingExFAT` refuses every rename with a flag, as the
    /// ExFAT driver does, so each publication takes its fallback.
    package func operations(simulatingExFAT: Bool) -> DurableReplace.Operations {
        var rename = PortableRename.Operations()
        rename.nativeRename = { [self] sourceParent, source, destinationParent, destination, flags in
            if simulatingExFAT, flags != 0 {
                errno = ENOTSUP
                return -1
            }
            return self.rename { Darwin.renameatx_np(sourceParent, source, destinationParent, destination, flags) }
        }
        rename.ordinaryRename = { [self] sourceParent, source, destinationParent, destination in
            self.rename { Darwin.renameat(sourceParent, source, destinationParent, destination) }
        }
        return DurableReplace.Operations(rename: rename, checkpoint: { [self] in try self.step($0) })
    }
}

extension OperationHistoryStore {
    /// A store whose writes land only at ``flushSynchronously()``, with a lease the test switches, and the system
    /// calls of `events` when given.
    package static func temporaryForTesting(
        lease: OperationHistoryLeaseSwitch = OperationHistoryLeaseSwitch(),
        events: OperationHistoryWriteEvents? = nil,
        simulatingExFAT: Bool = false
    ) -> OperationHistoryStore {
        OperationHistoryStore(
            debounce: 3_600,
            gate: WriteGate { _ in lease.isHeld },
            operations: events?.operations(simulatingExFAT: simulatingExFAT)
        )
    }
}

/// Files of a project for the saved-Operations tests.
public enum OperationHistoryTestFiles {
    /// `<root>/.lungfish/operations/`.
    public static func folder(_ root: URL) -> URL {
        PersistedOperationRecord.folderURL(projectRoot: root)
    }

    /// The names in the project's operations folder, sorted, without the `._` files macOS adds on ExFAT.
    public static func names(_ root: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder(root).path)) ?? [])
            .filter { !$0.hasPrefix("._") }
            .sorted()
    }

    /// Each file and folder under `root` with the SHA-256 of a file's bytes, so a test sees that no byte changed and
    /// no folder appeared.
    public static func digest(_ root: URL) -> [String: String] {
        var result: [String: String] = [:]
        let base = root.resolvingSymlinksInPath().path
        guard let walker = FileManager.default.enumerator(atPath: base) else { return result }
        while let relative = walker.nextObject() as? String {
            let path = base + "/" + relative
            if let data = FileManager.default.contents(atPath: path) {
                result[relative] = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            } else {
                result[relative] = "folder"
            }
        }
        return result
    }

    /// A project folder under `parent`, made with its own parent, as a test's stand-in for a project root.
    public static func makeProject(_ name: String, in parent: URL) throws -> URL {
        let root = parent.resolvingSymlinksInPath().appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
}
