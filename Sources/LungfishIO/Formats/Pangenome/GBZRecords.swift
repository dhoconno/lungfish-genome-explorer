// SPDX-License-Identifier: MIT

import Foundation

/// GBZ v1, GBWT v5, GBWTGraph v3 (uncompressed Simple-SDS representation).
/// https://github.com/jltsiren/gbwtgraph/blob/master/SERIALIZATION.md
/// https://github.com/jltsiren/gbwt/blob/master/SERIALIZATION.md
struct GBZIndex: Sendable {
    let records: GBZSparse
    let data: Range<Int>
    let samples: GBZSamples?
    let sequences: GBZStrings
    let offset: Int
    let alphabet: Int
    let sequenceCount: Int
    let endmarker: GBZNode

    static func tags(_ c: inout GBZCursor) throws -> [String: String] {
        let names = try GBZStrings(&c).names(c.reader, maxCount: 8192)
        guard names.count % 2 == 0 else { throw PanError("Odd GBZ tag count.") }
        var tags = [String: String]()
        for i in stride(from: 0, to: names.count, by: 2) {
            let key = names[i].lowercased()
            guard tags.updateValue(names[i + 1], forKey: key) == nil else { throw PanError("Duplicate GBZ tag.") }
        }
        return tags
    }

    static func dictionary(_ c: inout GBZCursor, count: Int) throws -> [String] {
        let names = try GBZStrings(&c).names(c.reader, maxCount: count)
        let order = try GBZPacked(&c)
        guard names.count == count, order.count == count, Set(names).count == count else {
            throw PanError("Invalid GBZ name dictionary.")
        }
        return names
    }

    static func load(_ reader: GBZReader) throws -> (GBZIndex, GBZInfo) {
        var c = GBZCursor(reader: reader)
        guard try c.integer() == 0x1205A4247, try c.integer() == 0 else {
            throw PanError("Expected a version 1 GBZ. Compressed GBZ versions are unsupported.")
        }
        _ = try tags(&c)
        guard try c.integer() == 0x56B376B37 else { throw PanError("Expected GBWT version 5.") }
        let n = try c.integer(max: 2_000_000)
        let size = try c.integer()
        let offset = try c.integer(max: Int(UInt32.max))
        let alphabet = try c.integer(max: Int(UInt32.max))
        guard n > 0, n % 2 == 0, size >= n, alphabet > offset + 1,
              offset & 1 == 1, alphabet & 1 == 0, try c.integer() == 7 else {
            throw PanError("Expected a bidirectional Simple-SDS GBWT with path metadata.")
        }
        let tags = try tags(&c)
        let index = try GBZSparse(&c)
        let data = try c.vector()
        guard index.length == data.count, index.count == alphabet - offset,
              try index.select(reader, 0) == 0 else { throw PanError("Invalid GBWT record index.") }
        let daEnd = try c.integer() * 8 + c.at
        guard daEnd <= reader.length else { throw PanError("Truncated GBWT locate index.") }
        var da: GBZSamples?
        if daEnd > c.at, tags["source"] == "jltsiren/gbwt" {
            da = try GBZSamples(&c, records: index.count, limit: size)
            guard c.at == daEnd else { throw PanError("Invalid GBWT locate index length.") }
        }
        c.at = daEnd
        let metaEnd = try c.integer() * 8 + c.at
        guard metaEnd <= reader.length, try c.integer() == 0x26B375E7A else {
            throw PanError("Missing GBWT metadata v2.")
        }
        let sampleCount = try c.integer(max: n)
        let haplotypes = try c.integer()
        let contigCount = try c.integer(max: n)
        guard try c.integer() == 7, try c.integer() == n / 2 else {
            throw PanError("Expected fully named GBWT path metadata.")
        }
        let names = try c.bytes(n * 8)
        let samples = try dictionary(&c, count: sampleCount)
        let contigs = try dictionary(&c, count: contigCount)
        var paths = [GBZPath]()
        for i in 0..<(n / 2) {
            let ids = try reader.word(names + i * 16)
            let labels = try reader.word(names + i * 16 + 8)
            let sample = Int(ids & 0xffffffff), contig = Int(ids >> 32)
            guard samples.indices.contains(sample), contigs.indices.contains(contig) else {
                throw PanError("Unknown GBWT path sample or contig.")
            }
            paths.append(GBZPath(sample: samples[sample], contig: contigs[contig],
                                 phase: Int(labels & 0xffffffff), start: Int(labels >> 32)))
        }
        guard c.at == metaEnd, try c.integer() == 0x36B3764AF else {
            throw PanError("Invalid GBWTGraph v3 header.")
        }
        let nodeCount = try c.integer(max: (index.count - 1) / 2)
        guard try c.integer() == 2 else { throw PanError("GBZ segment translations are unsupported.") }
        let sequences = try GBZStrings(&c)
        guard sequences.index.count == (index.count - 1) / 2,
              try GBZStrings(&c).index.count == 0, try GBZSparse(&c).count == 0,
              c.at == reader.length else { throw PanError("Invalid GBZ node labels or trailing data.") }
        let bounds = try index.range(reader, 0, end: data.count)
        var code = GBZCode(reader: reader, at: data.lowerBound + bounds.lowerBound, end: data.lowerBound + bounds.upperBound)
        let marker = try code.decode(0, offset: offset, alphabet: alphabet)
        guard marker.visits == n else { throw PanError("Wrong GBWT endmarker size.") }
        let info = GBZInfo(paths: paths, samples: samples, contigs: contigs,
                           references: tags["reference_samples"]?.split(separator: " ").map(String.init) ?? [],
                           nodes: nodeCount, haplotypes: haplotypes, visits: size)
        return (GBZIndex(records: index, data: data, samples: da, sequences: sequences, offset: offset,
                         alphabet: alphabet, sequenceCount: n, endmarker: marker), info)
    }

