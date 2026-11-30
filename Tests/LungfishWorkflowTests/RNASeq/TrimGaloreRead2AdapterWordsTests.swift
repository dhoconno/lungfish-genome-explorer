// TrimGaloreRead2AdapterWordsTests.swift - A paired call with no read 2 adapter of its own says that read 2 uses the read 1
// adapter (backlog zero, lane W9-5, row TRIMGALORE-READ2-ADAPTER-NONE-WORDS, ruling BIO-b)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Trim Galore 2.3.0 with `--paired --illumina` and no `--adapter2` cut read 2 at the read 1 adapter (the BIO-b measure of
// 10 pairs, which all came out at 60 bp), so a record that read "none" for read 2 said the opposite of what happened.

import XCTest
import Foundation
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

final class TrimGaloreRead2AdapterWordsTests: XCTestCase {
    static let words = "none set (read 2 uses the read 1 adapter)"

    private func step(_ sample: String, name: String, sequence: String, read2: String) -> ProvenanceStep {
        ProvenanceStep(
            toolName: "trim_galore", toolVersion: "2.3.0", argv: ["trim_galore"],
            resolvedOptions: [
                "sample": .string(sample), "adapterName": .string(name), "adapterSequence": .string(sequence),
                "adapterRead2": .string(read2),
            ], exitStatus: 0, wallTimeSeconds: 1, startedAt: Date(), completedAt: Date(),
            managedToolID: ManagedToolID(rawValue: "trim_galore"))
    }

    /// The saved C7 report is a paired call's (`"mode": "paired-end"`) and its `adapters_r2` is empty.
    func testAPairedCallWithNoRead2AdapterSaysThatRead2UsesTheRead1Adapter() throws {
        let report = try TrimGaloreAdapterReportTests.illuminaReport()
        let text = String(decoding: report, as: UTF8.self)
        XCTAssertTrue(text.contains(#""mode": "paired-end""#) && text.contains(#""adapters_r2": []"#))
        let lines = TrimGaloreAdapterReport.read(reports: [report], console: TrimGaloreAdapterReportTests.illuminaLine).lines
        XCTAssertEqual(lines["adapterRead2"], .string(Self.words))
    }

    /// Single reads have no read 2, so the line stays "none".
    func testASingleReadCallKeepsNone() throws {
        let text = String(decoding: try TrimGaloreAdapterReportTests.illuminaReport(), as: UTF8.self)
        let single = text.replacingOccurrences(of: #""mode": "paired-end""#, with: #""mode": "single-end""#)
        XCTAssertNotEqual(single, text)
        let lines = TrimGaloreAdapterReport.read(
            reports: [Data(single.utf8)], console: TrimGaloreAdapterReportTests.illuminaLine).lines
        XCTAssertEqual(lines["adapterRead2"], .string("none"))
    }

    /// A report that names a read 2 adapter states it, as before, and a report with no `mode` line reads as it did.
    func testAReadTwoAdapterStaysAsTheReportHoldsItAndAReportWithNoModeKeepsNone() throws {
        let text = String(decoding: try TrimGaloreAdapterReportTests.illuminaReport(), as: UTF8.self)
        let named = text.replacingOccurrences(of: #""adapters_r2": []"#, with: #""adapters_r2": ["GATCGTCGGACT"]"#)
        XCTAssertEqual(
            TrimGaloreAdapterReport.read(reports: [Data(named.utf8)], console: "").lines["adapterRead2"], .string("GATCGTCGGACT"))
        let noMode = text.replacingOccurrences(of: #""mode": "paired-end","#, with: "")
        XCTAssertNotEqual(noMode, text)
        XCTAssertEqual(TrimGaloreAdapterReport.read(reports: [Data(noMode.utf8)], console: "").lines["adapterRead2"], .string("none"))
    }

    /// The sentence for samples that got different adapters never names the new words as a read 2 adapter, so a record of
    /// before this change (which says "none") and one of after group together, and a named read 2 adapter still shows.
    func testDifferentAdaptersTreatsTheNewWordsAndNoneAsNoRead2Adapter() {
        let illumina = ("Illumina", "AGATCGGAAGAGC"), nextera = ("Nextera", "CTGTCTCTTATA")
        XCTAssertNil(TrimGaloreAdapterReport.differentAdapters(in: [
            step("S1", name: illumina.0, sequence: illumina.1, read2: Self.words),
            step("S2", name: illumina.0, sequence: illumina.1, read2: "none"),
        ]))
        XCTAssertEqual(
            TrimGaloreAdapterReport.differentAdapters(in: [
                step("S1", name: illumina.0, sequence: illumina.1, read2: Self.words),
                step("S2", name: nextera.0, sequence: nextera.1, read2: Self.words),
            ]),
            "Trim Galore chose different adapters for the samples of this result, the Illumina adapter AGATCGGAAGAGC for S1 "
                + "and the Nextera adapter CTGTCTCTTATA for S2.")
        XCTAssertEqual(
            TrimGaloreAdapterReport.differentAdapters(in: [
                step("S1", name: illumina.0, sequence: illumina.1, read2: "GATCGTCGGACT"),
                step("S2", name: illumina.0, sequence: illumina.1, read2: Self.words),
            ]),
            "Trim Galore chose different adapters for the samples of this result, the Illumina adapter AGATCGGAAGAGC with the "
                + "read 2 adapter GATCGTCGGACT for S1 and the Illumina adapter AGATCGGAAGAGC for S2.")
    }
}
