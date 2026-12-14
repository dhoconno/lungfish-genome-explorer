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

/// The amplicons of a primer BED (SCR sandbox/scripts/truth_assign.py:23-38, plan Primer BED mode). An amplicon is the
/// primer name before its last `_LEFT`, or before its last `_RIGHT` when the name holds no `_LEFT`. Its outer ends are
/// the lowest LEFT start and the highest RIGHT end. Amplicons are ordered by start, ties in the order the BED first
/// names them, which is the order the fragment-end rule breaks a tie in.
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

    /// Parses BED text. A line that is blank or starts with `#` is skipped. Every other line has 6 or 7 tab-separated
    /// columns, integer columns 2 and 3, and a column 4 primer name with `_LEFT` or `_RIGHT`, else the scheme is
    /// refused naming the line. An amplicon needs one LEFT and one RIGHT primer.
    public init(bedText: String, fileName: String = "the primer BED") throws {
        var order: [String] = []
        var builders: [String: (contig: String, pool: String, left: [(start: Int, end: Int)], right: [(start: Int, end: Int)])] = [:]
        var count = 0
        for (offset, raw) in bedText.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = raw.hasSuffix("\r") ? raw.dropLast() : raw
            if line.allSatisfy({ $0 == " " || $0 == "\t" }) || line.hasPrefix("#") { continue }
            let number = offset + 1
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 6 || fields.count == 7 else {
                throw AmpliconInputRefusal("Line \(number) of \(fileName) has \(fields.count) columns. A primer BED line has 6 or 7.",
                                           recordNumber: number)
            }
            guard let start = Int(fields[1]), let end = Int(fields[2]), start >= 0, end >= start else {
                throw AmpliconInputRefusal("Line \(number) of \(fileName) does not give a start and an end in columns 2 and 3.",
                                           recordNumber: number)
            }
            guard let primer = Self.amplicon(ofPrimer: fields[3]) else {
                throw AmpliconInputRefusal("Line \(number) of \(fileName) names primer \(fields[3]), which holds neither _LEFT nor _RIGHT.",
                                           recordNumber: number)
            }
            count += 1
            if builders[primer.amplicon] == nil {
                order.append(primer.amplicon)
                builders[primer.amplicon] = (fields[0], fields[4], [], [])
            }
            if primer.isLeft {
                builders[primer.amplicon]?.left.append((start, end))
            } else {
                builders[primer.amplicon]?.right.append((start, end))
            }
        }
        var amplicons: [AmpliconPrimerAmplicon] = []
        for name in order {
            guard let built = builders[name], let low = built.left.map(\.start).min(),
                  let high = built.right.map(\.end).max() else {
                throw AmpliconInputRefusal("Amplicon \(name) in \(fileName) needs both a LEFT and a RIGHT primer.", recordNumber: 0)
            }
            amplicons.append(AmpliconPrimerAmplicon(name: name, contig: built.contig, pool: built.pool, start: low, end: high,
                                                    leftStarts: built.left.map(\.start), rightEnds: built.right.map(\.end),
                                                    leftEnds: built.left.map(\.end), rightStarts: built.right.map(\.start)))
        }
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
