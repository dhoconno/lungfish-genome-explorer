// SPDX-License-Identifier: MIT
import Foundation
@testable import LungfishIO
import LungfishTestSupport
import XCTest

/// Synthetic guide toy has AC G TT G CA CT at bases 11...20 and GG CC at
/// 41...44. Both G steps are the same graph node. CT uses the reverse of AG.
final class PanPileupProjectionTests: XCTestCase {
    private typealias Node = PanPileupIndex.Node
    private typealias Read = PanPileupIndex.Read
    private typealias Segment = PanPileupWindow.Segment
    private typealias Edit = PanPileupWindow.Edit

    private func fixture(_ area: URL) throws -> (PanGBZ, PanGBZ.Track) {
        let source = try XCTUnwrap(Bundle.module.url(
            forResource: "vg-fragments", withExtension: "gbz", subdirectory: "Resources/Pangenome"
        ))
        let project = area.appendingPathComponent("Test.lungfish")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: false)
        try Data(#"{"name":"Test"}"#.utf8).write(to: project.appendingPathComponent("metadata.json"))
        let bundle = try PangenomeBundle.importFile(source, into: project)
        guard case .gbz(let archive) = try PangenomeBundle.read(bundle).content else {
            throw PanError("Expected synthetic GBZ.")
        }
        let track = try XCTUnwrap(archive.tracks.first { $0.contig == "toy" })
        return (archive, track)
    }

    private func node(_ id: Int, _ offsets: Range<Int>? = nil) -> Node {
        let length = [2, 6, 9, 10].contains(abs(id)) ? 1 : 2
        let handle = 2 * abs(id) + (id < 0 ? 1 : 0)
        return Node(handle: handle, length: length, offsets: offsets ?? (0..<length))
    }

    private func read(_ nodes: [Node], cs: String? = nil, reverse: Bool = false) -> Read {
        Read(name: "same", mapq: 60, reverse: reverse, length: nodes.reduce(0) { $0 + $1.offsets.count },
             nodes: nodes, compatible: nil, cs: cs)
    }

