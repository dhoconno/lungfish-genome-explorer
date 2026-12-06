// OperationHistoryStore+Files.swift - The store's queue work: the write gate, the folder checks, reads and writes
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Darwin
import Foundation
import LungfishCore
import os

private let historyLogger = Logger(subsystem: LogSubsystem.app, category: "OperationHistory")

extension OperationHistoryStore {
    /// What an entry of the folder path is, read with `lstat`, so a link is never taken for a folder.
    enum EntryKind: Equatable {
        case missing
        case directory
        case regularFile(size: Int)
        case other
    }

    static func entryKind(_ url: URL) -> EntryKind {
        var information = stat()
        guard lstat(url.path, &information) == 0 else { return errno == ENOENT ? .missing : .other }
        switch information.st_mode & S_IFMT {
        case S_IFDIR: return .directory
        case S_IFREG: return .regularFile(size: Int(information.st_size))
        default: return .other
        }
    }

    // MARK: - The write gate (H9)

    /// Why the gate refused, or nil when this process may write into the project.
    func refusal(projectRoot root: URL) -> (state: OperationHistorySaveState, reason: String)? {
        var information = stat()
        guard stat(root.path, &information) == 0, information.st_mode & S_IFMT == S_IFDIR else {
            return (.failed, "the project folder is gone or moved")
        }
        guard access(root.path, W_OK) == 0 else { return (.readOnly, "the project is not writable") }
        guard gate.holdsWriterLease(root) else { return (.readOnly, "this process does not hold the writer lease") }
        return nil
    }

    /// `<root>/.lungfish/operations/` when both are real folders. Nil when either is missing. A link or a file in
    /// their place refuses the read or write, sets the failed state and logs one line.
    func existingFolder(projectRoot root: URL) -> URL? {
        var folder = root
        for component in PersistedOperationRecord.folderPathComponents {
            folder.appendPathComponent(component, isDirectory: true)
            switch Self.entryKind(folder) {
            case .directory: continue
            case .missing: return nil
            case .regularFile, .other:
                refuse(.failed, reason: "\(component) is not a real folder", projectRoot: root)
                return nil
            }
        }
        return folder
    }

    /// The folder a write goes into, made one level at a time below an existing root whose lease this process holds,
    /// never with `createDirectory`. Nil, with the save state set and one line logged, when the gate refuses.
    func writableFolder(projectRoot root: URL) -> URL? {
        if let refused = refusal(projectRoot: root) {
            refuse(refused.state, reason: refused.reason, projectRoot: root)
            return nil
        }
        var folder = root
        for component in PersistedOperationRecord.folderPathComponents {
            folder.appendPathComponent(component, isDirectory: true)
            if Self.entryKind(folder) == .missing, mkdir(folder.path, 0o755) != 0, errno != EEXIST {
                refuse(.failed, reason: "\(component) could not be made (errno \(errno))", projectRoot: root)
                return nil
            }
            guard Self.entryKind(folder) == .directory else {
                refuse(.failed, reason: "\(component) is not a real folder", projectRoot: root)
                return nil
            }
        }
        return folder
    }

    func refuse(_ state: OperationHistorySaveState, reason: String, projectRoot: URL) {
        historyLogger.error(
            "Operations list not saved: \(reason, privacy: .public) (\(projectRoot.lastPathComponent, privacy: .private))")
        setSaveState(state, projectRoot: projectRoot)
    }

    /// Runs `body` with the injected system calls, so a test's simulation or fault reaches this queue.
    func withOperations<Result>(_ body: () throws -> Result) rethrows -> Result {
        guard let operations else { return try body() }
        return try DurableReplace.$overrideOperations.withValue(operations, operation: body)
    }

    // MARK: - File names

    /// The record id a file name spells, only when the UUID's own spelling gives the name back.
    static func recordID(fileName name: String, suffix: String) -> UUID? {
        guard name.hasSuffix(suffix) else { return nil }
        let stem = String(name.dropLast(suffix.count))
        guard let id = UUID(uuidString: stem), id.uuidString == stem else { return nil }
        return id
    }

    /// The record or log name a stage or tombstone stands for, `.<name><infix><UUID>`, when it is one of ours.
    static func leftoverTarget(_ name: String, infix: String) -> String? {
        guard name.hasPrefix(".") else { return nil }
        // The search starts after the leading dot, so a name that begins with the infix itself finds no match and no
        // range can start before the target does.
        let rest = name.dropFirst()
        guard let range = rest.range(of: infix) else { return nil }
        let target = String(rest[rest.startIndex..<range.lowerBound])
        let valid = recordID(fileName: target, suffix: ".log.json") != nil
            || recordID(fileName: target, suffix: ".json") != nil
        return valid ? target : nil
    }

