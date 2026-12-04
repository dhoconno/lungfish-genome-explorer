// ChunkLoopMemoryTests.swift - The Core loops that read a file in chunks keep no chunk of it (lane POOL-LOOPS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// READID-POOLLESS-CHUNK-LOOPS. A plain file's read(upToCount:) hands back an autoreleased buffer, so a loop that reads
// a file in chunks in one synchronous stretch, with no pool around each pass, keeps every chunk until its job ends and
// holds the whole file. Each test writes an input of 48 MiB, runs the loop through the function its route calls,
// samples the footprint every 2 ms as TaxonomyExtractionOutputReadMemoryTests does, and holds the peak rise to 32 MB.

import Darwin
import Foundation
import Synchronization
import XCTest
import LungfishTestSupport
@testable import LungfishCore

final class ChunkLoopMemoryTests: XCTestCase {

    /// The most that the footprint may rise while a loop reads its input: the chunk in hand and the loop's own buffers.
    private static let allowedRise: UInt64 = 32_000_000

    /// The input's size in blocks of a little under 1 MiB of whole records.
    private static let blocks = 48

    /// An ENA download checks the MD5 of each FASTQ it fetched, a whole run's reads.
    func testTheENADownloadMD5KeepsNoChunkOfTheFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("chunk-loop-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("SRR000001_1.fastq.gz")
        let record = "@A00123:45:H7KLMDSX5:1:1101:10000:0001 1:N:0:ATCACG\n"
            + String(repeating: "ACGT", count: 37) + "AC\n+\n" + String(repeating: "I", count: 150) + "\n"
        let block = Data(String(repeating: record, count: (1 << 20) / record.utf8.count).utf8)
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let writer = try FileHandle(forWritingTo: file)
        for _ in 0..<Self.blocks { try writer.write(contentsOf: block) }
        try writer.close()

        _ = malloc_zone_pressure_relief(nil, 0)
        let baseline = chunkLoopFootprint()
        let sampler = ChunkLoopFootprintSampler()
        sampler.start()
        var digest = ""
        do { digest = try ENAFASTQDownloadValidator.md5(of: file) } catch {
            _ = sampler.stop()
            throw error
        }
        let peak = sampler.stop()
        let rise = peak > baseline ? peak - baseline : 0

        let bytes = block.count * Self.blocks
        XCTAssertEqual(digest.count, 32, "the digest is an MD5")
        let loop = "ENAFASTQDownloadValidator.md5 (ENAFASTQDownloadValidator.swift:147)"
        print("ChunkLoopMemoryTests \(loop): footprint rise \(rise) B over an input of \(bytes) B")
        XCTAssertLessThanOrEqual(
            rise, Self.allowedRise,
            "\(loop) raised the footprint by \(rise) B over an input of \(bytes) B, over the \(Self.allowedRise) B "
                + "that a chunk in hand allows, so it kept its chunks"
        )
    }

    /// Import of a FASTA reads it in chunks to tell DNA from RNA and protein, a whole genome or read set (lane POOL-LOOPS-2).
    func testTheAlphabetScanKeepsNoChunkOfTheFASTA() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("chunk-loop-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("genome.fasta")
        let line = String(repeating: "ACGTTGCA", count: 10) + "\n"
        let block = Data(String(repeating: line, count: (1 << 20) / line.utf8.count).utf8)
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let writer = try FileHandle(forWritingTo: file)
        for _ in 0..<Self.blocks { try writer.write(contentsOf: block) }
        try writer.close()

        _ = malloc_zone_pressure_relief(nil, 0)
        let baseline = chunkLoopFootprint()
        let sampler = ChunkLoopFootprintSampler()
        sampler.start()
        var seen = 0
        do { try ThymineAlphabet.stream(file, chunkSize: 1 << 20) { seen += $0.count } } catch {
            _ = sampler.stop()
            throw error
        }
        let peak = sampler.stop()
        let rise = peak > baseline ? peak - baseline : 0

        let bytes = block.count * Self.blocks
        XCTAssertEqual(seen, bytes, "every byte came through")
        let loop = "ThymineAlphabet.stream (ThymineAlphabet.swift:111)"
        print("ChunkLoopMemoryTests \(loop): footprint rise \(rise) B over an input of \(bytes) B")
        XCTAssertLessThanOrEqual(
            rise, Self.allowedRise,
            "\(loop) raised the footprint by \(rise) B over an input of \(bytes) B, over the \(Self.allowedRise) B "
                + "that a chunk in hand allows, so it kept its chunks"
        )
    }

    // MARK: - The pooled loops that had no pin (lane X11-6, POOL-UNPINNED-13)

    /// BLAST verify of a classifier result streams the lines of the Kraken2 per-read output.
    func testTheBlastKrakenLineStreamKeepsNoChunkOfTheOutput() async throws {
        let root = try makeRoot()
        let output = root.appendingPathComponent("classification.kraken")
        let written = try Self.writeBlocks(of: "C\tA00123:45:H7KLMDSX5:1:1101:10000:0001\t9606\t150\t9606:116\n", to: output)
        let lines = ChunkLoopLineCounter()

        let rise = try await peakRiseAsync {
            try await BlastService.shared.forEachKrakenOutputLine(output) { _ in lines.add() }
        }

        XCTAssertEqual(lines.value, written.lines, "every line came through")
        assertKeepsNoChunk("BlastService.forEachKrakenOutputLine (BlastService.swift:313)", input: written.bytes, rise: rise)
    }

