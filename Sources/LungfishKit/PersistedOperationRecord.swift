// PersistedOperationRecord.swift - One saved Operations row of a project, the record file in .lungfish/operations/
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore

/// One row of a project's saved Operations list, the `<recordID>.json` file in `<root>/.lungfish/operations/`
/// (docs/formats/operations-history.md). Its log lines and report content sit beside it in
/// ``PersistedOperationLog``.
///
/// It is app state, not a provenance record. No provenance reader reads it or takes a path from it, its CLI
/// command is cleaned display text and never an argv, and no path in it ever becomes a delete target. Its paths
/// pass through ``PortablePath`` with the context of the project, and every text field passes through the
/// sanitizer the caller gives, so a copy of the project carries no home path and no account name. It is not the
/// CLI's `.lungfish-operation-history` record (`ProjectOperationHistoryWriter`).
public struct PersistedOperationRecord: Sendable, Codable, Equatable {
    /// The one version this build writes and reads. A file of any other version reads as nothing.
    public static let currentFormatVersion = 1
    /// No record file is read above this size, and ``encodedJSON()`` refuses to make a larger one.
    public static let maximumEncodedBytes = 65_536
    /// The folder of a project root that holds the records and their logs.
    public static let folderPathComponents = [".lungfish", "operations"]

    /// The detail of a row that ran when Lungfish quit, or that a quit cancelled.
    public static let stoppedByQuitWords = "Stopped when Lungfish quit"
    /// The detail of a row still saved as running with no stop mark, which a crash leaves.
    public static let stoppedByCrashWords = "Stopped when Lungfish quit unexpectedly"
    /// The detail of a row that ran when its project closed.
    public static let stoppedByProjectCloseWords = "Stopped when the project closed"

    /// The caps, in encoded JSON bytes, of the fields that can grow. A cut text ends with the cut mark.
    enum FieldCap {
        static let title = 1_024
        static let lastDetail = 2_048
        static let errorMessage = 4_096
        static let errorDetail = 8_192
        static let cliCommand = 16_384
        /// All paths together. A path is never cut. One that does not fit is left out.
        static let paths = 24_576
    }

    /// The state of the row when the record was written, spelled as ``OperationCenter/Item/State`` spells it.
    public enum State: String, Sendable, Codable {
        case running
        case cancelling
        case completed
        case cancelled
        case failed
        case interrupted
        case waiting

        public init(_ state: OperationCenter.Item.State) {
            self = State(rawValue: state.rawValue) ?? .interrupted
        }
    }

    /// Why a row that was still running stopped, stamped by the quit or close flush, or by a quit's cancel.
    public enum StopMark: String, Sendable, Codable {
        case quit
        case projectClose
    }

    public var formatVersion: Int
    /// The row's id on disk and its file name. A restored row gets a fresh live id, and the recorder maps the two.
    public var recordID: UUID
    public var title: String
    /// The raw value of ``OperationType``. An unknown value loads as ``OperationType/workflow``.
    public var operationType: String
    public var state: State
    public var startedAt: Date
    public var finishedAt: Date?
    public var wallTimeSeconds: Double?
    public var peakMemoryBytes: UInt64?
    public var warningCount: Int
    /// The row's last detail line, its subtitle.
    public var lastDetail: String
    public var errorMessage: String?
    public var errorDetail: String?
    /// Cleaned display text. Run Again reads the run's `.lungfishrun`, never this.
    public var cliCommand: String?
    /// Output paths as `@/<path>` or `<external>/<name>`.
    public var outputs: [String]
    /// Bundle paths as `@/<path>` or `<external>/<name>`.
    public var bundles: [String]
    /// The bundle the row locked, as `@/<path>` or `<external>/<name>`.
    public var targetBundle: String?
    /// The failure report's file name in Lungfish's Logs folder, never its path.
    public var failureReportFileName: String?
    /// True once the log file was written. The record is written after the log, so this is the commit point.
    public var hasSavedLog: Bool
    /// The analysis folder the row's run wrote, as `@/<path>`, used only to match a run found on disk.
    public var trackedAnalysisFolder: String?
    public var stopMark: StopMark?

