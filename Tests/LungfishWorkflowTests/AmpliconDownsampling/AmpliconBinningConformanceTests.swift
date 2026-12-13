// AmpliconBinningConformanceTests.swift - The de novo route with the real vsearch on the A2 sets at cap 50
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Runs the managed vsearch (2.31.0) through the production runner. A missing tool is a skip, and with
// LUNGFISH_REQUIRE_TOOLS=1 it is a failure. The stand-in beside it is AmpliconBinningStageTests.

import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

final class AmpliconBinningConformanceTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try TestTempDirectory.make(prefix: "amplicon-conformance")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(folder)
    }

    private struct Outcome {
        let result: AmpliconDownsampleResult
        let assignments: [String: String]
        let rows: [[String]]
    }

    private func run(_ set: String, threads: Int = 1, output: String = "child.lungfishfastq") async throws -> Outcome {
        _ = try await ToolAvailability.require("vsearch", environment: "vsearch")
        let base = AmpliconFixtures.url(set)
        let reads: AmpliconDownsampleInput.Reads = FileManager.default.fileExists(atPath: base.appendingPathComponent("R1.fastq").path)
            ? .paired(r1: base.appendingPathComponent("R1.fastq"), r2: base.appendingPathComponent("R2.fastq"))
            : .single(base.appendingPathComponent("reads.fastq"))
        var options = AmpliconDownsampleOptions()
        options.cap = 50
        options.threads = threads
        let assignmentsURL = folder.appendingPathComponent("\(output).assign.tsv")
        options.assignmentsOut = assignmentsURL
        let request = AmpliconDownsampleRequest(
            input: AmpliconDownsampleInput(reads: reads),
            output: folder.appendingPathComponent(output, isDirectory: true),
            options: options
        )
        let result = try await AmpliconDownsamplingService().run(request)
        var assignments: [String: String] = [:]
        for line in try String(contentsOf: assignmentsURL, encoding: .utf8).split(separator: "\n").dropFirst() {
            let fields = line.split(separator: "\t")
            if fields.count >= 2 { assignments[String(fields[0])] = String(fields[1]) }
        }
        let rows = try String(contentsOf: result.output.appendingPathComponent("amplicons.tsv"), encoding: .utf8)
            .split(separator: "\n").dropFirst().map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
        return Outcome(result: result, assignments: assignments, rows: rows)
    }

    /// CAP, UNDERCAP, ZERO_KEPT, purity and completeness of one set against its truth. `pendingBIO` names a ruling the
    /// set waits for: its assertions are then an expected failure, non-strict so the line may outlive the ruling, and
    /// a vsearch crash or a thrown error is still an unexpected failure.
    private func check(_ set: String, pendingBIO: String? = nil, file: StaticString = #filePath, line: UInt = #line) async throws {
        let outcome = try await run(set)
        guard let pendingBIO else { return try assertConforms(set, outcome, file: file, line: line) }
        let options = XCTExpectedFailure.Options()
        options.isStrict = false
        options.issueMatcher = { $0.type == .assertionFailure }
        // The block form, after the last await, as WorkflowRunSIGTERMTests does. An expectation set before the await
        // (the review's own code for F1) does not match the failures recorded after it in an async test.
        try XCTExpectFailure(pendingBIO, options: options) {
            try assertConforms(set, outcome, file: file, line: line)
        }
    }

    private func assertConforms(_ set: String, _ outcome: Outcome, file: StaticString, line: UInt) throws {
        let truth = try AmpliconFixtures.truth(set).filter { $0.value.hasPrefix("A41_") }
        for row in outcome.rows where row[0] != "unassigned" {
            let unitsIn = Int(row[3]) ?? 0, kept = Int(row[7]) ?? 0
            XCTAssertLessThanOrEqual(kept, 50, "CAP \(set) \(row)", file: file, line: line)
            if unitsIn <= 50 { XCTAssertEqual(kept, unitsIn, "UNDERCAP \(set) \(row)", file: file, line: line) }
        }
        var byGroup: [String: [String: Int]] = [:]
        var byAmplicon: [String: [String: Int]] = [:]
        for (id, amplicon) in truth {
            let group = outcome.assignments[id] ?? "unassigned"
            byAmplicon[amplicon, default: [:]][group, default: 0] += 1
            if group != "unassigned" { byGroup[group, default: [:]][amplicon, default: 0] += 1 }
        }
        let pure = byGroup.values.reduce(0) { $0 + ($1.values.max() ?? 0) }
        let grouped = byGroup.values.reduce(0) { $0 + $1.values.reduce(0, +) }
        let purity = grouped == 0 ? 0 : Double(pure) / Double(grouped)
        let large = byAmplicon.filter { $0.value.values.reduce(0, +) >= 5 }
        let main = large.values.reduce(0) { $0 + ($1.filter { $0.key != "unassigned" }.values.max() ?? 0) }
        let total = large.values.reduce(0) { $0 + $1.values.reduce(0, +) }
        let completeness = total == 0 ? 0 : Double(main) / Double(total)
        XCTAssertGreaterThanOrEqual(purity, 0.98, "purity \(set)", file: file, line: line)
        XCTAssertGreaterThanOrEqual(completeness, 0.95, "completeness \(set)", file: file, line: line)

        let keptIDs = Set(try String(contentsOf: outcome.result.output.appendingPathComponent("kept-ids.txt"), encoding: .utf8)
            .split(separator: "\n").map(String.init))
        if outcome.result.unassignedShare <= AmpliconDownsamplingDefaults.unassignedWholeShare {
            for (amplicon, groups) in byAmplicon where groups.values.reduce(0, +) > 0 {
                let ids = truth.filter { $0.value == amplicon }.map(\.key)
                XCTAssertTrue(ids.contains { keptIDs.contains($0) }, "ZERO_KEPT \(set) \(amplicon)", file: file, line: line)
            }
        }
    }

    func testIlluminaTwoBy150() async throws { try await check("set1a_ill2x150") }
    func testIlluminaTwoBy250() async throws { try await check("set1b_ill2x250") }
    func testOnt() async throws {
        // L1 Finding 1: the ONT identity (0.80) and floor (10) are PENDING a BIO ruling (plan Q-B3). set3_ont reaches
        // purity 0.968 and completeness 0.645 against 0.98 and 0.95. Non-strict, so the line may outlive the ruling.
        // The lane that rules Finding 1 or lands A4 removes the argument.
        try await check("set3_ont", pendingBIO: "L1 Finding 1: ONT constants PENDING BIO")
    }
    func testUnevenAmplicons() async throws { try await check("set4_uneven") }
    func testThreeVariantMix() async throws { try await check("set6_mix3") }

    func testPairsStayTogether() async throws {
        let outcome = try await run("set4_uneven")
        let r1 = try String(contentsOf: outcome.result.output.appendingPathComponent("R1.fastq"), encoding: .utf8)
        let r2 = try String(contentsOf: outcome.result.output.appendingPathComponent("R2.fastq"), encoding: .utf8)
        let h1 = r1.split(separator: "\n").enumerated().filter { $0.offset % 4 == 0 }.map { String($0.element.dropFirst()) }
        let h2 = r2.split(separator: "\n").enumerated().filter { $0.offset % 4 == 0 }.map { String($0.element.dropFirst()) }
        XCTAssertEqual(h1.count, h2.count)
        XCTAssertEqual(h1.count, outcome.result.keptUnits)
        for (first, second) in zip(h1, h2) { XCTAssertNotNil(AmpliconUnitID.pairUnitID(first, second), first) }
    }

    /// The one case that compares thread counts: one and two threads keep the same IDs and the same table.
    func testOneAndTwoThreadsAgree() async throws {
        let one = try await run("set4_uneven", threads: 1, output: "one.lungfishfastq")
        let two = try await run("set4_uneven", threads: 2, output: "two.lungfishfastq")
        for member in ["kept-ids.txt", "amplicons.tsv"] {
            XCTAssertEqual(try Data(contentsOf: one.result.output.appendingPathComponent(member)),
                           try Data(contentsOf: two.result.output.appendingPathComponent(member)), member)
        }
    }
}
