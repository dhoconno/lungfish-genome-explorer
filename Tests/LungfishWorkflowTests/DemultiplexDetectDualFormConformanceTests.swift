// DemultiplexDetectDualFormConformanceTests.swift - Detect Barcodes counts a dual definition in the form the run reads
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W1-6, row DEMUX-DETECT-DUAL-FORM (ruling BIO-DUAL-FORM item 8, S3). Detect wrote each row of a Custom Definition of
// dual indexes as `i7...rc(i5)` and its other strand, reading the column only as the i5 primer's barcode. On a file whose
// read ends show the column as written it counted 0 reads for each row, while the run, which chooses the form from the
// first reads (`chooseSecondaryForm`), placed them. Detect now runs that choice on the reads it scans. Each test runs
// seqkit and Cutadapt, so the suite sits in the conformance tier and skips when either is missing. The choice itself is
// pinned without a tool in `DemultiplexDualFormTests+Votes.swift` and `DemultiplexDualFormTests+IUPAC.swift`.

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class DemultiplexDetectDualFormConformanceTests: XCTestCase {
    private var root: URL!
    private var project: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "demux-detect-dual-form")
        project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let root { TestTempDirectory.cleanup(root) }
        super.tearDown()
    }

    private typealias Row = DemultiplexDualFormTests.Row

    private func writeFASTQ(_ reads: [DemultiplexDualFormTests.Read], _ name: String) throws -> URL {
        let url = project.appendingPathComponent(name)
        let text = reads.map { "@\($0.name)\n\($0.sequence)\n+\n\(String(repeating: "I", count: $0.sequence.count))\n" }.joined()
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// The Custom Definition "K" of `rows`, loaded as the drawer loads one.
    private func kit(_ rows: [Row]) throws -> BarcodeKitDefinition {
        let csv = project.appendingPathComponent("K.csv")
        let text = "id,i7_sequence,i5_sequence\n" + rows.map { "\($0.name),\($0.first),\($0.second)\n" }.joined()
        try text.write(to: csv, atomically: true, encoding: .utf8)
        let kit = try BarcodeKitRegistry.loadCustomKit(from: csv, name: "K")
        XCTAssertEqual(kit.pairingMode, .fixedDual)
        XCTAssertEqual(kit.platform, .unknown)
        return kit
    }

    /// Detect on a file of each form, 10 reads a row on both strands at offset 0: each row counts its 10 reads. At the base
    /// the file whose read ends show the column as written counted 0 for each row, and the file of the i5 primer's
    /// barcodes counted 10.
    func testDetectCountsEachRowInTheFormItsReadsCarry() async throws {
        guard await NativeToolRunner.shared.isToolAvailable(.cutadapt),
              await NativeToolRunner.shared.isToolAvailable(.seqkit) else {
            try ToolAvailability.skipOrFail("managed cutadapt or seqkit is not installed")
            return
        }
        let rows = DemultiplexDualFormTests.threePairs
        let definition = try kit(rows)
        for primer in [false, true] {
            let label = primer ? "the i5 primer's barcodes" : "as the read ends show it"
            let reads = DemultiplexDualFormTests.reads(rows, primer: primer)
            let result = try await DemultiplexingPipeline().scout(
                inputURL: try writeFASTQ(reads, primer ? "primer.fastq" : "written.fastq"), kit: definition,
                errorRate: 0.15, progress: { _, _ in }
            )
            let hits = Dictionary(result.detections.map { ($0.barcodeID, $0.hitCount) }, uniquingKeysWith: +)
            print("DETECTFORM \(label): scanned \(result.readsScanned), hits \(hits.sorted { $0.key < $1.key }), "
                  + "unassigned \(result.unassignedCount)")
            XCTAssertEqual(result.readsScanned, 30, label)
            XCTAssertEqual(hits, ["D01": 10, "N701-S502": 10, "T01": 10], label)
            XCTAssertEqual(result.unassignedCount, 0, label)
        }
    }

    /// Detect on a file of the i5 primer's barcodes whose pairs sit 2 bases in from each end, 10 reads a row. The run's choice
    /// sees offset 0 at distances 0 and 0, so no row carries a form and the choice is only the default. Detect keeps the
    /// primer-form lines it wrote before, now beside the lines of the other form, and counts the 10 reads of each row. A stricter reading, one that took the default
    /// as a decision, would count 0 here (W1-6 review SF-2, ruling 1).
    func testDetectKeepsThePrimerLinesWhenNoRowCarriesAForm() async throws {
        guard await NativeToolRunner.shared.isToolAvailable(.cutadapt),
              await NativeToolRunner.shared.isToolAvailable(.seqkit) else {
            try ToolAvailability.skipOrFail("managed cutadapt or seqkit is not installed")
            return
        }
        let rows = DemultiplexDualFormTests.threePairs
        let label = "primer form, pairs past offset 0"
        let reads = DemultiplexDualFormTests.reads(rows, primer: true, offsets: [2])
        let result = try await DemultiplexingPipeline().scout(
            inputURL: try writeFASTQ(reads, "primer-offset.fastq"), kit: try kit(rows), errorRate: 0.15, progress: { _, _ in }
        )
        let hits = Dictionary(result.detections.map { ($0.barcodeID, $0.hitCount) }, uniquingKeysWith: +)
        print("DETECTFORM \(label): scanned \(result.readsScanned), hits \(hits.sorted { $0.key < $1.key }), "
              + "unassigned \(result.unassignedCount)")
        XCTAssertEqual(result.readsScanned, 30, label)
        XCTAssertEqual(hits, ["D01": 10, "N701-S502": 10, "T01": 10], label)
        XCTAssertEqual(result.unassignedCount, 0, label)
    }

    /// Row DEMUX-DETECT-OFFSET-PAIRS-ZERO (W1-6 review, backlog item 1, lane X5-2). Detect on a file whose read ends show the
    /// column as written, its pairs 2 bases in from each end, 10 reads a row. The choice sees offset 0 at distances 0 and 0,
    /// so no row carries a form, and Detect kept the primer lines, which count 0 reads for each row of this file. It writes
    /// the lines of both forms when no row carries one, so it counts the 10 reads of each row in either form.
    func testDetectCountsEachRowOfAFileWrittenAsTheReadEndsShowItWhenItsPairsSitPastOffsetZero() async throws {
        guard await NativeToolRunner.shared.isToolAvailable(.cutadapt),
              await NativeToolRunner.shared.isToolAvailable(.seqkit) else {
            try ToolAvailability.skipOrFail("managed cutadapt or seqkit is not installed")
            return
        }
        let rows = DemultiplexDualFormTests.threePairs
        let label = "as the read ends show it, pairs past offset 0"
        let reads = DemultiplexDualFormTests.reads(rows, primer: false, offsets: [2])
        let result = try await DemultiplexingPipeline().scout(
            inputURL: try writeFASTQ(reads, "written-offset.fastq"), kit: try kit(rows), errorRate: 0.15, progress: { _, _ in }
        )
        let hits = Dictionary(result.detections.map { ($0.barcodeID, $0.hitCount) }, uniquingKeysWith: +)
        print("DETECTFORM \(label): scanned \(result.readsScanned), hits \(hits.sorted { $0.key < $1.key }), "
              + "unassigned \(result.unassignedCount)")
        XCTAssertEqual(result.readsScanned, 30, label)
        XCTAssertEqual(hits, ["D01": 10, "N701-S502": 10, "T01": 10], label)
        XCTAssertEqual(result.unassignedCount, 0, label)
    }
}
