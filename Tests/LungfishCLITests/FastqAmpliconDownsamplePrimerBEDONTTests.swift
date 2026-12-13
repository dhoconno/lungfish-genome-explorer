// FastqAmpliconDownsamplePrimerBEDONTTests.swift - ONT reads in primer BED mode: adapters, barcodes and trimmed primers
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// FastqAmpliconDownsamplePrimerBEDONTTests feeds minimap2's recorded lines (primer-bed-ont/aligned.sam) through a stand-in
// aligner and is the default. FastqAmpliconDownsamplePrimerBEDONTConformanceTests runs the managed minimap2 through the
// leaf on the same reads: a missing tool is a skip, and with LUNGFISH_REQUIRE_TOOLS=1 it is a failure.

import Foundation
import LungfishTestSupport
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

/// A stand-in minimap2 that feeds recorded SAM text, named by unit index, to the assigner.
private struct AmpliconRecordedSAMAligner: AmpliconSAMAligning {
    let text: String

    func align(reference: URL, reads: [URL], preset: String, threads: Int, workingDirectory: URL,
               into assigner: AmpliconSAMAssigner) async throws -> (assigner: AmpliconSAMAssigner, step: AmpliconAlignerStep) {
        var assigner = assigner
        assigner.consume(Data(("@HD\tVN:1.6\n" + text).utf8))
        assigner.finish()
        return (assigner, AmpliconAlignerStep(argv: ["minimap2", "-ax", preset, "--secondary=no"], exitStatus: 0,
                                              stderr: "", version: "2.31-r1302"))
    }
}

/// The primer-bed-ont fixture (its README.md gives the provenance): 48 single ONT reads in four groups, the truth, and
/// the app's ARTIC V4.1 BED with the MN908947.3 reference.
enum AmpliconONTBEDFixture {
    struct Row {
        let unit: Int
        let readID: String
        let group: String
        let expected: String
    }

    static func path(_ name: String) -> String { AmpliconLeafHarness.fixture("primer-bed-ont/\(name)") }
    static var reads: String { path("reads.fastq") }
    static var reference: String { AmpliconLeafHarness.fixture("reference_MN908947.3.fasta") }
    static var bed: String {
        AmpliconLeafHarness.fixtures.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LungfishApp/Resources/PrimerSchemes/ARTIC-SARS-CoV-2-V4.1.lungfishprimers/primers.bed")
            .path
    }

    static func truth() throws -> [Row] {
        try String(contentsOfFile: path("truth.tsv"), encoding: .utf8).split(separator: "\n").dropFirst().map { line in
            let fields = line.split(separator: "\t").map(String.init)
            return Row(unit: Int(fields[0]) ?? -1, readID: fields[1], group: fields[2], expected: fields[4])
        }
    }

    /// The group of each read ID in an `--assignments-out` table.
    static func groups(_ table: URL) throws -> [String: String] {
        var groups: [String: String] = [:]
        for line in try String(contentsOf: table, encoding: .utf8).split(separator: "\n").dropFirst() {
            let fields = line.split(separator: "\t").map(String.init)
            if fields.count == 2 { groups[fields[0]] = fields[1] }
        }
        return groups
    }

    /// One failure line per read whose group is not the truth's, named by group and unit.
    static func check(_ groups: [String: String], _ rows: [Row], file: StaticString, line: UInt) {
        XCTAssertEqual(rows.count, 48, "the fixture holds 48 reads", file: file, line: line)
        for row in rows {
            XCTAssertEqual(groups[row.readID], row.expected, "\(row.group) unit \(row.unit) (\(row.readID))",
                           file: file, line: line)
        }
    }

    /// Every value the record gives for `key`, anywhere in it, as text.
    static func recorded(_ key: String, in node: Any) -> [String] {
        if let dictionary = node as? [String: Any] {
            return dictionary.flatMap { entry -> [String] in
                if entry.key == key, let parameter = entry.value as? [String: Any], let value = parameter["value"] { return ["\(value)"] }
                return recorded(key, in: entry.value)
            }
        }
        if let array = node as? [Any] { return array.flatMap { recorded(key, in: $0) } }
        return []
    }

    /// The tolerances a record names, as a set: one value when the record agrees with itself.
    static func tolerances(in record: URL) throws -> Set<String> {
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: record))
        return Set(recorded("primerEndTolerance", in: json) + recorded("primerBED.tolerance", in: json))
    }
}

