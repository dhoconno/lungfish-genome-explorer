// SPDX-License-Identifier: MIT

import CryptoKit
import Foundation
import LungfishIO
import XCTest

final class PanGuideIntervalTests: XCTestCase {
    func testCoordinateGuideHonorsBoundariesIdentityAndGaps() throws {
        let project = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".lungfish")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: project) }
        try Data(#"{"name":"Guide"}"#.utf8).write(to: project.appendingPathComponent("metadata.json"))
        let input = try XCTUnwrap(Bundle.module.url(
            forResource: "vg-fragments", withExtension: "gbz", subdirectory: "Resources/Pangenome"
        ))
        let doc = try PangenomeBundle.read(PangenomeBundle.importFile(input, into: project))
        guard case .gbz(let archive) = doc.content else { return XCTFail("Expected a graph") }
        let track = try XCTUnwrap(archive.tracks.first { $0.contig == "toy" })
        let folder = project.appendingPathComponent("Analyses/Coordinate guides/" + doc.digest)
        XCTAssertNil(try archive.guideInterval(in: project, track: track, position: 12))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let key = SHA256.hash(data: Data((track.reference + "\ttoy").utf8)).map { String(format: "%02x", $0) }.joined()
        let file = folder.appendingPathComponent(key + ".json")
        let slice: [String: Any] = ["start": 11, "end": 15, "low": 100, "high": 109, "chromosome": "chrX", "reverse": true]
        func write(_ intervals: [[String: Any]], digest: String) throws {
            let guide: [String: Any] = [
                "version": 1, "reference": track.reference, "contig": track.contig, "name": "Guide",
                "guideSHA256": String(repeating: "a", count: 64), "graphSHA256": digest, "intervals": intervals
            ]
            try JSONSerialization.data(withJSONObject: guide).write(to: file)
        }
        func at(_ pos: Int) throws -> PanGuideInterval? {
            try archive.guideInterval(in: project, track: track, position: pos)
        }
        try write([slice], digest: doc.digest)
        XCTAssertEqual(try at(11)?.name, "Guide")
        XCTAssertNil(try at(11)?.location)
        XCTAssertEqual(try at(12)?.location?.range, 101...109)
        XCTAssertEqual(try at(15)?.location?.reverse, true)
        XCTAssertNil(try at(16)?.location)
        try write([slice, slice], digest: doc.digest)
        XCTAssertThrowsError(try at(12))
        var span = slice
        span["end"] = 43
        try write([span], digest: doc.digest)
        XCTAssertThrowsError(try at(12))
        try write([slice], digest: String(repeating: "0", count: 64))
        XCTAssertThrowsError(try at(12))
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: input)
        XCTAssertThrowsError(try at(12))
    }
}