    func code(_ r: GBZReader, _ handle: Int) throws -> GBZCode {
        guard handle > offset, handle < alphabet else { throw PanError("Invalid GBWT handle.") }
        let bounds = try records.range(r, handle - offset, end: data.count)
        return GBZCode(reader: r, at: data.lowerBound + bounds.lowerBound, end: data.lowerBound + bounds.upperBound)
    }

    func labelIndex(_ handle: Int) throws -> Int {
        guard handle > offset, handle < alphabet else { throw PanError("Invalid GBWT handle.") }
        return (handle - offset - 1) >> 1
    }
}

struct GBZInfo: Sendable {
    let paths: [GBZPath]
    let samples: [String]
    let contigs: [String]
    let references: [String]
    let nodes: Int
    let haplotypes: Int
    let visits: Int
}

/// Optional Simple-SDS locate samples as written by jltsiren/gbwt. The bit mask
/// marks sampled nodes, ranges concatenates those nodes, offsets selects visits.
struct GBZSamples: Sendable {
    let mask: GBZBits
    let ranges: GBZSparse
    let offsets: GBZSparse
    let ids: GBZPacked

    init(_ c: inout GBZCursor, records: Int, limit: Int) throws {
        mask = try GBZBits(&c)
        ranges = try GBZSparse(&c)
        offsets = try GBZSparse(&c)
        ids = try GBZPacked(&c)
        guard mask.count == records, mask.ones == ranges.count, ranges.length == offsets.length,
              ranges.length <= limit, offsets.count == ids.count else { throw PanError("Invalid GBWT locate samples.") }
    }

    func samples(_ r: GBZReader, record: Int, sequenceCount: Int) throws -> [Int: Int] {
        guard let i = try mask.rankIfSet(r, record) else { return [:] }
        let bounds = try ranges.range(r, i, end: ranges.length)
        let first = try offsets.lowerBound(r, bounds.lowerBound)
        let stop = try offsets.lowerBound(r, bounds.upperBound)
        guard first <= stop, stop - first <= 2_000_000 else { throw PanError("Invalid GBWT sample interval.") }
        var results = [Int: Int]()
        for j in first..<stop {
            if j & 4095 == 0 { try Task.checkCancellation() }
            let position = try offsets.select(r, j)
            let id = try ids.get(r, j)
            guard bounds.contains(position), id < sequenceCount,
                  results.updateValue(id, forKey: position - bounds.lowerBound) == nil else {
                throw PanError("Invalid sampled GBWT sequence.")
            }
        }
        return results
    }

