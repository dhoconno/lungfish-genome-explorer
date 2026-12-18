// SPDX-License-Identifier: MIT
import Foundation
import LungfishIO
import XCTest

final class PanLocalSharingTests: XCTestCase {
    private typealias Model = PanLocalSharing
    private typealias Copy = Model.Copy
    private let a = Copy(sample: "Oak", phase: 0)
    private let b = Copy(sample: "Oak", phase: 1)
    private let c = Copy(sample: "Pine", phase: 1)
    private let d = Copy(sample: "Elm", phase: 2)

    private func locus(_ bases: Range<Int> = 100..<200, graph: String = "a",
                       reference: String = "ref", contig: String = "chr1") -> Model.Interval {
        .init(graphSHA256: String(repeating: graph, count: 64), reference: reference, contig: contig, bases: bases)
    }

    private func placement(_ copies: [Copy]) -> Model.Placement {
        .resolved(interval: locus(), compatible: copies)
    }

    func testAReadEndCountsOncePerGroupAcrossAllVisitsAndAlternatives() throws {
        var model = try Model(interval: locus(), expectedCopies: [a, b, c, d], memberships: [
            (c, .group("blue")), (b, .group("green")), (a, .group("blue")),
            (c, .group("blue")), (d, .group("unused"))
        ])
        // The input ordinals are the two ends of one pair. The first has
        // multiple local copies, all taking the same route.
        let first = try model.record(ordinal: 0, end: .complete([placement([a, a, c]), placement([c])]))
        XCTAssertEqual(first, .exclusive("blue"))
        let second = try model.record(ordinal: 1, end: .complete([placement([b, b]), placement([c, a, b])]))
        XCTAssertEqual(second, .ambiguous(["blue", "green"]))
        let summary = model.summary
        XCTAssertEqual(summary.ends, 2)
        XCTAssertEqual(summary.exclusive, 1)
        XCTAssertEqual(summary.ambiguous, 1)
        XCTAssertEqual(summary.unresolved, 0)
        XCTAssertEqual(summary.groups.map(\.id), ["blue", "green", "unused"])
        XCTAssertEqual(summary.groups.map(\.copies), [[a, c], [b], [d]])
        XCTAssertEqual(summary.groups.map(\.exclusive), [1, 0, 0])
        XCTAssertEqual(summary.groups.map(\.ambiguous), [1, 1, 0])
        XCTAssertEqual(try JSONDecoder().decode(Model.Summary.self, from: JSONEncoder().encode(summary)), summary)
    }

    func testOneUnknownCandidateOrAlternativeWithholdsAllCredit() throws {
        var model = try Model(interval: locus(), expectedCopies: [a, b], memberships: [
            (a, .group("one")), (b, .group("two"))
        ])
        let good = placement([a])
        let missing = Copy(sample: "absent", phase: 0)
        let cases: [Model.End] = [
            .incomplete, .complete([]), .complete([.unlocalized]), .complete([good, .incomplete]),
            .complete([good, .unlocalized]), .complete([.switching, good]), .complete([good, placement([])]),
            .complete([placement([a, b, c])]), .complete([placement([a, d])]),
            .complete([good, placement([missing])]), .complete([placement([a, missing])]),
            .complete([placement([a, Copy(sample: "Oak", phase: nil)])]),
            .complete([placement([Copy(sample: "Oak", phase: Int(UInt32.max))])])
        ]
        for (i, evidence) in cases.enumerated() {
            XCTAssertEqual(try model.record(ordinal: i, end: evidence), .unresolved)
        }
        XCTAssertEqual(model.summary.ends, cases.count)
        XCTAssertEqual(model.summary.unresolved, cases.count)
        XCTAssertEqual(model.summary.groups.map(\.exclusive), [0, 0])
        XCTAssertEqual(model.summary.groups.map(\.ambiguous), [0, 0])
    }

