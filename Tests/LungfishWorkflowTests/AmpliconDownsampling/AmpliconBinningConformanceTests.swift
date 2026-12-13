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

    private func run(_ set: String, threads: Int = 1, output: String = "child.lungfishfastq",
                     readsFolder: URL? = nil) async throws -> Outcome {
        _ = try await ToolAvailability.require("vsearch", environment: "vsearch")
        let base = readsFolder ?? AmpliconFixtures.url(set)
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

        // No shared main group (X2): neighboring tiles, whose product ends are offset, stay apart (11/21 style).
        var mainOwners: [String: String] = [:]
        for (amplicon, groups) in large {
            guard let main = groups.filter({ $0.key != "unassigned" }).max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key
            else { continue }
            XCTAssertNil(mainOwners[main], "SHARED_MAIN \(set) \(amplicon) and \(mainOwners[main] ?? "") share \(main)",
                         file: file, line: line)
            mainOwners[main] = amplicon
        }

        // ZERO_KEPT. `unassigned` is capped at any share since R-BIO-1 item 4, so every amplicon with a unit in a group
        // of its own keeps a read.
        let keptIDs = try keptIDs(outcome)
        for (amplicon, groups) in byAmplicon where groups.contains(where: { $0.key != "unassigned" && $0.value > 0 }) {
            let ids = truth.filter { $0.value == amplicon }.map(\.key)
            XCTAssertTrue(ids.contains { keptIDs.contains($0) }, "ZERO_KEPT \(set) \(amplicon)", file: file, line: line)
        }
    }

    private func keptIDs(_ outcome: Outcome) throws -> Set<String> {
        Set(try String(contentsOf: outcome.result.output.appendingPathComponent("kept-ids.txt"), encoding: .utf8)
            .split(separator: "\n").map(String.init))
    }

    /// Mixture set 6, the tiny analog of R-BIO-1 line A: each amplicon is one sample of its reads, so each variant's
    /// kept share stays within three hypergeometric standard deviations of its input share. A variant split into a
    /// group of its own would keep every read and fail this.
    func testMixtureKeepsEachVariantsShare() async throws {
        let set = "set6_mix3"
        let outcome = try await run(set)
        try assertConforms(set, outcome, file: #filePath, line: #line)
        let kept = try keptIDs(outcome)
        var input: [String: [String: Int]] = [:], held: [String: [String: Int]] = [:]
        for line in try String(contentsOf: AmpliconFixtures.url("\(set)/truth.tsv"), encoding: .utf8).split(separator: "\n").dropFirst() {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 5, f[2].hasPrefix("A41_") else { continue }
            input[f[2], default: [:]][f[4], default: 0] += 1
            if kept.contains(f[0]) { held[f[2], default: [:]][f[4], default: 0] += 1 }
        }
        XCTAssertEqual(input.count, 4)
        for (amplicon, variants) in input {
            let total = Double(variants.values.reduce(0, +)), keptTotal = Double((held[amplicon] ?? [:]).values.reduce(0, +))
            for (variant, count) in variants {
                let share = Double(count) / total
                let expected = keptTotal * share
                let sd = (keptTotal * share * (1 - share) * (total - keptTotal) / max(total - 1, 1)).squareRoot()
                let got = Double(held[amplicon]?[variant] ?? 0)
                XCTAssertLessThanOrEqual(abs(got - expected), 3 * sd + 1, "AF \(amplicon) \(variant) kept \(got) of \(keptTotal)")
            }
        }
    }

    /// A span set made from set1b: 20 pairs whose R1 is the start of amplicon 1 and whose R2 reads back from the end of
    /// amplicon 3, as a span product of one pool gives. Their centroid shares its start with one group and its end with
    /// another, so the span rule pools it into the capped `unassigned` group and it never caps alone (R-BIO-1 item 1).
    func testSpanProductsPoolIntoUnassigned() async throws {
        let set = "set1b_ill2x250"
        let base = AmpliconFixtures.url(set)
        var products: [String: String] = [:]
        try AmpliconSequenceFile.forEach(base.appendingPathComponent("amplicons.fasta")) { label, sequence in
            products[String(label.split(separator: " ").first ?? "")] = String(decoding: sequence, as: UTF8.self)
        }
        let first = try XCTUnwrap(products["A41_001"]), third = try XCTUnwrap(products["A41_003"])
        let r1 = String(first.prefix(250))
        let r2 = String(decoding: AmpliconMergePairsStage.reverseComplement(Array(third.suffix(250).utf8)), as: UTF8.self)
        let quality = String(repeating: "I", count: 250)
        var spanIDs: [String] = []
        var extra1 = "", extra2 = ""
        for index in 0..<20 {
            let id = "A2SIM:1:HSIMF1B:1:1101:9000:\(index)"
            spanIDs.append(id)
            extra1 += "@\(id) 1:N:0:ATCACG\n\(r1)\n+\n\(quality)\n"
            extra2 += "@\(id) 2:N:0:ATCACG\n\(r2)\n+\n\(quality)\n"
        }
        let folder = self.folder!
        let spanSet = folder.appendingPathComponent("span-set", isDirectory: true)
        try FileManager.default.createDirectory(at: spanSet, withIntermediateDirectories: true)
        for (name, extra) in [("R1.fastq", extra1), ("R2.fastq", extra2)] {
            let text = try String(contentsOf: base.appendingPathComponent(name), encoding: .utf8)
            try Data((text + extra).utf8).write(to: spanSet.appendingPathComponent(name))
        }
        let outcome = try await run(set, readsFolder: spanSet)
        for id in spanIDs {
            XCTAssertEqual(outcome.assignments[id] ?? "unassigned", "unassigned", "SPAN \(id)")
        }
        try assertConforms(set, outcome, file: #filePath, line: #line)
    }

    /// SEED-MIXED-BIN (S2, SCR reports/F4-memory-parity.md, Continuation): SRR42166022 holds a template switch whose
    /// pair reads forward from amplicon 21's start and back from amplicon 11's end, 81 times as common as amplicon 11's
    /// own 44 products. The pair does not merge, so its centroid is joined, and it is heavier than 11's centroid, so the
    /// centroid merge judged it first. In one orientation 11's product joined it through the R1-half fallback (seed 1);
    /// in the other 21's centroid did, through the empty-root recheck (seed 42). Here set1b holds 60 such pairs between
    /// amplicon 1 (120 pairs) and amplicon 4 (20 pairs, under the cap of 50), R1 forward from amplicon 1's start when
    /// `forwardFromDeep`, else R1 back from amplicon 4's end. The chimera rule pools them. Amplicon 4 must keep
    /// every unit, the switched pairs go to the capped `unassigned` group and no group holds two amplicons.
    private func checkTemplateSwitch(forwardFromDeep: Bool) async throws {
        let set = "set1b_ill2x250"
        let base = AmpliconFixtures.url(set)
        var products: [String: String] = [:]
        try AmpliconSequenceFile.forEach(base.appendingPathComponent("amplicons.fasta")) { label, sequence in
            products[String(label.split(separator: " ").first ?? "")] = String(decoding: sequence, as: UTF8.self)
        }
        let deep = try XCTUnwrap(products["A41_001"]), shallow = try XCTUnwrap(products["A41_004"])
        let rc = { (text: String) in String(decoding: AmpliconMergePairsStage.reverseComplement(Array(text.utf8)), as: UTF8.self) }
        // Forward from the deep start and back from the shallow end, or the same molecule read from its other end.
        let deepStart = String(deep.prefix(250)), shallowEndBack = rc(String(shallow.suffix(250)))
        let (r1, r2) = forwardFromDeep ? (deepStart, shallowEndBack) : (shallowEndBack, deepStart)
        let quality = String(repeating: "I", count: 250)
        var switchIDs: [String] = []
        var extra1 = "", extra2 = ""
        for index in 0..<60 {
            let id = "A2SIM:1:HSIMF1B:1:1101:9100:\(index)"
            switchIDs.append(id)
            extra1 += "@\(id) 1:N:0:ATCACG\n\(r1)\n+\n\(quality)\n"
            extra2 += "@\(id) 2:N:0:ATCACG\n\(r2)\n+\n\(quality)\n"
        }
        let switchSet = folder.appendingPathComponent(forwardFromDeep ? "switch-forward" : "switch-back", isDirectory: true)
        try FileManager.default.createDirectory(at: switchSet, withIntermediateDirectories: true)
        for (name, extra) in [("R1.fastq", extra1), ("R2.fastq", extra2)] {
            let text = try String(contentsOf: base.appendingPathComponent(name), encoding: .utf8)
            try Data((text + extra).utf8).write(to: switchSet.appendingPathComponent(name))
        }
        let outcome = try await run(set, output: switchSet.lastPathComponent + ".lungfishfastq", readsFolder: switchSet)
        let truth = try AmpliconFixtures.truth(set)
        let shallowIDs = truth.filter { $0.value == "A41_004" }.map(\.key)
        let kept = try keptIDs(outcome)
        XCTAssertEqual(shallowIDs.count, 20)
        XCTAssertEqual(shallowIDs.filter { kept.contains($0) }.count, 20, "LOW_COVERAGE A41_004 keeps every unit")
        let deepGroups = Set(truth.filter { $0.value == "A41_001" }.compactMap { outcome.assignments[$0.key] })
        let shallowGroups = Set(shallowIDs.compactMap { outcome.assignments[$0] })
        XCTAssertTrue(deepGroups.isDisjoint(with: shallowGroups.subtracting(["unassigned"])), "SHARED A41_001 and A41_004")
        for id in switchIDs {
            XCTAssertEqual(outcome.assignments[id] ?? "unassigned", "unassigned", "SWITCH \(id)")
        }
        try assertConforms(set, outcome, file: #filePath, line: #line)
    }

    func testTemplateSwitchReadForwardFromTheDeepAmpliconPoolsIntoUnassigned() async throws {
        try await checkTemplateSwitch(forwardFromDeep: true)
    }

    func testTemplateSwitchReadBackFromTheShallowAmpliconPoolsIntoUnassigned() async throws {
        try await checkTemplateSwitch(forwardFromDeep: false)
    }

    /// R-BIO-4 item 1, the tiny analog of set 5a: set1a (2 x 150, about 400 bp products) with three pairs in ten primer
    /// trimmed, R1 losing its first 33 bases and R2 its first 22, as SRA reads with V5.3.2's primers removed. The
    /// trimmed and untrimmed copies of an amplicon must make one group, so completeness holds at 0.95. This set passes
    /// at the old tolerance of 10 as well, because each trimmed copy reaches its untrimmed centroid at assignment, so it
    /// guards the route end to end, and AmpliconProductEndRulesTests holds the join rule that set 5a needed (D1 section 1).
    func testPrimerTrimmedCopiesJoinTheirAmplicon() async throws {
        let set = "set1a_ill2x150"
        let base = AmpliconFixtures.url(set)
        let trimmedSet = folder.appendingPathComponent("trimmed-set", isDirectory: true)
        try FileManager.default.createDirectory(at: trimmedSet, withIntermediateDirectories: true)
        var trimmed = 0
        for (name, cut) in [("R1.fastq", 33), ("R2.fastq", 22)] {
            let lines = try String(contentsOf: base.appendingPathComponent(name), encoding: .utf8)
                .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            var out: [String] = []
            var record = 0
            while record * 4 + 3 < lines.count {
                var four = Array(lines[record * 4..<record * 4 + 4])
                if [0, 3, 6].contains(record % 10) {
                    four[1] = String(four[1].dropFirst(cut))
                    four[3] = String(four[3].dropFirst(cut))
                    if name == "R1.fastq" { trimmed += 1 }
                }
                out += four
                record += 1
            }
            try Data((out.joined(separator: "\n") + "\n").utf8).write(to: trimmedSet.appendingPathComponent(name))
        }
        XCTAssertEqual(trimmed, 76, "30% of set1a's 251 pairs are trimmed")
        let outcome = try await run(set, readsFolder: trimmedSet)
        try assertConforms(set, outcome, file: #filePath, line: #line)
    }

    func testIlluminaTwoBy150() async throws { try await check("set1a_ill2x150") }
    func testIlluminaTwoBy250() async throws { try await check("set1b_ill2x250") }
    /// R-BIO-2 items 1 and 3: de novo bins mixed unrelated ONT amplicons (set3 purity 0.74 to 0.80), so the real route
    /// refuses ONT reads with no primer BED (exit 65) before vsearch runs. A validated ONT mode (A5) turns this back
    /// into a conformance check.
    func testOnt() async throws {
        _ = try await ToolAvailability.require("vsearch", environment: "vsearch")
        let child = folder.appendingPathComponent("ont.lungfishfastq", isDirectory: true)
        var options = AmpliconDownsampleOptions()
        options.cap = 50
        options.threads = 1
        let request = AmpliconDownsampleRequest(
            input: AmpliconDownsampleInput(reads: .single(AmpliconFixtures.url("set3_ont/reads.fastq"))),
            output: child, options: options
        )
        do {
            _ = try await AmpliconDownsamplingService().run(request)
            XCTFail("ONT de novo must be refused")
        } catch let error as AmpliconDownsampleError {
            XCTAssertEqual(error.exitCode, 65)
            XCTAssertTrue(error.localizedDescription.hasPrefix("De novo amplicon bins are not validated for Oxford Nanopore"))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: child.path))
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

    /// The same pairs as two files and interleaved keep the same units and the same table (L2 continuation, S2).
    func testInterleavedPairsKeepTheSameReadsAsTwoFiles() async throws {
        let base = AmpliconFixtures.url("set4_uneven")
        let split = { (url: URL) throws -> [Substring] in
            try String(contentsOf: url, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false).dropLast()
                .map { $0 }
        }
        let r1 = try split(base.appendingPathComponent("R1.fastq")), r2 = try split(base.appendingPathComponent("R2.fastq"))
        var text = ""
        for start in stride(from: 0, to: r1.count, by: 4) {
            text += r1[start..<(start + 4)].joined(separator: "\n") + "\n" + r2[start..<(start + 4)].joined(separator: "\n") + "\n"
        }
        let interleaved = folder.appendingPathComponent("interleaved", isDirectory: true)
        try FileManager.default.createDirectory(at: interleaved, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: interleaved.appendingPathComponent("reads.fastq"))
        let two = try await run("set4_uneven", output: "two-files.lungfishfastq")
        let one = try await run("set4_uneven", output: "interleaved.lungfishfastq", readsFolder: interleaved)
        XCTAssertGreaterThan(two.result.amplicons, 0)
        for member in ["kept-ids.txt", "amplicons.tsv"] {
            XCTAssertEqual(try Data(contentsOf: one.result.output.appendingPathComponent(member)),
                           try Data(contentsOf: two.result.output.appendingPathComponent(member)), member)
        }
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
