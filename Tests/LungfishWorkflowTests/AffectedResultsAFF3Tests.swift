// AffectedResultsAFF3Tests.swift - The affected rows of the demux check, the iVar codon merge and the IDT UD plans
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Lane AFF3 (`docs/contracts/SCOPE-AND-DELIVERY.md`, Affected results). One row each for three result faults fixed in
/// landing 31, each shown only on the records the fault could reach.
///
/// - DEMUX-CHECK-PLACED-READS (review W8-1, ruling 4.2): the check of placed reads, from Preview 2026.11.13 (13924) to
///   Preview 2026.11.23 (15288), but not Stable 2026.11.14 (13927), in four cases: IUPAC letters in a barcode, a dual run
///   with one Distance at 0, a single-index run whose floor measured set-aside reads, and paired input that set reads aside.
/// - IVAR-CODON-MERGE-EDGES (review W8-6, ruling 4.1): the sum rule of 6a39102ac (13070) to 15288, on iVar calls whose step
///   got an annotation file, so codon merging was on. Build 13927 shows the older merge row instead.
/// - AFFECTED-IDT-UD-PLANS-12803-12972 (review W10-1, R3 (a)): a definition whose `# kit:` line names IDT for Illumina UD
///   Indexes and holds a pair of its built-in table, as the Demux tab wrote it from Preview 2026.11.3 to Stable 2026.11.7.
///
/// New kinds are read by raw value, so the tests build where they do not exist yet.
final class AffectedResultsAFF3Tests: XCTestCase {
    private typealias Name = AffectedResults.RecordName
    private static let preview23 = "Lungfish 2026.11.23 (15288)"
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("AffectedResultsAFF3Tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let folder { try? FileManager.default.removeItem(at: folder) }
        super.tearDown()
    }

