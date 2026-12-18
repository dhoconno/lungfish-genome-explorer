// SPDX-License-Identifier: MIT

import CryptoKit
import Darwin
import Foundation

/// Bounded, positional reads. The repository reader opens the descriptor without
/// following symlinks. Holding our own descriptor also survives a caller close.
/// No mmap here: a truncated or disconnected external volume must be throwable.
final class GBZReader {
    private let file: FileHandle
    let length: Int
    private let pages: [Data]?
    private var nextSlot = 0
    private var slots: [Int]
    private var keys: [Int]
    // Allocate only touched pages. Most cursors are local queries while a
    // whole-genome mapping pass may revisit thousands of pages many times.
    private var words: [[UInt64]]

    init(_ source: FileHandle, pages: [Data]?, pageLimit: Int = 64) throws {
        let fd = fcntl(source.fileDescriptor, F_DUPFD_CLOEXEC, 0)
        guard fd >= 0 else { throw PanError("Cannot retain the open GBZ file.") }
        file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size >= 16, info.st_size <= 1 << 40, info.st_size % 8 == 0 else {
            throw PanError("Expected a regular, word-aligned GBZ file up to 1 TiB.")
        }
        length = Int(info.st_size)
        let count = (length + 1048575) >> 20
        if let pages, pages.count != count { throw PanError("GBZ checksum count disagrees with file size.") }
        self.pages = pages
        slots = Array(repeating: -1, count: count)
        keys = Array(repeating: -1, count: min(max(1, pageLimit), count))
        words = Array(repeating: [], count: keys.count)
    }

    func clone(pageLimit: Int = 64) throws -> sending GBZReader {
        let reader = try GBZReader(file, pages: pages, pageLimit: pageLimit)
        guard reader.length == length else { throw PanError("GBZ file size changed.") }
        return reader
    }

    @inline(never)
    private func fetch(_ page: Int) throws -> Int {
        let slot = nextSlot
        nextSlot = (slot + 1) % keys.count
        let start = page << 20
        guard page >= 0, start < length else { throw PanError("GBZ read outside the file.") }
        let wanted = min(length - start, 1048576)
        let fd = file.fileDescriptor
        if keys[slot] >= 0 { slots[keys[slot]] = -1 }
        keys[slot] = -1
        if words[slot].isEmpty { words[slot] = Array(repeating: 0, count: 1 << 17) }
        try words[slot].withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress else { throw PanError("GBZ page allocation failed.") }
            var done = 0
            while done < wanted {
                let n = pread(fd, base + done, wanted - done, off_t(start + done))
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw PanError("GBZ read failed. Check that the file is complete and the volume is connected.") }
                done += n
            }
            if let pages {
                var hash = SHA256()
                hash.update(bufferPointer: UnsafeRawBufferPointer(start: base, count: wanted))
                guard Data(hash.finalize()) == pages[page] else {
                    throw PanError("GBZ source checksum changed. Reimport the original file.")
                }
            }
        }
        keys[slot] = page
        slots[page] = slot
        return slot
    }

    /// Addresses here come from checked vector or byte ranges.
    @inline(__always) func word(_ address: Int) throws -> UInt64 {
        guard address >= 0, address < length else { throw PanError("GBZ read outside the file.") }
        let page = address >> 20
        var slot = slots[page]
        if slot < 0 { slot = try fetch(page) }
        return UInt64(littleEndian: words[slot][(address >> 3) & 131071])
    }

    @inline(__always) func byte(_ address: Int) throws -> Int {
        Int((try word(address) >> ((address & 7) << 3)) & 255)
    }
}

/// Simple-SDS fixed-width words and byte vectors, with byte addresses throughout.
/// https://github.com/jltsiren/simple-sds/blob/main/SERIALIZATION.md
struct GBZCursor {
    let reader: GBZReader
    var at = 0

    mutating func integer(max: Int = 1 << 44) throws -> Int {
        guard at <= reader.length - 8 else { throw PanError("Truncated GBZ header.") }
        let value = try reader.word(at)
        guard value <= max else { throw PanError("GBZ integer exceeds the supported range.") }
        at += 8
        return Int(value)
    }

    mutating func bytes(_ n: Int) throws -> Int {
        guard n >= 0, n <= reader.length - at else { throw PanError("GBZ vector extends past end of file.") }
        let address = at
        at += (n + 7) & ~7
        return address
    }

    mutating func vector() throws -> Range<Int> {
        let count = try integer()
        let start = try bytes(count)
        return start..<(start + count)
    }

