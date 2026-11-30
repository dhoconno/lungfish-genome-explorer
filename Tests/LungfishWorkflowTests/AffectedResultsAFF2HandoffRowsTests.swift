// AffectedResultsAFF2HandoffRowsTests.swift - The affected rows of the Fluidigm, read-group and strand S1 fixes
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishWorkflow

/// Lane AFF2, its four Handoff rows (`docs/contracts/SCOPE-AND-DELIVERY.md`, Affected results). Each fix landed after Preview
/// 2026.11.23 (15288), so each row ends there.
///
/// - FLUIDIGM-CHIMERA-INSERT (FLD-BIO): ONT Fluidigm Sample Split cut a read that held two amplicons beside the wrong barcode.
///   Fixed through c5a8bd057.
/// - EXACT-BARE-FLUIDIGM-TAGS (FLD-BIO): Exact Bare Barcode with a kit that holds FLD0018 put every read that carried the CS1
///   tag in that sample, from the engine's landing (2135). Refused since 0fa6b7f91.
/// - RG-FILTER-UNTAGGED-RECORDS (lane RGU): a read-group filter kept the records with no RG tag. Fixed in 7a8fe57bb.
/// - EXTRACT-STRAND-HELP (PROBE-S1, lane STR): a minus-strand feature taken unturned kept a minus label, a minus join unturned
///   matched neither strand, and a turned plus join put its parts in the wrong order. f15ef75d8 landed as bbed7e7ea.
///
/// New kinds are read by raw value, so the tests build where they do not exist yet.
final class AffectedResultsAFF2HandoffRowsTests: XCTestCase {
    private typealias Name = AffectedResults.RecordName
    private static let preview23 = "Lungfish 2026.11.23 (15288)"

