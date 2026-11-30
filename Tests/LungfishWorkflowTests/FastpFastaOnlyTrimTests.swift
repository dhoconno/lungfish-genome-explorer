// FastpFastaOnlyTrimTests.swift - A single-read trim that names only an adapter FASTA, or only a read 2 adapter, leaves fastp
// no adapter to guess (backlog zero, lane W9-5, row FASTP-FASTA-ONLY-TRIM-GUESSES, ruling BIO-a)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// fastp guesses a single-end adapter from the reads it sees first unless `-a` names one, and the trim that named only an
// adapter FASTA passed no `-a`, so two orders of one file gave two guesses. The trim now names the FASTA's first sequence
// with `-a`, and a trim that names only a read 2 adapter runs as the unnamed trim, since single reads have no read 2. The
// stand-in cases are in FastpFastaOnlyTrimOptionsTests, and the 8 orders of the fixture
// (Tests/Fixtures/fastp-single-read-order/README.md) run through fastp itself in FastpFastaOnlyTrimConformanceTests.

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class FastpFastaOnlyTrimOptionsTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        let made = try TestTempDirectory.make(prefix: "fastp-fasta-only-options")
        addTeardownBlock { TestTempDirectory.cleanup(made) }
        folder = made
    }

    private func fasta(_ text: String) throws -> String {
        let url = folder.appendingPathComponent("adapters.fa")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }

    private func values(after flag: String, in options: [String]) -> [String] {
        zip(options, options.dropFirst()).filter { $0.0 == flag }.map(\.1)
    }

    /// A trim that names a FASTA and no adapter passes the FASTA's first record, joined over its lines, with `-a`, so fastp
    /// guesses no single-read adapter. The FASTA stays in the argv, and the bundled list stays out.
    func testATrimThatNamesOnlyAnAdapterFastaNamesItsFirstSequenceWithDashA() throws {
        let path = try fasta(">first\nAGATCGGAAG\nAGCACACG\n>second\nCTGTCTCTTATA\n")
        let operation = FastpTrimOperation.adapter(sequence: nil, sequenceR2: nil, adapterFastaPath: path)
        let options = FastpTrimOptions.options(for: operation, threads: 1)
        XCTAssertEqual(values(after: "--adapter_sequence", in: options), ["AGATCGGAAGAGCACACG"], "\(options)")
        XCTAssertEqual(values(after: "--adapter_fasta", in: options), [path])
        XCTAssertFalse(operation.detectsPairedAdapters, "the FASTA names the adapters, so the bundled list stays out")
    }

    /// fastp refuses `-a` with any letter but A, C, G and T, though it reads the same record from the FASTA, so a
    /// soft-masked or N-holding first record is passed over for the next record fastp takes (review W9-5, B1).
    func testAFirstRecordThatFastpWouldRefuseWithDashAIsPassedOver() throws {
        let masked = try fasta(">masked\nagatcggaagagcNNacacg\n>second\nctgtctcttata\n")
        let options = FastpTrimOptions.options(for: .adapter(sequence: nil, sequenceR2: nil, adapterFastaPath: masked), threads: 1)
        XCTAssertEqual(values(after: "--adapter_sequence", in: options), ["CTGTCTCTTATA"], "\(options)")
        XCTAssertEqual(values(after: "--adapter_fasta", in: options), [masked])
        let none = try fasta(">n\nACGTNACGT\n>short\nACGT\n")
        let fallback = FastpTrimOptions.options(for: .adapter(sequence: nil, sequenceR2: nil, adapterFastaPath: none), threads: 1)
        XCTAssertEqual(values(after: "--adapter_sequence", in: fallback), [], "no record fastp takes, so no -a")
        XCTAssertEqual(values(after: "--adapter_fasta", in: fallback), [none])
    }

    /// On pairs, a read 2-only trim detects the read 1 adapter beside the named read 2 adapter, and a FASTA-only trim names
    /// the FASTA's first record with -a and detects nothing (review W9-5, F1).
    func testThePairedArgvOfAFastaOnlyAndARead2OnlyTrim() throws {
        func paired(_ operation: FastpTrimOperation) -> [String] {
            FastpPairedRunner.fastpArguments(
                inputPath: "r1.fq", mateInputPath: "r2.fq", outputPath: "o1.fq", mateOutputPath: "o2.fq",
                options: FastpTrimOptions.options(for: operation, threads: 1),
                detectPairedAdapters: operation.detectsPairedAdapters)
        }
        let read2Only = paired(.adapter(sequence: nil, sequenceR2: "GATCGTCGGACT", adapterFastaPath: nil))
        XCTAssertTrue(read2Only.contains("--detect_adapter_for_pe"), "\(read2Only)")
        XCTAssertEqual(values(after: "--adapter_sequence_r2", in: read2Only), ["GATCGTCGGACT"])
        XCTAssertEqual(values(after: "--adapter_sequence", in: read2Only), [])
        let path = try fasta(">first\nAGATCGGAAGAGCACACG\n")
        let fastaOnly = paired(.adapter(sequence: nil, sequenceR2: nil, adapterFastaPath: path))
        XCTAssertFalse(fastaOnly.contains("--detect_adapter_for_pe"), "\(fastaOnly)")
        XCTAssertEqual(values(after: "--adapter_sequence", in: fastaOnly), ["AGATCGGAAGAGCACACG"])
        XCTAssertEqual(values(after: "--adapter_fasta", in: fastaOnly), [path])
    }

    /// A read 1 adapter that the trim names is the one fastp is told, and the FASTA adds its own sequences beside it.
    func testAnAdapterThatTheTrimNamesIsNeverReplacedByTheFastasFirstSequence() throws {
        let path = try fasta(">first\nAGATCGGAAGAGC\n")
        let options = FastpTrimOptions.options(
            for: .adapter(sequence: "ACGTACGT", sequenceR2: nil, adapterFastaPath: path), threads: 1)
        XCTAssertEqual(values(after: "--adapter_sequence", in: options), ["ACGTACGT"])
        XCTAssertEqual(values(after: "--adapter_fasta", in: options), [path])
    }

    /// A trim that names only a read 2 adapter runs as the unnamed trim, so single reads get the named adapters of the
    /// unnamed trim and paired reads get fastp's own detection for the read 1 adapter. The read 2 adapter stays in the argv.
    func testATrimThatNamesOnlyARead2AdapterRunsAsTheUnnamedTrim() {
        let operation = FastpTrimOperation.adapter(sequence: nil, sequenceR2: "GATCGTCGGACT", adapterFastaPath: nil)
        XCTAssertTrue(operation.detectsPairedAdapters)
        XCTAssertEqual(values(after: "--adapter_sequence_r2", in: FastpTrimOptions.options(for: operation, threads: 1)), ["GATCGTCGGACT"])
        XCTAssertFalse(FastpTrimOperation.adapter(sequence: "ACGT", sequenceR2: "GATCGTCGGACT", adapterFastaPath: nil).detectsPairedAdapters)
    }
}

