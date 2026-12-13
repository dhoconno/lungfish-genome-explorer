// AmpliconFragmentEnds.swift - The fragment-end rule of truth_assign.py on streamed SAM lines
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// The fields of one SAM alignment line that the fragment-end rule reads. The read name is the unit index the
/// relabelled copies carry. `start` is 0-based and `end` exclusive, as pysam's `reference_start` and `reference_end`.
public struct AmpliconSAMRecord: Sendable, Equatable {
    public let unit: Int
    public let flag: Int
    /// Field 3 (RNAME), the contig of the alignment, `*` when the line names none.
    public let contig: String
    public let start: Int
    /// `start` plus the reference length of the CIGAR (M, D, N, = and X), nil for an unmapped line. Clipped bases (S
    /// and H), such as an ONT adapter and barcode, and insertions take no reference, so the span is the aligned one.
    public let end: Int?

    public var isPaired: Bool { flag & 0x1 != 0 }
    public var isUnmapped: Bool { flag & 0x4 != 0 }
    public var isReverse: Bool { flag & 0x10 != 0 }
    public var isSecondary: Bool { flag & 0x100 != 0 }
    public var isSupplementary: Bool { flag & 0x800 != 0 }

    public init(unit: Int, flag: Int, contig: String, start: Int, end: Int?) {
        self.unit = unit
        self.flag = flag
        self.contig = contig
        self.start = start
        self.end = end
    }

    /// Parses one SAM alignment line (no line end). Nil when the line is not an alignment line with a numeric name.
    public init?<Bytes: Collection>(line: Bytes) where Bytes.Element == UInt8 {
        var fields: [Bytes.SubSequence] = []
        fields.reserveCapacity(6)
        var fieldStart = line.startIndex
        var index = line.startIndex
        while index != line.endIndex, fields.count < 6 {
            if line[index] == 0x09 {
                fields.append(line[fieldStart..<index])
                fieldStart = line.index(after: index)
            }
            index = line.index(after: index)
        }
        if fields.count == 5 { fields.append(line[fieldStart..<line.endIndex]) }
        guard fields.count >= 6, let unit = Self.integer(fields[0]), let flag = Self.integer(fields[1]),
              let position = Self.integer(fields[3]) else { return nil }
        self.unit = unit
        self.flag = flag
        self.contig = String(decoding: fields[2], as: UTF8.self)
        self.start = max(0, position - 1)
        if flag & 0x4 != 0 {
            self.end = nil
        } else {
            var length = 0
            var number = 0
            for byte in fields[5] {
                if byte >= 0x30 && byte <= 0x39 {
                    number = number * 10 + Int(byte - 0x30)
                    continue
                }
                switch byte {
                case UInt8(ascii: "M"), UInt8(ascii: "D"), UInt8(ascii: "N"), UInt8(ascii: "="), UInt8(ascii: "X"):
                    length += number
                default: break
                }
                number = 0
            }
            self.end = start + length
        }
    }

    private static func integer<S: Collection>(_ bytes: S) -> Int? where S.Element == UInt8 {
        guard !bytes.isEmpty else { return nil }
        var value = 0
        for byte in bytes {
            guard byte >= 0x30 && byte <= 0x39 else { return nil }
            value = value * 10 + Int(byte - 0x30)
        }
        return value
    }
}

/// How the fragment-end rule placed a unit (truth_assign.py classes).
public enum AmpliconFragmentClass: String, Sendable, CaseIterable {
    /// Both fragment ends at a primer of the amplicon: within the tolerance outside a primer's outer end, on the primer,
    /// or within the tolerance inside its inner end.
    case full
    /// One end at a primer of the amplicon and the other inside it, or one end known and at a primer.
    case partial
    /// Mapped, and no amplicon explains both ends: a chimera, an off-scheme product, a template switch that ends before
    /// it starts, or a fragment whose ends meet the primers of two amplicons.
    case span
    /// No primary alignment.
    case unmapped
}

