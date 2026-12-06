// PersistedOperationLog.swift - The saved log lines and report content of one Operations row, its second file
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore

/// The `<recordID>.log.json` file beside a ``PersistedOperationRecord`` (docs/formats/operations-history.md): the
/// row's log lines up to the cap of ``OperationCenter/Item/maxRetainedLogEntries`` with its omitted-entries marker,
/// and the content of its failure report, the error message and detail. Every text passed the sanitizer before it
/// was written. A store reads it only when a person asks for the log, under its own cap.
public struct PersistedOperationLog: Sendable, Codable, Equatable {
    /// The one version this build writes and reads. A file of any other version reads as nothing.
    public static let currentFormatVersion = 1
    /// The entry cap, the same as a live row's.
    public static let maximumEntryCount = OperationCenter.Item.maxRetainedLogEntries
    /// One message's cap in encoded JSON bytes. A longer message is cut and ends with the cut mark.
    public static let maximumMessageBytes = 4_096
    /// The error message's cap in encoded JSON bytes.
    public static let maximumErrorMessageBytes = 4_096
    /// The error detail's cap in encoded JSON bytes.
    public static let maximumErrorDetailBytes = 65_536
    /// No log file is read above this size, and ``encodedJSON()`` refuses to make a larger one.
    public static let maximumEncodedBytes = 2_097_152

    /// Entries kept from the start when entries are dropped, as a live row keeps them.
    static let keepFirstEntries = 100
    /// The encoded bytes one entry takes beyond its message, with room to spare.
    static let entryOverheadBytes = 128
    /// The encoded bytes all entries may take, with room left for the error texts and the keys.
    static var entryBudgetBytes: Int {
        maximumEncodedBytes - maximumErrorMessageBytes - maximumErrorDetailBytes - 4_096
    }

    /// One log line.
    public struct Entry: Sendable, Codable, Equatable {
        public var timestamp: Date
        public var level: OperationLogLevel
        public var message: String
        /// True for the one line that stands for the omitted entries. The key is written only when true.
        public var isElisionMarker: Bool

        public init(timestamp: Date, level: OperationLogLevel, message: String, isElisionMarker: Bool = false) {
            self.timestamp = timestamp
            self.level = level
            self.message = message
            self.isElisionMarker = isElisionMarker
        }

        private enum CodingKeys: String, CodingKey {
            case timestamp, level, message, isElisionMarker
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            timestamp = try container.decode(Date.self, forKey: .timestamp)
            level = try container.decode(OperationLogLevel.self, forKey: .level)
            message = try container.decode(String.self, forKey: .message)
            isElisionMarker = try container.decodeIfPresent(Bool.self, forKey: .isElisionMarker) ?? false
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(timestamp, forKey: .timestamp)
            try container.encode(level, forKey: .level)
            try container.encode(message, forKey: .message)
            if isElisionMarker { try container.encode(true, forKey: .isElisionMarker) }
        }
    }

    public var formatVersion: Int
    /// The ``PersistedOperationRecord/recordID`` of the row.
    public var recordID: UUID
    public var entries: [Entry]
    /// Every entry the row ever logged, with those the marker stands for.
    public var totalEntryCount: Int
    public var errorMessage: String?
    public var errorDetail: String?

    public init(
        formatVersion: Int = PersistedOperationLog.currentFormatVersion,
        recordID: UUID,
        entries: [Entry],
        totalEntryCount: Int,
        errorMessage: String? = nil,
        errorDetail: String? = nil
    ) {
        self.formatVersion = formatVersion
        self.recordID = recordID
        self.entries = entries
        self.totalEntryCount = totalEntryCount
        self.errorMessage = errorMessage
        self.errorDetail = errorDetail
    }

