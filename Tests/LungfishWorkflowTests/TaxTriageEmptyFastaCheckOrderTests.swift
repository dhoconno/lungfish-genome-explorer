// TaxTriageEmptyFastaCheckOrderTests.swift - The routine-control check on the folder a pipeline run leaves
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X10-6, row TAXTRIAGE-PIPELINE-EMPTY-FASTA-CHECK-LATE. The row said that on the pipeline route the
// check for a clean control's routine ALIGNMENT_PER_SAMPLE failure runs after the run's cleanup, never sees the empty
// reference FASTA, and so leaves the entry in the ignored list. Lane W9-1 row 2 (08a1a0bf9, TT-CLEAN-CONTROL-ALIGN-FAILURE-IGNORED)
// made a missing FASTA count as the empty one the cleanup removed, and its test runs the cleanup on the stand-in engine
// (`TaxTriageSampleRecordFreezeTests.testACleanControlsRoutineAlignmentFailureIsNotLeftInTheIgnoredList`). This is the probe
// of the row at its base. It reads green, so the fault is not there and it stays as a pin, with the half W9-1 left unpinned,
// that a reference FASTA the cleanup kept, which is never empty, still keeps the entry.

import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

final class TaxTriageEmptyFastaCheckOrderTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try TestTempDirectory.make(prefix: "taxtriage-empty-fasta-order")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(folder)
    }

    private static let note = "NOTE: Process `NFCORE_TAXTRIAGE:TAXTRIAGE:REPORT:ALIGNMENT_PER_SAMPLE (NTC)` terminated with an error exit status (1) -- Error is ignored"

    /// Writes each of `files` below the folder, with the folders above it, as the folder of a run holds them.
    private func seed(_ files: [String: String]) throws {
        for (path, text) in files {
            let url = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    /// The folder as a pipeline run leaves it, the control's taxid map with only its header, its empty gcfmap, and no
    /// `download/` folder, since the cleanup removed the empty FASTA and the folder that held it. The entry leaves the list.
    func testTheRoutineFailureOfACleanControlLeavesTheListWhenTheCleanupRemovedItsEmptyFASTA() throws {
        try seed([
            "map/NTC.merged.taxid.tsv": "Acc\tAssembly\tOrganism_Name\tDescription\tMapped_Value\n",
            "combine/NTC.combined.gcfmap.tsv": "",
        ])

        let ignored = TaxTriageResult.detectErroredProcesses(nextflowLogText: Self.note, traceText: nil, outputDirectory: folder)

        XCTAssertEqual(ignored.map(\.taskLabel), [], "the routine failure of a clean control stayed in the ignored list: \(ignored)")
    }

    /// The cleanup keeps a reference FASTA that holds a base, so one that is there and not empty means the sample had
    /// something to align, and the failure is a real one that stays in the list.
    func testAFailureStaysInTheListWhenTheCleanupKeptANonEmptyReferenceFASTA() throws {
        try seed([
            "map/NTC.merged.taxid.tsv": "Acc\tAssembly\tOrganism_Name\tDescription\tMapped_Value\n",
            "combine/NTC.combined.gcfmap.tsv": "",
            "download/NTC.dwnld.references.fasta": ">ref\nACGT\n",
        ])

        let ignored = TaxTriageResult.detectErroredProcesses(nextflowLogText: Self.note, traceText: nil, outputDirectory: folder)

        XCTAssertEqual(ignored.map(\.taskLabel), ["NTC"], "a failure of a sample with a reference to align left the list: \(ignored)")
    }
}
