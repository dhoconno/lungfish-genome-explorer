// OperationFailureIssueReporter+Caps.swift - The caps a failure report meets around the sanitizer
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishKit

/// A failed row from this session holds the text a tool printed, whole, and "Report on GitHub" cleans all of it on
/// the main thread. The saved log cuts each line to ``PersistedOperationLog/maximumMessageBytes`` and the error detail
/// to ``PersistedOperationLog/maximumErrorDetailBytes`` before the sanitizer reads it
/// (`OperationHistoryStore.cappedBeforeSanitizing`), and the draft does the same. One long line then costs the
/// sanitizer no more than its cap, and the address that carries the draft to github.com stays small.
///
/// `PersistedOperationJSON.cut` is internal to LungfishKit, so the cut below repeats its rule. A text is measured in
/// the bytes it takes inside a JSON string, and a text over its limit keeps its leading whole characters and ends
/// with ``cutMark``. `OperationFailureIssueReporterTests` pins the two cuts to the same output.
extension OperationFailureIssueReporter {
    /// Ends a text cut to its cap.
    static let cutMark = "… (cut)"

    /// `report` with each line cut to the saved log's line cap and the whole cut to its error detail cap.
    static func cappedBeforeSanitizing(_ report: String) -> String {
        let lineLimit = PersistedOperationLog.maximumMessageBytes
        // A line break is one byte in UTF-8 and never part of a longer character, so the text splits on the bytes.
        let lines = report.utf8.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
            .map { String(Substring($0)) }
        // One byte takes at most six encoded bytes, so a line of lineLimit / 6 bytes or fewer is under the cap.
        let bounded = lines.contains { $0.utf8.count > lineLimit / 6 }
            ? lines.map { cut($0, toEncodedBytes: lineLimit) }.joined(separator: "\n") : report
        return cut(bounded, toEncodedBytes: PersistedOperationLog.maximumErrorDetailBytes)
    }

    /// `sanitized` cut to the error detail's cap again, because a placeholder can be longer than the name it hides.
    static func cappedAfterSanitizing(_ sanitized: String) -> String {
        cut(sanitized, toEncodedBytes: PersistedOperationLog.maximumErrorDetailBytes)
    }

    /// `text` itself when it fits in `limit` encoded bytes, or its longest leading run of whole characters that fits
    /// with ``cutMark`` after it.
    static func cut(_ text: String, toEncodedBytes limit: Int) -> String {
        // A byte takes at least one encoded byte, so a text of more bytes than the limit is over it without a count.
        guard text.utf8.count > limit || encodedByteCount(text) > limit else { return text }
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

    /// The bytes `text` takes inside a JSON string with unescaped slashes.
    private static func encodedByteCount(_ text: String) -> Int {
        text.utf8.reduce(0) { $0 + byteCost($1) }
    }

    private static func byteCost(_ byte: UInt8) -> Int {
        switch byte {
        case 0x22, 0x5C, 0x08, 0x09, 0x0A, 0x0C, 0x0D: return 2
        case 0x00 ..< 0x20: return 6
        default: return 1
        }
    }
}