/// fastp itself, on the 16,000 reads of SRR14639650, which split into two guessed adapters by read order.
final class FastpFastaOnlyTrimConformanceTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        let made = try TestTempDirectory.make(prefix: "fastp-fasta-only-orders")
        addTeardownBlock { TestTempDirectory.cleanup(made) }
        root = made
    }

    /// The same seed gives the same order on every machine.
    private struct SplitMix64: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = state
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }
    }

    private func records(_ url: URL) throws -> [String] {
        let reader = try FASTQRawLineReader(url: url)
        defer { reader.close() }
        var lines: [String] = []
        while let line = try reader.nextLine() {
            lines.append(String(decoding: line, as: UTF8.self))
        }
        return stride(from: 0, to: lines.count, by: 4).map { lines[$0..<$0 + 4].joined(separator: "\n") }
    }

    private func counts(of url: URL) throws -> (reads: Int, bases: Int) {
        let reader = try FASTQRawLineReader(url: url)
        defer { reader.close() }
        var lines = 0, bases = 0
        while let line = try reader.nextLine() {
            if lines % 4 == 1 { bases += line.count }
            lines += 1
        }
        return (lines / 4, bases)
    }

    /// `--adapter_fasta` alone, on the file order, the reversed file and six seeded orders: one read count and one base count.
    func testAFastaOnlyTrimGivesOneReadCountAndOneBaseCountInAllEightOrders() async throws {
        guard await NativeToolRunner.shared.isToolAvailable(.fastp) else {
            try ToolAvailability.skipOrFail("fastp is not available in this test environment")
        }
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/fastp-single-read-order/SRR14639650-16000.fastq.gz")
        let reads = try records(fixture)
        XCTAssertEqual(reads.count, 16_000)
        var orders: [(name: String, reads: [String])] = [("file order", reads), ("reversed", Array(reads.reversed()))]
        for seed in 1...6 {
            var generator = SplitMix64(state: UInt64(seed))
            orders.append(("seed \(seed)", reads.shuffled(using: &generator)))
        }
        XCTAssertEqual(orders.count, 8)

        let fasta = try FastpPairedRunner.SingleReadAdapters.bundled().fastaURL.path
        let operation = FastpTrimOperation.adapter(sequence: nil, sequenceR2: nil, adapterFastaPath: fasta)
        var results: [String: [String]] = [:]
        for (index, order) in orders.enumerated() {
            let input = root.appendingPathComponent("in-\(index).fastq")
            try (order.reads.joined(separator: "\n") + "\n").write(to: input, atomically: true, encoding: .utf8)
            let output = root.appendingPathComponent("out-\(index).fastq")
            _ = try await FastpPairedRunner.run(
                inputURL: input, outputPath: output.path, plan: .singleEnd,
                options: FastpTrimOptions.options(for: operation, threads: 1),
                detectPairedAdapters: operation.detectsPairedAdapters,
                failureLabel: operation.failureLabel, stepNamePrefix: "lungfish fastq adapter-trim")
            let made = try counts(of: output)
            results["\(made.reads) reads and \(made.bases) bases", default: []].append(order.name)
            try FileManager.default.removeItem(at: input)
        }
        XCTAssertEqual(results.count, 1, "one read count and one base count in all 8 orders, got \(results)")
        XCTAssertEqual(Array(results.keys), ["15941 reads and 1360663 bases"],
                       "the bundled FASTA's first record is TruSeq Read 1, so this is the unnamed single-read trim's result (README)")
    }
}