    func testUniqueRouteResolvesTwoVisitsAndExcludesDeletedBase() async throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let (archive, track) = try fixture(area)
        let walk = [1, 2, 3, 2, 4, -5].map { node($0) }
        let index = PanPileupIndex(copies: [], reads: [
            read(walk, cs: ":2*gt:1-t:3+c:2"),
            read([node(2)]),
            read([node(6)])
        ])
        let page = try await index.project(archive: archive, track: track, range: 11...20)
        XCTAssertEqual(page.sequence, "ACGTTGCACT")
        XCTAssertEqual(page.rows.map(\.id), [0, 1])
        let full = try XCTUnwrap(page.rows.first)
        XCTAssertFalse(full.ambiguous)
        XCTAssertEqual(full.segments, [Segment(bases: 11...14, reverse: false), Segment(bases: 16...20, reverse: false)])
        XCTAssertEqual(full.edits, [Edit(base: 13, label: "T"), Edit(base: 15, label: "-"), Edit(base: 18, label: "+")])
        let repeated = try XCTUnwrap(page.rows.last)
        XCTAssertTrue(repeated.ambiguous)
        XCTAssertEqual(repeated.segments.map(\.bases), [13...13, 16...16])
    }

    func testZoomNeverTurnsARepeatIntoUniqueDepthOrMovesAnAnchoredRead() async throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let (archive, track) = try fixture(area)
        let index = PanPileupIndex(copies: [], reads: [
            read([node(2)]),
            read([node(1), node(2)]),
            read([node(-4), node(-2)])
        ])
        for base in [13, 16] {
            let page = try await index.project(archive: archive, track: track, range: base...base)
            XCTAssertEqual(page.repeatScope, 11...44)
            XCTAssertEqual(page.rows.map(\.id), [0, base == 13 ? 1 : 2])
            XCTAssertEqual(page.rows.map(\.ambiguous), [true, false])
            XCTAssertEqual(page.rows.last?.segments.first?.reverse, base == 16)
        }
    }

    func testOrientationAndPartialOffsetsAreIndependentOfQueryStrand() async throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let (archive, track) = try fixture(area)
        let reverse = [node(5, 1..<2), node(-4, 0..<1)]
        let index = PanPileupIndex(copies: [], reads: [
            read(reverse, cs: "*ga:1"), read(reverse, cs: "*ga:1", reverse: true),
            read([node(4, 1..<2), node(-5, 0..<1)], cs: ":2", reverse: true)
        ])
        let page = try await index.project(archive: archive, track: track, range: 17...20)
        XCTAssertEqual(page.sequence, "CACT")
        XCTAssertEqual(page.rows.map(\.segments), [[Segment(bases: 18...19, reverse: true)],
                                               [Segment(bases: 18...19, reverse: false)],
                                               [Segment(bases: 18...19, reverse: true)]])
        XCTAssertEqual(page.rows.map(\.edits), [[Edit(base: 19, label: "T")], [Edit(base: 19, label: "T")], []])
        let clipped = try await index.project(archive: archive, track: track, range: 17...18)
        XCTAssertEqual(clipped.rows.flatMap(\.segments).map(\.bases), Array(repeating: 18...18, count: 3))
        XCTAssertTrue(clipped.rows.flatMap(\.edits).isEmpty)
    }

    func testGapsAlternativeNodesAndUnsharedStepsDoNotBridge() async throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let (archive, track) = try fixture(area)
        let index = PanPileupIndex(copies: [], reads: [
            read([node(1), node(6), node(4), node(-5)]),
            read([node(-5), node(7)]),
            read([node(4), node(6), node(-5)])
        ])
        let page = try await index.project(archive: archive, track: track, range: 11...44)
        XCTAssertEqual(page.sequence, "ACGTTGCACT" + String(repeating: "-", count: 20) + "GGCC")
        XCTAssertEqual(page.rows.map(\.id), [0, 2, 1])
        XCTAssertEqual(page.rows.map { $0.segments.map(\.bases) }, [
            [11...12, 17...20], [17...18, 19...20], [19...20, 41...42]
        ])
        let gap = try await index.project(archive: archive, track: track, range: 21...40)
        XCTAssertTrue(gap.rows.isEmpty)
    }

    func testSeekOnSparseGuideAndAcrossCheckpoint() async throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let (archive, track) = try fixture(area)
        let tandem = try XCTUnwrap(archive.tracks.first { $0.contig == "zeta" })
        let index = PanPileupIndex(copies: [], reads: [read([node(-8, 0..<1)])])
        let base = try await index.firstCoveredBase(archive: archive, track: track)
        XCTAssertEqual(base, 44)
        let none = try await index.firstCoveredBase(archive: archive, track: tandem)
        XCTAssertNil(none)
        let repeated = PanPileupIndex(copies: [], reads: [read([node(9), node(10)])])
        let page = try await repeated.project(archive: archive, track: tandem, range: 1513...1520)
        XCTAssertEqual(page.sequence, "CTCTCTCT")
        let row = try XCTUnwrap(page.rows.first)
        XCTAssertTrue(row.ambiguous)
        XCTAssertEqual(row.segments.map(\.bases), [1513...1514, 1515...1516, 1517...1518, 1519...1520])
        let wide = try await repeated.project(archive: archive, track: tandem, range: 1001...1520)
        XCTAssertNil(wide.sequence)
        XCTAssertEqual(wide.rows.count, 1)
    }

    func testJumpPrefersCoveredBaseInsteadOfDeletedCenter() async throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let (archive, track) = try fixture(area)
        let index = PanPileupIndex(copies: [], reads: [read([node(7), node(8)], cs: ":1-gc:1")])
        let base = try await index.firstCoveredBase(archive: archive, track: track)
        XCTAssertEqual(base, 41)
        let page = try await index.project(archive: archive, track: track, range: 41...44)
        XCTAssertEqual(page.rows.first?.segments.map(\.bases), [41...41, 44...44])
    }

    func testEditValidationAndSkipping() throws {
        for bad in ["", ":3", "*a", ":1+:", "?", ":2-a", ":9999999999999999999999999999999999"] {
            XCTAssertThrowsError(try PanPileupEdits(bad, span: 2))
        }
        XCTAssertTrue(try PanPileupEdits("+gg=ac+t", span: 2).events.isEmpty)
        let skipped = try PanPileupEdits(":1~gt100ag:1", span: 102)
        XCTAssertEqual(skipped.events.first?.offsets, 1..<101)
        XCTAssertEqual(skipped.overlapping(100..<101).count, 1)
        XCTAssertTrue(skipped.overlapping(101..<102).isEmpty)
    }
}