    func testConflictingOrUnnamedMembershipIsNotRescuedByAnotherRow() throws {
        let conflicts: [(Copy, Model.Membership)] = [
            (a, .group("east")), (a, .group("west")), (a, .group("east")),
            (b, .switching), (b, .group("west")), (c, .group("east")), (c, .uncertain),
            (d, .group(""))
        ]
        for rows in [conflicts, Array(conflicts.reversed())] {
            var model = try Model(interval: locus(), expectedCopies: [a, b, c, d], memberships: rows)
            XCTAssertTrue(model.summary.groups.isEmpty)
            for (i, copy) in [a, b, c, d].enumerated() {
                XCTAssertEqual(try model.record(ordinal: i, end: .complete([placement([copy])])), .unresolved)
            }
        }
    }

    func testMissingPhaseOrUnassignedCopyCannotBecomeAnImplicitSingleton() throws {
        let unknown = [
            Copy(sample: "_gbwt_ref", phase: 0), Copy(sample: "*", phase: 1), Copy(sample: "", phase: 0),
            Copy(sample: "Oak", phase: -1), Copy(sample: "Oak", phase: nil),
            Copy(sample: "Oak", phase: Int(UInt32.max))
        ]
        let rows: [(Copy, Model.Membership)] = unknown.map { ($0, .group("x")) }
        var model = try Model(interval: locus(), expectedCopies: [a, b], memberships: rows + [(a, .group(".")), (b, .group("*"))])
        for (i, copy) in (unknown + [a, b, c]).enumerated() {
            XCTAssertEqual(try model.record(ordinal: i, end: .complete([placement([copy])])), .unresolved)
        }
        XCTAssertEqual(model.summary.unresolved, unknown.count + 3)
        XCTAssertTrue(model.summary.groups.isEmpty)
    }

    func testGraphReferenceContigAndExactIntervalMustAllMatch() throws {
        var model = try Model(interval: locus(), expectedCopies: [a], memberships: [(a, .group("only"))])
        let other = [locus(100..<201), locus(99..<200), locus(200..<300), locus(graph: "b"),
                     locus(reference: "alt"), locus(contig: "chr2")]
        for (i, elsewhere) in other.enumerated() {
            let evidence: Model.End = .complete([placement([a]), .resolved(interval: elsewhere, compatible: [a])])
            XCTAssertEqual(try model.record(ordinal: i, end: evidence), .unresolved)
        }
        XCTAssertEqual(model.summary.exclusive, 0)
        XCTAssertEqual(model.summary.unresolved, other.count)
        for invalid in [locus(0..<0), locus(-1..<5), locus(graph: "z"), locus(reference: ""), locus(contig: "*")] {
            XCTAssertThrowsError(try Model(interval: invalid, expectedCopies: [], memberships: []))
        }
    }

    func testGroupsAreLocalAndCanSplitAtTheNextInterval() throws {
        let next = locus(200..<300)
        var first = try Model(interval: locus(), expectedCopies: [a, b, c], memberships: [
            (a, .group("X")), (b, .group("X")), (c, .group("Z"))
        ])
        var second = try Model(interval: next, expectedCopies: [a, b, c], memberships: [
            (a, .group("X")), (b, .group("Y")), (c, .group("Z"))
        ])
        XCTAssertEqual(try first.record(ordinal: 4, end: .complete([placement([a, b])])), .exclusive("X"))
        let evidence: Model.End = .complete([.resolved(interval: next, compatible: [a, b])])
        XCTAssertEqual(try second.record(ordinal: 5, end: evidence), .ambiguous(["X", "Y"]))
        XCTAssertEqual(second.summary.exclusive, 0)
    }

