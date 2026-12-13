// AmpliconUnitReaderTests.swift - The unit pass reads every layout and refuses bad input before any tool runs
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

/// A tool runner that fails the test if anything launches a tool.
struct AmpliconNoToolRunner: AmpliconToolRunning {
    func run(_ tool: NativeTool, arguments: [String], workingDirectory: URL) async throws -> NativeToolResult {
        XCTFail("no tool may run, but \(tool.rawValue) was launched")
        return NativeToolResult(exitCode: 1, stdout: "", stderr: "launched in a test that forbids tools")
    }

    func version(of tool: NativeTool) async -> String? { nil }
}

final class AmpliconUnitReaderTests: XCTestCase {

    private func scan(_ reads: AmpliconDownsampleInput.Reads) throws -> AmpliconUnitTable {
        try AmpliconUnitReader(reads: reads).scan(copiesTo: nil).table
    }

    private func set8(_ name: String) -> URL {
        AmpliconFixtures.url("set8_degenerate/\(name)")
    }

    func testSplitPairsCountOnePerPair() throws {
        let table = try scan(.paired(
            r1: AmpliconFixtures.url("set1a_ill2x150/R1.fastq"), r2: AmpliconFixtures.url("set1a_ill2x150/R2.fastq")
        ))
        XCTAssertEqual(table.layout, .splitPaired)
        XCTAssertEqual(table.count, 251)
        XCTAssertEqual(table.recordCount, 502)
        XCTAssertFalse(table.inputIsGzip)
        XCTAssertEqual(table.lengths.first, 300)
    }

    func testOntReadsAreOneUnitEach() throws {
        let table = try scan(.single(AmpliconFixtures.url("set3_ont/reads.fastq")))
        XCTAssertEqual(table.layout, .single)
        XCTAssertEqual(table.count, table.recordCount)
        XCTAssertGreaterThan(table.count, 300)
    }

    func testGzipInterleavedAndCrlfReadAsPlainSplitPairs() throws {
        let plain = try scan(.paired(r1: set8("gzip_and_plain/R1.fastq"), r2: set8("gzip_and_plain/R2.fastq")))
        let gzip = try scan(.paired(r1: set8("gzip_and_plain/R1.fastq.gz"), r2: set8("gzip_and_plain/R2.fastq.gz")))
        let interleaved = try scan(.single(set8("interleaved/interleaved.fastq")))
        let interleavedGzip = try scan(.single(set8("interleaved/interleaved.fastq.gz")))
        XCTAssertTrue(gzip.inputIsGzip)
        XCTAssertEqual(interleaved.layout, .interleaved)
        XCTAssertEqual(plain.idHashes, gzip.idHashes)
        XCTAssertEqual(plain.meanQualities, gzip.meanQualities)
        XCTAssertEqual(plain.idHashes, interleaved.idHashes)
        XCTAssertEqual(plain.lengths, interleavedGzip.lengths)

        let crlf = try FileManager.default.contentsOfDirectory(atPath: set8("crlf").path).sorted()
        let r1 = crlf.first { $0.contains("R1") }
        let r2 = crlf.first { $0.contains("R2") }
        let crlfTable = try scan(.paired(r1: set8("crlf/\(try XCTUnwrap(r1))"), r2: set8("crlf/\(try XCTUnwrap(r2))")))
        XCTAssertEqual(crlfTable.count, 20)
        XCTAssertEqual(crlfTable.lengths.first, 300, "a carriage return is not a base")
    }

    func testEveryNameStylePairsUp() throws {
        for style in ["names_illumina18", "names_sra_fasterq", "names_sra_readids", "names_slash"] {
            let table = try scan(.paired(r1: set8("\(style)/R1.fastq"), r2: set8("\(style)/R2.fastq")))
            XCTAssertEqual(table.count * 2, table.recordCount, style)
            XCTAssertGreaterThan(table.count, 0, style)
        }
    }

    func testEmptyInputGivesNoUnits() throws {
        XCTAssertEqual(try scan(.single(set8("empty/empty.fastq"))).count, 0)
        XCTAssertEqual(try scan(.single(set8("empty/empty.fastq.gz"))).count, 0)
        XCTAssertEqual(try scan(.paired(r1: set8("empty/empty_R1.fastq.gz"), r2: set8("empty/empty_R2.fastq.gz"))).count, 0)
    }

    func testMatesOutOfStepAreRefusedNamingTheRecord() throws {
        for name in ["mismatched_tail", "mismatched_middle"] {
            XCTAssertThrowsError(try scan(.paired(r1: set8("\(name)/R1.fastq"), r2: set8("\(name)/R2.fastq"))), name) { error in
                let refusal = error as? AmpliconInputRefusal
                XCTAssertNotNil(refusal, name)
                XCTAssertGreaterThan(refusal?.recordNumber ?? 0, 0, name)
                XCTAssertTrue(refusal?.message.contains("record") == true, refusal?.message ?? name)
            }
        }
    }

    func testRepeatedUnitIDsAreRefused() throws {
        let pairs = set8("duplicate_ids")
        XCTAssertThrowsError(try scan(.paired(r1: pairs.appendingPathComponent("R1.fastq"), r2: pairs.appendingPathComponent("R2.fastq")))) {
            XCTAssertTrue(($0 as? AmpliconInputRefusal)?.message.contains("more than once") == true, "\($0)")
        }
        let ont = try FileManager.default.contentsOfDirectory(atPath: set8("duplicate_ids_ont").path)
            .first { $0.hasSuffix(".fastq") }
        XCTAssertThrowsError(try scan(.single(set8("duplicate_ids_ont/\(try XCTUnwrap(ont))")))) {
            XCTAssertNotNil($0 as? AmpliconInputRefusal, "\($0)")
        }
    }