    public init(
        formatVersion: Int = PersistedOperationRecord.currentFormatVersion,
        recordID: UUID,
        title: String,
        operationType: String,
        state: State,
        startedAt: Date,
        finishedAt: Date? = nil,
        wallTimeSeconds: Double? = nil,
        peakMemoryBytes: UInt64? = nil,
        warningCount: Int = 0,
        lastDetail: String,
        errorMessage: String? = nil,
        errorDetail: String? = nil,
        cliCommand: String? = nil,
        outputs: [String] = [],
        bundles: [String] = [],
        targetBundle: String? = nil,
        failureReportFileName: String? = nil,
        hasSavedLog: Bool = false,
        trackedAnalysisFolder: String? = nil,
        stopMark: StopMark? = nil
    ) {
        self.formatVersion = formatVersion
        self.recordID = recordID
        self.title = title
        self.operationType = operationType
        self.state = state
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.wallTimeSeconds = wallTimeSeconds
        self.peakMemoryBytes = peakMemoryBytes
        self.warningCount = warningCount
        self.lastDetail = lastDetail
        self.errorMessage = errorMessage
        self.errorDetail = errorDetail
        self.cliCommand = cliCommand
        self.outputs = outputs
        self.bundles = bundles
        self.targetBundle = targetBundle
        self.failureReportFileName = failureReportFileName
        self.hasSavedLog = hasSavedLog
        self.trackedAnalysisFolder = trackedAnalysisFolder
        self.stopMark = stopMark
    }

    /// `<root>/.lungfish/operations/`.
    public static func folderURL(projectRoot: URL) -> URL {
        folderPathComponents.reduce(projectRoot) { $0.appendingPathComponent($1, isDirectory: true) }
    }

    /// `<recordID>.json`, from the UUID's own spelling and never from text in a file.
    public static func fileName(for recordID: UUID) -> String { "\(recordID.uuidString).json" }

    /// `<recordID>.log.json`, the row's ``PersistedOperationLog``.
    public static func logFileName(for recordID: UUID) -> String { "\(recordID.uuidString).log.json" }
}

// MARK: - Fields

extension PersistedOperationRecord {
    /// A `Sendable` copy of one ``OperationCenter/Item``'s fields, taken on the main actor, so a store builds the
    /// record and its log on its own queue. It holds no route context, workflow run id, cancel callback or progress.
    public struct Fields: Sendable {
        public var recordID: UUID
        public var title: String
        public var operationType: OperationType
        public var state: OperationCenter.Item.State
        public var startedAt: Date
        public var finishedAt: Date?
        public var wallTimeSeconds: TimeInterval?
        public var peakMemoryBytes: UInt64?
        public var warningCount: Int
        public var detail: String
        public var errorMessage: String?
        public var errorDetail: String?
        public var cliCommand: String?
        public var outputURLs: [URL]
        public var bundleURLs: [URL]
        public var targetBundleURL: URL?
        public var failureReportURL: URL?
        /// The analysis folder the row's run writes. Only its `@/` form is kept.
        public var trackedAnalysisDirectory: URL?
        public var hasSavedLog: Bool
        public var stopMark: StopMark?
        public var logEntries: [OperationLogEntry]
        public var logEntryCount: Int

        /// Copies `item`. A row that a quit cancelled (``OperationCenter/wasCancelledByAQuit(id:)``) takes the
        /// quit mark, so it loads as Interrupted and never as Cancelled by user.
        public init(
            item: OperationCenter.Item,
            recordID: UUID,
            trackedAnalysisDirectory: URL? = nil,
            hasSavedLog: Bool = false
        ) {
            self.recordID = recordID
            title = item.title
            operationType = item.operationType
            state = item.state
            startedAt = item.startedAt
            finishedAt = item.finishedAt
            wallTimeSeconds = item.wallTimeSeconds
            peakMemoryBytes = item.peakMemoryBytes
            warningCount = item.warningCount
            detail = item.detail
            errorMessage = item.errorMessage
            errorDetail = item.errorDetail
            cliCommand = item.cliCommand
            outputURLs = item.outputURLs
            bundleURLs = item.bundleURLs
            targetBundleURL = item.targetBundleURL
            failureReportURL = item.failureReportURL
            self.trackedAnalysisDirectory = trackedAnalysisDirectory
            self.hasSavedLog = hasSavedLog
            let quitCancelled = (item.state == .cancelled || item.state.isActive)
                && OperationCenter.wasCancelledByAQuit(id: item.id)
            stopMark = quitCancelled ? .quit : nil
            logEntries = item.logEntries
            logEntryCount = item.logEntryCount
        }

