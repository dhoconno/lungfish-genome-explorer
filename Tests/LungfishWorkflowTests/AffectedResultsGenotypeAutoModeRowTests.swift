// AffectedResultsGenotypeAutoModeRowTests.swift - The affected row of FLD-AUTO-MODE-ONT-TAKES-ILLUMINA-ROUTE (lane AFF4)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishWorkflow

/// Lane AFF4 item 2 of session bio-s1-2026-12-11 (review FLDFIX-3 Q3). From b2be7b9dd (build 2428) `lungfish fastq genotype`
/// with `--mode auto --read-type auto`, no `--barcodes` and two or more inputs took the short-read route before it read
/// anything: floor 1, `sr` mapping, the pair-merge step, "Illumina Paired Amplicon Genotyping" and a MiSeq label. The fix is
/// 997e6b9f5 (landed bedda4aa7, build 18315). The record keeps the request's mode and read type, so it cannot tell such a
/// run from a real short-read one, and the sentence starts "If the reads were Oxford Nanopore". Only the CLI reached it:
/// the app's dialogs send an explicit mode. The kind is new and named by raw value here, so this file builds before it.
final class AffectedResultsGenotypeAutoModeRowTests: XCTestCase {
    private let autoID = "FLD-AUTO-MODE-ONT-TAKES-ILLUMINA-ROUTE"

    /// A record of `fastq <subcommand>` on `inputs` with `extra` arguments after the mode and read type.
    private func genotype(
        _ workflow: String = "Illumina Paired Amplicon Genotyping", subcommand: String = "genotype",
        inputs: [String] = ["/p/A01.lungfishfastq", "/p/A02.lungfishfastq"], mode: String = "auto",
        readType: String = "auto", extra: [String] = [], app: String = "Lungfish 2026.11.27 (18228)"
    ) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = workflow
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.argv = ["lungfish-cli", "fastq", subcommand] + inputs + [
            "--mode", mode, "--read-type", readType, "--output-dir", "/p/out", "--min-support", "1", "--preset", "mhc",
        ] + extra
        return envelope
    }

    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    func testTheAutoModeRowNamesItsKindBuildsFixAndWords() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == autoID })
        XCTAssertEqual(row.kinds.map(\.rawValue), ["genotypeAutoModeShortReadRoute"])
        XCTAssertEqual(row.firstBuild, 2428, "b2be7b9dd returned the paired route for two or more inputs")
        XCTAssertEqual(row.lastBuild, 18228, "Stable 2026.11.27, git rev-list --count v2026.11.27")
        XCTAssertEqual(row.fixCommit, "997e6b9f5", "the landed bedda4aa7, which reads the recorded platform")
        XCTAssertEqual(AffectedResults.fixCommitBuilds["997e6b9f5"], 18315, "git rev-list --count 997e6b9f5e")
        XCTAssertEqual(row.sentence, "If the reads were Oxford Nanopore, the version that made this result genotyped them as "
            + "Illumina reads, so it took a single read as a call, mapped the reads as short reads and labeled the run MiSeq.")
        XCTAssertEqual(row.whatToDo, "Run genotyping again with this version, and if the reads are Oxford Nanopore and the new "
            + "run still says Illumina Paired Amplicon Genotyping, choose --mode ont-sample-bundles.")
        XCTAssertTrue(row.mayHold(build: 18314), "a candidate packaged before the fix")
        XCTAssertFalse(row.mayHold(build: 18315), "997e6b9f5")
    }

    func testAnAutoRunOnTwoOrMoreInputsThatTookThePairedRouteShowsTheRow() throws {
        let kind = try XCTUnwrap(AffectedResultKind(rawValue: "genotypeAutoModeShortReadRoute"))
        XCTAssertEqual(AffectedResults.kind(of: genotype()), kind)
        XCTAssertEqual(shown(genotype()), [autoID])
        XCTAssertEqual(shown(genotype(inputs: ["/p/A01.lungfishfastq", "/p/A02.lungfishfastq", "/p/A03.lungfishfastq"])), [autoID])
        XCTAssertEqual(shown(genotype(app: "Lungfish 2026.8.1 (4192)")), [autoID])
        XCTAssertEqual(shown(genotype(app: "Lungfish 2026.6.1 (2427)")), [], "before b2be7b9dd")
    }

    /// One input read its platform, `--barcodes` took the demux route, an explicit mode or read type is not auto, and
    /// `genotype-cohort` is recorded only with `--read-type illumina` on an auto run (FLDFIX-3 Q3 item 3).
    func testAnotherRunShowsNoRow() {
        XCTAssertEqual(shown(genotype(inputs: ["/p/A01.lungfishfastq"])), [], "one input")
        XCTAssertEqual(shown(genotype(extra: ["--barcodes", "/p/barcodes.csv"])), [], "a barcode file")
        XCTAssertEqual(shown(genotype(mode: "illumina-paired")), [], "an explicit short-read mode")
        XCTAssertEqual(shown(genotype(readType: "illumina")), [], "an explicit read type")
        XCTAssertEqual(shown(genotype(subcommand: "genotype-cohort", readType: "illumina")), [], "the cohort subcommand")
        XCTAssertFalse(shown(genotype("ONT Sample Bundle Amplicon Genotyping")).contains(autoID), "the ONT route")
    }
}
