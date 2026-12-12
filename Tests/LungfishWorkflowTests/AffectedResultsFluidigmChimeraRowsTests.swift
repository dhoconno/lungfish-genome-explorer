// AffectedResultsFluidigmChimeraRowsTests.swift - The affected rows of FLD-CHIMERA-HIGH-ERROR-WRONG-SAMPLE (lane AFF4)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishWorkflow

/// Lane AFF4 item 1 of session bio-s1-2026-12-11 (review FLDFIX Q5). Nothing repairs these results on open: the loader keeps
/// every row of a CSV with no `call` column, and the written inserts stay in the sample bundles.
///
/// - The split. From b7a67e264d (build 15484, `git rev-list --count`) the ONT Fluidigm split cut a read that joined two
///   amplicons and could write one part into another sample's bundle. 425da7ea8 (landed f17556a37, build 18304) sets
///   such reads aside. FLUIDIGM-CHIMERA-INSERT covers builds up to 15288 and stays.
/// - The genotype result. From b2be7b9dd (build 2428) the sample-bundle route counted a row held by 1 read as a call.
///   48d149990 (landed de46cdeb8, build 18309, the last commit of ruling 5b) needs 2 reads and marks the rest not called.
///   The kind is new and named by raw value here, so this file builds before the row exists.
final class AffectedResultsFluidigmChimeraRowsTests: XCTestCase {
    private let splitID = "FLD-CHIMERA-HIGH-ERROR-WRONG-SAMPLE"
    private let callID = "FLD-CHIMERA-HIGH-ERROR-ONE-READ-CALL"