    /// Builds the log of `fields`. Each message and error text passes through `sanitize`, then is cut to its cap
    /// with the cut mark. When the entries pass the entry cap or the byte cap, the middle is dropped and one marker
    /// line counts what is gone, as a live row's cap does.
    public init(fields: PersistedOperationRecord.Fields, sanitize: (String) -> String) {
        let total = max(fields.logEntryCount, fields.logEntries.count)
        let entries = fields.logEntries.map { entry in
            Entry(
                timestamp: PersistedOperationJSON.normalized(entry.timestamp),
                level: entry.level,
                message: PersistedOperationJSON.cut(sanitize(entry.message), toEncodedBytes: Self.maximumMessageBytes),
                isElisionMarker: entry.isElisionMarker
            )
        }
        self.init(
            recordID: fields.recordID,
            entries: Self.bounded(entries, totalEntryCount: total),
            totalEntryCount: total,
            errorMessage: fields.errorMessage.map {
                PersistedOperationJSON.cut(sanitize($0), toEncodedBytes: Self.maximumErrorMessageBytes)
            },
            errorDetail: fields.errorDetail.map {
                PersistedOperationJSON.cut(sanitize($0), toEncodedBytes: Self.maximumErrorDetailBytes)
            }
        )
    }

    /// `entries` within the entry cap and the byte budget: the first entries, up to a quarter of the budget and
    /// ``keepFirstEntries``, one marker, and as many of the last entries as fit.
    static func bounded(_ entries: [Entry], totalEntryCount: Int) -> [Entry] {
        func cost(_ entry: Entry) -> Int {
            PersistedOperationJSON.encodedByteCount(entry.message) + entryOverheadBytes
        }
        let budget = entryBudgetBytes
        guard let last = entries.last,
              entries.count > maximumEntryCount || entries.reduce(0, { $0 + cost($1) }) > budget
        else { return entries }

        let kept = entries.filter { !$0.isElisionMarker }
        var used = 64 + entryOverheadBytes
        var headCount = 0
        while headCount < min(keepFirstEntries, kept.count), used + cost(kept[headCount]) <= budget / 4 {
            used += cost(kept[headCount])
            headCount += 1
        }
        let tailLimit = maximumEntryCount - headCount - 1
        var tailStart = kept.count
        while tailStart > headCount, kept.count - tailStart < tailLimit, used + cost(kept[tailStart - 1]) <= budget {
            used += cost(kept[tailStart - 1])
            tailStart -= 1
        }
        let omitted = max(0, totalEntryCount - headCount - (kept.count - tailStart))
        let marker = Entry(
            timestamp: tailStart < kept.count ? kept[tailStart].timestamp : last.timestamp,
            level: .info,
            message: "… \(omitted) entr\(omitted == 1 ? "y" : "ies") omitted",
            isElisionMarker: true
        )
        return Array(kept[..<headCount]) + [marker] + Array(kept[tailStart...])
    }

    /// The entries as live log entries. The marker comes back as a plain line with the same words.
    public func restoredEntries() -> [OperationLogEntry] {
        entries.map { OperationLogEntry(timestamp: $0.timestamp, level: $0.level, message: $0.message) }
    }

    /// Gives a restored row its saved log, its lifetime entry count and the report's error texts.
    public func apply(to item: inout OperationCenter.Item) {
        item.logEntries = restoredEntries()
        item.totalLogEntryCount = max(totalEntryCount, entries.count)
        if let errorMessage { item.errorMessage = errorMessage }
        if let errorDetail { item.errorDetail = errorDetail }
    }

    /// The log as the file holds it, in the record's JSON form.
    /// - Throws: ``PersistedOperationRecordError/tooLarge(bytes:limit:)`` above ``maximumEncodedBytes``.
    public func encodedJSON() throws -> Data {
        try PersistedOperationJSON.encode(self, limit: Self.maximumEncodedBytes)
    }

    /// Reads a log file. Unknown keys are ignored.
    /// - Throws: ``PersistedOperationRecordError`` for a file over the cap or of another version, and a
    ///   `DecodingError` for a version 1 file that does not decode.
    public static func decode(_ data: Data) throws -> PersistedOperationLog {
        try PersistedOperationJSON.decode(
            PersistedOperationLog.self,
            from: data,
            limit: maximumEncodedBytes,
            formatVersion: currentFormatVersion
        )
    }
}
