// SPDX-License-Identifier: MIT
import CryptoKit
import Foundation
@testable import LungfishIO
import LungfishTestSupport
import XCTest

final class PanLocalSharingAlignmentTests: XCTestCase {
    private typealias Local = PanLocalSharing

    private func graph() throws -> PanGBZ {
        // The synthetic vg-fragments.gbz fits on a single verified page.
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Resources/Pangenome/vg-fragments.gbz")
        let data = try Data(contentsOf: url)
        let file = try FileHandle(forReadingFrom: url)
        let page = Data(SHA256.hash(data: data))
        let graph = try GBZGraph(file: file, pages: [page])
        let index = try PanGBZ.Index(size: data.count, digest: page.map { String(format: "%02x", $0) }.joined(),
                                    pages: [page], fragments: PanGBZ.build(graph))
        return try PanGBZ(file: file, index: index, opened: graph)
    }

    func testExternalEndAndIntervalAssignmentsConsumeTheOriginalEvidenceStream() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let gbz = try graph()
        let input = area.appendingPathComponent("test.gaf")
        let old = area.appendingPathComponent("standard.tsv")
        let new = area.appendingPathComponent("observed.tsv")
        let rows = """
        @HD\tVN:Z:1.0
        same\t7\t0\t7\t+\t>1>2>4<5\t7\t0\t7\t7\t7\t60\ttp:A:P
        same\t7\t0\t7\t+\t>5<4<2<1\t7\t0\t7\t7\t7\t60\ttp:A:S
        same\t3\t0\t3\t+\t>1>2\t3\t0\t3\t3\t3\t60
        =x%\t2\t0\t2\t+\t>1\t2\t0\t2\t2\t2\t60
        unplaced\t2\t0\t2\t+\t>3\t2\t0\t2\t2\t2\t60
        switch\t1\t0\t1\t+\t>6\t1\t0\t1\t1\t1\t60
        partial\t3\t0\t3\t+\t>1>9\t3\t0\t3\t3\t3\t60
        unknown\t1\t0\t1\t+\t>999\t1\t0\t1\t1\t1\t60
        """
        try Data(rows.utf8).write(to: input)
        let standard = try PanReadEvidence.summarize(gaf: input, gbz: gbz, tsv: old)
        let locus = Local.Interval(graphSHA256: gbz.index.digest, reference: "ref", contig: "toy", bases: 10..<20)
        let ref = Local.Copy(sample: "ref", phase: 0)
        let first = Local.Copy(sample: "sample", phase: 1)
        let second = Local.Copy(sample: "sample", phase: 2)
        let reverse = Local.Copy(sample: "opposite", phase: 1)
        let memberships: [(Local.Copy, Local.Membership)] = [
            (ref, .group("A")), (first, .group("B")), (second, .group("C")), (reverse, .group("B"))
        ]
        let roster: Set<Local.Copy> = [ref, first, second, reverse]
        var tally = try Local(interval: locus, expectedCopies: roster, memberships: memberships)
        // External fixture truth. The first two rows are alternatives for one
        // end. The third belongs to a different end with the same query name.
        let ordinals = [0, 0, 1, 2, 3, 4, 5, 6]
        let assignments: [Local.Assignment] = [
            .resolved(locus), .resolved(locus), .resolved(locus), .resolved(locus),
            .unlocalized, .switching, .resolved(locus), .resolved(locus)
        ]
        var pending = [Local.Placement]()
        var outcomes = [Local.Support]()
        let observed = try PanReadEvidence.summarizeWithAlignments(gaf: input, gbz: gbz, tsv: new) { row in
            let i = row.index
            if i == 1 {
                XCTAssertTrue(row.secondary)
                XCTAssertEqual(row.compatible, [reverse, first])
                XCTAssertEqual(row.walk, ">5<4<2<1")
                XCTAssertEqual(row.pathRange, 0..<7)
            }
            if i == 3 { XCTAssertEqual(row.query, "=x%") }
            if i == 6 { XCTAssertEqual(row.compatible, []) }
            if i == 7 { XCTAssertNil(row.compatible) }
            pending.append(row.placement(assignedTo: assignments[i]))
            if i + 1 == ordinals.count || ordinals[i] != ordinals[i + 1] {
                outcomes.append(try tally.record(ordinal: ordinals[i], end: .complete(pending)))
                pending.removeAll(keepingCapacity: true)
            }
        }
        XCTAssertEqual(standard, observed)
        XCTAssertEqual(try Data(contentsOf: old), try Data(contentsOf: new))
        XCTAssertEqual(outcomes, [.exclusive("B"), .ambiguous(["A", "B"]), .uninformative,
                                  .unresolved, .unresolved, .unresolved, .unresolved])
        XCTAssertEqual(tally.summary.ends, 7)
        XCTAssertEqual(tally.summary.groups.map(\.exclusive), [0, 1, 0])
        XCTAssertEqual(tally.summary.groups.map(\.ambiguous), [1, 1, 0])
    }

    func testWrongGraphCannotReceiveCreditAndObserverFailureCleansUp() throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let gbz = try graph()
        let input = area.appendingPathComponent("one.gaf")
        let output = area.appendingPathComponent("one.tsv")
        try Data("one\t2\t0\t2\t+\t>3\t2\t0\t2\t2\t2\t60".utf8).write(to: input)
        let other = Local.Interval(graphSHA256: String(repeating: "a", count: 64),
                                   reference: "ref", contig: "toy", bases: 10..<20)
        enum Stop: Error { case done }
        XCTAssertThrowsError(try PanReadEvidence.summarizeWithAlignments(gaf: input, gbz: gbz, tsv: output) { row in
            guard case .unlocalized = row.placement(assignedTo: .resolved(other)) else {
                return XCTFail("Accepted a locus from a different graph.")
            }
            throw Stop.done
        }) { XCTAssertTrue($0 is Stop) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }
}
