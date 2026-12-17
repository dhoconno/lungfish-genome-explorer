// SPDX-License-Identifier: MIT

import CryptoKit
import Foundation
import LungfishIO
import LungfishTestSupport
import XCTest

final class GBZGraphTests: XCTestCase {
    private func open(_ bytes: Data, pages: [Data]? = nil) throws -> GBZGraph {
        let folder = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(folder) }
        let url = folder.appendingPathComponent("fixture.gbz")
        try bytes.write(to: url)
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try GBZGraph(file: file, pages: pages)
    }

    func testSourceOrderReverseOrderAndSamples() throws {
        let bytes = Self.fixture()
        let graph = try open(bytes, pages: [Data(SHA256.hash(data: bytes))])
        let cursor = try graph.cursor()
        XCTAssertEqual(graph.references, ["ref"])
        XCTAssertEqual(graph.paths.count, 1)
        XCTAssertEqual(graph.paths.first?.contig, "chr")
        XCTAssertEqual(graph.paths.first?.sample, "ref")
        XCTAssertEqual(graph.paths.first?.start, 20)
        XCTAssertEqual(graph.paths.first?.phase, 1)
        XCTAssertEqual(graph.nodeCount, 2)
        XCTAssertEqual(graph.visitCount, 6)
        let first = try XCTUnwrap(cursor.start(of: 0))
        XCTAssertEqual(first, GBZPosition(handle: 2, offset: 0))
        XCTAssertEqual(try graph.sequence(first.handle), "A")
        XCTAssertEqual(try cursor.length(first.handle), 1)
        XCTAssertNil(try cursor.sample(first))
        XCTAssertEqual(try cursor.samples(on: 2), [:])
        XCTAssertEqual(try cursor.samples(on: 3), [0: 1])
        XCTAssertEqual(try cursor.samples(on: 5), [0: 0])
        XCTAssertNil(try cursor.locate(first, limit: 0))
        XCTAssertEqual(try cursor.locate(first, limit: 1), 0)
        let last = try XCTUnwrap(cursor.advance(first).next)
        XCTAssertEqual(last, GBZPosition(handle: 5, offset: 0))
        XCTAssertEqual(try graph.node(first.handle).next(first.offset), last)
        XCTAssertEqual(try graph.sequence(last.handle), "G")
        XCTAssertNil(try cursor.next(last))
        let reverse = try XCTUnwrap(graph.start(of: 0, reverse: true))
        XCTAssertEqual(reverse.handle, 4)
        XCTAssertEqual(try graph.sequence(reverse.handle), "C")
        XCTAssertEqual(try graph.locate(reverse), 1)
        XCTAssertEqual(try graph.next(reverse)?.handle, 3)
        XCTAssertEqual(try graph.sequence(3), "T")
    }

    func testRejectsChecksumMismatchTruncationAndInvalidAccess() throws {
        let bytes = Self.fixture()
        XCTAssertThrowsError(try open(bytes, pages: [Data(repeating: 0, count: 32)]))
        XCTAssertThrowsError(try open(bytes.dropLast(8)))
        XCTAssertThrowsError(try open(bytes.dropLast(1)))
        var version = bytes
        version[4] = 2
        XCTAssertThrowsError(try open(version))
        let graph = try open(bytes)
        XCTAssertThrowsError(try graph.node(-1))
        XCTAssertThrowsError(try graph.start(of: 1))
        XCTAssertThrowsError(try graph.length(Int.max))
        XCTAssertThrowsError(try graph.node(2).next(1))
        XCTAssertThrowsError(try graph.next(GBZPosition(handle: 5, offset: -1)))
        XCTAssertThrowsError(try graph.sample(GBZPosition(handle: 5, offset: Int.max)))
    }

    func testCursorRejectsATruncatedSource() throws {
        let folder = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(folder) }
        let url = folder.appendingPathComponent("changed.gbz")
        try Self.fixture().write(to: url)
        let file = try FileHandle(forUpdating: url)
        defer { try? file.close() }
        let graph = try GBZGraph(file: file)
        let freshReader = try graph.cursor()
        try file.truncate(atOffset: 0)
        XCTAssertThrowsError(try freshReader.node(2))
        XCTAssertThrowsError(try graph.cursor())
    }

    /// Self-contained Simple-SDS fixture with a single W fragment visiting
    /// nodes 1+ then 2−. The reverse strand visits 2+ then 1−. Each terminal
    /// GBWT record has a sampled sequence ID. The graph has no translation.
    private static func fixture() -> Data {
        var bytes = Data()
        func word(_ value: Int) {
            var little = UInt64(value).littleEndian
            withUnsafeBytes(of: &little) { bytes.append(contentsOf: $0) }
        }
        func vector(_ values: [UInt8]) {
            word(values.count)
            bytes.append(contentsOf: values)
            while bytes.count % 8 != 0 { bytes.append(0) }
        }
        func bits(_ values: [Int], _ width: Int, count: Int) {
            word(count)
            word((count + 63) / 64)
            var packed = [UInt64](repeating: 0, count: (count + 63) / 64)
            for (i, value) in values.enumerated() {
                for j in 0..<width where value & (1 << j) != 0 {
                    let bit = i * width + j
                    packed[bit / 64] |= 1 << (bit % 64)
                }
            }
            for var value in packed {
                value = value.littleEndian
                withUnsafeBytes(of: &value) { bytes.append(contentsOf: $0) }
            }
        }
        func integers(_ values: [Int], _ width: Int) {
            word(values.count)
            word(width)
            bits(values, width, count: values.count * width)
        }
        func mask(_ positions: [Int], _ count: Int) {
            word(positions.count)
            bits((0..<count).map { positions.contains($0) ? 1 : 0 }, 1, count: count)
            word(0)
            word(0)
            word(0)
        }
        func sparse(_ positions: [Int], _ length: Int) {
            word(length)
            mask(positions.enumerated().map { $0.offset + $0.element / 2 }, positions.count + (length + 1) / 2)
            integers(positions.map { $0 % 2 }, 1)
        }
        func strings(_ list: [String]) {
            var offsets = [Int](), chars = [UInt8]()
            for text in list {
                offsets.append(chars.count)
                chars.append(contentsOf: text.utf8)
            }
            sparse(offsets, chars.count)
            let alphabet = Set(chars).sorted()
            vector(alphabet)
            integers(chars.map { alphabet.firstIndex(of: $0) ?? 0 }, 5)
        }
        func option(_ body: () -> Void) {
            let initial = bytes
            bytes = Data()
            body()
            let content = bytes
            bytes = initial
            word(content.count / 8)
            bytes.append(content)
        }

        [0x1205A4247, 0].forEach(word)
        strings([])
        [0x56B376B37, 2, 6, 1, 6, 7].forEach(word)
        strings(["source", "jltsiren/gbwt", "reference_samples", "ref"])
        sparse([0, 7, 11, 15, 19], 23)
        vector([2, 2, 0, 2, 0, 0, 1, 1, 5, 0, 0, 1, 0, 0, 0, 1, 3, 0, 0, 1, 0, 0, 0])
        option {
            mask([2, 4], 5)
            sparse([0, 1], 2)
            sparse([0, 1], 2)
            integers([1, 0], 1)
        }
        option {
            [0x26B375E7A, 1, 1, 1, 7, 1, 0, (20 << 32) + 1].forEach(word)
            strings(["ref"])
            integers([0], 1)
            strings(["chr"])
            integers([0], 1)
        }
        [0x36B3764AF, 2, 2].forEach(word)
        strings(["A", "C"])
        strings([])
        sparse([], 0)
        return bytes
    }
}
