// SPDX-License-Identifier: MIT
import Foundation
import LungfishIO
import XCTest

final class PanGBZSharingTests: XCTestCase {
    func testOppositeStrandRepeatedStepsAndGaps() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".lungfish")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data(#"{"name":"Example"}"#.utf8).write(to: root.appendingPathComponent("metadata.json"))
        let input = try XCTUnwrap(Bundle.module.url(
            forResource: "vg-fragments", withExtension: "gbz", subdirectory: "Resources/Pangenome"
        ))
        let doc = try PangenomeBundle.read(PangenomeBundle.importFile(input, into: root))
        guard case .gbz(let archive) = doc.content else { return XCTFail("Missing GBZ") }
        let track = try XCTUnwrap(archive.tracks.first { $0.contig == "toy" })
        let result = try archive.localSharing(track: track, position: 14, width: 1000)
        XCTAssertEqual(result.range, 11...20)
        XCTAssertEqual(result.panelSize, 4)
        XCTAssertEqual(result.groups, [["opposite#1", "sample#1"], ["ref#0"], ["sample#2"]])
        XCTAssertTrue(result.missing.isEmpty)
        let other = try archive.localSharing(track: track, position: 42, width: 25_000)
        XCTAssertEqual(other.range, 41...44)
        XCTAssertEqual(other.groups, [["ref#0"]])
        XCTAssertEqual(other.missing, ["opposite#1", "sample#1", "sample#2"])
        for base in [10, 21, 40, 45] {
            XCTAssertThrowsError(try archive.localSharing(track: track, position: base, width: 1000))
        }
        XCTAssertThrowsError(try archive.localSharing(track: track, position: 14, width: -1))
        let repeatTrack = try XCTUnwrap(archive.tracks.first { $0.contig == "zeta" })
        XCTAssertThrowsError(try archive.localSharing(track: repeatTrack, position: 1200, width: 1000))
    }

    func testLocalArchiveIfSupplied() throws {
        guard let file = ProcessInfo.processInfo.environment["LGE_TEST_SHARING_BUNDLE"] else {
            throw XCTSkip("Optional local GBZ project test")
        }
        let doc = try PangenomeBundle.read(URL(fileURLWithPath: file))
        guard case .gbz(let archive) = doc.content else { return XCTFail("Missing GBZ") }
        let track = try XCTUnwrap(archive.tracks.max { $0.last - $0.first < $1.last - $1.first })
        for width in [1000, 25_000, 100_000] {
            let start = Date()
            let value = try archive.localSharing(track: track, position: track.first + (track.last-track.first)/2, width: width)
            let labels = value.groups.flatMap { $0 } + value.missing
            XCTAssertEqual(Set(labels).count, value.panelSize)
            XCTAssertEqual(labels.count, value.panelSize)
            XCTAssertLessThanOrEqual(value.range.count, width)
            print("Local DNA \(width) bp, \(value.groups.count) groups, \(value.missing.count) missing of \(value.panelSize), \(Date().timeIntervalSince(start)) s")
        }
    }
}