    func testAFileMixingPairsAndSingleReadsIsRefused() throws {
        let folder = try TestTempDirectory.make(prefix: "amplicon-mixed")
        defer { TestTempDirectory.cleanup(folder) }
        let url = folder.appendingPathComponent("mixed.fastq")
        let sequence = AmpliconFixtures.sequence(length: 80, seed: 1)
        try AmpliconFixtures.writeFASTQ([
            ("a/1", sequence, nil), ("a/2", sequence, nil), ("b/1", sequence, nil), ("c", sequence, nil),
        ], to: url)
        XCTAssertThrowsError(try scan(.single(url))) { error in
            XCTAssertEqual((error as? AmpliconInputRefusal)?.recordNumber, 4, "\(error)")
        }
    }

    /// A refusal ends the run before any tool starts, with no child folder and no scratch left beside it.
    func testServiceRefusesBeforeAnyToolAndLeavesNothing() async throws {
        let folder = try TestTempDirectory.make(prefix: "amplicon-refuse")
        defer { TestTempDirectory.cleanup(folder) }
        let output = folder.appendingPathComponent("child.lungfishfastq")
        var options = AmpliconDownsampleOptions()
        options.threads = 1
        let request = AmpliconDownsampleRequest(
            input: AmpliconDownsampleInput(reads: .paired(
                r1: set8("mismatched_tail/R1.fastq"), r2: set8("mismatched_tail/R2.fastq")
            )),
            output: output,
            options: options
        )
        do {
            _ = try await AmpliconDownsamplingService(toolRunner: AmpliconNoToolRunner()).run(request)
            XCTFail("mates out of step must be refused")
        } catch let error as AmpliconDownsampleError {
            XCTAssertEqual(error.exitCode, 65)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(left, [], "scratch must be gone")
    }

    // MARK: Cancellation (review L1, SF2)

    /// 70,000 single reads of 40 bases, more than the 65,536 records between two cancellation checks.
    private func manyReads(in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent("many.fastq")
        let sequence = AmpliconFixtures.sequence(length: 40, seed: 3)
        let records = (0..<70_000).map { index -> (String, String, String?) in ("read\(index)", sequence, nil) }
        try AmpliconFixtures.writeFASTQ(records, to: url)
        return url
    }

    /// A SIGTERM cancels the task, and the scan reads gigabytes, so it must stop inside its loops.
    func testACancelledScanStopsInsteadOfReadingToTheEnd() async throws {
        let folder = try TestTempDirectory.make(prefix: "amplicon-cancel-scan")
        defer { TestTempDirectory.cleanup(folder) }
        let url = try manyReads(in: folder)
        let task = Task { () throws -> Int in
            _ = withUnsafeCurrentTask { $0?.cancel() }
            return try AmpliconUnitReader(reads: .single(url)).scan(copiesTo: nil).table.count
        }
        do {
            let count = try await task.value
            XCTFail("a cancelled scan must throw CancellationError, but it read \(count) units")
        } catch is CancellationError {
            // The scan stopped.
        }
    }

    /// The write of the child walks the whole parent again, so it checks too.
    func testACancelledChildWriteStopsInsteadOfWritingEveryRecord() async throws {
        let folder = try TestTempDirectory.make(prefix: "amplicon-cancel-write")
        defer { TestTempDirectory.cleanup(folder) }
        let url = try manyReads(in: folder)
        let child = folder.appendingPathComponent("child.lungfishfastq")
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        let task = Task { () throws -> Int in
            _ = withUnsafeCurrentTask { $0?.cancel() }
            return try AmpliconChildWriter.writeReads(
                reads: .single(url), layout: .single, kept: [Bool](repeating: true, count: 70_000), gzip: false,
                child: child, assignments: nil, groupLabel: { _ in "1" }
            ).reads
        }
        do {
            let reads = try await task.value
            XCTFail("a cancelled write must throw CancellationError, but it wrote \(reads) reads")
        } catch is CancellationError {
            // The write stopped.
        }
    }

    /// Every stage that reads a scratch FASTA or FASTQ goes through `AmpliconSequenceFile.forEach`.
    func testACancelledStageFileReadStopsInsteadOfReadingToTheEnd() async throws {
        let folder = try TestTempDirectory.make(prefix: "amplicon-cancel-stage")
        defer { TestTempDirectory.cleanup(folder) }
        let url = folder.appendingPathComponent("long.fa")
        // 140,000 two-line records are 280,000 lines, more than the 262,144 lines between two checks.
        try Data(String(repeating: ">r\nACGT\n", count: 140_000).utf8).write(to: url)
        let task = Task { () throws -> Int in
            _ = withUnsafeCurrentTask { $0?.cancel() }
            var records = 0
            try AmpliconSequenceFile.forEach(url) { _, _ in records += 1 }
            return records
        }
        do {
            let records = try await task.value
            XCTFail("a cancelled read must throw CancellationError, but it read \(records) records")
        } catch is CancellationError {
            // The read stopped.
        }
    }

    func testACapBelowOneIsAUsageError() async throws {
        var options = AmpliconDownsampleOptions()
        options.cap = 0
        let request = AmpliconDownsampleRequest(
            input: AmpliconDownsampleInput(reads: .single(set8("empty/empty.fastq"))),
            output: URL(fileURLWithPath: "/nonexistent/child.lungfishfastq"),
            options: options
        )
        do {
            _ = try await AmpliconDownsamplingService(toolRunner: AmpliconNoToolRunner()).run(request)
            XCTFail("a cap of 0 must be refused")
        } catch let error as AmpliconDownsampleError {
            XCTAssertEqual(error.exitCode, 64)
        }
    }
}
