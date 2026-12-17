// SPDX-License-Identifier: MIT
import CryptoKit
import Darwin
import Foundation
import zlib

/// Positional reads let the viewer change locus without seeking a shared handle.
/// Validate only the 1 MiB source pages touched by the query. Every BGZF member
/// also has its own gzip CRC. The descriptor stays anchored to the opened file.
final class PanCohortStream {
    struct Offset: Codable, Sendable {
        let block: Int
        let skip: Int
    }

    static let page = 1 << 20
    static let lineLimit = 16 << 20
    let file: FileHandle
    let size: Int
    let hashes: [Data]
    private var base = -1
    private var buffer = [UInt8](repeating: 0, count: page + 65536)
    private var available = 0
    private var plain = [UInt8](repeating: 0, count: 65537)
    private var current = 0
    private var pending = [UInt8]()
    var prefixOnly = false
    private var start = Offset(block: 0, skip: 0)

    init(file: FileHandle, size: Int, hashes: [Data]) {
        self.file = file
        self.size = size
        self.hashes = hashes
    }

    private func fill(_ offset: Int) throws {
        let page = Self.page
        // A member crossing a page boundary reuses its already verified prefix.
        let next = (offset / page) * page
        let extra = offset - next
        let previous = base
        if previous == next, available >= min(size - base, extra + 65536) { return }
        var carried = 0
        if previous >= 0, previous + available > offset {
            carried = previous + available - offset
            buffer.withUnsafeMutableBytes { bytes in
                let p = bytes.baseAddress!
                memmove(p, p + offset - previous, carried)
            }
        }
        base = offset
        available = carried
        let position = offset + carried
        let readFrom = position / page * page
        let length = min(page, size - readFrom)
        let prefix = position - readFrom
        guard length > 0, hashes.indices.contains(readFrom / page) else { throw PanError("Invalid cohort page.") }
        try buffer.withUnsafeMutableBytes { bytes in
            let p = bytes.baseAddress! + carried
            var done = 0
            while done < length {
                let n = Darwin.pread(file.fileDescriptor, p + done, length - done, off_t(readFrom + done))
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw PanError("The VCF is truncated or unavailable.") }
                done += n
            }
            let part = UnsafeRawBufferPointer(start: p, count: length)
            var digest = SHA256()
            digest.update(bufferPointer: part)
            guard Data(digest.finalize()) == hashes[readFrom / page] else {
                throw PanError("The VCF data changed. Import the original file again.")
            }
            if prefix > 0 { memmove(p, p + prefix, length - prefix) }
        }
        available += length - prefix
        if available < min(size - offset, 65536) { try fill(offset) }
    }

    /// The callback sees a borrowed row without LF or CR. Stop on false.
    func rows(from offset: Offset, bgzf: Bool, _ body: (UnsafeRawBufferPointer, Offset) throws -> Bool) throws {
        var block = offset.block
        var skip = offset.skip
        guard block >= 0, block < size, (0...65536).contains(skip) else { throw PanError("Invalid VCF index offset.") }
        start = offset
        while block < size {
            try Task.checkCancellation()
            if base < 0 || base + available - block < min(size - block, 65536) { try fill(block) }
            let local = block - base
            let length: Int
            if bgzf {
                guard available - local >= 18, buffer[local] == 31, buffer[local+1] == 139,
                      buffer[local+2] == 8, buffer[local+3] == 4, buffer[local+10] == 6,
                      buffer[local+11] == 0, buffer[local+12] == 66, buffer[local+13] == 67,
                      buffer[local+14] == 2, buffer[local+15] == 0 else {
                    throw PanError("Use a BGZF-compressed or uncompressed multisample VCF. Ordinary gzip cannot seek to a locus.")
                }
                let n = 1 + Int(buffer[local+16]) + 256 * Int(buffer[local+17])
                guard n >= 26, n <= available - local else { throw PanError("Incomplete BGZF member at byte \(block).") }
                length = try buffer.withUnsafeBytes { input in
                    try plain.withUnsafeMutableBytes { out in
                        var z = z_stream()
                        guard inflateInit2_(&z, 31, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
                            throw PanError("Could not initialize BGZF decoding.")
                        }
                        defer { inflateEnd(&z) }
                        z.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress! + local)
                        z.avail_in = uInt(n)
                        z.next_out = out.bindMemory(to: UInt8.self).baseAddress!
                        z.avail_out = uInt(out.count)
                        guard inflate(&z, Z_FINISH) == Z_STREAM_END, z.total_in == n, z.total_out <= 65536 else {
                            throw PanError("Damaged BGZF member at byte \(block).")
                        }
                        return Int(z.total_out)
                    }
                }
                current = block
                block += n
            } else {
                length = min(65536, size - block)
                plain.withUnsafeMutableBytes { dst in
                    buffer.withUnsafeBytes { src in
                        dst.baseAddress!.copyMemory(from: src.baseAddress! + local, byteCount: length)
                    }
                }
                current = block
                block += length
            }
            guard skip <= length else { throw PanError("Invalid row offset in the cohort index.") }
            let more = try plain.withUnsafeBytes { raw -> Bool in
                let p = raw.baseAddress!
                var i = skip
                while i < length {
                    if pending.isEmpty { start = Offset(block: current, skip: i) }
                    let end = memchr(p + i, 10, length - i).map { UnsafeRawPointer($0) - p } ?? length
                    let part = UnsafeRawBufferPointer(start: p + i, count: end - i)
                    if end == length || !pending.isEmpty {
                        // Structural variant alleles can occupy hundreds of megabytes.
                        // During indexing only the first two tab fields are needed.
                        let cap = prefixOnly ? 8192 : Self.lineLimit + 2
                        pending.append(contentsOf: part.prefix(max(0, cap - pending.count)))
                        if end < length {
                            if pending.last == 13 { pending.removeLast() }
                            if try !pending.withUnsafeBytes({ try body($0, start) }) { return false }
                            pending.removeAll(keepingCapacity: true)
                        }
                    } else {
                        let row = part.last == 13 ? UnsafeRawBufferPointer(rebasing: part.dropLast()) : part
                        if try !body(row, start) { return false }
                    }
                    i = end + 1
                }
                return true
            }
            if !more { return }
            skip = 0
        }
        if !pending.isEmpty { _ = try pending.withUnsafeBytes { try body($0, start) } }
    }
}
