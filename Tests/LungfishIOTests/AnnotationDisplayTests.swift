// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
@testable import LungfishIO
import LungfishTestSupport
import XCTest

final class AnnotationDisplayTests: XCTestCase {
    private func withDatabase(_ bed: String, check: (AnnotationDatabase) throws -> Void) throws {
        let root = try TestTempDirectory.make(prefix: "complete-density")
        defer { TestTempDirectory.cleanup(root) }
        let source = root.appendingPathComponent("test.bed")
        let database = root.appendingPathComponent("annotations.db")
        try Data(bed.utf8).write(to: source)
        _ = try AnnotationDatabase.createFromBED(bedURL: source, outputURL: database)
        try check(AnnotationDatabase(url: database))
    }

    func testFullChromosomeAndZoomPastFirstFiftyThousandRows() throws {
        var input = ""
        for i in 0..<50_000 {
            input += "chr6\t\(i)\t\(i + 1)\tnear\(i)\t0\t+\n"
        }
        input += "chr6\t999990\t1000000\tdistal\t0\t-\n"
        try withDatabase(input) { db in
            let source = DisplaySource(id: "models", database: db, names: ["chr6", "6", "chr6"])
            let whole = GenomicRegion(chromosome: "chr6", start: 0, end: 1_000_000)
            let request = AnnotationDensityRequest(binCount: 10, sequenceLength: whole.length)
            let overview = try DisplaySource.load([source], region: whole, expandedRegion: whole,
                                                  request: request, detailLimit: 50_000)
            let track = try XCTUnwrap(overview.density?.first)
            XCTAssertEqual(track.count, 50_001)
            XCTAssertEqual(track.bins, [50_000, 0, 0, 0, 0, 0, 0, 0, 0, 1])
            XCTAssertTrue(overview.annotations.isEmpty)
            let distal = GenomicRegion(chromosome: "chr6", start: 999_995, end: 1_000_000)
            let zoom = try DisplaySource.load([source], region: distal, expandedRegion: whole,
                                              request: request, detailLimit: 50_000)
            XCTAssertNil(zoom.density)
            XCTAssertEqual(zoom.region, distal)
            XCTAssertEqual(zoom.annotations.map(\.name), ["distal"])
            XCTAssertEqual(zoom.annotations.first?.qualifiers["annotation_db_track_id"]?.values.first, "models")
        }
    }

    func testHalfOpenBoundariesAndFiltersInDensity() throws {
        let input = [
            "chr1\t0\t20\tNear\t0\t+\t0\t20\t0\t1\t20\t0\tgene",
            "chr1\t10\t40\tWide\t0\t+\t10\t40\t0\t1\t30\t0\tgene",
            "chr1\t40\t41\tLast\t0\t-\t40\t41\t0\t1\t1\t0\tCDS",
            "chr1\t50\t60\tExcluded\t0\t+",
            "chr2\t40\t41\tOther\t0\t+"
        ].joined(separator: "\n") + "\n"
        try withDatabase(input) { db in
            let interval = GenomicRegion(chromosome: "chr1", start: 10, end: 50)
            func plot(types: Set<AnnotationType>? = nil, keys: Set<String>? = nil,
                      hidden: Set<String> = [], text: String = "") throws -> AnnotationDensityTrack {
                try db.annotationDensity(
                    trackID: "T", chromosomes: ["chr1","chr1"], region: interval,
                    request: AnnotationDensityRequest(binCount: 4, sequenceLength: 60, types: types,
                                                      localKeys: keys, hiddenTrackIDs: hidden, filterText: text)
                )
            }
            let all = try plot()
            XCTAssertEqual(all.bins, [2, 1, 1, 1])
            XCTAssertEqual(all.count, 3)
            XCTAssertEqual(all.dominant.first ?? nil, .gene)
            XCTAssertEqual(try plot(types: [.gene]).bins, [2, 1, 1, 0])
            XCTAssertEqual(try plot(text: "lAsT").bins, [0, 0, 0, 1])
            XCTAssertEqual(try plot(hidden: ["T"]).count, 0)
            XCTAssertEqual(try plot(keys: []).count, 0)
            let row = try XCTUnwrap(db.queryByRegion(chromosome: "chr1", start: 40, end: 41).first?.rowID)
            XCTAssertEqual(try plot(keys: ["T:\(row)"]).bins, [0, 0, 0, 1])
        }
    }

    func testExactLimitUsesDetailAndCombinedOverflowKeepsAllTracks() throws {
        try withDatabase("chr1\t5\t15\tA\t0\t+\nchr1\t20\t25\tB\t0\t+\n") { db in
            let tracks = ["alpha", "beta"].map { DisplaySource(id: $0, database: db, names: ["chr1"]) }
            let whole = GenomicRegion(chromosome: "chr1", start: 0, end: 30)
            let request = AnnotationDensityRequest(binCount: 3, sequenceLength: 30)
            let full = try DisplaySource.load(tracks, region: whole, expandedRegion: whole, request: request, detailLimit: 4)
            XCTAssertNil(full.density)
            XCTAssertEqual(full.annotations.count, 4)
            let dense = try DisplaySource.load(tracks, region: whole, expandedRegion: whole, request: request, detailLimit: 3)
            XCTAssertEqual(dense.density?.map(\.id), ["alpha","beta"])
            XCTAssertEqual(dense.density?.map(\.bins), [[1, 1, 1], [1, 1, 1]])
        }
    }
}