    /// Import of a reference FASTA scans it once more to find the lines of each contig for the index. The FASTA is not compressed, so no bgzip runs.
    @MainActor
    func testTheReferenceBundleBuildKeepsNoChunkOfTheFASTA() async throws {
        let root = try makeRoot()
        let fasta = root.appendingPathComponent("genome.fa")
        let line = String(repeating: "ACGTTGCA", count: 10) + "\n"
        let header = Data(">contig_1 synthetic\n".utf8)
        FileManager.default.createFile(atPath: fasta.path, contents: header)
        let writer = try FileHandle(forWritingTo: fasta)
        try writer.seekToEnd()
        let block = Data(String(repeating: line, count: (1 << 20) / line.utf8.count).utf8)
        for _ in 0..<Self.blocks { try writer.write(contentsOf: block) }
        try writer.close()
        let output = root.appendingPathComponent("bundles", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let configuration = BuildConfiguration(
            name: "Pin", identifier: "pin", fastaURL: fasta, outputDirectory: output,
            source: SourceInfo(organism: "Test", assembly: "v1"), compressFASTA: false
        )

        var bundle: URL?
        let rise = try await peakRiseAsync {
            bundle = try await ReferenceBundleBuilder().build(configuration: configuration)
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(bundle).path), "the bundle was built")
        assertKeepsNoChunk("ReferenceBundleBuilder.parseFASTAForChromosomes (ReferenceBundleBuilder.swift:1011)", input: header.count + block.count * Self.blocks, rise: rise)
    }

    // MARK: - Helpers

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("chunk-loop-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func assertKeepsNoChunk(_ loop: String, input: Int, rise: UInt64, file: StaticString = #filePath, line: UInt = #line) {
        print("ChunkLoopMemoryTests \(loop): held \(rise) B over an input of \(input) B")
        XCTAssertLessThanOrEqual(
            rise, Self.allowedRise,
            "\(loop) held \(rise) B (the larger of the footprint rise and the live malloc bytes) over an input of \(input) B, over the \(Self.allowedRise) B "
                + "that a chunk in hand allows, so it kept its chunks",
            file: file, line: line
        )
    }

    /// Runs `pass` while a thread reads the footprint and another the bytes malloc has live, and returns the larger of the two rises.
    private func peakRiseAsync(isolation: isolated (any Actor)? = #isolation, _ pass: () async throws -> Void) async throws -> UInt64 {
        _ = malloc_zone_pressure_relief(nil, 0)
        let baseline = chunkLoopFootprint()
        let live = LiveMemoryPeakSampler()
        let sampler = ChunkLoopFootprintSampler()
        sampler.start()
        do { try await pass() } catch {
            _ = sampler.stop()
            _ = live.stop()
            throw error
        }
        let peak = sampler.stop()
        let liveRise = live.stop()
        let footprintRise = peak > baseline ? peak - baseline : 0
        print("ChunkLoopMemoryTests measure: footprint rise \(footprintRise) B, live malloc bytes rise \(liveRise) B")
        return max(footprintRise, liveRise)
    }

    private static func writeBlocks(of line: String, to url: URL) throws -> (bytes: Int, lines: Int) {
        let perBlock = (1 << 20) / line.utf8.count
        let block = Data(String(repeating: line, count: perBlock).utf8)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        for _ in 0..<blocks { try handle.write(contentsOf: block) }
        return (block.count * blocks, perBlock * blocks)
    }
}

/// Counts the lines a stream of a loop hands to its body, from any thread.
private final class ChunkLoopLineCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func add() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}

/// The process's physical footprint, as Activity Monitor's Memory column reads it.
private func chunkLoopFootprint() -> UInt64 {
    var information = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &information) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return result == KERN_SUCCESS ? UInt64(information.phys_footprint) : 0
}

/// Reads the process's footprint every 2 ms on a thread of its own and keeps the largest reading.
private final class ChunkLoopFootprintSampler: Sendable {
    private let peakBytes = Mutex<UInt64>(0)
    private let stopped = Mutex<Bool>(false)
    private let finished = DispatchSemaphore(value: 0)
    private let wake = DispatchSemaphore(value: 0)

    func start() {
        DispatchQueue.global(qos: .userInteractive).async { [self] in
            while !stopped.withLock({ $0 }) {
                let now = chunkLoopFootprint()
                peakBytes.withLock { $0 = max($0, now) }
                // The cadence of the readings. stop() signals, so the last reading never waits out a period.
                _ = wake.wait(timeout: .now() + .milliseconds(2))
            }
            finished.signal()
        }
    }

    /// Ends the sampling and returns the largest footprint read.
    func stop() -> UInt64 {
        stopped.withLock { $0 = true }
        wake.signal()
        finished.wait()
        return peakBytes.withLock { $0 }
    }
}
