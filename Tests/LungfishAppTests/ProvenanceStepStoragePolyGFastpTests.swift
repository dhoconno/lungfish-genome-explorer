// ProvenanceStepStoragePolyGFastpTests.swift - What the Provenance tab says of poly-G trimming on a fastp step
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishApp
import LungfishWorkflow

/// FASTP-POLYG-AUTO, the row 1 ruling of reviews/X6-8.md (choice 1, words only). fastp's report holds no poly-G
/// setting, and a recipe that leaves `trimPolyG` out or names false passes no flag, so fastp's own check of the read
/// names decides. The Provenance tab says so in words drawn from the step's recorded argv, and adds no line to a step
/// whose record holds no argv, so an older record shows as it did.
final class ProvenanceStepStoragePolyGFastpTests: XCTestCase {
    /// An argv of a fused dedup and quality step, with no poly-G flag.
    private static let noFlag = ["--dedup", "--dup_calc_accuracy", "3", "-q", "15"]

    private static let decided = "decided from the read names (on for names it reads as NextSeq or NovaSeq). "
        + "Its report does not say which."

    /// The display the Inspector builds for a recorded step that ran `tool` at `version` with `argv` and no options,
    /// through the step initializer its lineage calls.
    private static func display(
        _ tool: String = "fastp", version: String = "1.3.6", argv: [String]
    ) -> ProvenanceStepStorageDisplay? {
        let step = ProvenanceStep(toolName: tool, toolVersion: version, argv: argv)
        let envelope = ProvenanceEnvelope(workflowName: "Import", toolName: "lungfish import fastq", steps: [step])
        return ProvenanceStepStorageDisplay(step, in: envelope)
    }

    private static func polyGLine(_ argv: [String], version: String = "1.3.6") -> String? {
        display(version: version, argv: argv)?.text(of: .polyGTrimming)
    }

    /// The case of the row. A step that names no poly-G flag leaves the choice to fastp, and the line says so, with
    /// the version the record holds, where it used to add no line.
    func testFastpStepWithNoPolyGFlagSaysFastpDecided() {
        let line = Self.polyGLine(Self.noFlag)
        XCTAssertEqual(line, "Not set by LGE, so fastp 1.3.6 " + Self.decided)
        XCTAssertTrue(
            line?.hasPrefix("Not set by LGE, so fastp 1.3.6 decided from the read names") == true, line ?? "no line"
        )
    }

    /// A flag the recipe passed reads as what it set, in its short or long spelling. A dedup-only fastp step passes
    /// `-G`, so it reads Off.
    func testFastpStepWithAPolyGFlagReadsWhatTheRecipeSet() {
        XCTAssertEqual(Self.polyGLine(["fastp", "-g", "--poly_g_min_len", "10"] + Self.noFlag), "On (set by the recipe)")
        XCTAssertEqual(Self.polyGLine(Self.noFlag + ["--trim_poly_g"]), "On (set by the recipe)")
        XCTAssertEqual(Self.polyGLine(["fastp", "-A", "-G", "-Q", "-L"] + Self.noFlag), "Off")
        XCTAssertEqual(Self.polyGLine(Self.noFlag + ["--disable_trim_poly_g"]), "Off")
    }

    /// A record with no argv adds no line, and neither does one that holds both flags, since nothing in it says
    /// which flag fastp took.
    func testFastpStepWithNoArgvOrBothFlagsAddsNoLine() {
        XCTAssertNil(Self.display(argv: []), "an older record shows as it did")
        XCTAssertNil(Self.polyGLine(["fastp", "-g", "-G"]))
    }

    /// The version is the record's own. A record with none names `fastp` alone and never a typed version.
    func testFastpStepWithNoRecordedVersionNamesNoVersion() {
        let words = "Not set by LGE, so fastp " + Self.decided
        XCTAssertEqual(Self.polyGLine(Self.noFlag, version: ""), words)
        XCTAssertEqual(Self.polyGLine(Self.noFlag, version: "unknown"), words)
    }

    /// Only a fastp step reads its argv for poly-G. A cutadapt step's `-g` is an adapter flag.
    func testOnlyAFastpStepReadsItsArgvForPolyG() {
        XCTAssertNil(Self.display("cutadapt", version: "5.0", argv: ["cutadapt", "-g", "file:primers.fasta"]))
        XCTAssertNil(Self.display("seqkit", version: "2.8.0", argv: ["seqkit", "-G", "-q", "15"]))
    }
}
