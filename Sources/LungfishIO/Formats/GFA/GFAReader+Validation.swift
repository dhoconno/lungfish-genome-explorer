// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation


struct GFARecord {
    var id: String
    let sample: String?
    let haplotype: String?
    let contig: String?
    let start: Int64?
    let end: Int64?
    let isWalk: Bool
    let steps: [GFAStep]
    let jumpAfter: Set<Int>
    let tags: [String]
    let overlaps: [String]
    let line: Int

    func error(_ reason: String) -> GFAError { GFAError("\(id). \(reason)", line: line) }
}

extension GFAReader {
    func buildIncidents() throws {
        incidents = Array(repeating: [], count: segments.count)
        visits = Array(repeating: [], count: segments.count)
        for (i, link) in links.enumerated() {
            if i.isMultiple(of: 4096) { try Task.checkCancellation() }
            guard let a = segmentIndex[link.from.id], let b = segmentIndex[link.to.id] else {
                let missing = segmentIndex[link.from.id] == nil ? link.from.id : link.to.id
                throw GFAError("Missing segment \(missing). Include its S record.", line: link.line)
            }
            incidents[a].append(i)
            if a != b { incidents[b].append(i) }
        }
    }

    func resolve(_ record: GFARecord, index: Int) throws -> GFAPath {
        var length: Int64? = 0
        var issue: String?
        var trim = [Int]()
        trim.reserveCapacity(record.steps.count)
        var ends = [Int64]()
        ends.reserveCapacity(record.steps.count)
        var previous = 0
        for (i, step) in record.steps.enumerated() {
            if i.isMultiple(of: 4096) { try Task.checkCancellation() }
            guard let current = segmentIndex[step.id] else {
                throw record.error("Missing segment \(step.id). Include its S record.")
            }
            let segment = segments[current]
            var overlap = 0
            if i > 0 {
                let jump = record.jumpAfter.contains(i - 1)
                let explicit = record.overlaps.isEmpty ? nil : record.overlaps[i - 1]
                let value = try linkValue(
                    record, at: i, from: previous, to: current, jump: jump, explicit: explicit
                )
                if jump {
                    length = nil
                    let problem = value == nil ? "Jump" : "Jump with conflicting distances"
                    issue = issue ?? record.error("\(problem) before step \(i + 1). Exact sequence unavailable.").message
                } else if let value,
                          let match = try exactOverlap(value, previous: segments[previous], current: segment,
                                                       a: record.steps[i - 1], b: step, line: record.line) {
                    overlap = match
                } else {
                    length = nil
                    issue = issue ?? record.error(
                        "Unknown, conflicting or inexact overlap before step \(i + 1). Exact sequence unavailable."
                    ).message
                }
            }
            trim.append(overlap)
            let offset = length.map { $0 - Int64(overlap) }
            if let offset, let start = record.start, offset.addingReportingOverflow(start).overflow {
                throw record.error("Segment position exceeds Int64.")
            }
            visits[current].append(GFAOccurrence(pathIndex: index, stepIndex: i, offset: offset))
            if segment.sequence == nil {
                issue = issue ?? record.error("Missing bases for \(step.id). Exact sequence unavailable.").message
            }
            if let offset, let count = segment.length {
                let (next, overflow) = offset.addingReportingOverflow(count)
                guard !overflow, offset >= 0 else { throw record.error("Path coordinates exceed Int64.") }
                length = next
                ends.append(next)
            } else {
                length = nil
            }
            previous = current
        }
        if let length, record.isWalk {
            if let start = record.start {
                let (end, overflow) = start.addingReportingOverflow(length)
                guard !overflow, record.end == nil || record.end == end else {
                    throw record.error("W interval does not match walk length \(length).")
                }
            } else if let end = record.end, end < length {
                throw record.error("W end is smaller than walk length \(length).")
            }
        }
        if let length, length > Self.maximumExportLength {
            issue = issue ?? record.error("Path exceeds 256 MiB in-memory FASTA limit.").message
        }
        return GFAPath(
            id: record.id, sample: record.sample, haplotype: record.haplotype, contig: record.contig,
            start: record.start, end: record.end, isWalk: record.isWalk, steps: record.steps,
            jumpAfter: record.jumpAfter, tags: record.tags, length: length, issue: issue, trim: trim, ends: length == nil ? [] : ends
        )
    }

