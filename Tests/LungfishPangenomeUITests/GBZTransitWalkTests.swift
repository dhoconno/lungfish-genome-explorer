// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
@testable import LungfishPangenomeUI
import XCTest

final class GBZTransitWalkTests: XCTestCase {
    private func fixture() throws -> (PanGBZ, URL) {
        let input = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("LungfishIOTests/Resources/Pangenome/vg-fragments.gbz")
        let project = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: false)
        do {
            try Data(#"{"name":"Fixture"}"#.utf8).write(to: project.appendingPathComponent("metadata.json"))
            let bundle = try PangenomeBundle.importFile(input, into: project)
            let document = try PangenomeBundle.read(bundle)
            guard case .gbz(let archive) = document.content else { throw PanError("Expected a GBZ fixture.") }
            return (archive, project)
        } catch {
            try? FileManager.default.removeItem(at: project)
            throw error
        }
    }

    func testSignedExamplesReplayTheOriginalArchiveWithoutChangingPaths() throws {
        let (archive, project) = try fixture()
        defer { try? FileManager.default.removeItem(at: project) }
        let track = try XCTUnwrap(archive.tracks.first { $0.contig == "toy" })
        let walk = try GBZTransitWalk.query(archive, track: track, range: 11...20)
        XCTAssertEqual(walk.leftVisits, 4)
        XCTAssertEqual(walk.rightVisits, 4)
        XCTAssertEqual(walk.attempted, 3)
        XCTAssertEqual(walk.lines.count, 4)
        XCTAssertEqual(walk.lines.first?.sample, "ref")
        XCTAssertEqual(walk.lines.first?.fragment, 10)
        XCTAssertEqual(walk.lines.filter(\.isReference).count, 1)
        XCTAssertEqual(walk.lines.filter(\.reverse).map(\.sample), ["opposite"])
        XCTAssertEqual(walk.lines.map(\.baseCount).sorted(), [7, 7, 7, 10])
        XCTAssertEqual(Set(walk.lines.prefix(3).map(\.steps)).count, 3)
        XCTAssertEqual(Set(walk.lines.map(\.pathIndex)).count, 4)
        for line in walk.lines {
            var cursor = line.entry
            XCTAssertEqual(try archive.graph.locate(cursor), 2 * line.pathIndex + (line.reverse ? 1 : 0))
            XCTAssertEqual(line.steps.count, line.lengths.count)
            for (ordinal, step) in line.steps.enumerated() {
                XCTAssertEqual(cursor.handle >> 1, Int(step.id))
                XCTAssertEqual(cursor.handle & 1 == 1, step.reverse)
                let visit = try archive.graph.advance(cursor)
                XCTAssertEqual(visit.length, line.lengths[ordinal])
                if ordinal < line.steps.count - 1 { cursor = try XCTUnwrap(visit.next) }
            }
        }
    }

    func testClippingPreservesWholeStepLengthsAndExactBaseCounts() throws {
        let (archive, project) = try fixture()
        defer { try? FileManager.default.removeItem(at: project) }
        let track = try XCTUnwrap(archive.tracks.first { $0.contig == "toy" })
        let walk = try GBZTransitWalk.query(archive, track: track, range: 12...19)
        let reference = try XCTUnwrap(walk.lines.first)
        XCTAssertEqual(reference.steps.map(\.label), ["1+", "2+", "3+", "2+", "4+", "5-"])
        XCTAssertEqual(reference.lengths, [2, 1, 2, 1, 2, 2])
        XCTAssertEqual(walk.lines.map(\.baseCount).sorted(), [5, 5, 5, 8])
        XCTAssertTrue(walk.lines.allSatisfy { $0.firstTrim == 1 && $0.lastTrim == 1 })
        let single = try GBZTransitWalk.query(archive, track: track, range: 12...12)
        XCTAssertEqual(single.lines.count, 4)
        for line in single.lines {
            XCTAssertEqual(line.steps.map(\.label), ["1+"])
            XCTAssertEqual(line.lengths, [2])
            XCTAssertEqual(line.firstTrim, 1)
            XCTAssertEqual(line.lastTrim, 0)
            XCTAssertEqual(line.baseCount, 1)
        }
    }

    func testReferenceRepeatsRemainExactAcrossCheckpointWithoutGuessingAlternatives() throws {
        let (archive, project) = try fixture()
        defer { try? FileManager.default.removeItem(at: project) }
        let track = try XCTUnwrap(archive.tracks.first { $0.contig == "zeta" })
        let walk = try GBZTransitWalk.query(archive, track: track, range: 1001...1520)
        XCTAssertEqual(walk.lines.count, 1)
        XCTAssertEqual(walk.lines.first?.steps.count, 520)
        XCTAssertEqual(walk.lines.first?.baseCount, 520)
        XCTAssertNotNil(walk.reason)
        XCTAssertEqual(walk.attempted, 0)
        let end = try GBZTransitWalk.query(archive, track: track, range: 1513...1520)
        XCTAssertEqual(end.lines.first?.steps.count, 8)
        XCTAssertNotEqual(end.lines.first?.entry, walk.lines.first?.entry)
    }

    func testNeverJoinsFragmentsOrClipsAnInvalidRequest() throws {
        let (archive, project) = try fixture()
        defer { try? FileManager.default.removeItem(at: project) }
        let track = try XCTUnwrap(archive.tracks.first { $0.contig == "toy" })
        for range in [11...44, 21...22, 10...14, 41...45] {
            XCTAssertThrowsError(try GBZTransitWalk.query(archive, track: track, range: range))
        }
        let second = try GBZTransitWalk.query(archive, track: track, range: 41...44)
        XCTAssertEqual(second.lines.first?.fragment, 40)
        XCTAssertEqual(second.lines.first?.steps.map(\.label), ["7+", "8+"])
        XCTAssertNotNil(second.reason)
    }
}
