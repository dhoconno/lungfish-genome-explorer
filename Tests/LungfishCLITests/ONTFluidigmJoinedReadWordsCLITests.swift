// ONTFluidigmJoinedReadWordsCLITests.swift - The ONT Fluidigm split's summary counts the reads that joined amplicons
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane FLD, ruling FLD-BIO section 1g. A read that joined two amplicons writes only the insert beside the
// barcode that assigned it, so the run's last line says how many assigned reads did. A run with none keeps its words
// (`ONTSampleSplitEventStreamTests`).

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow
@testable import LungfishCLI

final class ONTFluidigmJoinedReadWordsCLITests: XCTestCase {
    private final class Lines: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        func append(_ line: String) { lock.lock(); lines.append(line); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return lines }
    }

    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "ont-fluidigm-joined-words")
    }

    override func tearDown() {
        if let root { TestTempDirectory.cleanup(root) }
        super.tearDown()
    }

    private static func reverseComplement(_ sequence: String) -> String {
        let table: [Character: Character] = ["A": "T", "C": "G", "G": "C", "T": "A"]
        return String(sequence.reversed().map { table[$0] ?? "N" })
    }

    /// Two reads that join the reverse strands of two amplicons and one read of one amplicon, with the CLI's defaults.
    func testTheSummaryCountsTheAssignedReadsThatJoinedAmplicons() async throws {
        let cs1 = ONTFluidigmAmpliconMaterializer.defaultForwardPrimer, cs2 = ONTFluidigmAmpliconMaterializer.defaultReversePrimer
        let barcodes = ["GTATCGTCGT", "GTGTATGCGT"]
        let inserts = [String(repeating: "ACGTTGCA", count: 8), String(repeating: "TTGACCAG", count: 8)]
        func top(_ index: Int, insert: String? = nil) -> String {
            cs1 + (insert ?? inserts[index]) + Self.reverseComplement(cs2) + barcodes[index] + "ATCTCGTATG"
        }
        let joined = Self.reverseComplement(top(0)) + Self.reverseComplement(top(1))
        // A joined read whose barcoded amplicon holds a 10-base insert, shorter than the 20 the split keeps, writes nothing.
        let unwritten = Self.reverseComplement(top(0)) + Self.reverseComplement(top(1, insert: "ACGTTGCAAC"))
        let reads = [joined, joined, top(0), unwritten]
        let input = root.appendingPathComponent("reads.fastq")
        try reads.enumerated().map { "@r\($0.offset)\n\($0.element)\n+\n\(String(repeating: "5", count: $0.element.count))\n" }
            .joined().write(to: input, atomically: true, encoding: .utf8)
        let sheet = root.appendingPathComponent("samples.csv")
        try "sample,barcode\nFLD0001,\(barcodes[0])\nFLD0002,\(barcodes[1])\n".write(to: sheet, atomically: true, encoding: .utf8)
        let output = root.appendingPathComponent("split", isDirectory: true)
        let command = try FastqONTFluidigmSamplesSubcommand.parse([input.path, "--barcodes", sheet.path, "--output", output.path])
        let lines = Lines()
        try await command.execute(emit: { lines.append($0) })

        let complete = try XCTUnwrap(lines.all.last { $0.contains("\"event\":\"complete\"") }, "\(lines.all)")
        XCTAssertTrue(complete.contains(
            "\"message\":\"2 sample bundle(s), 4 of 4 reads assigned; 2 of them were possible joined reads, and only the insert beside each read's barcode was kept\""
        ), complete)
        // The app shows the run's log lines in the Operations log, so the count reaches it there (BIO SF1).
        let log = try XCTUnwrap(lines.all.first { $0.contains("\"event\":\"log\"") }, "\(lines.all)")
        XCTAssertTrue(log.contains(
            "2 of the 4 assigned reads were possible joined reads: each holds two or more CS1 tags and two or more CS2 tags. Only the insert beside each read's barcode was kept, so any other amplicon in those reads is in no sample's bundle."
        ), log)
    }

    /// FLD-CHIMERA-HIGH-ERROR-WRONG-SAMPLE (ruling BIO-PROBES 5a). The 19 probe reads whose cut ran across an earlier
    /// amplicon are set aside, and the run says how many in a log line the app shows and in its last line.
    func testTheSummaryCountsTheReadsSetAsideForRunningAcrossTwoAmplicons() async throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/ont/fluidigm-chimera", isDirectory: true)
        let output = root.appendingPathComponent("split", isDirectory: true)
        let command = try FastqONTFluidigmSamplesSubcommand.parse([
            fixtures.appendingPathComponent("chimera-cuts.fastq").path,
            "--barcodes", fixtures.appendingPathComponent("sheet-asread.csv").path, "--output", output.path,
        ])
        let lines = Lines()
        try await command.execute(emit: { lines.append($0) })

        let complete = try XCTUnwrap(lines.all.last { $0.contains("\"event\":\"complete\"") }, "\(lines.all)")
        XCTAssertTrue(complete.contains(
            "\"message\":\"0 sample bundle(s), 19 of 19 reads assigned. 19 assigned read(s) ran across two amplicons and were set aside\""
        ), complete)
        let log = try XCTUnwrap(lines.all.first { $0.contains("\"event\":\"log\"") }, "\(lines.all)")
        XCTAssertTrue(log.contains(
            "19 of the 19 assigned reads were set aside with no insert written. In each, the stretch from the CS1 tag to the CS2 tag beside the barcode held another CS1 or CS2 tag, so it ran across two amplicons and could carry another sample's allele."
        ), log)
    }
}