        /// The quit or close flush's stamp on a row still running or cancelling: the mark, and the flush time as
        /// the finish time. A row that has ended keeps its own end.
        public mutating func stampStop(_ mark: StopMark, at date: Date) {
            guard state.isActive else { return }
            stopMark = mark
            finishedAt = date
            wallTimeSeconds = max(0, date.timeIntervalSince(startedAt))
        }
    }

    /// Builds the record of `fields`. Each path passes through ``PortablePath/sanitize(path:context:)`` with
    /// `context`, which the caller builds with `PortablePath.Context(projectURL:)` for the project's root. Each text
    /// field passes through `sanitize`, then is cut to its cap. A report name that `sanitize` would change, or that
    /// holds `/` or `..`, is not kept.
    public init(fields: Fields, context: PortablePath.Context, sanitize: (String) -> String) {
        var pathBudget = FieldCap.paths
        func portable(_ url: URL?) -> String? {
            guard let url else { return nil }
            let path = PortablePath.sanitize(path: url.standardizedFileURL.path, context: context)
            let cost = PersistedOperationJSON.encodedByteCount(path) + 3
            guard cost <= pathBudget else { return nil }
            pathBudget -= cost
            return path
        }
        func text(_ value: String, cap: Int) -> String {
            PersistedOperationJSON.cut(sanitize(value), toEncodedBytes: cap)
        }
        let folder = portable(fields.trackedAnalysisDirectory)
        let target = portable(fields.targetBundleURL)
        let outputs = fields.outputURLs.compactMap { portable($0) }
        let bundles = fields.bundleURLs.compactMap { portable($0) }
        let reportName = fields.failureReportURL?.lastPathComponent
        self.init(
            recordID: fields.recordID,
            title: text(fields.title, cap: FieldCap.title),
            operationType: fields.operationType.rawValue,
            state: State(fields.state),
            startedAt: PersistedOperationJSON.normalized(fields.startedAt),
            finishedAt: fields.finishedAt.map(PersistedOperationJSON.normalized),
            wallTimeSeconds: fields.wallTimeSeconds,
            peakMemoryBytes: fields.peakMemoryBytes,
            warningCount: max(0, fields.warningCount),
            lastDetail: text(fields.detail, cap: FieldCap.lastDetail),
            errorMessage: fields.errorMessage.map { text($0, cap: FieldCap.errorMessage) },
            errorDetail: fields.errorDetail.map { text($0, cap: FieldCap.errorDetail) },
            cliCommand: fields.cliCommand.map { text($0, cap: FieldCap.cliCommand) },
            outputs: outputs,
            bundles: bundles,
            targetBundle: target,
            failureReportFileName: reportName.flatMap { name in
                Self.isSafeReportFileName(name) && sanitize(name) == name ? name : nil
            },
            hasSavedLog: fields.hasSavedLog,
            trackedAnalysisFolder: folder.flatMap { $0.hasPrefix(PortablePath.projectPrefix) ? $0 : nil },
            stopMark: fields.stopMark
        )
    }

    static func isSafeReportFileName(_ name: String) -> Bool {
        !name.isEmpty && !name.contains("/") && !name.contains("..")
    }
}

// MARK: - Loading

extension PersistedOperationRecord {
    /// The state and detail the row loads with. No process can still run a restored row, so a row saved as running,
    /// cancelling or waiting, or cancelled by a quit, loads as Interrupted with words that say what stopped it.
    public var restoredStateAndDetail: (state: OperationCenter.Item.State, detail: String) {
        let quit: (OperationCenter.Item.State, String) = (.interrupted, Self.stoppedByQuitWords)
        let closed: (OperationCenter.Item.State, String) = (.interrupted, Self.stoppedByProjectCloseWords)
        switch state {
        case .running:
            switch stopMark {
            case .quit: return quit
            case .projectClose: return closed
            case nil: return (.interrupted, Self.stoppedByCrashWords)
            }
        case .cancelling, .waiting:
            return stopMark == .projectClose ? closed : quit
        case .cancelled:
            switch stopMark {
            case .quit: return quit
            case .projectClose: return closed
            case nil: return (.cancelled, lastDetail)
            }
        case .completed:
            return (.completed, lastDetail)
        case .failed:
            return (.failed, lastDetail)
        case .interrupted:
            return (.interrupted, lastDetail)
        }
    }