    private func record(
        _ workflow: String, app: String = preview23, explicit: [String: ParameterValue] = [:], steps: [ProvenanceStep] = []
    ) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = workflow
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.options = ProvenanceOptions(explicit: explicit)
        envelope.steps = steps
        return envelope
    }

    private func step(_ tool: String, argv: [String]) -> ProvenanceStep {
        ProvenanceStep(
            toolName: tool, toolVersion: "1", argv: argv, inputs: [], outputs: [], exitStatus: 0, wallTimeSeconds: 1,
            stderr: nil, startedAt: Date(timeIntervalSince1970: 0), completedAt: Date(timeIntervalSince1970: 1)
        )
    }

    private func kind(_ raw: String) throws -> AffectedResultKind {
        try XCTUnwrap(AffectedResultKind(rawValue: raw), "the kind \(raw)")
    }

    private func row(_ id: String) throws -> AffectedResultRow {
        try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == id }, id)
    }

    /// The rows the record shows under the kind it names, as the Inspector asks for them.
    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    private func held(_ id: String, _ kind: AffectedResultKind, _ build: Int) -> Bool {
        AffectedResults.rows(forAppVersion: "Lungfish 2026.11.23 (\(build))", kind: kind).contains { $0.backlogID == id }
    }

    private func definition(_ name: String, _ text: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    // MARK: - The check of placed reads (W8-1)

    private let check = "DEMUX-CHECK-PLACED-READS"

    /// A Cutadapt demultiplex record with the keys `FastqCommand` writes on a Cutadapt route, and `extra` on top.
    private func demux(
        app: String = preview23, kit: String, location: String = "bothends", fivePrime: Int, threePrime: Int,
        _ extra: [String: ParameterValue] = [:]
    ) -> ProvenanceEnvelope {
        var explicit: [String: ParameterValue] = [
            "kit": .string(kit), "engine": .string("cutadapt"), "location": .string(location),
            "resolvedLocation": .string(location), "maxDistanceFrom5Prime": .integer(fivePrime),
            "maxDistanceFrom3Prime": .integer(threePrime), "errorRate": .number(0.15),
        ]
        explicit.merge(extra) { _, new in new }
        return record(Name.fastqDemultiplex, app: app, explicit: explicit)
    }

    func testTheCheckRowNamesItsKindBuildsFixAndWords() throws {
        let checked = try kind("fastqDemultiplexPlacedReadsCheck")
        let row = try row(check)
        XCTAssertEqual(row.kinds, [checked])
        XCTAssertEqual(row.firstBuild, 13924, "Preview 2026.11.13, the first release with the check (W8-1 review 4.2)")
        XCTAssertEqual(row.lastBuild, 15288)
        XCTAssertEqual(row.fixCommit, "c579cd0a9", "the last of the four fixes as they landed")
        XCTAssertEqual(
            row.sentence,
            "If this run's Custom Definition has barcodes with letters such as R or Y, or the run had one "
                + "Distance at 0 and the other above 0 while it searched dual indexes or one barcode per sample "
                + "at Both Ends, or it set aside reads that fit two barcodes equally, the version that ran it could "
                + "put reads in the wrong sample or in Unassigned, take a real sample for chance matches, or "
                + "overcount the reads of paired input it sent to Unassigned."
        )
        XCTAssertEqual(
            row.whatToDo,
            "If so, run Demultiplex Barcodes again with this version and redo what was made from its sample files, such as "
                + "mappings, assemblies and counts, but if the input was paired and only the last case holds, only the Unassigned count "
                + "was wrong and the sample files are right."
        )
        XCTAssertTrue(held(check, checked, 13924))
        XCTAssertTrue(held(check, checked, 15288))
        XCTAssertFalse(held(check, checked, 13923))
        XCTAssertFalse(held(check, checked, 13927), "Stable 2026.11.14 was cut from 2026.11.7 and has no check")
        XCTAssertFalse(held(check, checked, 15289))
    }

    func testEachOfTheFourCasesShowsTheCheckRow() throws {
        let iupac = try definition("iupac.csv", "id,sequence\nA,ACGTRCAT\nB,TTGGCCAA\n")
        let cases: [(String, ProvenanceEnvelope)] = [
            ("IUPAC letters", demux(kit: iupac.path, location: "5prime", fivePrime: 2, threePrime: 0, [
                "ambiguousReads": .integer(0), "ambiguousReadsEnds": .string("fivePrime"),
            ])),
            ("a dual run with one Distance at 0", demux(kit: BarcodeKitRegistry.truseqHTDual.id, fivePrime: 3, threePrime: 0, [
                "ambiguousReads": .integer(0),
            ])),
            ("a single-index floor over set-aside reads", demux(kit: BarcodeKitRegistry.truseqSingleA.id, fivePrime: 3,
                                                               threePrime: 0, [
                "ambiguousReads": .integer(4), "ambiguousReadsEnds": .string("fivePrime"),
            ])),
            ("paired input with set-aside mates", demux(kit: BarcodeKitRegistry.truseqHTDual.id, fivePrime: 2, threePrime: 2, [
                "ambiguousReads": .integer(1), "mateCalls": .dictionary(["pairs": .integer(10)]),
            ])),
        ]
        for (name, envelope) in cases {
            XCTAssertTrue(shown(envelope).contains(check), name)
        }
        let stable14 = demux(app: "Lungfish 2026.11.14 (13927)", kit: BarcodeKitRegistry.truseqHTDual.id, fivePrime: 3,
                             threePrime: 0, ["ambiguousReads": .integer(0)])
        XCTAssertFalse(shown(stable14).contains(check), "Stable 2026.11.14")
        let older = demux(app: "Lungfish 2026.11.13 (13923)", kit: BarcodeKitRegistry.truseqHTDual.id, fivePrime: 3,
                          threePrime: 0, ["ambiguousReads": .integer(0)])
        XCTAssertFalse(shown(older).contains(check), "a build before Preview 2026.11.13")
    }

    func testACheckedRunOfNoCaseAndTheFluidigmExactBareAndReadNamesRoutesShowNoCheckRow() throws {
        let plain = try definition("plain.csv", "id,sequence\nA,ACGTACAT\nB,TTGGCCAA\n")
        let clean: [(String, ProvenanceEnvelope)] = [
            ("a dual run at two Distances above 0 that set none aside", demux(
                kit: BarcodeKitRegistry.truseqHTDual.id, fivePrime: 2, threePrime: 2, ["ambiguousReads": .integer(0)]
            )),
            ("a dual run that set reads aside, input not paired", demux(
                kit: BarcodeKitRegistry.truseqHTDual.id, fivePrime: 2, threePrime: 2, ["ambiguousReads": .integer(5)]
            )),
            ("a single-index run of plain letters that set none aside", demux(
                kit: plain.path, location: "5prime", fivePrime: 2, threePrime: 0,
                ["ambiguousReads": .integer(0), "ambiguousReadsEnds": .string("fivePrime")]
            )),
            ("a run the check did not read", demux(kit: BarcodeKitRegistry.truseqHTDual.id, fivePrime: 0, threePrime: 0)),
            ("a 3' single-index run that set reads aside", demux(
                kit: BarcodeKitRegistry.truseqSingleA.id, location: "3prime", fivePrime: 0, threePrime: 3,
                ["ambiguousReads": .integer(4), "ambiguousReadsEnds": .string("threePrime")]
            )),
            ("paired input that set none aside", demux(
                kit: BarcodeKitRegistry.truseqHTDual.id, fivePrime: 2, threePrime: 2,
                ["ambiguousReads": .integer(0), "mateCalls": .dictionary(["pairs": .integer(10)])]
            )),
            ("Fluidigm Access Array on Cutadapt", demux(
                kit: BarcodeKitRegistry.fluidigmAccessArray.id, fivePrime: 3, threePrime: 0,
                ["mateCalls": .dictionary(["pairs": .integer(10)])]
            )),
            ("Exact Bare Barcode", record(Name.fastqDemultiplex, explicit: [
                "kit": .string(BarcodeKitRegistry.fluidigmAccessArray.id), "engine": .string("exact-bare"),
                "ambiguousReads": .integer(3), "mateCalls": .dictionary(["pairs": .integer(10)]),
            ])),
            ("Read Names", record(Name.fastqDemultiplex, explicit: [
                "kit": .string(iupacFreeKit), "engine": .string(DemultiplexEngine.headerIndex.rawValue),
                "ambiguousReads": .integer(3), "mateCalls": .dictionary(["pairs": .integer(10)]),
            ])),
        ]
        for (name, envelope) in clean {
            XCTAssertFalse(shown(envelope).contains(check), name)
        }
    }

    private let iupacFreeKit = "truseq-single-a"

    // MARK: - The iVar codon merge (W8-6)

    private let edges = "IVAR-CODON-MERGE-EDGES"
    /// Lane AFF4B's row: from 4974 to 18228 iVar's `-g` file came from the database exporter, which wrote a CDS across the
    /// origin in the wrong frame, so every iVar run with codon merging of those builds holds it too.
    private let cdsPhase = "GFF3-EXPORT-CDS-PHASE-ACROSS-ORIGIN"

    private func ivarCalls(app: String = preview23, annotated: Bool) -> ProvenanceEnvelope {
        let argv = ["/tools/ivar", "variants", "-p", "p", "-q", "20", "-r", "ref.fa"] + (annotated ? ["-g", "genes.gff3"] : [])
        return record(Name.variantsCall, app: app, steps: [
            step("samtools", argv: ["/tools/samtools", "mpileup", "-aa"]), step("ivar", argv: argv),
        ])
    }

    func testTheCodonMergeEdgesRowNamesItsKindBuildsFixAndWords() throws {
        let merging = try kind("variantCallsWithCodonMerging")
        let row = try row(edges)
        XCTAssertEqual(row.kinds, [merging])
        XCTAssertEqual(row.firstBuild, 13070, "6a39102ac brought in the sum rule")
        XCTAssertEqual(row.lastBuild, 15288)
        XCTAssertEqual(row.fixCommit, "2029aff50", "6b8c0e689 as it landed")
        XCTAssertEqual(
            row.sentence,
            "If this run's Consensus allele frequency was below 0.75, or a codon held three changes, the version that made "
                + "these iVar calls could join the changes of one codon into one record even when their frequencies did not "
                + "show that most reads carry them all."
        )
        XCTAssertEqual(row.whatToDo, "If so, call variants again with this version.")
    }

    func testIVarCallsWithCodonMergingOnShowTheEdgesRowInItsBuildsOnly() throws {
        XCTAssertEqual(shown(ivarCalls(annotated: true)), [edges, cdsPhase])
        // 13070 and 13069 are candidates packaged before c86b0c2d2 (build 13071), which ended the older merge row.
        XCTAssertEqual(shown(ivarCalls(app: "Lungfish 2026.11.8 (13070)", annotated: true)), ["IVAR-CODON-MERGE", edges, cdsPhase])
        XCTAssertEqual(shown(ivarCalls(app: "Lungfish 2026.11.8 (13069)", annotated: true)), ["IVAR-CODON-MERGE", cdsPhase])
        XCTAssertFalse(held(edges, try kind("variantCallsWithCodonMerging"), 15289))
        XCTAssertEqual(shown(ivarCalls(annotated: false)), [], "codon merging was off, so nothing was merged")
        let lofreq = record(Name.variantsCall, steps: [step("lofreq", argv: ["/tools/lofreq", "call"])])
        XCTAssertEqual(shown(lofreq), [], "another caller")
    }

    func testStable20261114ShowsTheOlderMergeRowAndNotTheEdgesRow() {
        // Stable 2026.11.14 (13927) was cut from 2026.11.7 and runs the 0.4 to 0.6 merge (W8-6 review 4.1).
        XCTAssertEqual(shown(ivarCalls(app: "Lungfish 2026.11.14 (13927)", annotated: true)), ["IVAR-CODON-MERGE", cdsPhase])
        XCTAssertEqual(shown(ivarCalls(app: "Lungfish 2026.11.7 (12972)", annotated: true)), ["IVAR-CODON-MERGE", cdsPhase])
    }

    // MARK: - IDT for Illumina UD Indexes plans (W10-1)

    private let idt = "AFFECTED-IDT-UD-PLANS-12803-12972"

    /// A definition as the Demux tab's Demultiplex button wrote it in builds 2026.11.3 to 2026.11.7, with two pairs of the
    /// built-in table (`DemultiplexIDTUDKitRefusalRouteTests`).
    private static let planText = "# kit: idt-ud-indexes\nid,sequence,secondary_sequence,sample_name\n"
        + "S1,GAACATAC,AACTGTAG,S1\nS9,GCTACTCT,AACTGTAG,S9\n"

    /// A plan run's record, naming its definition as `kit` and as the kept copy, the way `FastqCommand` records it.
    private func planRun(app: String, _ url: URL) -> ProvenanceEnvelope {
        demux(app: app, kit: url.path, fivePrime: 0, threePrime: 0, ["customBarcodeKit": .file(url)])
    }

    func testTheIDTPlanRowNamesItsKindBuildsFixAndWords() throws {
        let table = try kind("fastqDemultiplexIDTTablePairs")
        let row = try row(idt)
        XCTAssertEqual(row.kinds, [table])
        XCTAssertEqual(row.firstBuild, 12803, "Preview 2026.11.3, the first release whose Demux tab wrote such a plan")
        XCTAssertEqual(row.lastBuild, 12972)
        XCTAssertEqual(row.fixCommit, "734e00d5a", "FIX-IDT, first in Preview 2026.11.8")
        XCTAssertEqual(
            row.sentence,
            "This run's definition holds index pairs from the table Lungfish built in for IDT for Illumina UD Indexes, "
                + "which was never checked against Illumina's index sheet and repeats each i5 index every eight rows, so the "
                + "version that ran it could put reads under the wrong sample."
        )
        XCTAssertEqual(
            row.whatToDo,
            "Run Demultiplex Barcodes again with this version, with a Custom Definition of the i7 and i5 sequences from your "
                + "index sheet."
        )
    }

    func testAPlanRunOnTheIDTTableShowsTheRowInItsBuildsOnly() throws {
        let plan = try definition("Reads demux plan 0123456789ab.csv", Self.planText)
        for app in ["Lungfish 2026.11.3 (12803)", "Lungfish 2026.11.7 (12972)", "Lungfish 2026.11.14 (13927)"] {
            XCTAssertTrue(shown(planRun(app: app, plan)).contains(idt), app)
        }
        for app in ["Lungfish 2026.11.3 (12802)", "Lungfish 2026.11.8 (13190)", Self.preview23] {
            XCTAssertFalse(shown(planRun(app: app, plan)).contains(idt), app)
        }
    }

    func testARecordThatCannotNameTheIDTTableShowsNoIDTRow() throws {
        let stable7 = "Lungfish 2026.11.7 (12972)"
        let typed = try definition("typed.csv", "# kit: idt-ud-indexes\nid,sequence,secondary_sequence,sample_name\n"
            + "S1,CCGCGGTT,AGCGCTAG,S1\nS2,TTATAACC,GATATCGA,S2\n")
        XCTAssertFalse(shown(planRun(app: stable7, typed)).contains(idt), "pairs typed from an index sheet")
        let noKitLine = try definition("own.csv", "id,sequence,secondary_sequence,sample_name\nS1,GAACATAC,AACTGTAG,S1\n")
        XCTAssertFalse(shown(planRun(app: stable7, noKitLine)).contains(idt), "no # kit: line")
        let gone = folder.appendingPathComponent("Reads demux plan 00000000000a.csv")
        XCTAssertFalse(shown(planRun(app: stable7, gone)).contains(idt), "a definition that cannot be read names no kit")
        XCTAssertFalse(shown(demux(app: stable7, kit: BarcodeKitRegistry.truseqHTDual.id, fivePrime: 0, threePrime: 0))
            .contains(idt), "a built-in kit")
    }
}