    /// The bytes of a regular file up to `limit`, or nil for a link, a folder, a missing file or a larger file.
    static func cappedContents(of url: URL, limit: Int) -> Data? {
        guard case .regularFile(let size) = entryKind(url), size <= limit,
              let data = try? Data(contentsOf: url), data.count <= limit else { return nil }
        return data
    }

    /// Whether a writer may replace or delete the file: it is missing, or it is a regular file of the version this
    /// build writes. A file of another version, a larger file or a link stays.
    static func mayReplace(_ url: URL, limit: Int) -> Bool {
        switch entryKind(url) {
        case .missing: return true
        case .directory, .other: return false
        case .regularFile:
            guard let data = cappedContents(of: url, limit: limit) else { return false }
            return PersistedOperationRecord.formatVersion(in: data) == PersistedOperationRecord.currentFormatVersion
        }
    }

    // MARK: - Reads

    func readRecords(projectRoot: URL) -> [PersistedOperationRecord] {
        let root = projectRoot.standardizedFileURL
        let refused = refusal(projectRoot: root)
        setSaveState(refused?.state ?? .saving, projectRoot: root)
        guard let folder = existingFolder(projectRoot: root) else { return [] }
        if refused == nil { removeLeftovers(in: folder) }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        var records: [PersistedOperationRecord] = []
        for name in names.sorted() where !name.hasPrefix(".") && !name.hasSuffix(".log.json") && name.hasSuffix(".json") {
            guard let id = Self.recordID(fileName: name, suffix: ".json") else {
                historyLogger.info("Skipped \(name, privacy: .private) in the Operations list: not a record name")
                continue
            }
            let url = folder.appendingPathComponent(PersistedOperationRecord.fileName(for: id), isDirectory: false)
            guard let data = Self.cappedContents(of: url, limit: PersistedOperationRecord.maximumEncodedBytes) else {
                historyLogger.error("Skipped a saved Operations row over its 64 KB cap or not a regular file")
                continue
            }
            guard let record = try? PersistedOperationRecord.decode(data), record.recordID == id else { continue }
            records.append(record)
        }
        return records.sorted { $0.startedAt > $1.startedAt }
    }

    func readLog(recordID: UUID, projectRoot: URL) -> PersistedOperationLog? {
        guard let folder = existingFolder(projectRoot: projectRoot.standardizedFileURL) else { return nil }
        let url = folder.appendingPathComponent(PersistedOperationRecord.logFileName(for: recordID), isDirectory: false)
        guard let data = Self.cappedContents(of: url, limit: PersistedOperationLog.maximumEncodedBytes),
              let log = try? PersistedOperationLog.decode(data), log.recordID == recordID else { return nil }
        return log
    }

