// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// Parse source records first. Links and paths are allowed to precede their segments.
/// This reader owns its scratch state until all validation passes.
final class GFAReader {
    static let maximumExportLength: Int64 = 256 * 1024 * 1024
    private static let maximumLineBytes = 64 * 1024 * 1024
    private static let maximumBytes = 384 * 1024 * 1024
    private static let maximumSteps = 6_000_000
    private let delimiter: String?
    private var line = 0
    private var stepCount = 0
    private var version: String?
    private var tagCount = 0
    private var linksChecked = 0
    private var basesChecked = 0
    private var pathNames = Set<String>()
    private var headerTags = [String]()
    private var warnings = [String]()
    private var containments = 0
    private var extensions = [String: Int]()
    private var warningCount = 0
    private var jumps = 0
    private var pending = [GFARecord]()
    var segments = [GFASegment]()
    var segmentIndex = [String: Int]()
    var links = [GFALink]()
    var incidents = [[Int]]()
    var visits = [[GFAOccurrence]]()

    init(delimiter: String?) {
        self.delimiter = delimiter
    }

    func read(_ url: URL) throws -> GFAGraph {
        try Task.checkCancellation()
        guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw GFAError("Choose a regular GFA file on disk.")
        }
        if let delimiter, delimiter.utf8.count != 1 || !Self.isNameByte(delimiter.utf8.first ?? 0) {
            throw GFAError("Choose one printable ASCII character for the PanSN separator.")
        }
        try readLines(url)
        guard !segments.isEmpty else { throw GFAError("No segments. Open a GFA 1 file with S records.") }
        try buildIncidents()
        var paths = [GFAPath]()
        paths.reserveCapacity(pending.count)
        for var record in pending {
            // W rows have no source path name. Avoid aliasing a P name or
            // another generated label when component IDs contain punctuation.
            if record.isWalk && !pathNames.insert(record.id).inserted {
                record.id += "@W\(record.line)"
                guard pathNames.insert(record.id).inserted else {
                    throw record.error("Ambiguous walk label. Rename the conflicting P record.")
                }
                warn("Line \(record.line). Added the source line to distinguish a duplicate walk label.")
            }
            try Task.checkCancellation()
            let path = try resolve(record, index: paths.count)
            if let issue = path.issue { warn(issue) }
            paths.append(path)
        }
        try validateFragments(pending)
        if containments > 0 { warnings.insert("Containment records (\(containments)) remain in the original only. They add no links here.", at: 0) }
        for kind in extensions.keys.sorted() {
            if let first = extensions[kind] {
                warnings.insert("Line \(first). Unsupported \(kind) records remain in the original only.", at: 0)
            }
        }
        return GFAGraph(
            segments: segments, paths: paths, links: links, warnings: warnings, warningCount: warningCount + containments,
            jumpCount: jumps, headerTags: headerTags,
            segmentIndex: segmentIndex, incidents: incidents, visits: visits
        )
    }

    private func readLines(_ url: URL) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let gzip = try handle.read(upToCount: 2) == Data([0x1f, 0x8b])
        try handle.seek(toOffset: 0)
        let child = gzip ? try GzipChildStream(decompressing: url) : nil
        defer { child?.close() }
        let block = 128 * 1024
        var total = 0
        var carry = [UInt8]()
        while true {
            try Task.checkCancellation()
            let chunk = try child?.readChunk(upTo: block) ?? handle.read(upToCount: block) ?? Data()
            if chunk.isEmpty { break }
            total += chunk.count
            guard total <= Self.maximumBytes else {
                throw GFAError("GFA exceeds 384 MiB uncompressed. Open a smaller graph region.")
            }
            var rest = Array(chunk)[...]
            while let end = rest.firstIndex(of: 10) {
                try consume(rest[..<end], carry: &carry)
                rest = rest[rest.index(after: end)...]
            }
            guard carry.count + rest.count <= Self.maximumLineBytes else { throw oversized() }
            carry.append(contentsOf: rest)
        }
        try child?.finish()
        if !carry.isEmpty { try consume([], carry: &carry) }
    }

    private func oversized() -> GFAError {
        GFAError("Record exceeds the 64 MiB line limit. Split the graph into smaller regions.", line: line + 1)
    }

    private func consume(_ bytes: ArraySlice<UInt8>, carry: inout [UInt8]) throws {
        guard bytes.count + carry.count <= Self.maximumLineBytes else { throw oversized() }
        line += 1
        if line.isMultiple(of: 4096) { try Task.checkCancellation() }
        let raw: String
        if carry.isEmpty {
            if try parsePlainRecord(bytes) { return }
            raw = String(decoding: bytes, as: UTF8.self)
        } else {
            carry.append(contentsOf: bytes)
            raw = String(decoding: carry, as: UTF8.self)
            carry.removeAll(keepingCapacity: false)
        }
        let text = raw.last == "\r" ? raw.dropLast() : raw[...]
        if text.isEmpty || text.first == "#" { return }
        guard text.utf8.allSatisfy({ $0 == 9 || (32...126).contains($0) }) else {
            throw error("Expected ASCII GFA 1 records separated by tabs.")
        }
        let fields = text.split(separator: "\t", maxSplits: 4096, omittingEmptySubsequences: false)
        guard fields.count <= 4096 else { throw error("Too many tags in one record.") }
        switch fields[0] {
        case "H":
            let tags = try parseTags(fields.dropFirst())
            for tag in tags where tag.hasPrefix("VN:") {
                let value = String(tag.dropFirst(5))
                guard tag.hasPrefix("VN:Z:"), ["1.0", "1.1", "1.2"].contains(value) else {
                    throw error("Unsupported GFA version \(value.prefix(40)). Export as GFA 1.0, 1.1 or 1.2.")
                }
                guard version == nil || version == value else { throw error("Conflicting GFA versions.") }
                version = value
            }
            guard headerTags.count + tags.count <= 4096 else { throw error("Too many header tags.") }
            headerTags += tags
        case "S":
            try parseSegment(fields)
        case "L", "J":
            try parseLink(fields)
        case "P", "W":
            try parsePath(fields)
        case "C":
            containments += 1
        case let kind where kind.count == 1 && kind.first?.isLetter == true && !["E","G","F","O","U"].contains(kind):
            // Preserve nonstandard record types without supplying topology for them.
            warningCount += 1
            if extensions[String(kind)] == nil { extensions[String(kind)] = line }
        default:
            throw error("Unsupported record ‘\(fields[0].prefix(20))’. Choose a GFA 1 graph.")
        }
    }

    /// Common untagged S and L lines need neither a field array nor per-field
    /// Unicode traversal. Anything outside this strict subset takes the general
    /// parser, including CRLF, unknown sequence, tags and nonzero overlaps.
    private func parsePlainRecord(_ bytes: ArraySlice<UInt8>) throws -> Bool {
        let begin = bytes.startIndex
        let end = bytes.endIndex
        guard bytes.count >= 5, bytes[begin + 1] == 9, bytes[begin] == 83 || bytes[begin] == 76,
              let tab = bytes[(begin + 2)...].firstIndex(of: 9),
              let id = Self.simpleName(bytes[(begin + 2)..<tab]) else { return false }
        if bytes[begin] == 83 {
            let sequence = bytes[(tab + 1)...]
            guard !sequence.isEmpty, sequence.allSatisfy(GFADNA.alphabet.contains) else { return false }
            guard segments.count < 1_500_000 else { throw error("Graph exceeds 1,500,000 segments.") }
            try appendSegment(id, String(decoding: sequence, as: UTF8.self), [])
            return true
        }
        guard end - tab >= 9, bytes[tab + 2] == 9, bytes[end - 5] == 9, bytes[end - 3] == 9,
              bytes[end - 2] == 48, bytes[end - 1] == 77,
              let other = Self.simpleName(bytes[(tab + 3)..<(end - 5)]) else { return false }
        let from = bytes[tab + 1], to = bytes[end - 4]
        guard from == 43 || from == 45, to == 43 || to == 45 else { return false }
        guard links.count < 2_500_000 else { throw error("Graph exceeds 2,500,000 links.") }
        links.append(GFALink(from: GFAStep(id: id, reverse: from == 45), to: GFAStep(id: other, reverse: to == 45),
                             overlap: "0M", isJump: false, tags: [], line: line))
        return true
    }

    private static func simpleName(_ bytes: ArraySlice<UInt8>) -> String? {
        guard !bytes.isEmpty, bytes.count <= 4096, bytes.first != 42, bytes.first != 61,
              bytes.allSatisfy({ isNameByte($0) && $0 != 44 }) else { return nil }
        return String(decoding: bytes, as: UTF8.self)
    }

    private func parseSegment(_ fields: [Substring]) throws {
        guard fields.count >= 3 else { throw error("S needs a segment name and bases or *.") }
        guard segments.count < 1_500_000 else { throw error("Graph exceeds 1,500,000 segments.") }
        let id = try name(fields[1])
        let tags = try parseTags(fields.dropFirst(3))
        let sequence = fields[2] == "*" ? nil : String(fields[2])
        if let sequence {
            guard !sequence.isEmpty, sequence.utf8.allSatisfy(GFADNA.alphabet.contains) else {
                throw error("Segment \(id) needs IUPAC DNA bases or *. Check for GFA2 or a non-DNA graph.")
            }
        }
        try appendSegment(id, sequence, tags)
    }

    private func appendSegment(_ id: String, _ sequence: String?, _ tags: [String]) throws {
        var length = sequence.map { Int64($0.utf8.count) }
        for tag in tags where tag.hasPrefix("LN:") {
            guard tag.hasPrefix("LN:i:"), let value = Int64(tag.dropFirst(5)),
                  value >= 0, length == nil || length == value else {
                throw error("Invalid or conflicting LN length on segment \(id).")
            }
            length = value
        }
        if sequence == nil { warn("Line \(line). Segment \(id) has no bases. External UR tags stay offline.") }
        guard !pathNames.contains(id), segmentIndex.updateValue(segments.count, forKey: id) == nil else {
            throw error("Duplicate segment or path name \(id).")
        }
        segments.append(GFASegment(id: id, sequence: sequence, length: length, tags: tags))
    }

    private func parseLink(_ fields: [Substring]) throws {
        guard fields.count >= 6 else { throw error("Link or jump needs two oriented ends and an overlap or distance.") }
        guard links.count < 2_500_000 else { throw error("Graph exceeds 2,500,000 links.") }
        let jump = fields[0] == "J"
        let value = String(fields[5])
        if value != "*" {
            guard jump ? Int64(value) != nil : Self.validCIGAR(value) else {
                throw error("Invalid link overlap or jump distance \(value.prefix(40)).")
            }
        }
        if jump {
            jumps += 1
            warn("Line \(line). A jump indicates a gap. It supplies no adjacent steps.")
        }
        links.append(try GFALink(
            from: oriented(fields[1], fields[2]), to: oriented(fields[3], fields[4]),
            overlap: value, isJump: jump, tags: parseTags(fields.dropFirst(6)), line: line
        ))
    }

    private func parsePath(_ fields: [Substring]) throws {
        let walk = fields[0] == "W"
        let columns = walk ? 7 : 4
        guard fields.count >= columns else { throw error("Incomplete \(fields[0]) record.") }
        guard pending.count < 200_000 else { throw error("Graph exceeds 200,000 paths or walks.") }
        let id: String
        var sample: String?
        var haplotype: String?
        var contig: String?
        var start: Int64? = 0
        var end: Int64?
        if walk {
            if fields[1] == "*" {
                warn("Line \(line). Unnamed W sample. This walk does not contribute a sample ID.")
            } else {
                sample = try name(fields[1])
            }
            guard Self.digits(fields[2]), let phase = UInt64(fields[2]) else {
                throw error("Expected a nonnegative integer W haplotype index.")
            }
            haplotype = String(phase)
            contig = try name(fields[3])
            start = try coordinate(fields[4])
            end = try coordinate(fields[5])
            if let start, let end, start > end { throw error("W start exceeds end.") }
            if start == Int64.max { throw error("W start leaves no representable bases.") }
            id = "\(fields[1])#\(fields[2])#\(fields[3]):\(fields[4])-\(fields[5])"
        } else {
            id = try name(fields[1])
            guard segmentIndex[id] == nil, pathNames.insert(id).inserted else {
                throw error("Duplicate path or segment name \(id).")
            }
            if let delimiter {
                let parts = id.split(separator: Character(delimiter), maxSplits: 3, omittingEmptySubsequences: false)
                if parts.count == 3, !parts[0].isEmpty, Self.digits(parts[1]), !parts[2].isEmpty {
                    sample = String(parts[0])
                    haplotype = String(parts[1])
                    contig = String(parts[2])
                } else {
                    warn("Line \(line). \(id) does not match the chosen PanSN pattern. Sample unknown.")
                }
            }
        }
        var steps = [GFAStep]()
        var jumps = Set<Int>()
        let text = Array(fields[walk ? 6 : 2].utf8)
        var begin = text.startIndex
        while begin < text.endIndex {
            if stepCount.isMultiple(of: 4096) { try Task.checkCancellation() }
            stepCount += 1
            guard stepCount <= Self.maximumSteps else { throw error("Graph exceeds 6,000,000 path steps.") }
            let first = text[begin]
            if walk && first != 60 && first != 62 { throw error("A W step must start with > or <.") }
            let start = walk ? text.index(after: begin) : begin
            var stop = start
            while stop < text.endIndex {
                let b = text[stop]
                if walk {
                    if b == 60 || b == 62 { break }
                } else if (b == 44 || b == 59), stop > start, text[stop - 1] == 43 || text[stop - 1] == 45 {
                    break
                }
                text.formIndex(after: &stop)
            }
            guard stop > start else { throw error("Empty step in \(id).") }
            let last = text.index(before: stop)
            if !walk, text[last] != 43 && text[last] != 45 { throw error("A P step needs + or - in \(id).") }
            let part = text[start..<(walk ? stop : last)]
            guard part.count <= 4096 else { throw error("Segment ID exceeds 4,096 bytes.") }
            let key = String(decoding: part, as: UTF8.self)
            steps.append(GFAStep(id: key, reverse: walk ? first == 60 : text[last] == 45))
            begin = stop
            if !walk && stop < text.endIndex {
                if text[stop] == 59 { jumps.insert(steps.count - 1) }
                text.formIndex(after: &begin)
                if begin == text.endIndex { throw error("Missing final step in \(id).") }
            }
        }
        guard !steps.isEmpty else { throw error("Empty path \(id).") }
        var overlaps = [String]()
        if !walk && fields[3] != "*" {
            let tokens = fields[3].split(separator: ",", maxSplits: steps.count, omittingEmptySubsequences: false)
            guard tokens.count == steps.count - 1 else { throw error("Overlap count differs from step count minus one in \(id).") }
            for (i, token) in tokens.enumerated() {
                let value = String(token)
                let valid = jumps.contains(i)
                    ? value == "." || (value.last == "J" && Int64(value.dropLast()) != nil)
                    : Self.validCIGAR(value)
                guard valid else { throw error("Invalid path overlap or jump in \(id).") }
                overlaps.append(value)
            }
        }
        pending.append(try GFARecord(
            id: id, sample: sample, haplotype: haplotype, contig: contig, start: start, end: end,
            isWalk: walk, steps: steps, jumpAfter: jumps, tags: parseTags(fields.dropFirst(columns)),
            overlaps: overlaps, line: line
        ))
    }

    private func coordinate(_ value: Substring) throws -> Int64? {
        if value == "*" { return nil }
        guard Self.digits(value), let result = Int64(value) else { throw error("Invalid W coordinate.") }
        return result
    }

    private func oriented(_ id: Substring, _ sign: Substring) throws -> GFAStep {
        guard sign == "+" || sign == "-" else { throw error("Expected + or - for link orientation.") }
        return try GFAStep(id: name(id), reverse: sign == "-")
    }

    private static func isNameByte(_ b: UInt8) -> Bool { (33...126).contains(b) }

    private func name(_ value: Substring) throws -> String {
        guard !value.isEmpty, value.utf8.count <= 4096, value.utf8.allSatisfy(Self.isNameByte),
              value.first != "*", value.first != "=", !value.contains("+,"), !value.contains("-,") else {
            throw error("Invalid or oversized GFA name. Use a printable ID of up to 4,096 bytes.")
        }
        return String(value)
    }

    private func parseTags(_ tags: ArraySlice<Substring>) throws -> [String] {
        if tags.isEmpty { return [] }
        tagCount += tags.count
        guard tagCount <= 8_000_000 else { throw error("Graph exceeds tag limits.") }
        var seen = Set<Substring>()
        for tag in tags {
            let parts = tag.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3, parts[0].count == 2, parts[0].first?.isLetter == true,
                  parts[0].last?.isLetter == true || parts[0].last?.isNumber == true,
                  seen.insert(parts[0]).inserted, parts[1].count == 1,
                  "AifZJHB".contains(parts[1]), parts[1] != "i" || Int64(parts[2]) != nil else {
                throw error("Invalid or duplicate GFA tag \(tag.prefix(40)).")
            }
        }
        return tags.map(String.init)
    }

    private static func digits(_ value: Substring) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy { (48...57).contains($0) }
    }

    private static func validCIGAR(_ text: String) -> Bool {
        if text == "0M" { return true }
        var digits = false
        guard !text.isEmpty, text.utf8.count <= 4096 else { return false }
        for byte in text.utf8 {
            if (48...57).contains(byte) { digits = true }
            else if digits && "MIDNSHPX=".utf8.contains(byte) { digits = false }
            else { return false }
        }
        return !digits
    }

    private func error(_ message: String) -> GFAError { GFAError(message, line: line) }

    /// Bound adversarial high-degree repeats and repeated long sequence comparisons.
    func charge(links: Int = 0, bases: Int = 0, line: Int) throws {
        linksChecked += links
        basesChecked += bases
        guard linksChecked <= 120_000_000, basesChecked <= 512 * 1024 * 1024 else {
            throw GFAError("Graph exceeds overlap validation limits. Open a smaller region.", line: line)
        }
    }

    private func warn(_ message: String) {
        warningCount += 1
        if warnings.count < 100 { warnings.append(message) }
        else if warnings.count == 100 { warnings.append("Further warnings omitted. Inspect individual records.") }
    }
}
