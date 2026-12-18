// SPDX-License-Identifier: MIT
import CryptoKit
import Foundation

/// Immutable display bytes copied off the project volume. Validate all offsets,
/// ranges and copy indices before allowing nonthrowing random access. Do not
/// memory-map a user-editable file whose size may change under the reader.
struct PanPileupStorage: Sendable {
    private let data: Data
    let offsets: [UInt32]
    private static var invalid: PanError { PanError("Invalid or inconsistent compact graph alignment index.") }

    static func load(_ file: FileHandle, sha256: String, gaf: String, record: PanReadMappingRecord,
                     graph: GBZGraph, matcher: PanReadMatcher,
                     postings: inout [Int: [Int]]) throws -> Self {
        let size = try file.seekToEnd()
        guard size >= PanPileupWriter.header, size <= PanPileupWriter.maxBytes,
              record.summary.mapped <= min(PanPileupWriter.maxReads, Int(size) / 20) else { throw invalid }
        try file.seek(toOffset: 0)
        var data = Data(capacity: Int(size))
        var hash = SHA256()
        while try autoreleasepool(invoking: {
            try Task.checkCancellation()
            guard let bytes = try file.read(upToCount: 4 << 20), !bytes.isEmpty else { return false }
            guard data.count + bytes.count <= size else { throw invalid }
            hash.update(data: bytes)
            data.append(bytes)
            return true
        }) {}
        let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard digest == sha256 else { throw PanError("The graph alignment index failed the saved checksum.") }
        let header = PanPileupWriter.magic + record.graphSHA256 + gaf
        guard data.count == size, data.starts(with: header.utf8) else { throw invalid }
        var offsets = [UInt32]()
        offsets.reserveCapacity(record.summary.mapped)
        var totals = PanReadEvidence.Totals()
        totals.alignments = record.summary.alignments
        totals.secondary = record.summary.secondary
        totals.unmapped = record.summary.unmapped
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) throws in
            var start = PanPileupWriter.header
            var steps = 0
            while start < raw.count {
                let id = offsets.count
                if id.isMultiple(of: 4096) { try Task.checkCancellation() }
                guard id < record.summary.mapped, raw.count - start >= 20 else { throw invalid }
                let row = Row(raw, start)
                steps += row.count
                guard row.end <= raw.count, row.length > 0, row.nameSize > 0,
                      row.flags < 16, row.flags & 4 != 0 || row.csSize == 0,
                      row.nameSize + row.csSize <= 16 << 20,
                      row.count <= 262_144, steps <= PanPileupWriter.maxSteps else { throw invalid }
                offsets.append(UInt32(start))
                if row.flags & 8 != 0 { totals.clipped += 1 }
                if row.flags & 2 != 0 {
                    guard row.matches == 0 else { throw invalid }
                    totals.unresolved += 1
                } else {
                    guard row.count > 0 else { throw invalid }
                    if row.matches == 0 { totals.partial += 1 }
                    else if row.matches == 1 { totals.single += 1 }
                    else { totals.multiple += 1 }
                }
                var previous = -1
                for i in 0..<row.matches {
                    let copy = row.copy(i)
                    guard copy > previous, copy < matcher.assemblies.count else { throw invalid }
                    if row.matches == 1 { matcher.assemblies[copy].exclusive += 1 }
                    else { matcher.assemblies[copy].shared += 1 }
                    previous = copy
                }
                for i in 0..<row.count {
                    let at = row.nodes + 16 * i
                    let node = row.word(at) >> 1
                    guard node >= graph.minNodeID, node <= graph.maxNodeID,
                          row.word(at + 8) < row.word(at + 12), row.word(at + 12) <= row.word(at + 4) else { throw invalid }
                    if postings[node]?.last != id {
                        guard postings[node] != nil || postings.count < 1_000_000 else { throw invalid }
                        postings[node, default: []].append(id)
                    }
                }
                start = row.end
            }
        }
        guard offsets.count == record.summary.mapped,
              totals.summary(matcher.assemblies.compactMap(\.summary)) == record.summary else { throw invalid }
        return Self(data: data, offsets: offsets)
    }

    private struct Row {
        let raw: UnsafeRawBufferPointer
        let length, nameSize, csSize, count, matches, text, nodes, ids, end: Int
        let mapq, flags: UInt8

        init(_ raw: UnsafeRawBufferPointer, _ at: Int) {
            self.raw = raw
            length = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self)))
            nameSize = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at + 4, as: UInt32.self)))
            csSize = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at + 8, as: UInt32.self)))
            count = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at + 12, as: UInt32.self)))
            mapq = raw[at + 16]
            flags = raw[at + 17]
            matches = Int(UInt16(littleEndian: raw.loadUnaligned(fromByteOffset: at + 18, as: UInt16.self)))
            text = at + 20
            nodes = text + nameSize + csSize
            ids = nodes + count * 16
            end = ids + matches * 2
        }

        func word(_ at: Int) -> Int {
            Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self)))
        }

        func copy(_ i: Int) -> Int {
            Int(UInt16(littleEndian: raw.loadUnaligned(fromByteOffset: ids + i * 2, as: UInt16.self)))
        }
    }

    func read(_ id: Int) -> PanPileupIndex.Read {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let row = Row(raw, Int(offsets[id]))
            let middle = row.text + row.nameSize
            let name = String(decoding: raw[row.text..<middle], as: UTF8.self)
            let cs = row.flags & 4 == 0 ? nil : String(decoding: raw[middle..<row.nodes], as: UTF8.self)
            let matches = row.flags & 2 != 0 ? nil : (0..<row.matches).map(row.copy)
            let nodes = (0..<row.count).map { i in
                let at = row.nodes + 16 * i
                return PanAlignedNode(handle: row.word(at), length: row.word(at + 4),
                                      offsets: row.word(at + 8)..<row.word(at + 12))
            }
            return .init(name: name, mapq: Int(row.mapq), reverse: row.flags & 1 != 0,
                         length: row.length, nodes: nodes, compatible: matches, cs: cs)
        }
    }
}
