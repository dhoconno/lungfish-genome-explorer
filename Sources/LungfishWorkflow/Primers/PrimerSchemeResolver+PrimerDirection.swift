// PrimerSchemeResolver+PrimerDirection.swift - The direction a primer's name gives, and the strand a BED line lacks
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// PRIMER-BED-NO-STRAND-WRONG-TRIM (ruling PRB5-B, panel decision P5 row P3). iVar matches a primer at either end of a
/// read when the BED file has no strand column, so it cut template bases off reads near primer sites. One rule reads a
/// primer's direction from the end of its name, for the strand the resolver stages and the suffixes Viral Recon passes.
extension PrimerSchemeResolver {
    /// The direction words a primer name ends in, ordered most- to least-specific so `_LEFT` is not shadowed by `_L`.
    public static let primerDirectionWords: [(left: String, right: String)] = [
        ("LEFT", "RIGHT"),
        ("FORWARD", "REVERSE"),
        ("FWD", "REV"),
        ("F", "R"),
    ]

    /// The information line a run's record holds when the resolver took the strands from the names (P5-UX.md P3 item 3).
    public static let strandsFromNamesNote =
        "Primer directions came from primer names, because the scheme's BED file has no strand column."

    /// The direction the end of a primer's name gives, or nil when it gives none.
    ///
    /// The name ends in `_` or `-` and one of ``primerDirectionWords``, in any case, and may then hold an alternate
    /// primer's index: `_<digits>` (ARTIC V5.3.2's `SARS-CoV-2_400_1_LEFT_1`) or `_alt<digits>` (ARTIC V1 to V3's
    /// `nCoV-2019_7_LEFT_alt0`). `suffix` is the separator and the word in the name's own casing, as Viral Recon passes
    /// it to iVar, and `strand` is `+` for a left or forward word and `-` for a right or reverse one.
    public static func primerDirection(ofName name: String) -> (suffix: String, strand: String)? {
        let trimmed = droppingAlternateIndex(name)
        for word in primerDirectionWords {
            for (candidate, strand) in [(word.left, "+"), (word.right, "-")] {
                for separator in ["_", "-"] {
                    let suffix = trimmed.suffix(separator.count + candidate.count)
                    if suffix.uppercased() == separator + candidate { return (String(suffix), strand) }
                }
            }
        }
        return nil
    }

    /// Drops a trailing `_<digits>`, `-<digits>`, `_alt<digits>` or `-alt<digits>` alternate-primer index.
    private static func droppingAlternateIndex(_ name: String) -> String {
        guard let separator = name.lastIndex(where: { $0 == "_" || $0 == "-" }), separator != name.startIndex else {
            return name
        }
        var tail = name[name.index(after: separator)...]
        if tail.lowercased().hasPrefix("alt") { tail = tail.dropFirst(3) }
        guard !tail.isEmpty, tail.allSatisfy(\.isNumber) else { return name }
        return String(name[..<separator])
    }

    /// The primer lines of the BED file text `text` with no `+` or `-` in column 6, and those of them whose name gives no
    /// direction, each with its name and 1-based line number. A primer line has 4 columns or more and is not blank, a
    /// `#` comment, or a `track` or `browser` line. A line ends as in ``rewriteBED(source:from:to:fillStrands:)``.
    public static func strandlessPrimerLines(in text: String) -> (count: Int, undirected: [(name: String, line: Int)]) {
        var count = 0
        var undirected: [(name: String, line: Int)] = []
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" })
        for (index, line) in lines.enumerated() {
            let columns = primerColumns(line)
            guard columns.count >= 4, !hasStrand(columns) else { continue }
            count += 1
            if primerDirection(ofName: columns[3]) == nil { undirected.append((columns[3], index + 1)) }
        }
        return (count, undirected)
    }

    /// The import's line for a BED file with a strandless primer line (P5-UX.md P3 item 1), or nil for a file whose
    /// every primer line has a strand or that cannot be read as text.
    public static func strandNotice(forBEDAt url: URL) -> String? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let strands = strandlessPrimerLines(in: text)
        guard strands.count > 0 else { return nil }
        guard let first = strands.undirected.first else {
            return "This BED file has no strand column. Primer trim and Viral Recon will take each primer's direction from "
                + "the end of its name, such as _LEFT or _RIGHT."
        }
        let names = strands.undirected.count == 1
            ? "1 primer name does not end" : "\(strands.undirected.count) primer names do not end"
        return "This BED file has no strand column, and \(names) in a direction such as _LEFT or _RIGHT (first: "
            + "\(first.name), line \(first.line)). Primer trim and Viral Recon will refuse this scheme. Add + or - as "
            + "column 6 and import the file as a new primer scheme."
    }

    /// Whether the BED file at `url` has a primer line with no strand. A file that cannot be read gives no.
    public static func bedLacksStrand(_ url: URL) -> Bool {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return false }
        return strandlessPrimerLines(in: text).count > 0
    }

    /// `line` as 6 columns with the strand its name gives, when it is a primer line with no strand: columns 1 to 4 and
    /// any after 6 are kept, and column 5 is kept when it is a number and is `1` otherwise. Any other line is kept.
    static func lineWithStrandFromName(_ line: String) -> String {
        let columns = primerColumns(Substring(line))
        guard columns.count >= 4, !hasStrand(columns), let direction = primerDirection(ofName: columns[3]) else {
            return line
        }
        let score = columns.count >= 5 && Double(columns[4].trimmingCharacters(in: .whitespaces)) != nil ? columns[4] : "1"
        return (Array(columns[0..<4]) + [score, direction.strand] + Array(columns.dropFirst(6))).joined(separator: "\t")
    }

    /// The tab-separated columns of a primer line, or none for a blank, `#`, `track` or `browser` line.
    private static func primerColumns(_ line: Substring) -> [String] {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#"), !trimmed.hasPrefix("track"), !trimmed.hasPrefix("browser") else {
            return []
        }
        return line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
    }

    private static func hasStrand(_ columns: [String]) -> Bool {
        columns.count >= 6 && ["+", "-"].contains(columns[5].trimmingCharacters(in: .whitespaces))
    }
}