    mutating func rawWords(_ bits: Int) throws -> Int {
        let count = try integer()
        guard count == (bits + 63) >> 6 else { throw PanError("Invalid GBZ bit vector.") }
        return try bytes(count * 8)
    }
}

struct GBZPacked: Sendable {
    let count: Int
    let width: Int
    let address: Int
    let mask: UInt64

    init(_ c: inout GBZCursor) throws {
        count = try c.integer(max: 1 << 40)
        width = try c.integer(max: 64)
        guard width > 0 else { throw PanError("Invalid GBZ integer width.") }
        mask = UInt64.max >> (64 - width)
        guard try c.integer() == count * width else { throw PanError("Invalid GBZ integer vector length.") }
        address = try c.rawWords(count * width)
    }

    @inline(__always)
    func get(_ r: GBZReader, _ index: Int) throws -> Int {
        guard index >= 0 && index < count else { throw PanError("GBZ value index out of range.") }
        let bit = index * width
        let word = address + ((bit >> 6) << 3)
        let shift = bit & 63
        var result = try r.word(word) >> shift
        if shift + width > 64 { result |= try r.word(word + 8) << (64 - shift) }
        result &= mask
        guard result <= 1 << 44 else { throw PanError("Invalid GBZ vector value.") }
        return Int(result)
    }
}

/// A cumulative population count per 512 bits. Decode only the needed block
/// during select. The on-disk rank/select options are implementation-specific.
struct GBZBits: Sendable {
    let ones: Int
    let count: Int
    let address: Int
    private let ranks: [UInt32]

    init(_ c: inout GBZCursor) throws {
        ones = try c.integer(max: Int(UInt32.max))
        count = try c.integer(max: 1 << 32)
        address = try c.rawWords(count)
        for _ in 0..<3 {
            let length = try c.integer()
            _ = try c.bytes(length * 8)
        }
        guard ones <= count else { throw PanError("Invalid GBZ population count.") }
        let n = (count + 63) >> 6
        var sum = 0
        var prefix = [UInt32]()
        prefix.reserveCapacity((n + 7) >> 3)
        for i in 0..<n {
            if i & 65535 == 0 { try Task.checkCancellation() }
            if i & 7 == 0 { prefix.append(UInt32(sum)) }
            let word = try c.reader.word(address + i * 8)
            if i + 1 == n, count & 63 != 0, word >> (count & 63) != 0 {
                throw PanError("Nonzero GBZ bit padding.")
            }
            sum += word.nonzeroBitCount
        }
        guard sum == ones else { throw PanError("Inconsistent GBZ population count.") }
        ranks = prefix
    }

    func rankIfSet(_ r: GBZReader, _ i: Int) throws -> Int? {
        guard i >= 0, i < count else { throw PanError("Invalid GBZ record ID.") }
        let word = i >> 6
        let bits = try r.word(address + word * 8)
        let mask: UInt64 = 1 << (i & 63)
        guard bits & mask != 0 else { return nil }
        var rank = Int(ranks[i >> 9]) + (bits & (mask - 1)).nonzeroBitCount
        for j in (word & ~7)..<word { rank += try r.word(address + j * 8).nonzeroBitCount }
        return rank
    }

    func select(_ r: GBZReader, _ i: Int, zero: Bool = false) throws -> Int {
        guard i >= 0, i < (zero ? count - ones : ones) else { throw PanError("Invalid GBZ bit index.") }
        var lo = 0, hi = ranks.count
        while lo + 1 < hi {
            let mid = (lo + hi) >> 1
            let set = Int(ranks[mid])
            if (zero ? mid * 512 - set : set) <= i { lo = mid } else { hi = mid }
        }
        var left = i - (zero ? lo * 512 - Int(ranks[lo]) : Int(ranks[lo]))
        for j in (lo * 8)..<min(lo * 8 + 8, (count + 63) >> 6) {
            var bits = try r.word(address + j * 8)
            if zero { bits = ~bits }
            if left < bits.nonzeroBitCount {
                while left > 0 {
                    bits &= bits - 1
                    left -= 1
                }
                let position = j * 64 + bits.trailingZeroBitCount
                if position < count { return position }
                break
            }
            left -= bits.nonzeroBitCount
        }
        throw PanError("Invalid GBZ select index.")
    }
}

struct GBZSparse: Sendable {
    let length: Int
    let high: GBZBits
    let low: GBZPacked
    var count: Int { low.count }

