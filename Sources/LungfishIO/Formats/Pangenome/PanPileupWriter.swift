// SPDX-License-Identifier: MIT
import CryptoKit
import Darwin
import Foundation

/// LGEPILE1 is a derived, lossless display index in GAF primary-end order.
/// Bytes 0..<136 are magic, graph SHA256 and GAF SHA256 as ASCII. A record
/// holds four little-endian UInt32s (read length, name bytes, cs bytes, step
/// count), MAPQ and flags, UInt16 compatible count, UTF-8 strings, 16-byte
/// steps (handle, length, start, end), then UInt16 indices into sorted copies.
final class PanPileupWriter {
    /// Only this failure permits a complete mapping to continue without a display index.
    struct CapacityExceeded: LocalizedError {
        var errorDescription: String? { "This mapping exceeds the graph alignment viewer's index limits." }
    }

    static let magic = "LGEPILE1"
    static let header = 136
    static let maxBytes = 1 << 30
    static let maxSteps = 20_000_000
    static let maxReads = 10_000_000

    let omittedUnmapped: Int?
    private let url: URL
    private let output: FileHandle
    private var hasher = SHA256()
    private var buffer = Data()
    private var bytes = header
    private var steps = 0
    private var count = 0
    private var distinctNodes = Set<Int>()

    init(_ url: URL, omittedUnmapped: Int?) throws {
        guard (0...Int.max / 8).contains(omittedUnmapped ?? 0) else { throw PanError("Invalid unmapped count.") }
        self.omittedUnmapped = omittedUnmapped
        self.url = url
        let fd = Darwin.open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        buffer = Data(count: Self.header)
    }

    func hashGAF(_ data: Data) { hasher.update(data: data) }

    private func integer<T: FixedWidthInteger>(_ value: T) {
        withUnsafeBytes(of: value.littleEndian) { buffer.append(contentsOf: $0) }
    }

    func append(row: PanReadGAF, nodes: [PanAlignedNode], matches: [Int]?) throws {
        guard let detail = row.detail else { return }
        let ids = matches ?? []
        let name = detail.name.utf8
        let cs = (detail.cs ?? "").utf8
        bytes += 20 + name.count + cs.count + nodes.count * 16 + ids.count * 2
        steps += nodes.count
        count += 1
        guard bytes <= Self.maxBytes, steps <= Self.maxSteps, count <= Self.maxReads,
              UInt32(exactly: detail.length) != nil, ids.count <= Int(UInt16.max),
              ids.last ?? 0 <= Int(UInt16.max) else { throw CapacityExceeded() }
        integer(UInt32(detail.length))
        integer(UInt32(name.count))
        integer(UInt32(cs.count))
        integer(UInt32(nodes.count))
        buffer.append(UInt8(detail.mapq))
        var flags: UInt8 = detail.reverse ? 1 : 0
        if matches == nil { flags |= 2 }
        if detail.cs != nil { flags |= 4 }
        if row.clipped { flags |= 8 }
        buffer.append(flags)
        integer(UInt16(ids.count))
        buffer.append(contentsOf: name)
        buffer.append(contentsOf: cs)
        for node in nodes {
            guard let handle = UInt32(exactly: node.handle), let length = UInt32(exactly: node.length) else {
                throw CapacityExceeded()
            }
            // PanPileupStorage limits its postings dictionary to one million nodes.
            distinctNodes.insert(node.handle >> 1)
            guard distinctNodes.count <= 1_000_000 else { throw CapacityExceeded() }
            integer(handle)
            integer(length)
            integer(UInt32(node.offsets.lowerBound))
            integer(UInt32(node.offsets.upperBound))
        }
        for id in ids { integer(UInt16(id)) }
        if buffer.count >= 1 << 20 {
            try output.write(contentsOf: buffer)
            buffer.removeAll(keepingCapacity: true)
        }
    }

    func finish(graph: String, totals: PanReadEvidence.Totals) throws {
        guard count == totals.alignments - totals.secondary - totals.unmapped else {
            throw PanError("Missing primary alignments in the pileup.")
        }
        try output.write(contentsOf: buffer)
        try output.seek(toOffset: 0)
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        try output.write(contentsOf: Data((Self.magic + graph + digest).utf8))
        try output.close()
    }

    func cancel() {
        try? output.close()
        try? FileManager.default.removeItem(at: url)
    }

    func discard() throws {
        try output.close()
        try FileManager.default.removeItem(at: url)
        buffer.removeAll()
        distinctNodes.removeAll()
    }
}