    /// The row this record loads as, with a fresh live id. Changes no file.
    ///
    /// - Only `@/` paths that stay under the root of `projectContext` after standardizing come back. An
    ///   `<external>` path or one that leaves the root is left out.
    /// - No path becomes ``OperationCenter/Item/interruptedRunDirectory`` or a scratch folder. The adopt call sets
    ///   those from a run found on disk.
    /// - The report resolves by its file name in `reportsDirectory`, and a name holding `/` or `..` is refused.
    /// - The route context is left for the opening session to set, and the log for ``PersistedOperationLog``.
    public func makeItem(projectContext: PortablePath.Context, reportsDirectory: URL) -> OperationCenter.Item {
        let root = projectContext.projectURL.map { url -> String in
            let path = url.standardizedFileURL.path
            return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        }
        func insideProject(_ text: String?) -> URL? {
            guard let text, let root, root != "/", text.hasPrefix(PortablePath.projectPrefix) else { return nil }
            let resolved = PortablePath.resolve(path: text, context: projectContext)
            guard resolved.hasPrefix("/") else { return nil }
            let url = URL(fileURLWithPath: resolved).standardizedFileURL
            return url.path.hasPrefix(root + "/") ? url : nil
        }
        let restored = restoredStateAndDetail
        var item = OperationCenter.Item(
            title: title,
            detail: restored.detail,
            progress: 0,
            state: restored.state,
            operationType: OperationType(rawValue: operationType) ?? .workflow,
            startedAt: startedAt,
            finishedAt: finishedAt,
            wallTimeSeconds: wallTimeSeconds,
            peakMemoryBytes: peakMemoryBytes,
            bundleURLs: bundles.compactMap { insideProject($0) },
            outputURLs: outputs.compactMap { insideProject($0) },
            targetBundleURL: insideProject(targetBundle),
            cliCommand: cliCommand,
            errorMessage: errorMessage,
            errorDetail: errorDetail
        )
        item.warningCount = max(0, warningCount)
        if let name = failureReportFileName, Self.isSafeReportFileName(name) {
            item.failureReportURL = reportsDirectory.appendingPathComponent(name, isDirectory: false)
        }
        return item
    }
}

// MARK: - Encoding

/// Why a file of `.lungfish/operations/` was not read or not made.
public enum PersistedOperationRecordError: Error, Equatable, Sendable {
    /// The file holds no whole-number `formatVersion`.
    case missingFormatVersion
    /// The file is of a version this build does not read. It is never overwritten.
    case unsupportedFormatVersion(Int)
    /// The file is over its cap.
    case tooLarge(bytes: Int, limit: Int)
}

extension PersistedOperationRecord {
    /// The record as the file holds it: sorted keys, unescaped slashes, times in UTC with milliseconds.
    /// - Throws: ``PersistedOperationRecordError/tooLarge(bytes:limit:)`` above ``maximumEncodedBytes``.
    public func encodedJSON() throws -> Data {
        try PersistedOperationJSON.encode(self, limit: Self.maximumEncodedBytes)
    }

    /// Reads a record file. Unknown keys are ignored.
    /// - Throws: ``PersistedOperationRecordError`` for a file over the cap or of another version, and a
    ///   `DecodingError` for a version 1 file that does not decode.
    public static func decode(_ data: Data) throws -> PersistedOperationRecord {
        try PersistedOperationJSON.decode(
            PersistedOperationRecord.self,
            from: data,
            limit: maximumEncodedBytes,
            formatVersion: currentFormatVersion
        )
    }

    /// The `formatVersion` a file holds, read without decoding the rest, so a writer never replaces a newer file.
    public static func formatVersion(in data: Data) -> Int? {
        PersistedOperationJSON.formatVersion(in: data)
    }
}