    /// Scan the lower-degree endpoint. A bidirected link also permits the
    /// reverse-complement traversal, with both signs and order reversed.
    private func linkValue(
        _ record: GFARecord, at i: Int, from: Int, to: Int, jump: Bool, explicit: String?
    ) throws -> String? {
        let a = record.steps[i - 1]
        let b = record.steps[i]
        let candidates = incidents[incidents[from].count <= incidents[to].count ? from : to]
        try charge(links: candidates.count, line: record.line)
        var value: String?
        var ambiguous = false
        for (n, index) in candidates.enumerated() {
            if n > 0 && n.isMultiple(of: 4096) { try Task.checkCancellation() }
            let edge = links[index]
            guard jump == edge.isJump,
                  (a == edge.from && b == edge.to) || (a == edge.to.opposite && b == edge.from.opposite) else {
                continue
            }
            if jump {
                guard let explicit, let distance = Int64(explicit.dropLast()),
                      let reported = Int64(edge.overlap), distance != reported else { return nil }
                value = edge.overlap
                continue
            }
            if record.isWalk {
                if edge.overlap == "0M" { return "0M" }
            } else if let explicit {
                if edge.overlap == explicit || edge.overlap == "*" { return explicit }
            }
            if let value, value != edge.overlap { ambiguous = true }
            value = edge.overlap
        }
        guard value != nil else {
            throw record.error("Missing \(jump ? "jump" : "link") from \(a.label) to \(b.label).")
        }
        if jump { return value }
        if record.isWalk { throw record.error("W steps \(a.label) and \(b.label) need a 0M link.") }
        return ambiguous || explicit != nil ? nil : value
    }

    /// M alone does not establish sequence identity. Check the actual oriented
    /// suffix/prefix without materializing the whole reverse complement.
    private func exactOverlap(
        _ value: String, previous: GFASegment, current: GFASegment, a: GFAStep, b: GFAStep, line: Int
    ) throws -> Int? {
        if value == "0M" { return 0 }
        guard value.last == "M" || value.last == "=", let count = Int(value.dropLast()), count >= 0,
              let left = previous.sequence, let right = current.sequence,
              count <= left.utf8.count, count <= right.utf8.count else { return nil }
        try Task.checkCancellation()
        try charge(bases: count, line: line)
        let table = GFADNA.complement
        // Compare in traversal order. Only ASCII DNA passes the reader, so
        // clearing the case bit gives a case-insensitive base comparison.
        let leftStart = a.reverse ? 0 : left.utf8.count - count
        let rightStart = b.reverse ? right.utf8.count - count : 0
        let suffix = Array(left.utf8.dropFirst(leftStart).prefix(count))
        let prefix = Array(right.utf8.dropFirst(rightStart).prefix(count))
        for i in 0..<count {
            if i.isMultiple(of: 262_144) { try Task.checkCancellation() }
            let l = a.reverse ? table[Int(suffix[count - 1 - i])] : suffix[i]
            let r = b.reverse ? table[Int(prefix[count - 1 - i])] : prefix[i]
            if (l & 0xdf) != (r & 0xdf) { return nil }
        }
        return count
    }

    func validateFragments(_ records: [GFARecord]) throws {
        struct Locus: Hashable {
            let sample: String?
            let haplotype: String?
            let contig: String?
        }
        var groups = [Locus: [Int]]()
        for (i, record) in records.enumerated() where record.isWalk && record.sample != nil {
            let locus = Locus(sample: record.sample, haplotype: record.haplotype, contig: record.contig)
            groups[locus, default: []].append(i)
        }
        for group in groups.values where group.count > 1 {
            try Task.checkCancellation()
            let ordered = group.sorted { (records[$0].start ?? -1) < (records[$1].start ?? -1) }
            var previousEnd: Int64 = 0
            for index in ordered {
                let fragment = records[index]
                guard let start = fragment.start, let end = fragment.end else {
                    throw fragment.error("Multiple W fragments of one sequence require explicit bounds.")
                }
                guard start >= previousEnd else { throw fragment.error("Overlapping W fragments.") }
                previousEnd = end
            }
        }
    }
}
