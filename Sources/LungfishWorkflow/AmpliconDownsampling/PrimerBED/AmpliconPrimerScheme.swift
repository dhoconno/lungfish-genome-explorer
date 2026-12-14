// AmpliconPrimerScheme.swift - The amplicons of a primer BED, named and bounded as truth_assign.py does
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// One amplicon of a primer scheme. Coordinates are 0-based with exclusive ends, as BED and SAM-derived ends use.
public struct AmpliconPrimerAmplicon: Sendable, Equatable {
    public let name: String
    public let contig: String
    /// Column 5 of the amplicon's first primer line.
    public let pool: String
    /// The lowest LEFT primer start.
    public let start: Int
    /// The highest RIGHT primer end.
    public let end: Int
    /// Every LEFT primer start, alternates included, in BED order.
    public let leftStarts: [Int]
    /// Every RIGHT primer end, alternates included, in BED order.
    public let rightEnds: [Int]
    /// The inner end of each LEFT primer (BED column 3), in the order of ``leftStarts``: where a read whose primer was
    /// trimmed starts.
    public let leftEnds: [Int]
    /// The inner start of each RIGHT primer (BED column 2), in the order of ``rightEnds``: where a read whose primer was
    /// trimmed ends.
    public let rightStarts: [Int]
}

/// The amplicons of a primer BED (SCR sandbox/scripts/truth_assign.py:23-38, plan Primer BED mode). When every primer
/// name follows the ARTIC primer scheme spec (``AmpliconPrimerName``), primers pair by contig and amplicon number, as
/// primalbedtools does, and PROBE rows are skipped (F10). Otherwise an amplicon is the primer name before its last
/// `_LEFT`, or before its last `_RIGHT` when the name holds no `_LEFT`, on its contig. Its outer ends are the lowest
/// LEFT start and the highest RIGHT end. Amplicons are ordered by start, ties in the order the BED first names them,
/// which is the order the fragment-end rule breaks a tie in.
public struct AmpliconPrimerScheme: Sendable, Equatable {
    public let amplicons: [AmpliconPrimerAmplicon]
    /// Primer lines read.
    public let primerCount: Int
    /// The indices into ``amplicons`` of each contig's amplicons, in scheme order, so a unit is placed only among the
    /// amplicons of its own contig (review L2, SF1).
    public let ampliconIndicesByContig: [String: [Int]]

    /// The amplicon name of a primer name, nil when the name holds neither `_LEFT` nor `_RIGHT`.
    public static func amplicon(ofPrimer name: String) -> (amplicon: String, isLeft: Bool)? {
        if let range = name.range(of: "_LEFT", options: .backwards) { return (String(name[..<range.lowerBound]), true) }
        if let range = name.range(of: "_RIGHT", options: .backwards) { return (String(name[..<range.lowerBound]), false) }
        return nil
    }

