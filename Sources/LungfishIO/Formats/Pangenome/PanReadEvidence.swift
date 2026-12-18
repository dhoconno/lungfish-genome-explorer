// SPDX-License-Identifier: MIT
import Darwin
import Foundation

/// Compatibility of Giraffe placements with the bidirectional GBWT in this GBZ.
/// Units are alignment records. Neither a high MAPQ nor one compatible assembly
/// establishes unique sequence, a unique locus, or a genotype.
package enum PanReadEvidence {
    package struct Assembly: Codable, Sendable, Equatable {
        package let sample: String
        package let phase: Int
        package let exclusive: Int
        package let shared: Int

        /// GBWT reserves UINT32_MAX for an absent phase. Zero is a real label.
        package var reportedPhase: Int? { phase == Int(UInt32.max) ? nil : phase }

        package init(sample: String, phase: Int, exclusive: Int, shared: Int) {
            self.sample = sample
            self.phase = phase
            self.exclusive = exclusive
            self.shared = shared
        }
    }

    package struct Summary: Codable, Sendable, Equatable {
        package let alignments: Int
        package let secondary: Int
        /// All counts below exclude secondary records.
        package let mapped: Int
        package let unmapped: Int
        package let singleAssembly: Int
        package let multipleAssemblies: Int
        package let partial: Int
        package let unresolved: Int
        /// A query subrange or terminal insertion/soft clip on a mapped record.
        /// Overlaps the four mapped categories above.
        package let clipped: Int
        package let assemblies: [Assembly]

        package init(alignments: Int, secondary: Int, mapped: Int, unmapped: Int,
                     singleAssembly: Int, multipleAssemblies: Int, partial: Int,
                     unresolved: Int, clipped: Int, assemblies: [Assembly]) {
            self.alignments = alignments
            self.secondary = secondary
            self.mapped = mapped
            self.unmapped = unmapped
            self.singleAssembly = singleAssembly
            self.multipleAssemblies = multipleAssemblies
            self.partial = partial
            self.unresolved = unresolved
            self.clipped = clipped
            self.assemblies = assemblies
        }
    }

    /// The caller supplies an unpublished, new TSV destination. Process bounded
    /// batches and report the number processed, including secondary placements.
    package static func summarize(gaf: URL, gbz: PanGBZ, tsv: URL,
                                  progress: (Int) -> Void = { _ in }) throws -> Summary {
        try summarizeWithAlignments(gaf: gaf, gbz: gbz, tsv: tsv, progress: progress, observe: nil)
    }

    /// The optional observer sees every placement in original GAF order. Do
    /// not publish derived data unless this entire operation succeeds.
    package static func summarizeWithAlignments(gaf: URL, gbz: PanGBZ, tsv: URL,
                                               progress: (Int) -> Void = { _ in },
                                               observe: ((PanLocalSharing.Alignment) throws -> Void)?) throws -> Summary {
        try summarizeRows(gaf: gaf, gbz: gbz, tsv: tsv, progress: progress, observe: observe, writer: nil).summary
    }

    /// In a new, unpublished result directory write both the evidence table and a
    /// compact pileup in one GBWT pass. A caller supplying a mapped-only stream
    /// must count every omitted primary end and record the same count in mapping.json.
    package static func summarizeIndexed(gaf: URL, gbz: PanGBZ, tsv: URL, pileup: URL,
                                         omittedUnmapped: Int? = nil, progress: (Int) -> Void = { _ in }) throws -> Summary {
        try indexed(gaf: gaf, gbz: gbz, tsv: tsv, pileup: pileup, omittedUnmapped: omittedUnmapped,
                    allowUnindexed: false, progress: progress).summary
    }

    /// A full GAF includes unmapped ends. Keep its complete evidence table and summary
    /// even when the optional viewer index exceeds the bounds of its on-disk format.
    package static func summarizeForMapping(gaf: URL, gbz: PanGBZ, tsv: URL, pileup: URL) throws
        -> (summary: Summary, indexed: Bool) {
        try indexed(gaf: gaf, gbz: gbz, tsv: tsv, pileup: pileup, omittedUnmapped: nil,
                    allowUnindexed: true, progress: { _ in })
    }

    private static func indexed(gaf: URL, gbz: PanGBZ, tsv: URL, pileup: URL, omittedUnmapped: Int?,
                                allowUnindexed: Bool, progress: (Int) -> Void) throws
        -> (summary: Summary, indexed: Bool) {
        let writer = try PanPileupWriter(pileup, omittedUnmapped: omittedUnmapped)
        do {
            return try summarizeRows(gaf: gaf, gbz: gbz, tsv: tsv, progress: progress, observe: nil,
                                     writer: writer, allowUnindexed: allowUnindexed)
        } catch {
            writer.cancel()
            throw error
        }
    }

    private static func summarizeRows(gaf: URL, gbz: PanGBZ, tsv: URL, progress: (Int) -> Void,
                                      observe: ((PanLocalSharing.Alignment) throws -> Void)?,
                                      writer initialWriter: PanPileupWriter?, allowUnindexed: Bool = false) throws
        -> (summary: Summary, indexed: Bool) {
        var writer = initialWriter
        func discardIndex(_ error: PanPileupWriter.CapacityExceeded) throws {
            guard allowUnindexed else { throw error }
            try writer?.discard()
            writer = nil
        }
        try Task.checkCancellation()
        let input = try FileHandle(forReadingFrom: gaf)
        defer { try? input.close() }
        let fd = Darwin.open(tsv.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            let matcher = try PanReadMatcher(graph: gbz.graph)
            var totals = Totals()
            var table = Data(header.utf8)
            var labelBytes = 0
            func writeChunkIfNeeded() throws {
                guard table.count >= 1 << 20 else { return }
                try output.write(contentsOf: table)
                table.removeAll(keepingCapacity: true)
            }
            func emit(_ record: PanReadGAF, _ result: [Int]?) throws {
                if let observe {
                    try observe(PanLocalSharing.Alignment(index: totals.alignments, digest: gbz.index.digest,
                                                         row: record, matches: result, matcher: matcher))
                }
                let status = Status(record: record, matches: result)
                totals.include(record, status: status)
                table.append(contentsOf: record.tsv.utf8)
                let ids = result ?? []
                table.append(contentsOf: "\t\(record.secondary ? 1 : 0)\t\(status.rawValue)\t\(ids.count)\t[".utf8)
                for (i, id) in ids.enumerated() {
                    if i.isMultiple(of: 1024) { try Task.checkCancellation() }
                    if i > 0 { table.append(UInt8(ascii: ",")) }
                    table.append(try matcher.assemblies[id].label(cacheBytes: &labelBytes))
                    if !record.secondary {
                        if ids.count == 1 { matcher.assemblies[id].exclusive += 1 }
                        else { matcher.assemblies[id].shared += 1 }
                    }
                    try writeChunkIfNeeded()
                }
                table.append(contentsOf: "]\n".utf8)
                try writeChunkIfNeeded()
                if totals.alignments.isMultiple(of: 4096) { progress(totals.alignments) }
            }
            // Adjacent IDs often share both GBWT records and sample pages.
            // Bound text, record count and worst-case match IDs separately.
            // The original order is restored before writing or counting.
            let limit = min(65_536, max(1, 2_097_152 / max(1, matcher.assemblies.count)))
            var batch = [PanReadGAF]()
            var bytes = 0
            func flush() throws {
                guard !batch.isEmpty else { return }
                var steps = [[PanAlignedNode]](repeating: [], count: writer == nil ? 0 : batch.count)
                var results = [[Int]?](repeating: nil, count: batch.count)
                let indices = batch.enumerated().map { (row: $0.offset, node: $0.element.searchOrder) }
                for index in indices.sorted(by: { $0.node < $1.node }) {
                    let row = batch[index.row]
                    if writer != nil, row.detail != nil {
                        do {
                            results[index.row] = try matcher.match(row) { steps[index.row] = $0 }
                            continue
                        } catch let limit as PanPileupWriter.CapacityExceeded {
                            try discardIndex(limit)
                        }
                    }
                    results[index.row] = try matcher.match(row)
                }
                for i in batch.indices {
                    do {
                        try writer?.append(row: batch[i], nodes: steps[i], matches: results[i])
                    } catch let limit as PanPileupWriter.CapacityExceeded {
                        try discardIndex(limit)
                    }
                    try emit(batch[i], results[i])
                }
                batch.removeAll(keepingCapacity: true)
                bytes = 0
            }
            try PanReadGAF.read(input, forPileup: writer != nil, includeTSV: true,
                                observeBytes: { writer?.hashGAF($0) }) { record in
                let size = record.tsv.utf8.count + record.walk.utf8.count + (record.detail?.cs?.utf8.count ?? 0)
                if batch.count >= limit || bytes + size > 16 << 20 { try flush() }
                batch.append(record)
                bytes += size
            }
            try flush()
            if let omitted = writer?.omittedUnmapped {
                guard totals.unmapped == 0 else { throw PanError("Expected a mapped-only GAF.") }
                totals.unmapped = omitted
                totals.alignments += omitted
            }
            guard totals.alignments > 0 else { throw PanError("The GAF contains no alignment records.") }
            try output.write(contentsOf: table)
            try output.close()
            try writer?.finish(graph: gbz.index.digest, totals: totals)
            if !totals.alignments.isMultiple(of: 4096) { progress(totals.alignments) }
            try Task.checkCancellation()
            return (totals.summary(matcher.assemblies.compactMap(\.summary)), writer != nil)
        } catch {
            try? output.close()
            try? FileManager.default.removeItem(at: tsv)
            throw error
        }
    }

    private static let header = "query\tquery_length\tquery_start\tquery_end\tstrand\twalk\tpath_length\tpath_start"
        + "\tpath_end\tmatches\tblock_length\tmapq\tsecondary\tstatus\tassembly_count\tassemblies\n"

    enum Status: String {
        case unmapped, singleAssembly, multipleAssemblies, partial, unresolved

        init(record: PanReadGAF, matches: [Int]?) {
            guard record.mapped else { self = .unmapped; return }
            switch matches?.count {
            case nil: self = .unresolved
            case 0: self = .partial
            case 1: self = .singleAssembly
            default: self = .multipleAssemblies
            }
        }
    }

    struct Totals {
        var alignments = 0, secondary = 0, unmapped = 0, clipped = 0
        var single = 0, multiple = 0, partial = 0, unresolved = 0

        mutating func include(_ record: PanReadGAF, status: Status) {
            alignments += 1
            if record.secondary { secondary += 1; return }
            if record.clipped { clipped += 1 }
            switch status {
            case .unmapped: unmapped += 1
            case .singleAssembly: single += 1
            case .multipleAssemblies: multiple += 1
            case .partial: partial += 1
            case .unresolved: unresolved += 1
            }
        }

        func summary(_ assemblies: [Assembly]) -> Summary {
            Summary(alignments: alignments, secondary: secondary,
                    mapped: alignments - secondary - unmapped, unmapped: unmapped,
                    singleAssembly: single, multipleAssemblies: multiple, partial: partial,
                    unresolved: unresolved, clipped: clipped, assemblies: assemblies)
        }
    }
}