    /// At an open that may write: restores a name an interrupted ExFAT swap emptied, removes the stages a stopped
    /// write left and removes each log of the version this build writes that has no `<recordID>.json` beside it,
    /// whatever that file's version.
    func removeLeftovers(in folder: URL) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        withOperations {
            for name in names {
                if let target = Self.leftoverTarget(name, infix: PortableRename.swapTombstoneInfix) {
                    _ = try? DurableReplace.recover(named: target, in: folder)
                }
            }
        }
        for name in names where Self.leftoverTarget(name, infix: DurableReplace.stageInfix) != nil {
            unlink(folder.appendingPathComponent(name, isDirectory: false).path)
        }
        for name in names {
            guard let id = Self.recordID(fileName: name, suffix: ".log.json") else { continue }
            let record = folder.appendingPathComponent(PersistedOperationRecord.fileName(for: id), isDirectory: false)
            let log = folder.appendingPathComponent(name, isDirectory: false)
            guard Self.entryKind(record) == .missing,
                  Self.mayReplace(log, limit: PersistedOperationLog.maximumEncodedBytes) else { continue }
            unlink(log.path)
        }
    }

    // MARK: - Writes

    /// Writes one row: its log first when it ended, then its record with `hasSavedLog` set, through
    /// ``DurableReplace``. Each text is cut to its cap before the sanitizer runs, so one long line costs the
    /// sanitizer no more than its cap, and is cut again after.
    func write(_ pending: Pending) {
        let root = pending.projectRoot.standardizedFileURL
        guard let folder = writableFolder(projectRoot: root) else { return }
        let context = Self.context(projectRoot: root)
        let sanitize = self.sanitize
        let clean: (String) -> String = { sanitize($0, context) }
        var fields = Self.cappedBeforeSanitizing(pending.fields)
        let recordID = fields.recordID
        let recordURL = folder.appendingPathComponent(PersistedOperationRecord.fileName(for: recordID))
        let logURL = folder.appendingPathComponent(PersistedOperationRecord.logFileName(for: recordID))
        guard Self.mayReplace(recordURL, limit: PersistedOperationRecord.maximumEncodedBytes) else {
            return refuse(.failed, reason: "a saved row of another version is in the way", projectRoot: root)
        }
        do {
            try withOperations {
                if pending.withLog, Self.mayReplace(logURL, limit: PersistedOperationLog.maximumEncodedBytes) {
                    let log = PersistedOperationLog(fields: fields, sanitize: clean)
                    if let data = try? log.encodedJSON() {
                        try DurableReplace.replace(data, named: logURL.lastPathComponent, in: folder)
                        fields.hasSavedLog = true
                    } else {
                        historyLogger.error("A saved Operations log passed its cap and was not written")
                    }
                }
                fields.errorDetail = fields.errorDetail.map {
                    PersistedOperationJSON.cut($0, toEncodedBytes: PersistedOperationRecord.FieldCap.errorDetail)
                }
                let record = PersistedOperationRecord(fields: fields, context: context, sanitize: clean)
                try DurableReplace.replace(record.encodedJSON(), named: recordURL.lastPathComponent, in: folder)
            }
            setSaveState(.saving, projectRoot: root)
        } catch {
            refuse(.failed, reason: "a write failed: \(error.localizedDescription)", projectRoot: root)
        }
    }

    /// Clear: each record first, then its log, and never a file of another version.
    func removeFiles(of recordIDs: [UUID], projectRoot: URL) {
        let root = projectRoot.standardizedFileURL
        if let refused = refusal(projectRoot: root) {
            return refuse(refused.state, reason: refused.reason, projectRoot: root)
        }
        guard let folder = existingFolder(projectRoot: root) else { return }
        for id in recordIDs {
            let record = folder.appendingPathComponent(PersistedOperationRecord.fileName(for: id))
            let log = folder.appendingPathComponent(PersistedOperationRecord.logFileName(for: id))
            guard Self.entryKind(record) != .missing || Self.entryKind(log) != .missing else { continue }
            guard Self.mayReplace(record, limit: PersistedOperationRecord.maximumEncodedBytes) else {
                refuse(.failed, reason: "a saved row of another version was not cleared", projectRoot: root)
                continue
            }
            unlink(record.path)
            if Self.mayReplace(log, limit: PersistedOperationLog.maximumEncodedBytes) { unlink(log.path) }
        }
    }

    /// `fields` with every text cut to the largest cap its files keep, before the sanitizer sees it.
    static func cappedBeforeSanitizing(_ fields: PersistedOperationRecord.Fields) -> PersistedOperationRecord.Fields {
        typealias Cap = PersistedOperationRecord.FieldCap
        func cut(_ text: String, _ limit: Int) -> String { PersistedOperationJSON.cut(text, toEncodedBytes: limit) }
        var fields = fields
        fields.title = cut(fields.title, Cap.title)
        fields.detail = cut(fields.detail, Cap.lastDetail)
        fields.errorMessage = fields.errorMessage.map { cut($0, PersistedOperationLog.maximumErrorMessageBytes) }
        let limit = PersistedOperationLog.maximumMessageBytes
        // The sanitizer's cost grows with the square of one unbroken run, so each line of the detail is cut as a log
        // line is, and the detail as a whole to its cap.
        fields.errorDetail = fields.errorDetail.map { detail in
            let lines = detail.split(separator: "\n", omittingEmptySubsequences: false)
            let bounded = lines.contains { $0.utf8.count > limit / 6 }
                ? lines.map { cut(String($0), limit) }.joined(separator: "\n") : detail
            return cut(bounded, PersistedOperationLog.maximumErrorDetailBytes)
        }
        fields.cliCommand = fields.cliCommand.map { cut($0, Cap.cliCommand) }
        if fields.logEntries.contains(where: { $0.message.utf8.count > limit / 6 }) {
            fields.logEntries = fields.logEntries.map { entry in
                guard !entry.isElisionMarker, PersistedOperationJSON.encodedByteCount(entry.message) > limit else {
                    return entry
                }
                return OperationLogEntry(timestamp: entry.timestamp, level: entry.level, message: cut(entry.message, limit))
            }
        }
        return fields
    }
}