    func testAllSubsetsOfEightCopiesConserveReadEndCounts() throws {
        let copies = (0..<8).map { Copy(sample: "S", phase: $0) }
        let routes: [Model.Membership] = [
            .group("A"), .group("A"), .group("A"), .group("A"),
            .group("B"), .group("B"), .group("C")
        ]
        var model = try Model(interval: locus(), expectedCopies: Set(copies.prefix(7)),
                              memberships: Array(zip(copies, routes)))
        for mask in 0..<256 {
            let subset = copies.filter { copy in
                guard let phase = copy.phase else { return false }
                return mask & (1 << phase) != 0
            }
            try model.record(ordinal: mask, end: .complete([placement(subset + subset)]))
        }
        // The 15 nonempty A subsets, 3 B subsets and 1 C subset give
        // 19 single-group, 45 + 15 + 3 two-group and 45 all-group cases.
        // The empty set and all sets including the absent eighth copy fail.
        XCTAssertEqual(model.summary.ends, 256)
        XCTAssertEqual(model.summary.exclusive, 19)
        XCTAssertEqual(model.summary.ambiguous, 63)
        XCTAssertEqual(model.summary.uninformative, 45)
        XCTAssertEqual(model.summary.unresolved, 129)
        XCTAssertEqual(model.summary.groups.map(\.exclusive), [15, 3, 1])
        XCTAssertEqual(model.summary.groups.map(\.ambiguous), [60, 48, 18])
    }

    func testOneGroupAndAllCompatibleGroupsHaveNoDiscriminatingEvidence() throws {
        var single = try Model(interval: locus(), expectedCopies: [a, b], memberships: [
            (a, .group("X")), (b, .group("X"))
        ])
        XCTAssertEqual(try single.record(ordinal: 0, end: .complete([placement([a])])), .uninformative)
        XCTAssertEqual(single.summary.groups.map(\.exclusive), [0])
        var several = try Model(interval: locus(), expectedCopies: [a, b, c], memberships: [
            (a, .group("X")), (b, .group("X")), (c, .group("Y"))
        ])
        let all: Model.End = .complete([placement([b]), placement([c])])
        XCTAssertEqual(try several.record(ordinal: 0, end: all), .uninformative)
        XCTAssertEqual(several.summary.groups.map(\.ambiguous), [0, 0])
        XCTAssertEqual(several.summary.uninformative, 1)
    }

    func testIncompletePartitionCannotSupportEvenAWellNamedCandidate() throws {
        let known: [(Copy, Model.Membership)] = [(a, .group("A")), (b, .group("B"))]
        let alternatives: [[(Copy, Model.Membership)]] = [
            [], [(c, .uncertain)], [(c, .switching)], [(c, .group("?"))],
            [(c, .group("C")), (c, .group("A"))], [(c, .group("C")), (d, .group("D"))]
        ]
        for extra in alternatives {
            var model = try Model(interval: locus(), expectedCopies: [a, b, c], memberships: known + extra)
            XCTAssertFalse(model.summary.partitionComplete)
            XCTAssertEqual(try model.record(ordinal: 0, end: .complete([placement([a])])), .unresolved)
            XCTAssertEqual(try model.record(ordinal: 1, end: .complete([placement([a, b])])), .unresolved)
            XCTAssertEqual(model.summary.unresolved, 2)
        }
    }

    func testNoSmallFounderLimitAndDuplicateEndIsRejectedWithoutMutation() throws {
        let copies = (0..<257).map { Copy(sample: "sample\($0)", phase: 0) }
        var model = try Model(interval: locus(), expectedCopies: Set(copies),
                              memberships: copies.map { ($0, .group($0.sample)) })
        let subset = Array(copies.dropLast())
        let expected = subset.map(\.sample).sorted()
        let evidence: Model.End = .complete([placement(subset + subset)])
        XCTAssertEqual(try model.record(ordinal: 5, end: evidence), .ambiguous(expected))
        XCTAssertEqual(model.summary.ambiguous, 1)
        XCTAssertEqual(model.summary.groups.count, 257)
        XCTAssertEqual(model.summary.groups.filter { $0.ambiguous == 1 }.count, 256)
        let snapshot = model.summary
        for index in [5, 4, -1] {
            XCTAssertThrowsError(try model.record(ordinal: index, end: evidence)) { error in
                XCTAssertEqual(error as? Model.InputError, .invalidEndOrder)
            }
        }
        XCTAssertEqual(model.summary, snapshot)
    }
}
