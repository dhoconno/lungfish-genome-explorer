// SPDX-License-Identifier: MIT

/// Counts evidence for a supplied partition of phased graph paths at one locus.
/// The caller must resolve the locus and establish local route equivalence.
/// Whole-graph walk matches, mapping quality and names alone cannot do either.
package struct PanLocalSharing: Sendable {
    /// Zero-based, half-open coordinates on one named reference track.
    package struct Interval: Hashable, Codable, Sendable {
        package let graphSHA256: String
        package let reference: String
        package let contig: String
        package let bases: Range<Int>

        package init(graphSHA256: String, reference: String, contig: String, bases: Range<Int>) {
            self.graphSHA256 = graphSHA256
            self.reference = reference
            self.contig = contig
            self.bases = bases
        }
    }

    package struct Copy: Hashable, Codable, Sendable {
        package let sample: String
        package let phase: Int?

        package init(sample: String, phase: Int?) {
            self.sample = sample
            self.phase = phase == Int(UInt32.max) ? nil : phase
        }

        fileprivate var isNamed: Bool {
            guard let phase, (0..<Int(UInt32.max)).contains(phase) else { return false }
            return PanLocalSharing.isLabel(sample) && sample != "_gbwt_ref"
        }
    }

    /// A group ID is meaningful only within the supplied interval. An uncertain
    /// equivalence or phase switch cannot supply a usable group ID.
    package enum Membership: Hashable, Sendable {
        case group(String)
        case uncertain
        case switching
    }

    /// Each placement must have a complete set of locally compatible copies.
    /// Pass uncertain alternatives through instead of dropping them.
    package enum Placement: Sendable {
        case resolved(interval: Interval, compatible: [Copy])
        case unlocalized
        case switching
        case incomplete
    }

    /// Submit all alternatives together. A truncated search is always incomplete.
    package enum End: Sendable {
        case complete([Placement])
        case incomplete
    }

    package enum Support: Equatable, Sendable {
        case exclusive(String)
        case ambiguous([String])
        case uninformative
        case unresolved
    }

    package struct Group: Codable, Equatable, Sendable {
        package let id: String
        package let copies: [Copy]
        package fileprivate(set) var exclusive = 0
        package fileprivate(set) var ambiguous = 0
    }

    package struct Summary: Codable, Equatable, Sendable {
        package let interval: Interval
        package let partitionComplete: Bool
        package fileprivate(set) var exclusive = 0
        package fileprivate(set) var ambiguous = 0
        package fileprivate(set) var uninformative = 0
        package fileprivate(set) var unresolved = 0
        package fileprivate(set) var groups: [Group]
        package var ends: Int { exclusive + ambiguous + uninformative + unresolved }
    }

    package enum InputError: Error, Equatable {
        case invalidInterval
        case invalidEndOrder
    }

    package private(set) var summary: Summary
    private let groupByCopy: [Copy: Int]
    private var lastOrdinal = -1

    private static func isLabel(_ name: String) -> Bool {
        name != "*" && name != "." && name != "?" && name.contains { !$0.isWhitespace }
    }

    /// The independent roster detects entirely missing assignments. Accept rows
    /// instead of a dictionary so conflicting duplicates are detectable. An
    /// incomplete partition cannot establish which groups a read excludes.
    package init(interval: Interval, expectedCopies: Set<Copy>, memberships: [(Copy, Membership)]) throws {
        guard interval.graphSHA256.utf8.count == 64, interval.graphSHA256.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              Self.isLabel(interval.reference), Self.isLabel(interval.contig),
              !interval.bases.isEmpty, interval.bases.lowerBound >= 0 else {
            throw InputError.invalidInterval
        }
        var assignments = [Copy: Membership]()
        for (copy, membership) in memberships {
            if let previous = assignments[copy], previous != membership {
                assignments[copy] = .uncertain
            } else {
                assignments[copy] = membership
            }
        }
        var copies = [String: [Copy]]()
        for (copy, membership) in assignments {
            if copy.isNamed, case .group(let id) = membership, Self.isLabel(id) {
                copies[id, default: []].append(copy)
            }
        }
        let groups = copies.map { id, members in
            Group(id: id, copies: members.sorted {
                if $0.sample != $1.sample { return $0.sample < $1.sample }
                return ($0.phase ?? -1) < ($1.phase ?? -1)
            })
        }.sorted { $0.id < $1.id }
        var lookup = [Copy: Int]()
        for (i, group) in groups.enumerated() {
            for copy in group.copies { lookup[copy] = i }
        }
        groupByCopy = lookup
        let complete = !expectedCopies.isEmpty && assignments.count == lookup.count &&
            expectedCopies == Set(lookup.keys)
        summary = Summary(interval: interval, partitionComplete: complete, groups: groups)
    }

    /// Ordinals identify read ends in the input stream, independently of query
    /// names and placement counts. Each mate needs its own ordinal. Gaps are OK.
    /// Reject duplicate or out-of-order ends without retaining a read-name set.
    @discardableResult
    package mutating func record(ordinal: Int, end: End) throws -> Support {
        guard ordinal > lastOrdinal else { throw InputError.invalidEndOrder }
        lastOrdinal = ordinal
        guard summary.partitionComplete, let indices = compatibleGroups(end) else {
            summary.unresolved += 1
            return .unresolved
        }
        // Even one compatible group excludes nothing in a one-group interval.
        if indices.count == summary.groups.count {
            summary.uninformative += 1
            return .uninformative
        }
        if indices.count == 1, let i = indices.first {
            summary.exclusive += 1
            summary.groups[i].exclusive += 1
            return .exclusive(summary.groups[i].id)
        }
        summary.ambiguous += 1
        for i in indices { summary.groups[i].ambiguous += 1 }
        return .ambiguous(indices.sorted().map { summary.groups[$0].id })
    }

    /// Compute the full union before awarding any credit. One unresolved
    /// alternative could otherwise make a genuinely ambiguous end look exclusive.
    private func compatibleGroups(_ end: End) -> Set<Int>? {
        guard case .complete(let placements) = end, !placements.isEmpty else { return nil }
        var indices = Set<Int>()
        for placement in placements {
            guard case .resolved(let locus, let candidates) = placement,
                  locus == summary.interval, !candidates.isEmpty else { return nil }
            for copy in candidates {
                guard let i = groupByCopy[copy] else { return nil }
                indices.insert(i)
            }
        }
        return indices
    }
}