    private func record(
        _ workflow: String, app: String = preview23, explicit: [String: ParameterValue] = [:], argv: [String] = []
    ) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = workflow
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.options = ProvenanceOptions(explicit: explicit)
        envelope.argv = argv
        return envelope
    }

    private func kind(_ raw: String) throws -> AffectedResultKind {
        try XCTUnwrap(AffectedResultKind(rawValue: raw), "the kind \(raw)")
    }

    private func row(_ id: String) throws -> AffectedResultRow {
        try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == id }, id)
    }

    private func ids(_ envelope: ProvenanceEnvelope, _ kind: AffectedResultKind) -> [String] {
        AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    private func held(_ id: String, _ kind: AffectedResultKind, _ build: Int) -> Bool {
        AffectedResults.rows(forAppVersion: "Lungfish 2026.11.23 (\(build))", kind: kind).contains { $0.backlogID == id }
    }

    // MARK: - ONT Fluidigm Sample Split

    func testTheChimeraRowNamesTheSplitKindBuildsFixAndWords() throws {
        let split = try kind("ontFluidigmSampleSplit")
        let row = try row("FLUIDIGM-CHIMERA-INSERT")
        XCTAssertEqual(row.kinds, [split])
        XCTAssertEqual(row.firstBuild, 2428, "b2be7b9dd added the ONT Fluidigm materializer and its forward-then-reverse cut (AFF2 review SF1)")
        XCTAssertEqual(row.lastBuild, 15288)
        XCTAssertEqual(row.fixCommit, "c5a8bd057", "the last commit of FLD round 4 as it landed")
        XCTAssertEqual(
            row.sentence,
            "If a read of this run held two amplicons both read from the reverse strand, the version that made it could "
                + "put one amplicon's sequence in another sample's bundle."
        )
        XCTAssertEqual(
            row.whatToDo,
            "Run ONT Fluidigm Sample Split again with this version, which says how many reads held joined amplicons and "
                + "cuts each sequence beside the barcode that named its sample."
        )
    }

    func testASampleBundleOfTheSplitShowsTheChimeraRowUpToPreview20261123() throws {
        let split = try kind("ontFluidigmSampleSplit")
        let samples = record("lungfish fastq ont-fluidigm-samples")
        XCTAssertEqual(AffectedResults.kind(of: samples), split)
        XCTAssertEqual(ids(samples, split), ["FLUIDIGM-CHIMERA-INSERT"])
        XCTAssertTrue(held("FLUIDIGM-CHIMERA-INSERT", split, 15288))
        XCTAssertFalse(held("FLUIDIGM-CHIMERA-INSERT", split, 15289), "the first build after Preview 2026.11.23")
    }

    // MARK: - Exact Bare Barcode on Fluidigm-tagged reads

    func testTheExactBareFluidigmRowNamesItsKindBuildsFixAndWords() throws {
        let exactBare = try kind("fastqDemultiplexExactBareFluidigm")
        let row = try row("EXACT-BARE-FLUIDIGM-TAGS")
        XCTAssertEqual(row.kinds, [exactBare])
        XCTAssertEqual(row.firstBuild, 2135, "4389cd101, the landing of Exact Bare Barcode")
        XCTAssertEqual(row.lastBuild, 15288)
        XCTAssertEqual(row.fixCommit, "0fa6b7f91")
        XCTAssertEqual(
            row.sentence,
            "If the reads of this run carried the Fluidigm CS1 or CS2 tag, the version that ran it put them in the wrong "
                + "samples, because the CS1 tag holds the reverse complement of barcode FLD0018."
        )
        XCTAssertEqual(
            row.whatToDo,
            "If so, split these reads again with ONT Fluidigm Sample Split for ONT reads, or with the engine Read Names for "
                + "MiSeq reads whose index is in the read names."
        )
    }

    func testAnExactBareRunWithAKitThatHoldsFLD0018ShowsTheRowAndOtherRunsDoNot() throws {
        func demux(_ engine: String, kit: String) -> ProvenanceEnvelope {
            record(Name.fastqDemultiplex, explicit: ["engine": .string(engine), "kit": .string(kit)])
        }
        let fluidigm = demux("exact-bare", kit: "fluidigm-access-array")
        let broad = try XCTUnwrap(AffectedResults.kind(of: fluidigm))
        XCTAssertTrue(ids(fluidigm, broad).contains("EXACT-BARE-FLUIDIGM-TAGS"), "\(broad)")
        let unreadable = demux("exact-bare", kit: "/nowhere/definition.csv")
        XCTAssertTrue(ids(unreadable, try XCTUnwrap(AffectedResults.kind(of: unreadable))).contains("EXACT-BARE-FLUIDIGM-TAGS"),
                      "a kit that cannot be read keeps the If words")
        let truSeq = demux("exact-bare", kit: "truseq-single-a")
        XCTAssertFalse(ids(truSeq, try XCTUnwrap(AffectedResults.kind(of: truSeq))).contains("EXACT-BARE-FLUIDIGM-TAGS"),
                       "a kit without FLD0018")
        let cutadapt = demux("cutadapt", kit: "fluidigm-access-array")
        XCTAssertFalse(ids(cutadapt, try XCTUnwrap(AffectedResults.kind(of: cutadapt))).contains("EXACT-BARE-FLUIDIGM-TAGS"),
                       "another engine")
        let later = record(Name.fastqDemultiplex, app: "Lungfish 2026.11.22 (15276)",
                           explicit: ["engine": .string("exact-bare"), "kit": .string("fluidigm-access-array")])
        XCTAssertTrue(ids(later, try XCTUnwrap(AffectedResults.kind(of: later))).contains("EXACT-BARE-FLUIDIGM-TAGS"))
        XCTAssertFalse(held("EXACT-BARE-FLUIDIGM-TAGS", try kind("fastqDemultiplexExactBareFluidigm"), 2134))
    }

    // MARK: - Reads of a read group

    func testTheReadGroupRowNamesItsKindBuildsFixAndWords() throws {
        let groups = try kind("alignmentReadGroupExtraction")
        let row = try row("RG-FILTER-UNTAGGED-RECORDS")
        XCTAssertEqual(row.kinds, [groups])
        XCTAssertEqual(row.firstBuild, 8535, "d0c533838 first names readGroups in the record (AFF2 review SF1)")
        XCTAssertEqual(row.lastBuild, 15288)
        XCTAssertEqual(row.fixCommit, "7a8fe57bb")
        XCTAssertEqual(
            row.sentence,
            "If the alignment file had reads with no read group, the version that made this file wrote those reads into "
                + "the extracted reads of every sample, so it can hold reads of other samples."
        )
        XCTAssertEqual(
            row.whatToDo,
            "Extract the sample's reads again with this version, which leaves out reads with no read group."
        )
    }

    func testReadsTakenFromReadGroupsShowTheRowAndReadsOfTheWholeFileDoNot() throws {
        let groups = try kind("alignmentReadGroupExtraction")
        // `AlignmentReadExtractionInvocation.provenance` names the bare version at the root.
        let taken = record("lungfish alignment read extraction", app: "2026.11.23",
                           explicit: ["readGroups": .array([.string("rgA")])])
        XCTAssertEqual(AffectedResults.kind(of: taken), groups)
        XCTAssertEqual(ids(taken, groups), ["RG-FILTER-UNTAGGED-RECORDS"])
        let whole = record("lungfish alignment read extraction", app: "2026.11.23", explicit: ["readGroups": .array([])])
        XCTAssertNil(AffectedResults.kind(of: whole), "no read-group filter")
        XCTAssertFalse(held("RG-FILTER-UNTAGGED-RECORDS", groups, 15289))
    }

    // MARK: - The strand of an extraction

    func testTheStrandRowNamesItsKindBuildsFixAndWords() throws {
        let strand = try kind("sequenceExtractionStrandOrder")
        let row = try row("EXTRACT-STRAND-HELP")
        XCTAssertEqual(row.kinds, [strand])
        XCTAssertEqual(row.firstBuild, 5097, "8260be365 added the join order of an extraction (AFF2 review SF1)")
        XCTAssertEqual(row.lastBuild, 15288)
        XCTAssertEqual(row.fixCommit, "bbed7e7ea", "f15ef75d8 of lane STR as landing 22 picked it")
        XCTAssertEqual(
            row.sentence,
            "If this bundle holds a minus-strand feature taken with Reverse complement off, or a feature of several parts "
                + "joined with Reverse complement on, the version that made it could label plus-strand bases as minus-strand "
                + "or join the parts in the wrong order."
        )
        XCTAssertEqual(
            row.whatToDo,
            "Extract the feature again with this version, which labels plus-strand bases and joins the parts in order."
        )
    }

    func testAnExtractionShowsTheStrandRowOnlyForAnUnturnedMinusFeatureOrATurnedJoin() throws {
        func extraction(strand: String?, turned: Bool, joined: Bool) -> ProvenanceEnvelope {
            record(
                Name.extractSequence,
                explicit: [
                    "source_bundle": .file(URL(fileURLWithPath: "/p/Source.lungfishref")),
                    "reverse_complement": .boolean(turned), "concatenate_exons": .boolean(joined),
                ],
                argv: ["lungfish-cli", "extract", "sequence", "--bundle", "/p/Source.lungfishref", "--feature-name", "GENEB"]
                    + (strand.map { ["--strand", $0] } ?? []) + (turned ? ["--reverse-complement"] : [])
                    + (joined ? ["--concatenate-exons"] : [])
            )
        }
        func shows(_ envelope: ProvenanceEnvelope) -> Bool {
            ids(envelope, .sequenceExtractionBundle).contains("EXTRACT-STRAND-HELP")
        }
        XCTAssertEqual(AffectedResults.kind(of: extraction(strand: "-", turned: false, joined: false)), .sequenceExtractionBundle)
        XCTAssertTrue(shows(extraction(strand: "-", turned: false, joined: false)), "plus bases under a minus label")
        XCTAssertTrue(shows(extraction(strand: "-", turned: false, joined: true)), "a minus join, unturned")
        XCTAssertTrue(shows(extraction(strand: "+", turned: true, joined: true)), "a plus join, turned")
        XCTAssertTrue(shows(extraction(strand: nil, turned: true, joined: true)), "a turned join that names no strand")
        XCTAssertFalse(shows(extraction(strand: "-", turned: true, joined: true)), "a minus join, turned, was right")
        XCTAssertFalse(shows(extraction(strand: "+", turned: true, joined: false)), "one part, turned, was right")
        XCTAssertFalse(shows(extraction(strand: "+", turned: false, joined: true)), "a plus join, unturned, was right")
        XCTAssertFalse(held("EXTRACT-STRAND-HELP", try kind("sequenceExtractionStrandOrder"), 15289))
    }
}
