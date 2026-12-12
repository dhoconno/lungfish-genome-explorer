// OperationFailureIssueReporter+Address.swift - Keeps the address that opens the issue form short
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import Foundation

/// The text of a draft travels in the address that opens the form on github.com. That site answers an address of
/// about 16,000 bytes or more with an error page (HTTP 414), and a failed row's report can run to 64 KB, so the whole
/// address stays at or under ``maximumAddressBytes``. A draft that would not fit puts its full report on the
/// pasteboard and sends the report's leading lines plus one line that points at the clipboard.
extension OperationFailureIssueReporter {
    /// The most bytes the whole address takes, from the scheme to the last byte of the query once it is
    /// percent-encoded.
    static let maximumAddressBytes = 6_000

    /// The one line a short draft adds, after the report lines it carries.
    static let clipboardNote = "The full report is on your clipboard. Paste it below."

    /// A draft whose long part is a list of lines. A line is never cut, so the address ends between two lines and
    /// no percent escape and no character is cut.
    struct Draft {
        /// The lines that can grow without limit, already cleaned. They are what goes on the pasteboard.
        let lines: [String]
        /// The whole draft text with `carried` as its lines, and `note` after them when it is not nil.
        let text: (_ carried: ArraySlice<String>, _ note: String?) -> String
    }

    /// `text` split at each line feed. The byte `0x0A` is never part of a longer character, so the text splits on its
    /// bytes, and joining the lines with a line feed gives `text` back.
    static func lines(of text: String) -> [String] {
        text.utf8.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
            .map { String(Substring($0)) }
    }

    /// The address that opens the form for `draft`. When the whole draft fits it is the address the draft always had,
    /// and the pasteboard is not touched. Otherwise `pasteboard` takes the draft's lines in full, and the address
    /// carries the most leading lines that fit with ``clipboardNote`` after them. A line longer than the room left
    /// ends the lines the address carries, so the reader never meets a gap.
    static func address(title: String?, draft: Draft, pasteboard: NSPasteboard) -> URL? {
        guard let whole = newIssueURL(title: title, body: draft.text(draft.lines[...], nil)) else { return nil }
        guard whole.absoluteString.utf8.count > maximumAddressBytes else { return whole }

        pasteboard.clearContents()
        pasteboard.setString(draft.lines.joined(separator: "\n"), forType: .string)

        func shortAddress(carrying count: Int) -> URL? {
            let body = draft.text(draft.lines.prefix(count), clipboardNote)
            guard let url = newIssueURL(title: title, body: body),
                  url.absoluteString.utf8.count <= maximumAddressBytes else { return nil }
            return url
        }

        // The text around the lines can be too long by itself. The note alone then makes the address.
        guard var best = shortAddress(carrying: 0) else {
            return newIssueURL(title: title, body: clipboardNote)
        }
        // More lines make a longer address, so a binary search finds the most lines that fit.
        var fits = 0
        var tooMany = draft.lines.count + 1
        while tooMany - fits > 1 {
            let middle = (fits + tooMany) / 2
            if let url = shortAddress(carrying: middle) {
                best = url
                fits = middle
            } else {
                tooMany = middle
            }
        }
        return best
    }
}
