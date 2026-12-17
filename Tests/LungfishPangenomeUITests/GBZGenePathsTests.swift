// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
@testable import LungfishPangenomeUI
import XCTest

final class GBZGenePathsTests: XCTestCase {
    /// Independently encoded vg fixture with fragment gaps, a repeated step
    /// on the reference, a reverse source walk and a shorter alternative.
    private func query(_ interval: ClosedRange<Int>, contig: String = "toy") throws -> GBZGenePaths {
        let input = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("LungfishIOTests/Resources/Pangenome/vg-fragments.gbz")
        let project = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: project) }
        try Data(#"{"name":"Example"}"#.utf8).write(to: project.appendingPathComponent("metadata.json"))
        let bundle = try PangenomeBundle.importFile(input, into: project)
        let document = try PangenomeBundle.read(bundle)
        guard case .gbz(let archive) = document.content else { throw PanError("Expected a GBZ project.") }
        let track = try XCTUnwrap(archive.tracks.first { $0.contig == contig })
        return try GBZGenePaths.query(archive, track: track, range: interval)
    }

    func testBothDirectionsIncludeReferencesAndShorterWalks() throws {
        let report = try query(13...18)
        XCTAssertEqual(report.leftBase, 12)
        XCTAssertEqual(report.rightBase, 19)
        XCTAssertEqual(report.leftAnchor.label, "1+")
        XCTAssertEqual(report.rightAnchor.label, "5-")
        XCTAssertEqual(report.leftVisits, 4)
        XCTAssertEqual(report.rightVisits, 4)
        XCTAssertEqual(report.spanningVisits, 4)
        XCTAssertEqual(report.distinctSpanningPaths, 4)
        XCTAssertEqual(report.rows.map(\.status), Array(repeating: .spanning, count: 4))
        XCTAssertEqual(report.rows.compactMap(\.baseCount).sorted(), [3, 3, 3, 6])
        XCTAssertEqual(report.rows.compactMap(\.stepCount).sorted(), [4, 4, 4, 6])
        XCTAssertEqual(report.rows.filter(\.isReference).map(\.sample), ["ref"])
        XCTAssertEqual(report.rows.filter(\.reverse).map(\.sample), ["opposite"])
        let reference = try XCTUnwrap(report.rows.first(where: \.isReference))
        XCTAssertEqual(reference.fragment, 10)
        XCTAssertEqual(reference.contig, "toy")
        XCTAssertEqual(reference.baseCount, 6)
        XCTAssertEqual(reference.phase, 0)
        XCTAssertEqual(Set(report.rows.map(\.entry)).count, 4)
    }

    func testInteriorAnchorOffsetsTrimFlankingNodes() throws {
        // Only the first base of segment 1 and the last base of segment 4
        // are flanks. Include their remaining bases in the traversal lengths.
        let report = try query(12...17)
        XCTAssertEqual(report.leftAnchor.label, "1+")
        XCTAssertEqual(report.rightAnchor.label, "4+")
        XCTAssertEqual(report.rows.compactMap(\.baseCount).sorted(), [3, 3, 3, 6])
        XCTAssertEqual(report.rows.compactMap(\.stepCount).sorted(), [3, 3, 3, 5])
    }

    func testUnmatchedFlanksCountVisitsAndNeverInventDistances() throws {
        let rightMissing = try query(13...13)
        XCTAssertEqual(rightMissing.leftVisits, 4)
        XCTAssertEqual(rightMissing.rightVisits, 1)
        XCTAssertEqual(rightMissing.spanningVisits, 1)
        XCTAssertEqual(rightMissing.rows.filter { $0.status == .leftOnly }.count, 3)
        let leftMissing = try query(16...16)
        XCTAssertEqual(leftMissing.leftVisits, 1)
        XCTAssertEqual(leftMissing.rightVisits, 4)
        XCTAssertEqual(leftMissing.spanningVisits, 1)
        XCTAssertEqual(leftMissing.rows.filter { $0.status == .rightOnly }.count, 3)
        for report in [leftMissing, rightMissing] {
            XCTAssertEqual(report.rows.count, report.leftVisits + report.rightVisits - report.spanningVisits)
            XCTAssertEqual(report.rows.compactMap(\.baseCount), [1])
            XCTAssertEqual(report.rows.compactMap(\.stepCount), [3])
            XCTAssertEqual(Set(report.rows.map(\.id)).count, report.rows.count)
        }
    }

    func testRepeatedLeftVisitCannotReuseTheSameRightVisit() throws {
        let report = try query(17...18)
        XCTAssertEqual(report.leftVisits, 4)
        XCTAssertEqual(report.rightVisits, 4)
        XCTAssertEqual(report.spanningVisits, 3)
        XCTAssertEqual(report.rows.count, 5)
        let repeats = report.rows.filter(\.isReference)
        XCTAssertEqual(Set(repeats.map(\.entry)).count, 2)
        XCTAssertEqual(Set(repeats.map(\.pathIndex)).count, 1)
        XCTAssertEqual(Set(repeats.map(\.status)), [.spanning, .repeatAnchor])
        XCTAssertEqual(repeats.compactMap(\.baseCount), [2])
        XCTAssertEqual(report.rows.filter { $0.status == .rightOnly }.map(\.phase), [2])
    }

    func testRejectsAbsentFlankFragmentGapAndAmbiguousReferencePair() {
        XCTAssertThrowsError(try query(11...12))
        XCTAssertThrowsError(try query(43...44))
        XCTAssertThrowsError(try query(20...41))
        XCTAssertThrowsError(try query(14...15))
        XCTAssertThrowsError(try query(14...18))
        XCTAssertThrowsError(try query(1002...1002, contig: "zeta"))
    }
}
