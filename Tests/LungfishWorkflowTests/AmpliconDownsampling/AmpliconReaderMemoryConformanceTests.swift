// AmpliconReaderMemoryConformanceTests.swift - The writer and reader of amplicon downsampling hold a chunk, never the file
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// D1 (SCR reports/D1-parity-memory.md, section 2) found a scratch reader that kept every chunk it read in an autorelease
// pool, 8.6 GB on SRR42166022's 7 M pairs against the 3 GB aim. The unit pass and the child writer read every record of
// the input through `AmpliconFASTQRecordReader`, and `--assignments-out` writes through `AmpliconByteWriter`.
//
// The test writes 256 MiB of 397-base FASTQ units through `AmpliconByteWriter`, then reads them through
// `AmpliconFASTQRecordReader`, and reads the process's own `phys_footprint` on a second thread. Each step may raise the
// footprint by at most 64 MiB. The file is removed in tearDown. It sits in the Conformance tier (class name) because it
// writes and reads a quarter GiB, which the unit tier should not pay for.

import XCTest
import Darwin
import LungfishTestSupport
@testable import LungfishWorkflow

final class AmpliconReaderMemoryConformanceTests: XCTestCase {

    private var root: URL!

    /// The mean merged unit of SRR42166022 is 397 bases (D1). 670,000 FASTQ units with their names are over 256 MiB.
    private static let unitLength = 397
    private static let unitCount = 670_000
    /// The most one write or read of the file may add to the footprint at its start.
    private static let allowedRise: UInt64 = 64 << 20

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "amplicon-reader-memory")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    func testWritingAndReadingAQuarterGiBOfUnitsKeepsTheFootprintFlat() throws {
        let units = root.appendingPathComponent("units.fastq")

        let writeRun = FootprintSampler()
        writeRun.start()
        do {
            try Self.writeUnits(to: units, count: Self.unitCount, length: Self.unitLength)
        } catch {
            _ = writeRun.stop()
            throw error
        }
        let written = writeRun.stop()
        let bytes = (try FileManager.default.attributesOfItem(atPath: units.path)[.size] as? Int) ?? 0
        XCTAssertGreaterThanOrEqual(bytes, 256 << 20, "the units file is at least 256 MiB")
        XCTAssertLessThan(written.rise, Self.allowedRise, "AmpliconByteWriter " + written.describe(bytes: bytes, limit: Self.allowedRise))

        var records = 0
        var bases = 0
        let readerRun = FootprintSampler()
        readerRun.start()
        do {
            let reader = try AmpliconFASTQRecordReader(url: units)
            while let record = try reader.next() {
                records += 1
                bases += record.sequence.count
            }
        } catch {
            _ = readerRun.stop()
            throw error
        }
        let readerResult = readerRun.stop()
        XCTAssertEqual(records, Self.unitCount)
        XCTAssertEqual(bases, Self.unitCount * Self.unitLength)
        XCTAssertLessThan(
            readerResult.rise, Self.allowedRise,
            "AmpliconFASTQRecordReader " + readerResult.describe(bytes: bytes, limit: Self.allowedRise)
        )
    }

    // MARK: - Synthetic units

    /// Writes `count` FASTQ units named by index, each a slice of a random base template at its own offset with Q40 on
    /// every base.
    private static func writeUnits(to url: URL, count: Int, length: Int) throws {
        var state: UInt64 = 0x0F4D_15C0_7E57_0001
        func next() -> UInt64 {
            state = state &+ 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        let span = 1 << 16
        let alphabet = Array("ACGT".utf8)
        var bases: [UInt8] = []
        bases.reserveCapacity(span + length)
        for _ in 0..<(span + length) { bases.append(alphabet[Int(next() & 3)]) }
        let quality = [UInt8](repeating: UInt8(ascii: "I"), count: length)
        let writer = try AmpliconByteWriter(url: url)
        for unit in 0..<count {
            let offset = Int(next() % UInt64(span))
            try writer.append(Array("@\(unit)\n".utf8) + Array(bases[offset..<offset + length]) + Array("\n+\n".utf8)
                + quality + [0x0A])
        }
        try writer.close()
    }

    // MARK: - Footprint

    /// This process's own `phys_footprint`, which Activity Monitor shows as Memory, or 0 when the kernel does not answer.
    fileprivate static func currentFootprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? info.phys_footprint : 0
    }

    /// What one sampled step measured.
    private struct FootprintResult {
        let start: UInt64
        let peak: UInt64
        let peakAtPercent: Int

        var rise: UInt64 { peak > start ? peak - start : 0 }

        func describe(bytes: Int, limit: UInt64) -> String {
            "of \(bytes >> 20) MiB raised the footprint by \(rise >> 20) MiB (start \(start >> 20) MiB, peak \(peak >> 20) MiB "
                + "at \(peakAtPercent)% of the step), over the \(limit >> 20) MiB it may hold"
        }
    }

    /// Reads the footprint every couple of milliseconds on a second thread, from `start()` until `stop()`. The pacing is
    /// a timed wait on a semaphore that `stop()` signals, so the thread ends as soon as the step does and the test
    /// sleeps nowhere (the form of SeededPairOrderMemoryTests).
    private final class FootprintSampler: @unchecked Sendable {
        private let lock = NSLock()
        private let stopSignal = DispatchSemaphore(value: 0)
        private let ended = DispatchSemaphore(value: 0)
        private let startBytes: UInt64
        private var peakBytes: UInt64
        private var peakNanoseconds: UInt64 = 0
        private var startNanoseconds: UInt64 = 0

        init() {
            startBytes = AmpliconReaderMemoryConformanceTests.currentFootprint()
            peakBytes = startBytes
        }

        func start() {
            startNanoseconds = DispatchTime.now().uptimeNanoseconds
            let worker = Thread { [self] in
                while true {
                    record(AmpliconReaderMemoryConformanceTests.currentFootprint())
                    if stopSignal.wait(timeout: .now() + .milliseconds(2)) == .success { break }
                }
                record(AmpliconReaderMemoryConformanceTests.currentFootprint())
                ended.signal()
            }
            worker.stackSize = 1 << 20
            worker.start()
        }

        func stop() -> FootprintResult {
            stopSignal.signal()
            ended.wait()
            lock.lock()
            defer { lock.unlock() }
            let length = max(1, DispatchTime.now().uptimeNanoseconds - startNanoseconds)
            let at = peakNanoseconds > startNanoseconds ? peakNanoseconds - startNanoseconds : 0
            return FootprintResult(start: startBytes, peak: peakBytes, peakAtPercent: Int(min(100, at * 100 / length)))
        }

        private func record(_ footprint: UInt64) {
            lock.lock()
            defer { lock.unlock() }
            if footprint > peakBytes {
                peakBytes = footprint
                peakNanoseconds = DispatchTime.now().uptimeNanoseconds
            }
        }
    }
}