/// The rule of truth_assign.py:36-91 (plan Primer BED mode, R2-BIO C3), with three changes. The contig is read: a unit is
/// placed only among the amplicons of the contig its primary lines sit on (review L2, SF1); truth_assign.py reads no
/// contig, which is the same on every shipped scheme, since each names one contig. And an end meets a primer anywhere
/// from the tolerance outside the primer's outer end to the tolerance inside its inner end (F3), where truth_assign.py
/// takes only the outer end: a read whose primers were trimmed ends at their inner ends, and ERR10745611 (ONT, ARTIC
/// V4.1) has its read ends 20 to 30 bases inside the outer ends, so the outer-end rule left 97.9% of it `unassigned`
/// (SCR reports/F3-ont-bed.md). And a fragment with both ends known that no amplicon has full is a span when it ends
/// before it starts or its ends meet the primers of two amplicons (R-BIO-5 item 4, BED-SWITCH-11), where truth_assign.py
/// makes it partial on the first amplicon whose bounds hold it and one of whose primers it meets. On the SRR42166022 1 M
/// subset (ARTIC V5.3.2) 3,564 pairs
/// from 21's LEFT primer to 11's RIGHT one took 11's cap, and 11 kept 9 to 16 of its 44 full pairs (SCR
/// reports/F5-bed-switch.md). The ends are the aligned reference span, so soft-clipped adapters and barcodes never move
/// them.
public enum AmpliconFragmentEnds {
    /// The fragment ends of one unit from its lines, nil when no primary alignment exists. Secondary, supplementary and
    /// unmapped lines are ignored. One primary line of an unpaired read gives both ends. Else the start is the lowest
    /// start of a forward primary line and the end the highest end of a reverse one, nil when that strand has none.
    /// `contig` is the contig of the primary lines, nil when they sit on more than one (a chimera, or mates on two
    /// segments), which no amplicon explains.
    public static func ends(_ records: [AmpliconSAMRecord]) -> (contig: String?, start: Int?, end: Int?)? {
        let primary = records.filter { !$0.isSecondary && !$0.isSupplementary && !$0.isUnmapped }
        guard let first = primary.first else { return nil }
        if primary.count == 1, !first.isPaired { return (first.contig, first.start, first.end) }
        let start = primary.filter { !$0.isReverse }.map(\.start).min()
        let end = primary.filter(\.isReverse).compactMap(\.end).max()
        let contig = primary.allSatisfy { $0.contig == first.contig } ? first.contig : nil
        return (contig, start, end)
    }

    /// The amplicon index and class of fragment ends on `contig`, the index nil for span. Only the amplicons of that
    /// contig are candidates, so a mapped fragment on a contig no amplicon names, or on two contigs (nil), is a span.
    /// The distance from a fragment start to the nearest LEFT primer of `amplicon`, 0 from the primer's outer end
    /// (`leftStarts`) to its inner end (`leftEnds`).
    public static func startDistance(_ start: Int, _ amplicon: AmpliconPrimerAmplicon) -> Int {
        zip(amplicon.leftStarts, amplicon.leftEnds).map { distance(start, from: $0, to: $1) }.min() ?? Int.max
    }

    /// The distance from a fragment end (exclusive) to the nearest RIGHT primer of `amplicon`, 0 from the primer's inner
    /// start (`rightStarts`) to its outer end (`rightEnds`).
    public static func endDistance(_ end: Int, _ amplicon: AmpliconPrimerAmplicon) -> Int {
        zip(amplicon.rightStarts, amplicon.rightEnds).map { distance(end, from: $0, to: $1) }.min() ?? Int.max
    }

    private static func distance(_ value: Int, from low: Int, to high: Int) -> Int {
        value < low ? low - value : (value > high ? value - high : 0)
    }

    public static func classify(_ scheme: AmpliconPrimerScheme, contig: String?, start: Int?, end: Int?,
                                tolerance: Int) -> (amplicon: Int?, fragmentClass: AmpliconFragmentClass) {
        let amplicons = scheme.amplicons
        let candidates = contig.flatMap { scheme.ampliconIndicesByContig[$0] } ?? []
        var best: (score: Int, index: Int)?
        if let start, let end {
            var startMeetsAPrimer = false
            var endMeetsAPrimer = false
            for index in candidates {
                let amplicon = amplicons[index]
                let ds = startDistance(start, amplicon)
                let de = endDistance(end, amplicon)
                if ds <= tolerance { startMeetsAPrimer = true }
                if de <= tolerance { endMeetsAPrimer = true }
                if ds <= tolerance && de <= tolerance {
                    let score = ds + de
                    if best == nil || score < best!.score { best = (score, index) }
                }
            }
            if let best { return (best.index, .full) }
            // BED-SWITCH-11 (R-BIO-5 item 4): no amplicon has both ends here, so ends at the primers of two amplicons,
            // or a fragment that ends before it starts (a template switch such as 21's LEFT primer to 11's RIGHT one),
            // are no amplicon's product. They go to the capped `unassigned` group, never into an amplicon's cap.
            if end <= start || (startMeetsAPrimer && endMeetsAPrimer) { return (nil, .span) }
            for index in candidates {
                let amplicon = amplicons[index]
                let ds = startDistance(start, amplicon)
                let de = endDistance(end, amplicon)
                let inside = start >= amplicon.start - tolerance && end <= amplicon.end + tolerance
                if inside && (ds <= tolerance || de <= tolerance) {
                    let score = min(ds, de)
                    if best == nil || score < best!.score { best = (score, index) }
                }
            }
            if let best { return (best.index, .partial) }
            return (nil, .span)
        }
        if let start {
            for index in candidates {
                let ds = startDistance(start, amplicons[index])
                if ds <= tolerance && (best == nil || ds < best!.score) { best = (ds, index) }
            }
        } else if let end {
            for index in candidates {
                let de = endDistance(end, amplicons[index])
                if de <= tolerance && (best == nil || de < best!.score) { best = (de, index) }
            }
        }
        if let best { return (best.index, .partial) }
        return (nil, .span)
    }