    init(_ c: inout GBZCursor) throws {
        length = try c.integer(max: 1 << 40)
        high = try GBZBits(&c)
        low = try GBZPacked(&c)
        guard high.ones == low.count,
              high.count - high.ones == (length == 0 ? 0 : ((length - 1) >> low.width) + 1) else {
            throw PanError("Inconsistent GBZ sparse index.")
        }
    }

    func select(_ r: GBZReader, _ i: Int) throws -> Int {
        let upper = try high.select(r, i) - i
        let lower = try low.get(r, i)
        guard upper >= 0, upper <= (length >> low.width) else { throw PanError("Invalid GBZ bucket.") }
        let result = (upper << low.width) | lower
        guard result < length else { throw PanError("GBZ sparse offset out of bounds.") }
        return result
    }

    func range(_ r: GBZReader, _ i: Int, end: Int) throws -> Range<Int> {
        let start = try select(r, i)
        let stop: Int
        if i + 1 == count {
            stop = end
        } else {
            // The high bit for offset i is at i + its bucket number. The
            // next bit usually sits in the same word. Avoid a second binary
            // search, but keep the indexed lookup for long runs of zeros.
            let next = i + (start >> low.width) + 1
            guard next < high.count else { throw PanError("Missing GBZ interval end.") }
            let bits = try r.word(high.address + (next >> 6) * 8) >> (next & 63)
            if bits == 0 {
                stop = try select(r, i + 1)
            } else {
                let upper = (start >> low.width) + bits.trailingZeroBitCount
                guard upper <= length >> low.width else { throw PanError("Invalid GBZ bucket.") }
                stop = (upper << low.width) | (try low.get(r, i + 1))
                guard stop < length else { throw PanError("GBZ sparse offset out of bounds.") }
            }
        }
        guard start <= stop, stop <= end else { throw PanError("Inverted GBZ vector interval.") }
        return start..<stop
    }

    /// Select zeros to isolate a high-bit bucket without searching the entire index.
    func lowerBound(_ r: GBZReader, _ value: Int) throws -> Int {
        if value <= 0 { return 0 }
        if value >= length { return count }
        let bucket = value >> low.width
        let target = value & Int(truncatingIfNeeded: low.mask)
        var begin = bucket == 0 ? 0 : try high.select(r, bucket - 1, zero: true) - bucket + 1
        let end = try high.select(r, bucket, zero: true) - bucket
        guard begin >= 0, begin <= end, end <= count else { throw PanError("Invalid GBZ sparse bucket.") }
        var stop = end
        while begin < stop {
            let mid = (begin + stop) / 2
            if try low.get(r, mid) < target { begin = mid + 1 } else { stop = mid }
        }
        return begin
    }

    func find(_ r: GBZReader, _ value: Int) throws -> Int? {
        let i = try lowerBound(r, value)
        if i < count, try select(r, i) == value { return i }
        return nil
    }
}

struct GBZStrings: Sendable {
    let index: GBZSparse
    let alphabet: [UInt8]
    let data: GBZPacked

    init(_ c: inout GBZCursor) throws {
        index = try GBZSparse(&c)
        let chars = try c.vector()
        guard chars.count <= 256 else { throw PanError("Invalid GBZ alphabet.") }
        var alphabet = [UInt8]()
        for i in chars { alphabet.append(UInt8(try c.reader.byte(i))) }
        self.alphabet = alphabet
        data = try GBZPacked(&c)
    }

    func decode(_ r: GBZReader, _ i: Int, limit: Int) throws -> [UInt8] {
        let range = try index.range(r, i, end: data.count)
        guard range.count <= limit else { throw PanError("GBZ string exceeds the preview limit.") }
        var result = [UInt8]()
        result.reserveCapacity(range.count)
        for j in range {
            if j & 65535 == 0 { try Task.checkCancellation() }
            let code = try data.get(r, j)
            guard code < alphabet.count else { throw PanError("Invalid GBZ alphabet code.") }
            result.append(alphabet[code])
        }
        return result
    }

    func names(_ reader: GBZReader, maxCount: Int) throws -> [String] {
        guard index.count <= maxCount, data.count < 64 << 20 else { throw PanError("GBZ names exceed preview limits.") }
        var values = [String]()
        for i in 0..<index.count {
            let bytes = try decode(reader, i, limit: 65536)
            guard let name = String(bytes: bytes, encoding: .utf8) else { throw PanError("Invalid GBZ UTF-8.") }
            values.append(name)
        }
        return values
    }
}