    /// Parses BED text. A line that is blank or starts with `#` is skipped. Every other line has 4 to 8 tab-separated
    /// columns (column 5, the pool, is a label and may be missing, columns 6 to 8 are not read), integer columns 2 and 3,
    /// and a column 4 primer name that gives its side, else the scheme is refused naming the line. An amplicon needs one
    /// LEFT and one RIGHT primer.
    public init(bedText: String, fileName: String = "the primer BED") throws {
        let rows = try AmpliconPrimerBEDRows(bedText: bedText, fileName: fileName)
        var order: [AmpliconPrimerBEDRows.Key] = []
        var builders: [AmpliconPrimerBEDRows.Key: (pool: String, prefixes: Set<String>, left: [(start: Int, end: Int)],
                                                   right: [(start: Int, end: Int)])] = [:]
        for row in rows.primers {
            if builders[row.key] == nil {
                order.append(row.key)
                builders[row.key] = (row.pool, [], [], [])
            }
            if let prefix = row.prefix { builders[row.key]?.prefixes.insert(prefix) }
            if row.isLeft {
                builders[row.key]?.left.append((row.start, row.end))
            } else {
                builders[row.key]?.right.append((row.start, row.end))
            }
        }
        // A name given on two contigs stays one name per contig, so the amplicon also names its contig.
        let names = order.map { key in builders[key].map { AmpliconPrimerBEDRows.name(of: key, prefixes: $0.prefixes) } ?? key.name }
        let repeated = Set(Dictionary(grouping: names, by: { $0 }).filter { $0.value.count > 1 }.keys)
        var amplicons: [AmpliconPrimerAmplicon] = []
        for (key, base) in zip(order, names) {
            let name = repeated.contains(base) ? "\(key.contig):\(base)" : base
            guard let built = builders[key], let low = built.left.map(\.start).min(),
                  let high = built.right.map(\.end).max() else {
                throw AmpliconInputRefusal("Amplicon \(name) in \(fileName) needs both a LEFT and a RIGHT primer. "
                                               + "Add the missing primer or remove the one it has.", recordNumber: 0)
            }
            amplicons.append(AmpliconPrimerAmplicon(name: name, contig: key.contig, pool: built.pool, start: low, end: high,
                                                    leftStarts: built.left.map(\.start), rightEnds: built.right.map(\.end),
                                                    leftEnds: built.left.map(\.end), rightStarts: built.right.map(\.start)))
        }
        let count = rows.primers.count
        guard !amplicons.isEmpty else {
            throw AmpliconInputRefusal("\(fileName) names no primers.", recordNumber: 0)
        }
        // A stable sort by start, as Python's list.sort is.
        let sorted = amplicons.enumerated().sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }
            .map(\.element)
        self.amplicons = sorted
        self.primerCount = count
        self.ampliconIndicesByContig = Dictionary(grouping: sorted.indices, by: { sorted[$0].contig })
    }

    /// Reads the BED at `bed` and refuses it when a contig it names is missing from the FASTA at `reference`. A refusal
    /// names the BED as `bedName`, its file name when nil.
    public static func load(bed: URL, reference: URL, bedName: String? = nil) throws -> AmpliconPrimerScheme {
        let name = bedName ?? bed.lastPathComponent
        let text: String
        do { text = try String(contentsOf: bed, encoding: .utf8) } catch {
            throw AmpliconInputRefusal("\(name) could not be read as text.", recordNumber: 0)
        }
        let scheme = try AmpliconPrimerScheme(bedText: text, fileName: name)
        let contigs = try referenceContigs(reference)
        if let missing = scheme.amplicons.first(where: { !contigs.contains($0.contig) }) {
            throw AmpliconInputRefusal(
                "\(name) names contig \(missing.contig), which \(reference.lastPathComponent) does not hold.",
                recordNumber: 0
            )
        }
        return scheme
    }

    /// The first word of each FASTA header line.
    static func referenceContigs(_ reference: URL) throws -> Set<String> {
        guard let handle = FileHandle(forReadingAtPath: reference.path) else {
            throw AmpliconInputRefusal("\(reference.lastPathComponent) could not be read.", recordNumber: 0)
        }
        defer { try? handle.close() }
        var contigs = Set<String>()
        var header: [UInt8]?
        var atLineStart = true
        while true {
            let chunk = handle.readData(ofLength: 4 * 1_048_576)
            if chunk.isEmpty { break }
            for byte in chunk {
                if byte == 0x0A {
                    if let line = header { contigs.insert(Self.firstWord(Data(line))) }
                    header = nil
                    atLineStart = true
                    continue
                }
                if atLineStart, byte == UInt8(ascii: ">") { header = [] } else { header?.append(byte) }
                atLineStart = false
            }
        }
        if let line = header { contigs.insert(Self.firstWord(Data(line))) }
        guard !contigs.isEmpty else {
            throw AmpliconInputRefusal("\(reference.lastPathComponent) holds no FASTA sequence.", recordNumber: 0)
        }
        return contigs
    }

    private static func firstWord(_ bytes: Data) -> String {
        let text = String(decoding: bytes, as: UTF8.self)
        return String(text.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\r" }).first ?? "")
    }
}
