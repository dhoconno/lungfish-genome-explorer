// SPDX-License-Identifier: MIT
import CryptoKit
import Darwin
import Foundation

/// A coordinate-sorted VCF is a projection onto a named reference, never a graph.
/// Store source-order checkpoints instead of a sample-by-site rectangle. Query
/// coordinates describe record starts (POS), not interval or breakend overlap.
package final class PanCohort: Sendable {
    package struct Contig: Codable, Hashable, Sendable {
        package let name: String
        package let first: Int
        package var last: Int
        package var count: Int
    }

    struct Marker: Codable, Sendable {
        let contig: Int
        let pos: Int
        let ordinal: Int
        let location: PanCohortStream.Offset
    }

    struct Index: Codable, Sendable {
        let samples: [String]
        let contigs: [Contig]
        let markers: [Marker]
        let size: Int
        let digest: String
        let pages: [Data]
        let bgzf: Bool
    }

    let file: FileHandle
    let index: Index
    package var samples: [String] { index.samples }
    package var contigs: [Contig] { index.contigs }
    package let count: Int
    package var size: Int { index.size }

    static func recognizes(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        return [".vcf", ".msvcf", ".vcf.gz", ".vcf.bgz", ".msvcf.gz", ".msvcf.bgz"].contains { name.hasSuffix($0) }
    }

    init(file: FileHandle, index: Index) throws {
        var st = stat()
        guard Darwin.fstat(file.fileDescriptor, &st) == 0, st.st_mode & S_IFMT == S_IFREG,
              index.size > 0, index.size == st.st_size, index.size <= 256 << 30,
              index.pages.count == 1 + (index.size - 1) / PanCohortStream.page,
              index.pages.allSatisfy({ $0.count == 32 }),
              !index.samples.isEmpty, index.samples.count <= 20000,
              Set(index.samples).count == index.samples.count,
              !index.contigs.isEmpty, index.contigs.count <= 100000,
              Set(index.contigs.map(\.name)).count == index.contigs.count,
              !index.markers.isEmpty else { throw PanError("Missing or inconsistent cohort data. Reimport the VCF.") }
        var n = 0
        var marker = 0
        for (i, c) in index.contigs.enumerated() {
            guard c.count > 0, c.count <= 1_000_000_000 - n, c.first > 0, c.first <= c.last, c.last <= Int(Int32.max) else {
                throw PanError("Invalid contig extent in cohort index.")
            }
            var last = c.first
            for j in stride(from: 0, to: c.count, by: 2048) {
                guard marker < index.markers.count else { throw PanError("Incomplete cohort index.") }
                let m = index.markers[marker]
                guard m.contig == i, m.pos >= last, m.pos <= c.last, m.ordinal == n + j + 1,
                      j != 0 || m.pos == c.first, (0..<index.size).contains(m.location.block),
                      (0..<65536).contains(m.location.skip) else { throw PanError("Invalid VCF checkpoint.") }
                marker += 1
                last = m.pos
            }
            n += c.count
        }
        guard marker == index.markers.count else { throw PanError("Unexpected extra VCF checkpoints.") }
        self.file = file
        self.index = index
        count = n
    }

    private static func coordinate(_ row: UnsafeRawBufferPointer) throws -> (String, Int) {
        guard let base = row.baseAddress, let tab = memchr(base, 9, min(row.count, 4097)) else {
            throw PanError("Expected a tab after the VCF contig name.")
        }
        let k = UnsafeRawPointer(tab) - base
        guard k > 0, let name = String(bytes: row.prefix(k), encoding: .utf8), name != ".", !name.hasPrefix("#") else {
            throw PanError("Malformed VCF chromosome.")
        }
        var pos = 0
        for j in (k + 1)..<min(k + 12, row.count) {
            if row[j] == 9, pos > 0, pos <= Int(Int32.max) { return (name, pos) }
            guard (48...57).contains(row[j]) else { break }
            pos = pos * 10 + Int(row[j] - 48)
        }
        throw PanError("Use one-based VCF positions from 1 through 2147483647.")
    }

    /// Validate all record coordinates, order, structure of the header and block
    /// integrity on import. Parse and validate the sample fields of requested sites on demand.
    static func build(_ file: FileHandle, size: Int, digest: String, pages: [Data], bgzf: Bool) throws -> PanCohort {
        var names = [String]()
        var contigs = [Contig]()
        var seen = Set<String>()
        var markers = [Marker]()
        var count = 0
        var version = false
        let stream = PanCohortStream(file: file, size: size, hashes: pages)
        try stream.rows(from: .init(block: 0, skip: 0), bgzf: bgzf) { row, offset in
            if names.isEmpty {
                guard row.first == 35, let line = String(bytes: row, encoding: .utf8) else {
                    throw PanError("Expected a VCF 4.x header and #CHROM sample columns.")
                }
                if !version {
                    guard line.hasPrefix("##fileformat=VCFv4.") else { throw PanError("Expected VCF 4.x.") }
                    version = true
                }
                if line.lowercased().hasPrefix("##spvcf") {
                    throw PanError("Expand sparse spVCF to a standard multisample VCF before import.")
                }
                if line.hasPrefix("##") { return true }
                let fields = line.split(separator: "\t", maxSplits: 20009, omittingEmptySubsequences: false)
                let header = "#CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\tFORMAT"
                guard fields.count > 9, fields.count <= 20009, fields.prefix(9).joined(separator: "\t") == header else {
                    throw PanError("Use a VCF with FORMAT and 1 to 20,000 sample columns.")
                }
                names = fields.dropFirst(9).map(String.init)
                guard names.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 4096 && !$0.contains(where: \.isWhitespace) }),
                      Set(names).count == names.count else { throw PanError("Use distinct, nonempty VCF sample names.") }
                return true
            }
            let (name, pos) = try coordinate(row)
            if contigs.last?.name != name {
                guard contigs.count < 100000, seen.insert(name).inserted,
                      !name.contains(where: \.isWhitespace) else { throw PanError("Keep each VCF contig together and check its name.") }
                contigs.append(Contig(name: name, first: pos, last: pos, count: 0))
            }
            let i = contigs.count - 1
            guard pos >= contigs[i].last else { throw PanError("Sort VCF records by position. Out of order at \(name) \(pos).") }
            if contigs[i].count.isMultiple(of: 2048) {
                markers.append(Marker(contig: i, pos: pos, ordinal: count + 1, location: offset))
            }
            if count == 0 {
                guard let line = String(bytes: row, encoding: .utf8) else { throw PanError("VCF text must be UTF-8.") }
                _ = try Site(line: line, ordinal: 1, sampleCount: names.count)
            }
            stream.prefixOnly = true
            contigs[i].last = pos
            contigs[i].count += 1
            count += 1
            guard count <= 1_000_000_000 else { throw PanError("This cohort exceeds one billion sites.") }
            return true
        }
        guard count > 0 else { throw PanError("The VCF has no variant records.") }
        return try PanCohort(file: file, index: Index(samples: names, contigs: contigs, markers: markers,
                                                     size: size, digest: digest, pages: pages, bgzf: bgzf))
    }

    package func query(contig: String, start: Int, end: Int, limit: Int) throws -> [Site] {
        try Task.checkCancellation()
        guard let id = contigs.firstIndex(where: { $0.name == contig }),
              start > 0, end >= start, (1...1001).contains(limit) else {
            throw PanError("Choose a known contig and a one-based interval, with up to 1,001 records.")
        }
        if end < contigs[id].first || start > contigs[id].last { return [] }
        var low = 0, high = index.markers.count
        while low < high {
            let mid = (low + high) / 2
            let m = index.markers[mid]
            // Strict inequality keeps duplicate POS values across a checkpoint.
            if m.contig < id || (m.contig == id && m.pos < start) { low = mid + 1 } else { high = mid }
        }
        let marker = index.markers[low > 0 && index.markers[low-1].contig == id ? low - 1 : low]
        var ordinal = marker.ordinal
        var results = [Site]()
        var bytes = 0
        let stream = PanCohortStream(file: file, size: size, hashes: index.pages)
        try stream.rows(from: marker.location, bgzf: index.bgzf) { row, _ in
            let (name, pos) = try Self.coordinate(row)
            if ordinal == marker.ordinal && (pos != marker.pos || name != contig) {
                throw PanError("The VCF checkpoint does not match its source.")
            }
            guard name == contig, pos <= end else { return false }
            if pos >= start {
                guard row.count <= PanCohortStream.lineLimit else {
                    throw PanError("VCF record at \(name) \(pos) exceeds 16 MiB. Try a neighboring interval.")
                }
                bytes += row.count
                guard bytes <= 32 << 20, (results.count + 1) * samples.count <= 2_000_000 else {
                    throw PanError("Too many calls to display together. Reduce the interval.")
                }
                guard let text = String(bytes: row, encoding: .utf8) else { throw PanError("Invalid text at \(name) \(pos).") }
                results.append(try Site(line: text, ordinal: ordinal, sampleCount: samples.count))
            }
            ordinal += 1
            return results.count < limit
        }
        return results
    }
}