/// F3 (SCR briefs/F3-ont-bed.md) through recorded minimap2 lines: ONT reads with adapters and barcodes, reads whose
/// primers were trimmed and real ERR10745611 reads each land on their own V4.1 amplicon, junk stays `unassigned`, and
/// the ONT end tolerance is wider than the Illumina one.
final class FastqAmpliconDownsamplePrimerBEDONTTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try TestTempDirectory.make(prefix: "amplicon-bed-ont")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(folder)
    }

    /// Runs the primer BED route on the fixture reads with `samText` as minimap2's output, cap 1,000 (every read kept),
    /// and returns the group of each read ID and what the stage found.
    private func run(platform: AmpliconPlatform, samText: String,
                     name: String) async throws -> (groups: [String: String], report: AmpliconPrimerBEDReport.Contents) {
        let parent = folder.appendingPathComponent("\(name).lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let reads = parent.appendingPathComponent("reads.fastq")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: AmpliconONTBEDFixture.reads), to: reads)
        var options = AmpliconDownsampleOptions()
        options.cap = 1000
        options.threads = 1
        options.platform = platform
        let output = folder.appendingPathComponent("\(name)-child.lungfishfastq", isDirectory: true)
        let assignments = folder.appendingPathComponent("\(name)-assignments.tsv")
        options.assignmentsOut = assignments
        let reference = URL(fileURLWithPath: AmpliconONTBEDFixture.reference)
        let scheme = try AmpliconPrimerScheme.load(bed: URL(fileURLWithPath: AmpliconONTBEDFixture.bed), reference: reference)
        let report = AmpliconPrimerBEDReport()
        let stage = AmpliconPrimerBEDStage(scheme: scheme, reference: reference, options: options,
                                           aligner: AmpliconRecordedSAMAligner(text: samText), report: report)
        let request = AmpliconDownsampleRequest(input: AmpliconDownsampleInput(reads: .single(reads), parentBundle: parent),
                                                output: output, options: options)
        _ = try await AmpliconDownsamplingService().run(request, binning: .stages(name: "primer-bed", [stage]))
        return (try AmpliconONTBEDFixture.groups(assignments), report.contents)
    }

    /// Items 1 to 3: soft-clipped adapters and barcodes never move the ends, trimmed primers still place, ONT read ends
    /// that sit 20 to 30 bases inside the outer ends place, and primer dimers and host reads stay `unassigned`.
    func testEveryFixtureReadLandsOnItsAmpliconAndJunkStaysUnassigned() async throws {
        let sam = try String(contentsOfFile: AmpliconONTBEDFixture.path("aligned.sam"), encoding: .utf8)
        let (groups, report) = try await run(platform: .ont, samText: sam, name: "recorded")
        AmpliconONTBEDFixture.check(groups, try AmpliconONTBEDFixture.truth(), file: #filePath, line: #line)
        XCTAssertEqual(report.classCounts[.unmapped], 4, "the four junk reads map nowhere")
        XCTAssertNil(report.classCounts[.span], "no fixture read is a span")
    }

    /// Item 1: an ONT read whose aligned span ends 18 bases outside both outer ends of SARS-CoV-2_1 (25 to 431), with a
    /// 60-base soft clip of adapter and barcode before it, is full on that amplicon.
    func testAnONTSpanEighteenBasesOutsideTheOuterEndsPlaces() async throws {
        let units = try AmpliconONTBEDFixture.truth().count
        let sam = (0..<units).map { "\($0)\t0\tMN908947.3\t8\t60\t60S442M5S\t*\t0\t0\t*\t*" }.joined(separator: "\n") + "\n"
        let (groups, report) = try await run(platform: .ont, samText: sam, name: "outside")
        XCTAssertEqual(Set(groups.values), ["SARS-CoV-2_1"], "every read starts at 7 and ends at 449")
        XCTAssertEqual(report.classCounts[.full], units)
    }

    /// F3 review fold 1: the record names the end tolerance the run used and no other, so an ONT run says 25 and not the
    /// Illumina 10.
    func testTheRecordNamesTheEndToleranceTheRunUsed() async throws {
        let sam = try String(contentsOfFile: AmpliconONTBEDFixture.path("aligned.sam"), encoding: .utf8)
        _ = try await run(platform: .ont, samText: sam, name: "record")
        XCTAssertEqual(try AmpliconONTBEDFixture.tolerances(in: folder.appendingPathComponent("record-child.lungfishfastq/.lungfish-provenance.json")),
                       ["25"], "an ONT run used 25, and the record says nothing else")
    }

    /// F3 review should-fix 1: the end tolerance is per platform, 10 for Illumina (sets 1a and 5a) and 25 for ONT
    /// (SCR reports/F3-ont-bed.md).
    func testTheEndToleranceIsTenForIlluminaAndTwentyFiveForONT() {
        XCTAssertEqual(AmpliconDownsamplingDefaults.primerEndTolerance(for: .illumina), 10)
        XCTAssertEqual(AmpliconDownsamplingDefaults.primerEndTolerance(for: .ont), 25)
        XCTAssertEqual(AmpliconDownsamplingDefaults.primerEndTolerance, 10, "the Illumina constant keeps its name and value (R-BIO-4 item 2)")
    }
}

/// The same fixture through the managed minimap2 (2.31) and the leaf, `--platform ont`, the app's ARTIC V4.1 BED and
/// the MN908947.3 reference.
final class FastqAmpliconDownsamplePrimerBEDONTConformanceTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try TestTempDirectory.make(prefix: "amplicon-bed-ont-conformance")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(folder)
    }

    func testEveryFixtureReadLandsOnItsAmpliconThroughMinimap2() async throws {
        _ = try await ToolAvailability.require("minimap2", environment: "minimap2")
        let child = folder.appendingPathComponent("child.lungfishfastq")
        let assignments = folder.appendingPathComponent("assignments.tsv")
        let outcome = try await AmpliconLeafHarness.run([
            AmpliconONTBEDFixture.reads, "--output", child.path, "--platform", "ont", "--cap", "1000",
            "--primer-bed", AmpliconONTBEDFixture.bed, "--reference", AmpliconONTBEDFixture.reference,
            "--assignments-out", assignments.path,
        ])
        XCTAssertEqual(outcome.status, 0, "\(outcome.last)")
        XCTAssertEqual(outcome.last["event"] as? String, "complete")
        AmpliconONTBEDFixture.check(try AmpliconONTBEDFixture.groups(assignments), try AmpliconONTBEDFixture.truth(),
                                    file: #filePath, line: #line)
        XCTAssertEqual(try AmpliconONTBEDFixture.tolerances(in: child.appendingPathComponent(".lungfish-provenance.json")), ["25"],
                       "the leaf's record names the ONT end tolerance only, not the Illumina 10")
    }
}
