// SPDX-License-Identifier: MIT
import Foundation
@testable import LungfishIO
import LungfishTestSupport
import XCTest

final class PanPileupLocationTests: XCTestCase {
    private func archive(_ folder: URL) throws -> PanGBZ {
        let source = try XCTUnwrap(Bundle.module.url(forResource: "vg-fragments", withExtension: "gbz",
                                                    subdirectory: "Resources/Pangenome"))
        let project = folder.appendingPathComponent("Test.lungfish")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: false)
        try Data("{}".utf8).write(to: project.appendingPathComponent("metadata.json"))
        let bundle = try PangenomeBundle.importFile(source, into: project)
        guard case .gbz(let archive) = try PangenomeBundle.read(bundle).content else {
            throw PanError("Expected GBZ")
        }
        return archive
    }

    private func index(_ nodes: [PanAlignedNode], copies: [Int] = [0]) -> PanPileupIndex {
        PanPileupIndex(copies: [.init(sample: "ref", phase: 0), .init(sample: "sample", phase: 1)],
                       reads: [.init(name: "test", mapq: 60, reverse: true, length: 10,
                                     nodes: nodes, compatible: copies, cs: nil)])
    }

    func testClippedReverseAndSecondFragment() async throws {
        let folder = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(folder) }
        let gbz = try archive(folder)
        // Reference 11...20 follows >1>2>3>2>4<5. Clip one base at each end of <4<2<3.
        let reverse = index([.init(handle: 9, length: 2, offsets: 1..<2),
                             .init(handle: 5, length: 1, offsets: 0..<1),
                             .init(handle: 7, length: 2, offsets: 0..<1)])
        let hits = try await reverse.locations(of: 0, on: 0, archive: gbz)
        XCTAssertEqual(hits.map(\.track.contig), ["toy"])
        XCTAssertEqual(hits.map(\.range), [15...17])
        let fragment = index([.init(handle: 14, length: 2, offsets: 1..<2),
                              .init(handle: 16, length: 2, offsets: 0..<2)])
        let later = try await fragment.locations(of: 0, on: 0, archive: gbz)
        XCTAssertEqual(later.map(\.range), [42...44])
        let bridge = index([.init(handle: 11, length: 2, offsets: 0..<2),
                            .init(handle: 14, length: 2, offsets: 0..<2)])
        let absent = try await bridge.locations(of: 0, on: 0, archive: gbz)
        XCTAssertTrue(absent.isEmpty)
    }

    func testEveryTandemOccurrenceAcrossCheckpoint() async throws {
        let folder = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(folder) }
        let gbz = try archive(folder)
        let tandem = index([18, 20, 18, 20].map { .init(handle: $0, length: 1, offsets: 0..<1) })
        let hits = try await tandem.locations(of: 0, on: 0, archive: gbz)
        XCTAssertEqual(hits.map(\.range), stride(from: 1001, through: 1517, by: 2).map { $0...($0 + 3) })
        XCTAssertTrue(hits.allSatisfy { $0.track.contig == "zeta" })
    }

    func testCopyWithoutCoordinatesCannotBorrowReferencePositions() async throws {
        let folder = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(folder) }
        let gbz = try archive(folder)
        let read = index([.init(handle: 4, length: 1, offsets: 0..<1)], copies: [0, 1])
        let hits = try await read.locations(of: 0, on: 0, archive: gbz)
        XCTAssertEqual(hits.map(\.range), [13...13, 16...16])
        do {
            _ = try await read.locations(of: 0, on: 1, archive: gbz)
            XCTFail("Used another copy's coordinates")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("no indexed coordinate track"))
        }
    }
}
