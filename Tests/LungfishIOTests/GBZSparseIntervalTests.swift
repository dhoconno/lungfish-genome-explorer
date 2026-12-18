// SPDX-License-Identifier: MIT
import Foundation
@testable import LungfishIO
import LungfishTestSupport
import XCTest

final class GBZSparseIntervalTests: XCTestCase {
    /// Two-bit low values. Include duplicates, word boundaries and gaps
    /// longer than a rank block so both lookup strategies are exercised.
    private func open(_ starts: [Int], length: Int) throws -> (GBZSparse, GBZReader) {
        let size = starts.count + (length + 3) / 4
        var high = [UInt64](repeating: 0, count: (size + 63) / 64)
        var low = [UInt64](repeating: 0, count: (starts.count + 31) / 32)
        for (i, start) in starts.enumerated() {
            let j = i + start / 4
            high[j / 64] |= 1 << (j % 64)
            low[i / 32] |= UInt64(start % 4) << ((i % 32) * 2)
        }
        var words = [length, starts.count, size, high.count].map { UInt64($0) }
        words += high
        words += [0, 0, 0, UInt64(starts.count), 2, UInt64(starts.count * 2), UInt64(low.count)]
        words += low
        let folder = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(folder) }
        let url = folder.appendingPathComponent("offsets.bin")
        try words.map { $0.littleEndian }.withUnsafeBytes { try Data($0).write(to: url) }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let reader = try GBZReader(handle, pages: nil)
        var cursor = GBZCursor(reader: reader)
        return (try GBZSparse(&cursor), reader)
    }

    func testConsecutiveOffsetsAgreeWithIndividualSelections() throws {
        let starts = Array(0..<500) + [500, 500, 503, 504, 509, 4000, 4095]
        let (index, reader) = try open(starts, length: 4096)
        for (i, start) in starts.enumerated() {
            let end = i + 1 == starts.count ? 4096 : starts[i + 1]
            XCTAssertEqual(try index.select(reader, i), start)
            XCTAssertEqual(try index.range(reader, i, end: 4096), start..<end)
        }
    }

    func testInvalidAdjacentOffsetsRemainErrors() throws {
        for starts in [[3, 1], [1, 7]] {
            let (index, reader) = try open(starts, length: 6)
            XCTAssertThrowsError(try index.range(reader, 0, end: 6))
        }
    }
}