/// The one JSON form of the files in `.lungfish/operations/`, and the cut both files use.
enum PersistedOperationJSON {
    /// Ends a text cut to its cap.
    static let cutMark = "… (cut)"

    private struct VersionHeader: Decodable {
        let formatVersion: Int
    }

    static func encode<T: Encodable>(_ value: T, limit: Int) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(PersistedOperationJSON.timestamp(date))
        }
        let data = try encoder.encode(value)
        guard data.count <= limit else {
            throw PersistedOperationRecordError.tooLarge(bytes: data.count, limit: limit)
        }
        return data
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data, limit: Int, formatVersion: Int) throws -> T {
        guard data.count <= limit else {
            throw PersistedOperationRecordError.tooLarge(bytes: data.count, limit: limit)
        }
        guard let found = Self.formatVersion(in: data) else {
            throw PersistedOperationRecordError.missingFormatVersion
        }
        guard found == formatVersion else {
            throw PersistedOperationRecordError.unsupportedFormatVersion(found)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = PersistedOperationJSON.date(fromTimestamp: text) else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Not a UTC ISO 8601 time: \(text)"
                )
            }
            return date
        }
        return try decoder.decode(type, from: data)
    }

    static func formatVersion(in data: Data) -> Int? {
        (try? JSONDecoder().decode(VersionHeader.self, from: data))?.formatVersion
    }

    /// `2026-12-06T14:03:07.123Z`.
    static func timestamp(_ date: Date) -> String {
        let milliseconds = Int64((date.timeIntervalSince1970 * 1_000).rounded())
        var (seconds, remainder) = milliseconds.quotientAndRemainder(dividingBy: 1_000)
        if remainder < 0 {
            seconds -= 1
            remainder += 1_000
        }
        var text = Date(timeIntervalSince1970: TimeInterval(seconds)).formatted(.iso8601)
        if text.hasSuffix("Z") { text.removeLast() }
        let digits = String(remainder)
        return text + "." + String(repeating: "0", count: 3 - digits.count) + digits + "Z"
    }

    /// Reads ``timestamp(_:)``'s form, with any number of fraction digits or none.
    static func date(fromTimestamp text: String) -> Date? {
        guard text.hasSuffix("Z") else { return nil }
        var body = Substring(text.dropLast())
        var milliseconds: Int64 = 0
        if let dot = body.lastIndex(of: ".") {
            let fraction = body[body.index(after: dot)...]
            guard !fraction.isEmpty, fraction.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            milliseconds = Int64(String((fraction + "00").prefix(3))) ?? 0
            body = body[..<dot]
        }
        guard let whole = try? Date(String(body) + "Z", strategy: .iso8601) else { return nil }
        let seconds = Int64(whole.timeIntervalSince1970.rounded())
        return Date(timeIntervalSince1970: Double(seconds * 1_000 + milliseconds) / 1_000)
    }

    /// `date` at the milliseconds the file keeps, so a record equals itself after a write and a read.
    static func normalized(_ date: Date) -> Date {
        let milliseconds = Int64((date.timeIntervalSince1970 * 1_000).rounded())
        return Date(timeIntervalSince1970: Double(milliseconds) / 1_000)
    }

    /// The bytes `text` takes inside a JSON string with unescaped slashes.
    static func encodedByteCount(_ text: String) -> Int {
        text.utf8.reduce(0) { $0 + byteCost($1) }
    }

    private static func byteCost(_ byte: UInt8) -> Int {
        switch byte {
        case 0x22, 0x5C, 0x08, 0x09, 0x0A, 0x0C, 0x0D: return 2
        case 0x00 ..< 0x20: return 6
        default: return 1
        }
    }

    /// `text` itself when it fits in `limit` encoded bytes, or its longest leading run of whole characters that fits
    /// with ``cutMark`` after it.
    static func cut(_ text: String, toEncodedBytes limit: Int) -> String {
        guard encodedByteCount(text) > limit else { return text }
        let budget = max(0, limit - encodedByteCount(cutMark))
        var used = 0
        var kept = ""
        for character in text {
            let cost = character.utf8.reduce(0) { $0 + byteCost($1) }
            guard used + cost <= budget else { break }
            used += cost
            kept.append(character)
        }
        return kept + cutMark
    }
}
