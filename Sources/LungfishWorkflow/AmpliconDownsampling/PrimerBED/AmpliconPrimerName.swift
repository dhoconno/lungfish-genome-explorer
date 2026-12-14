// AmpliconPrimerName.swift - Primer names as the ARTIC primer scheme spec writes them, and the rows of a primer BED
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// A primer name in the form of the ARTIC primer scheme spec (artic-network/primerscheme-specs at 20816ff), as
/// primalbedtools reads it (ChrisgKent/primalbedtools at 4758cff, `bedfiles.py`). Version 2 is
/// `{prefix}_{amplicon}_{LEFT|RIGHT|PROBE}_{primer}`, version 1 is `{prefix}_{amplicon}_{LEFT|RIGHT|PROBE}` with any
/// number of `_alt{n}` or `_ALT{n}` tails. The prefix holds letters, digits and `-` only.
public struct AmpliconPrimerName: Sendable, Equatable {
    public enum Side: Sendable, Equatable { case left, right, probe }

    public let prefix: String
    public let amplicon: Int
    public let side: Side

    /// Nil when the name is in neither form.
    public init?(_ name: String) {
        let parts = name.split(separator: "_", omittingEmptySubsequences: false)
        guard parts.count >= 3 else { return nil }
        let isDigit: (Character) -> Bool = { ("0"..."9").contains($0) }
        guard !parts[0].isEmpty,
              parts[0].allSatisfy({ $0.isASCII && ($0.isLetter || isDigit($0) || $0 == "-") }),
              !parts[1].isEmpty, parts[1].allSatisfy(isDigit), let amplicon = Int(parts[1]) else { return nil }
        let side: Side
        switch parts[2] {
        case "LEFT": side = .left
        case "RIGHT": side = .right
        case "PROBE": side = .probe
        default: return nil
        }
        let tail = parts.dropFirst(3)
        let versionTwo = tail.count == 1 && tail.allSatisfy { !$0.isEmpty && $0.allSatisfy(isDigit) }
        let versionOne = tail.allSatisfy { ($0.hasPrefix("alt") || $0.hasPrefix("ALT")) && $0.dropFirst(3).allSatisfy(isDigit) }
        guard versionOne || versionTwo else { return nil }
        self.prefix = String(parts[0])
        self.amplicon = amplicon
        self.side = side
    }
}

/// The primer lines of a primer BED, each with the amplicon it belongs to. When every name is a spec name the key is
/// the contig and the amplicon number, and PROBE lines are left out. Otherwise the key is the contig and the name before
/// the last `_LEFT` (else `_RIGHT`), and a line whose name holds neither but holds `_PROBE` is left out.
struct AmpliconPrimerBEDRows {
    struct Key: Hashable {
        let contig: String
        /// The amplicon number for spec names, else the amplicon name.
        let name: String
    }

    struct Row {
        let key: Key
        /// The spec prefix, nil under the older rule.
        let prefix: String?
        let isLeft: Bool
        let start: Int
        let end: Int
        let pool: String
    }

    /// LEFT and RIGHT lines, in BED order.
    let primers: [Row]

