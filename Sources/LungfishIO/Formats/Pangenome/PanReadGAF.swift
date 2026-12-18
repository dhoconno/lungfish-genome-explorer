// SPDX-License-Identifier: MIT
import Foundation

/// Uncompressed vg GAF. Original optional tags remain in the source file.
struct PanReadGAF {
    let walk: String
    let pathLength: Int
    let pathStart: Int
    let pathEnd: Int
    let secondary: Bool
    let clipped: Bool
    let tsv: String

    /// Keep query labels and edit strings only when the regional viewer
    /// requests them. The batch summary intentionally drops long tags.
    struct Detail {
        let name: String
        let length: Int
        let mapq: Int
        let reverse: Bool
        let cs: String?
    }
    let detail: Detail?
    var mapped: Bool { walk != "*" }

    /// A locality hint only. On coordinate-ordered graphs, searching downstream
    /// nodes first lets upstream visits reach a cached identity sooner. Matching
    /// separately validates the entire walk and makes no assumption about IDs.
    var searchOrder: Int {
        var node = 0
        for byte in walk.utf8.dropFirst().prefix(10) {
            guard (48...57).contains(byte) else { break }
            node = 10 * node + Int(byte - 48)
        }
        return walk.utf8.first == UInt8(ascii: ">") ? -node : node
    }

    /// Bound the carry even if a producer dies without emitting a line break.
    static func read(_ file: FileHandle, forPileup: Bool = false, includeTSV: Bool = false,
                     observeBytes: ((Data) -> Void)? = nil, consume: (Self) throws -> Void) throws {
        var pending = Data()
        var number = 0
        var sawData = false
        func append(_ bytes: Data) throws {
            guard pending.count + bytes.count <= 16 << 20 else {
                throw PanError("GAF line \(number + 1) exceeds 16 MiB.")
            }
            pending.append(bytes)
        }
        func emit(_ data: Data) throws {
            number += 1
            let bytes = data.last == 13 ? data.dropLast() : data
            if bytes.isEmpty { return }
            guard let line = String(bytes: bytes, encoding: .utf8),
                  !bytes.contains(0), !bytes.contains(13) else {
                throw PanError("Invalid text on GAF line \(number).")
            }
            if !sawData, line.hasPrefix("@HD\t") || line.hasPrefix("@RN\t") {
                // An alignment may itself be called @HD or @RN.
                let fields = line.split(separator: "\t", maxSplits: 11, omittingEmptySubsequences: false)
                if fields.count < 12 || Int(fields[1]) == nil { return }
            }
            sawData = true
            try consume(Self(line, number: number, forPileup: forPileup, includeTSV: includeTSV))
        }
        while try autoreleasepool(invoking: {
            try Task.checkCancellation()
            guard let bytes = try file.read(upToCount: 1 << 20), !bytes.isEmpty else { return false }
            observeBytes?(bytes)
            var start = bytes.startIndex
            while let end = bytes[start...].firstIndex(of: 10) {
                let piece = bytes[start..<end]
                if pending.isEmpty {
                    try emit(piece)
                } else {
                    try append(piece)
                    try emit(pending)
                    pending.removeAll(keepingCapacity: true)
                }
                start = end + 1
            }
            try append(bytes[start...])
            return true
        }) {}
        if !pending.isEmpty { try emit(pending) }
    }

    private init(_ line: String, number: Int, forPileup: Bool, includeTSV: Bool) throws {
        let fields = line.split(separator: "\t", maxSplits: 12, omittingEmptySubsequences: false)
        func invalid(_ field: String) -> PanError { PanError("Invalid \(field) on GAF line \(number).") }
        guard fields.count >= 12, !fields[0].isEmpty, !fields[5].isEmpty else {
            throw invalid("alignment")
        }
        let placed = fields[5] != "*"
        func integer(_ i: Int) throws -> Int {
            let text = fields[i]
            if !placed && text == "*" { return 0 }
            guard let value = Int(text), value >= 0, text.first != "+", text.first != "-" else {
                throw invalid("column \(i + 1)")
            }
            return value
        }
        let length = try integer(1), start = try integer(2), end = try integer(3)
        let pathLength = try integer(6), pathStart = try integer(7), pathEnd = try integer(8)
        let matches = try integer(9), block = try integer(10), mapq = try integer(11)
        guard start <= end, end <= length, pathStart <= pathEnd, pathEnd <= pathLength,
              matches <= block, mapq <= 255,
              fields[4] == "+" || fields[4] == "-" || (!placed && fields[4] == "*"),
              !placed || (start < end && pathStart < pathEnd) else {
            throw invalid("alignment bounds, strand or score")
        }
        var cs: String?
        var secondary = false
        var clipped = start > 0 || end < length
        if fields.count == 13 {
            var seenType = false
            var tags = fields[12]
            while !tags.isEmpty {
                let stop = tags.firstIndex(of: "\t") ?? tags.endIndex
                let tag = tags[..<stop]
                if tag.hasPrefix("tp:") {
                    guard !seenType, tag == "tp:A:P" || tag == "tp:A:S" else { throw invalid("tp tag") }
                    seenType = true
                    secondary = tag == "tp:A:S"
                } else if placed && tag.hasPrefix("cs:Z:") {
                    // vg can emit the full query bounds and represent a soft
                    // clip as a terminal insertion. Ignore internal insertions.
                    let edits = tag.dropFirst(5)
                    if forPileup && cs == nil { cs = String(edits) }
                    if edits.first == "+" || edits.last(where: { !$0.isLetter }) == "+" { clipped = true }
                } else if placed && tag.hasPrefix("cg:Z:") {
                    let cigar = tag.dropFirst(5)
                    let first = cigar.first(where: { !$0.isNumber })
                    if first == "I" || first == "S" || cigar.last == "I" || cigar.last == "S" { clipped = true }
                }
                if stop == tags.endIndex { break }
                tags = tags[tags.index(after: stop)...]
            }
        }
        detail = forPileup && placed && !secondary
            ? Detail(name: String(fields[0]), length: length, mapq: mapq, reverse: fields[4] == "-", cs: cs)
            : nil
        self.secondary = secondary
        self.clipped = placed && clipped
        // Detach the walk from potentially long quality and edit tags.
        self.walk = String(fields[5])
        self.pathLength = pathLength
        self.pathStart = pathStart
        self.pathEnd = pathEnd
        if forPileup && !includeTSV {
            tsv = ""
            return
        }
        // Percent-escape untrusted label prefixes that spreadsheets can interpret
        // as formulas. Escape literal percent signs to make this reversible.
        var columns = Array(fields.prefix(12))
        columns[0] = Substring(Self.escaped(fields[0]))
        columns[5] = Substring(Self.escaped(fields[5]))
        tsv = columns.joined(separator: "\t")
    }

    private static func escaped(_ text: Substring) -> String {
        guard let first = text.utf8.first else { return "" }
        let unsafe = first <= 32 || "\"+-=@".utf8.contains(first)
        if !unsafe && !text.utf8.contains(UInt8(ascii: "%")) { return String(text) }
        let rest = unsafe ? text.utf8.dropFirst() : text.utf8[...]
        let prefix = unsafe ? String(format: "%%%02X", first) : ""
        return prefix + String(decoding: rest, as: UTF8.self).replacingOccurrences(of: "%", with: "%25")
    }
}