    func sample(_ r: GBZReader, _ record: Int, _ offset: Int) throws -> Int? {
        guard let i = try mask.rankIfSet(r, record) else { return nil }
        let bounds = try ranges.range(r, i, end: ranges.length)
        guard offset >= 0 && offset < bounds.count else { throw PanError("GBWT sample offset out of bounds.") }
        guard let j = try offsets.find(r, bounds.lowerBound + offset) else { return nil }
        return try ids.get(r, j)
    }
}

/// Local byte-coded alphabet, edge ranks and run-length encoded BWT body.
struct GBZCode {
    let reader: GBZReader
    var at: Int
    let end: Int

    @inline(__always)
    mutating func byte() throws -> Int {
        guard at < end else { throw PanError("Truncated GBWT record.") }
        defer { at += 1 }
        return try reader.byte(at)
    }

    @inline(__always)
    mutating func value() throws -> Int {
        var digit = try byte()
        var result = digit & 127
        var shift = 7
        while digit & 128 != 0 {
            guard shift < 49 else { throw PanError("Oversized GBWT integer.") }
            digit = try byte()
            result |= (digit & 127) << shift
            shift += 7
        }
        return result
    }

    @inline(__always)
    mutating func run(_ degree: Int) throws -> (Int, Int) {
        if degree >= 255 {
            let edge = try value()
            guard edge < degree else { throw PanError("Invalid GBWT edge code.") }
            return (edge, try value() + 1)
        }
        let code = try byte()
        let threshold = 256 / degree
        let length = code / degree + 1
        guard length <= threshold else { throw PanError("Invalid GBWT run.") }
        return (code % degree, length == threshold ? try value() + length : length)
    }

    mutating func decode(_ handle: Int, offset: Int, alphabet: Int) throws -> GBZNode {
        let degree = try value()
        guard degree <= 2_000_000, degree * 2 <= end - at else { throw PanError("Invalid GBWT degree.") }
        var edges = [GBZEdge]()
        var destination = 0
        for i in 0..<degree {
            let delta = try value()
            destination += delta
            guard (delta > 0 || i == 0), destination == 0 || (destination > offset && destination < alphabet) else {
                throw PanError("Invalid GBWT target.")
            }
            edges.append(GBZEdge(handle: destination, rank: try value(), visits: 0))
        }
        if degree == 0 && at != end { throw PanError("Unexpected data in empty GBWT record.") }
        var visits = 0
        var body = [GBZNode.Run]()
        while at < end {
            if body.count & 4095 == 0 { try Task.checkCancellation() }
            let (i, length) = try run(degree)
            let edge = edges[i]
            guard body.count < 2_000_000, visits + length <= 1 << 44 else {
                throw PanError("GBWT record exceeds the preview limits.")
            }
            body.append(GBZNode.Run(start: visits, handle: edge.handle, rank: edge.rank + edge.visits))
            visits += length
            edges[i].visits += length
        }
        return GBZNode(handle: handle, visits: visits, edges: edges, body: body)
    }

    /// Avoid allocating arrays for ordinary linear records and biallelic splits.
    mutating func next(_ position: GBZPosition, offset: Int, alphabet: Int) throws -> GBZPosition? {
        let original = at
        let degree = try value()
        guard position.offset >= 0, degree > 0 else { throw PanError("Missing GBWT visit.") }
        if degree > 2 {
            at = original
            return try decode(position.handle, offset: offset, alphabet: alphabet).next(position.offset)
        }
        let a = try value(), rankA = try value()
        let b = degree == 2 ? a + (try value()) : 0
        let rankB = degree == 2 ? try value() : 0
        guard a == 0 || (a > offset && a < alphabet),
              degree == 1 || (b > max(offset, a) && b < alphabet) else { throw PanError("Invalid GBWT target.") }
        var seen = 0, seenA = 0, runs = 0
        while at < end {
            let (edge, length) = try run(degree)
            guard seen + length <= 1 << 44, runs < 2_000_000 else { throw PanError("Oversized GBWT record.") }
            if position.offset < seen + length {
                let target = edge == 0 ? a : b
                if target == 0 { return nil }
                let rank = edge == 0 ? rankA + seenA : rankB + seen - seenA
                return GBZPosition(handle: target, offset: rank + position.offset - seen)
            }
            seen += length
            if edge == 0 { seenA += length }
            runs += 1
        }
        throw PanError("Invalid GBWT visit offset.")
    }
}