    /// The amplicon index and class of one unit's lines.
    public static func place(_ records: [AmpliconSAMRecord], scheme: AmpliconPrimerScheme,
                             tolerance: Int) -> (amplicon: Int?, fragmentClass: AmpliconFragmentClass) {
        guard let ends = ends(records) else { return (nil, .unmapped) }
        return classify(scheme, contig: ends.contig, start: ends.start, end: ends.end, tolerance: tolerance)
    }
}

/// Takes minimap2's SAM in chunks as it streams, groups the adjacent lines of each unit and places the unit. It keeps
/// one unit's lines, the partial last line and one byte per unit, never the SAM.
public struct AmpliconSAMAssigner: Sendable {
    public let scheme: AmpliconPrimerScheme
    public let tolerance: Int
    /// The amplicon index of each unit, -1 for span and unmapped units and for units no line named.
    public private(set) var amplicons: [Int32]
    /// Units placed in each class.
    public private(set) var classCounts: [AmpliconFragmentClass: Int] = [:]
    /// The first problem in the stream, after which every chunk is ignored.
    public private(set) var problem: String?
    private var placed: [Bool]
    private var pending: [UInt8] = []
    private var current: [AmpliconSAMRecord] = []

    public init(scheme: AmpliconPrimerScheme, unitCount: Int, tolerance: Int) {
        self.scheme = scheme
        self.tolerance = tolerance
        self.amplicons = Array(repeating: -1, count: unitCount)
        self.placed = Array(repeating: false, count: unitCount)
    }

    /// Takes the next chunk of the stream.
    public mutating func consume(_ chunk: Data) {
        guard problem == nil else { return }
        var lineStart = chunk.startIndex
        for index in chunk.indices where chunk[index] == 0x0A {
            if pending.isEmpty {
                take(chunk[lineStart..<index])
            } else {
                pending.append(contentsOf: chunk[lineStart..<index])
                let line = pending
                pending.removeAll(keepingCapacity: true)
                take(line[...])
            }
            lineStart = chunk.index(after: index)
            if problem != nil { return }
        }
        pending.append(contentsOf: chunk[lineStart...])
    }

    /// Ends the stream: takes a last line with no line end and places the last unit.
    public mutating func finish() {
        if !pending.isEmpty, problem == nil {
            let line = pending
            pending.removeAll()
            take(line[...])
        }
        flush()
        let unnamed = placed.reduce(0) { $0 + ($1 ? 0 : 1) }
        if unnamed > 0 { classCounts[.unmapped, default: 0] += unnamed }
    }

    private mutating func take<Line: BidirectionalCollection>(_ raw: Line) where Line.Element == UInt8 {
        var line = raw[...]
        if line.last == 0x0D { line = line.dropLast() }
        guard let first = line.first, first != UInt8(ascii: "@") else { return }
        guard let record = AmpliconSAMRecord(line: line) else {
            problem = "minimap2 wrote a line that is not a SAM alignment named by unit: "
                + String(decoding: line.prefix(80), as: UTF8.self)
            return
        }
        guard record.unit < amplicons.count else {
            problem = "minimap2 named unit \(record.unit), and the input holds \(amplicons.count) units."
            return
        }
        if let last = current.last, last.unit != record.unit { flush() }
        if current.isEmpty, placed[record.unit] {
            problem = "minimap2 wrote the lines of unit \(record.unit) apart, so its ends cannot be read."
            return
        }
        current.append(record)
    }

    private mutating func flush() {
        guard let unit = current.first?.unit else { return }
        let placement = AmpliconFragmentEnds.place(current, scheme: scheme, tolerance: tolerance)
        placed[unit] = true
        amplicons[unit] = placement.amplicon.map(Int32.init) ?? -1
        classCounts[placement.fragmentClass, default: 0] += 1
        current.removeAll(keepingCapacity: true)
    }
}