    private func record(_ workflow: String, argv: [String], app: String = "Lungfish 2026.11.27 (18228)") -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = workflow
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.argv = argv
        return envelope
    }

    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    private func row(_ id: String) throws -> AffectedResultRow {
        try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == id }, id)
    }

    private func split(app: String) -> ProvenanceEnvelope {
        record("lungfish fastq ont-fluidigm-samples", argv: [
            "lungfish-cli", "fastq", "ont-fluidigm-samples", "/p/run.lungfishfastq", "--samples", "/p/sheet.csv",
        ], app: app)
    }

    /// A `fastq genotype` record of `subcommand` on two sample bundles with `mode`, as `request.argv` writes it.
    private func genotype(
        _ workflow: String = "ONT Sample Bundle Amplicon Genotyping", subcommand: String = "genotype",
        mode: String = "ont-sample-bundles", minSupport: String = "1", app: String = "Lungfish 2026.11.27 (18228)"
    ) -> ProvenanceEnvelope {
        record(workflow, argv: [
            "lungfish-cli", "fastq", subcommand, "/p/A01.lungfishfastq", "/p/A02.lungfishfastq", "--mode", mode,
            "--read-type", "auto", "--output-dir", "/p/out", "--min-support", minSupport, "--preset", "mhc",
        ], app: app)
    }

    // MARK: - The split

    func testTheSplitRowNamesItsKindBuildsFixAndWords() throws {
        let row = try row(splitID)
        XCTAssertEqual(row.kinds.map(\.rawValue), ["ontFluidigmSampleSplit"])
        XCTAssertEqual(row.firstBuild, 15484, "b7a67e264d, the oldest of the four cut commits")
        XCTAssertEqual(row.lastBuild, 18228, "Stable 2026.11.27")
        XCTAssertEqual(row.fixCommit, "425da7ea8", "the landed f17556a37")
        XCTAssertEqual(AffectedResults.fixCommitBuilds["425da7ea8"], 18304, "git rev-list --count 425da7ea82")
        XCTAssertEqual(row.sentence, "If a read of this run held two amplicons, the version that made it could write another "
            + "sample's amplicon into a sample bundle.")
        XCTAssertEqual(row.whatToDo, "Run ONT Fluidigm Sample Split again with this version, which sets those reads aside and "
            + "says how many.")
    }

    func testASplitRecordShowsTheRowFromTheCutToItsFix() throws {
        XCTAssertTrue(shown(split(app: "Lungfish 2026.11.24 (17377)")).contains(splitID))
        XCTAssertTrue(shown(split(app: "Lungfish 2026.11.27 (18228)")).contains(splitID))
        let older = shown(split(app: "Lungfish 2026.11.23 (15288)"))
        XCTAssertFalse(older.contains(splitID), "before the cut")
        XCTAssertTrue(older.contains("FLUIDIGM-CHIMERA-INSERT"), "the older row stays")
        let row = try row(splitID)
        XCTAssertTrue(row.mayHold(build: 18303), "a candidate packaged before the fix")
        XCTAssertFalse(row.mayHold(build: 18304), "425da7ea8")
    }

    // MARK: - The genotype result

    func testTheCallRowNamesItsKindBuildsFixAndWords() throws {
        let row = try row(callID)
        XCTAssertEqual(row.kinds.map(\.rawValue), ["ontSampleBundleGenotype"])
        XCTAssertEqual(row.firstBuild, 2428, "b2be7b9dd brought the sample-bundle route")
        XCTAssertEqual(row.lastBuild, 18228, "Stable 2026.11.27")
        XCTAssertEqual(row.fixCommit, "48d149990", "the landed de46cdeb8")
        XCTAssertEqual(AffectedResults.fixCommitBuilds["48d149990"], 18309, "git rev-list --count 48d149990e")
        XCTAssertEqual(row.sentence, "If a sample in this result is held by a single read, the version that made it counted "
            + "that read as a call, and a read that joined two amplicons can put another sample's allele in a sample.")
        XCTAssertEqual(row.whatToDo, "Run genotyping again with this version from sample bundles made with it, which needs 2 "
            + "reads for a call and keeps single-read rows in the CSV marked not called.")
    }

    /// The command carries `--mode ont-sample-bundles` on both subcommands and on the app's routes, and an auto run that
    /// took the route records its workflow name. A higher `--min-support` gated only haplotype evidence (FLDFIX2:59).
    func testASampleBundleGenotypeRecordShowsTheRow() throws {
        let kind = try XCTUnwrap(AffectedResultKind(rawValue: "ontSampleBundleGenotype"))
        XCTAssertEqual(AffectedResults.kind(of: genotype()), kind)
        XCTAssertEqual(shown(genotype()), [callID])
        XCTAssertEqual(shown(genotype(subcommand: "genotype-cohort")), [callID], "the cohort subcommand")
        XCTAssertEqual(shown(genotype(minSupport: "3")), [callID], "a higher floor still listed every row as a call")
        XCTAssertEqual(shown(genotype(mode: "auto")), [callID], "an auto run that took the sample-bundle route")
        XCTAssertEqual(shown(genotype(app: "Lungfish 2026.8.1 (4192)")), [callID])
        XCTAssertFalse(try row(callID).mayHold(build: 18309), "48d149990")
    }

    func testAnotherRouteOrAnOlderBuildShowsNoCallRow() {
        XCTAssertFalse(shown(genotype("ONT Barcode Demux Genotyping", mode: "ont-barcode-demux")).contains(callID))
        XCTAssertFalse(shown(genotype("Illumina Paired Amplicon Genotyping", mode: "illumina-paired")).contains(callID))
        XCTAssertFalse(shown(record("ONT Sample Bundle Amplicon Genotyping", argv: [
            "lungfish-cli", "fastq", "genotype", "/p/A01.lungfishfastq", "--mode", "ont-sample-bundles",
        ], app: "Lungfish 2026.6.1 (2427)")).contains(callID), "before the route")
    }

    // MARK: - A genotype result whose record an older import replaced (lane AFF4F, review AFF4E F1)

    private let callReplacedID = "FLD-CHIMERA-HIGH-ERROR-ONE-READ-CALL-RECORD-REPLACED"
    private let autoReplacedID = "FLD-AUTO-MODE-ONT-TAKES-ILLUMINA-ROUTE-RECORD-REPLACED"

    /// The record the app's sample metadata import wrote over a genotype result's record up to cc18a4e12, with no step of
    /// the run (`cc18a4e12^:Sources/LungfishApp/Services/SampleMetadataBundleImportService.swift:66`, `:161`).
    private func olderImport(app: String) -> ProvenanceEnvelope {
        record("Sample metadata import", argv: [], app: app)
    }

    /// The record names the import's build and no run, so a row shows when the run, made at or before the import, could
    /// fall in its builds: from b2be7b9dd (2428), which brought both routes, to the import's fix cc18a4e12 (14370). The
    /// split row starts at 15484, after every such import, and speaks of sample bundles, so it has no such row. The kind is
    /// new and named by raw value, so this file builds before the rows exist.
    func testAGenotypeRecordAnOlderImportReplacedShowsTheRowsItsBuildCouldFollow() throws {
        let kind = try XCTUnwrap(AffectedResultKind(rawValue: "genotypeRunRecordReplaced"))
        func ids(_ app: String) -> [String] { AffectedResults.rows(for: olderImport(app: app), kind: kind).map(\.backlogID) }
        XCTAssertEqual(ids("Lungfish 2026.11.16 (14223)"), [callReplacedID, autoReplacedID], "Preview 2026.11.16")
        XCTAssertEqual(ids("Lungfish 2026.8.1 (4192)"), [callReplacedID, autoReplacedID], "the first published build")
        XCTAssertEqual(ids("Lungfish 2026.11.17 (14707)"), [], "from cc18a4e12 (14370) the import joins the run's record")
        XCTAssertEqual(ids("Lungfish 2026.6.1 (2427)"), [], "before both routes")
        XCTAssertEqual(AffectedResults.rows.filter { $0.kinds.contains(kind) }.map(\.backlogID), [callReplacedID, autoReplacedID],
                       "no split row")
        let call = try row(callReplacedID)
        let auto = try row(autoReplacedID)
        for replaced in [call, auto] {
            XCTAssertEqual(replaced.kinds, [kind], replaced.backlogID)
            XCTAssertEqual(replaced.firstBuild, 2428, "b2be7b9dd brought both routes")
            XCTAssertEqual(replaced.lastBuild, 14223, "Preview 2026.11.16, the last published build whose import replaced the record")
            XCTAssertEqual(replaced.fixCommit, "cc18a4e12", "the import's fix")
            XCTAssertTrue(replaced.sentence.hasPrefix("If the reads were Oxford Nanopore, "), replaced.backlogID)
        }
        XCTAssertEqual(call.sentence, "If the reads were Oxford Nanopore, the version that made this result counted a sample "
            + "held by a single read as a call, and Lungfish cannot read the run, because a sample metadata import replaced its record.")
        XCTAssertEqual(call.whatToDo, try row(callID).whatToDo)
        XCTAssertEqual(auto.sentence, "If the reads were Oxford Nanopore, the version that made this result may have genotyped "
            + "them as Illumina reads and labeled the run MiSeq, and Lungfish cannot read the run, because a sample metadata "
            + "import replaced its record.")
        XCTAssertEqual(auto.whatToDo, try row("FLD-AUTO-MODE-ONT-TAKES-ILLUMINA-ROUTE").whatToDo)
    }
}