    init(bedText: String, fileName: String) throws {
        var lines: [(fields: [String], start: Int, end: Int, number: Int)] = []
        // "\r\n" is one Character in Swift, which "\n" does not match, and Excel for Mac ends lines with a lone "\r".
        let isLineEnd: (Character) -> Bool = { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }
        for (offset, raw) in bedText.split(omittingEmptySubsequences: false, whereSeparator: isLineEnd).enumerated() {
            let line = raw.hasSuffix("\r") ? raw.dropLast() : raw
            if line.allSatisfy({ $0 == " " || $0 == "\t" }) || line.hasPrefix("#") { continue }
            let number = offset + 1
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard (4...8).contains(fields.count) else {
                throw AmpliconInputRefusal("Line \(number) of \(fileName) has \(fields.count) columns. A primer BED line has 4 to 8.",
                                           recordNumber: number)
            }
            guard let start = Int(fields[1]), let end = Int(fields[2]), start >= 0, end >= start else {
                throw AmpliconInputRefusal("Line \(number) of \(fileName) does not give a start and an end in columns 2 and 3.",
                                           recordNumber: number)
            }
            lines.append((fields, start, end, number))
        }
        let specNames = lines.map { AmpliconPrimerName($0.fields[3]) }
        var rows: [Row] = []
        if specNames.allSatisfy({ $0 != nil }) {
            for (line, name) in zip(lines, specNames) {
                guard let name, name.side != .probe else { continue }
                rows.append(Row(key: Key(contig: line.fields[0], name: String(name.amplicon)), prefix: name.prefix,
                                isLeft: name.side == .left, start: line.start, end: line.end, pool: Self.pool(line.fields)))
            }
        } else {
            for line in lines {
                let primerName = line.fields[3]
                guard let primer = AmpliconPrimerScheme.amplicon(ofPrimer: primerName) else {
                    if primerName.contains("_PROBE") { continue }
                    throw AmpliconInputRefusal(
                        "Line \(line.number) of \(fileName) names primer \(primerName), which holds neither _LEFT nor _RIGHT. "
                            + "Name each primer for its amplicon, such as amp_1_LEFT and amp_1_RIGHT.",
                        recordNumber: line.number)
                }
                rows.append(Row(key: Key(contig: line.fields[0], name: primer.amplicon), prefix: nil, isLeft: primer.isLeft,
                                start: line.start, end: line.end, pool: Self.pool(line.fields)))
            }
            rows = Self.joiningAlternates(rows)
        }
        self.primers = rows
    }

    /// QIAseq writes alternate primers with a numeric tail (`QIAseq_24-2_LEFT`, `QIAseq_160-2_LEFT` with
    /// `QIAseq_160_RIGHT`), so under the older rule alone some amplicons have primers on one side only and the scheme is
    /// refused. When that happens, every amplicon name of the form `X-n` (a dash and one or two digits) joins amplicon
    /// `X` of its contig, where there is one, as the import's amplicon count folds such tags
    /// (PrimerSchemeImportService.normalizedAmpliconName). A BED whose amplicons all pair under the older rule is read as
    /// before.
    private static func joiningAlternates(_ rows: [Row]) -> [Row] {
        var sides: [Key: (left: Bool, right: Bool)] = [:]
        for row in rows {
            let seen = sides[row.key] ?? (false, false)
            sides[row.key] = (seen.left || row.isLeft, seen.right || !row.isLeft)
        }
        guard sides.values.contains(where: { !($0.left && $0.right) }) else { return rows }
        return rows.map { row in
            guard let base = alternateBase(of: row.key.name) else { return row }
            let baseKey = Key(contig: row.key.contig, name: base)
            guard sides[baseKey] != nil else { return row }
            return Row(key: baseKey, prefix: nil, isLeft: row.isLeft, start: row.start, end: row.end, pool: row.pool)
        }
    }

    /// `X` for `X-n`, where n is one or two digits, else nil.
    static func alternateBase(of name: String) -> String? {
        guard let dash = name.lastIndex(of: "-"), dash != name.startIndex else { return nil }
        let tail = name[name.index(after: dash)...]
        guard (1...2).contains(tail.count), tail.allSatisfy({ ("0"..."9").contains($0) }) else { return nil }
        return String(name[..<dash])
    }

    /// Column 5, empty for a 4-column line.
    private static func pool(_ fields: [String]) -> String { fields.count > 4 ? fields[4] : "" }

    /// The amplicon's name: its spec prefixes, sorted and joined with "-" as primalbedtools joins them, then `_` and
    /// the number, or the older rule's name.
    static func name(of key: Key, prefixes: Set<String>) -> String {
        prefixes.isEmpty ? key.name : "\(prefixes.sorted().joined(separator: "-"))_\(key.name)"
    }
}
