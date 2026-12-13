// AmpliconReaderMemoryConformanceTests.swift - The scratch-file readers of amplicon downsampling hold a chunk, never the file
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// D1 (SCR reports/D1-parity-memory.md, section 2) found the de novo route at 8.6 GB on SRR42166022's 7 M pairs, against
// the 3 GB aim. `FASTQLineSource` read each 1 MiB chunk with `FileHandle.read(upToCount:)`, whose Data goes to an
// autorelease pool that nothing drained until the stage returned, so merge pairs kept the 2.8 GB it read and discover
// kept the 5.6 GB of its two reads of `units.fa`.
//
// The test writes 256 MiB of 397-base units through `AmpliconByteWriter`, then reads them through
// `AmpliconSequenceFile.forEach` and `AmpliconFASTARecordReader`, and reads the process's own `phys_footprint` on a
// second thread. Each step may raise the footprint by at most 64 MiB. The file is removed in tearDown. It sits in the
// Conformance tier (class name) because it writes and reads a quarter GiB, which the unit tier should not pay for.

import XCTest
import Darwin
import LungfishTestSupport
@testable import LungfishWorkflow

final class AmpliconReaderMemoryConformanceTests: XCTestCase {

    private var root: URL!

    /// The mean merged unit of SRR42166022 is 397 bases (D1). 670,000 units with their labels are about 272 MB.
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
        let units = root.appendingPathComponent("units.fa")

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
        let forEachRun = FootprintSampler()
        forEachRun.start()
        do {
            try AmpliconSequenceFile.forEach(units) { _, sequence in
                records += 1
                bases += sequence.count
            }
        } catch {
            _ = forEachRun.stop()
            throw error
        }
        let forEachResult = forEachRun.stop()
        XCTAssertEqual(records, Self.unitCount)
        XCTAssertEqual(bases, Self.unitCount * Self.unitLength)
        XCTAssertLessThan(
            forEachResult.rise, Self.allowedRise,
            "AmpliconSequenceFile.forEach " + forEachResult.describe(bytes: bytes, limit: Self.allowedRise)
        )

        records = 0
        let readerRun = FootprintSampler()
        readerRun.start()
        do {
            let reader = try AmpliconFASTARecordReader(url: units)
            while let record = try reader.next() {
                records += 1
                if record.sequence.count != Self.unitLength { break }
            }
        } catch {
            _ = readerRun.stop()
            throw error
        }
        let readerResult = readerRun.stop()
        XCTAssertEqual(records, Self.unitCount)
        XCTAssertLessThan(
            readerResult.rise, Self.allowedRise,
            "AmpliconFASTARecordReader " + readerResult.describe(bytes: bytes, limit: Self.allowedRise)
        )
    }

    // MARK: - Synthetic units

    /// Writes `count` FASTA units labelled by index, each a slice of a random base template at its own offset, the form
    /// the merge stage writes `units.fa` in.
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
        let writer = try AmpliconByteWriter(url: url)
        for unit in 0..<count {
            let offset = Int(next() % UInt64(span))
            try writer.fasta(String(unit), Array(bases[offset..<offset + length]))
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
