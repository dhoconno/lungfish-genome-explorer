// FastqAmpliconDownsampleSet8ConformanceTests.swift - Set 8's subsets that run minimap2, through the leaf
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Runs the managed minimap2 on the primer BED route through `--primer-scheme`, with the app's ARTIC SARS-CoV-2 V4.1
// bundle (set 8's reads come from A41 amplicons 1 to 10, which no fixture BED holds whole) and MN908947.3. A missing tool
// is a skip, and with LUNGFISH_REQUIRE_TOOLS=1 it is a failure. The stand-ins beside it are
// FastqAmpliconDownsampleSet8Tests and FastqAmpliconDownsampleProcessTests.

import Foundation
import LungfishTestSupport
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

/// Set 8 of the A2 sets at cap 50 (plan Lane detail, row L2, and set8_degenerate/expect.tsv), the 12 subsets that run
/// minimap2: every unit is read, every amplicons.tsv row keeps min(cap, units in), and the kept IDs are the input's.
final class FastqAmpliconDownsampleSet8ConformanceTests: XCTestCase {
    private static let cap = 50
    /// The app's built-in ARTIC SARS-CoV-2 V4.1 bundle, whose amplicons are A2's A41 amplicons.
    private static let articV41 = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Sources/LungfishWorkflow/Resources/PrimerSchemes/ARTIC-SARS-CoV-2-V4.1.lungfishprimers")
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try TestTempDirectory.make(prefix: "amplicon-set8-conformance")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(folder)
    }

    private struct Child {
        let keptIDs: [String]
        let table: String
        let unitsIn: Int
        let kept: Int
        let rows: [[String]]
    }

    private func set8(_ relative: String) -> String { AmpliconLeafHarness.fixture("set8_degenerate/\(relative)") }

    private func paired(_ subset: String, _ r1: String = "R1.fastq", _ r2: String = "R2.fastq") -> [String] {
        [set8("\(subset)/\(r1)"), "--r2", set8("\(subset)/\(r2)")]
    }

    /// Runs one subset and checks CAP and UNDERCAP on every row, that the rows hold every truth unit, and that each
    /// kept ID names a truth read (the read ID less its mate suffix).
    private func run(_ subset: String, input: [String], output: String? = nil,
                     file: StaticString = #filePath, line: UInt = #line) async throws -> Child {
        _ = try await ToolAvailability.require("minimap2", environment: "minimap2")
        let child = folder.appendingPathComponent("\(output ?? subset).lungfishfastq")
        let outcome = try await AmpliconLeafHarness.run(input + [
            "--output", child.path, "--cap", String(Self.cap),
            "--primer-scheme", Self.articV41.path,
            "--reference", AmpliconLeafHarness.fixture("reference_MN908947.3.fasta"),
        ])
        XCTAssertEqual(outcome.status, 0, "\(subset): \(outcome.last)", file: file, line: line)
        XCTAssertEqual(outcome.last["event"] as? String, "complete", subset, file: file, line: line)
        let table = try String(contentsOf: child.appendingPathComponent("amplicons.tsv"), encoding: .utf8)
        let rows = table.split(separator: "\n").dropFirst().map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
        var unitsIn = 0
        var kept = 0
        for row in rows {
            let rowIn = try XCTUnwrap(Int(row[3]), file: file, line: line)
            let rowKept = try XCTUnwrap(Int(row[7]), file: file, line: line)
            XCTAssertEqual(rowKept, min(Self.cap, rowIn), "\(subset) row \(row)", file: file, line: line)
            unitsIn += rowIn
            kept += rowKept
        }
        let keptIDs = try String(contentsOf: child.appendingPathComponent("kept-ids.txt"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        XCTAssertEqual(keptIDs.count, kept, subset, file: file, line: line)
        let truthText = try String(contentsOfFile: set8("\(subset)/truth.tsv"), encoding: .utf8)
        let truthIDs = truthText.split(separator: "\n").dropFirst().map { String($0.split(separator: "\t")[0]) }
        XCTAssertEqual(unitsIn, truthIDs.count, "\(subset): every unit is read", file: file, line: line)
        for id in keptIDs where !truthIDs.contains(where: { $0 == id || $0.hasPrefix(id + "/") || $0.hasPrefix(id + ".") }) {
            XCTFail("\(subset): kept ID \(id) names no input read", file: file, line: line)
        }
        return Child(keptIDs: keptIDs, table: table, unitsIn: unitsIn, kept: kept, rows: rows)
    }

    func testOnePairIsKept() async throws {
        let pair = try await run("one_pair", input: paired("one_pair"))
        XCTAssertEqual(pair.kept, 1)
    }

    /// F9: one ONT read runs on the primer BED route like any other input, where de novo once refused it.
    func testOneONTReadIsKept() async throws {
        let read = try await run("one_read_ont", input: [set8("one_read_ont/reads.fastq")])
        XCTAssertEqual(read.kept, 1)
    }

    func testAllOneAmpliconKeepsTheCap() async throws {
        let child = try await run("all_one_amplicon", input: paired("all_one_amplicon", "R1.fastq.gz", "R2.fastq.gz"))
        let largest = try XCTUnwrap(child.rows.max { Int($0[3]) ?? 0 < Int($1[3]) ?? 0 })
        XCTAssertEqual(largest[7], String(Self.cap))
        XCTAssertEqual(largest[8], "Capped")
    }

    func testAllUnderCapKeepsEveryRead() async throws {
        let child = try await run("all_under_cap", input: paired("all_under_cap", "R1.fastq.gz", "R2.fastq.gz"))
        XCTAssertEqual(child.kept, child.unitsIn, "output = input")
    }

    func testGzipPlainAndInterleavedGiveOneResult() async throws {
        let plain = try await run("gzip_and_plain", input: paired("gzip_and_plain"), output: "plain")
        let gzip = try await run("gzip_and_plain", input: paired("gzip_and_plain", "R1.fastq.gz", "R2.fastq.gz"), output: "gzip")
        XCTAssertEqual(gzip.keptIDs, plain.keptIDs)
        XCTAssertEqual(gzip.table, plain.table)
        let interleaved = try await run("interleaved", input: [set8("interleaved/interleaved.fastq")])
        // expect.tsv: the same result as gzip_and_plain. minimap2 reads the interleaved copy's adjacent mates as pairs,
        // so the same pairs keep the same reads and write the same table.
        XCTAssertEqual(interleaved.keptIDs, plain.keptIDs)
        XCTAssertEqual(interleaved.table, plain.table)
    }

    func testEveryMateNameStylePairsUp() async throws {
        for style in ["names_illumina18", "names_sra_fasterq", "names_sra_readids", "names_slash"] {
            let child = try await run(style, input: paired(style))
            XCTAssertTrue(child.rows.allSatisfy { $0[1] == "pair" }, "\(style): \(child.table)")
        }
    }

    func testCRLFReadsAsPlainDoes() async throws {
        let child = try await run("crlf", input: paired("crlf"))
        XCTAssertGreaterThan(child.kept, 0)
    }
}
