// AffectedResultsPlanStaleThreePrimeCellTests.swift - The affected row of a plan run whose 3' cell held another first index
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Lane AFF7 row C (lane W3B-3, ruling BIO-D Q5, matcher amended by review W3B-3), DEMUX-NO-I5-STALE-3PRIME-CELL-OTHER-FIRST-
/// INDEX. From 14503 to 15288 Demultiplex… of the Demux tab wrote a barcode with no second index with another barcode's first
/// index in its 3' cell. The plan's definition names samples, and every row it writes has a second index, so the record shows
/// the fault only when the other barcode was a sample of the plan too: one row's second index is another row's first index.
final class AffectedResultsPlanStaleThreePrimeCellTests: XCTestCase {
    private let rowID = "DEMUX-NO-I5-STALE-3PRIME-CELL-OTHER-FIRST-INDEX"
    private let laneRowIDs: Set<String> = [
        "GFF3-EXON-CHILDREN-BY-ID-ANY-SEQID", "EXTRACT-MIXED-STRAND-FLANKS-PLUS",
        "DEMUX-NO-I5-STALE-3PRIME-CELL-OTHER-FIRST-INDEX", "DEMUX-CLI-OVERLAP-DEFAULT-VS-DIALOG",
        "EXTRACT-OUT-OF-ORDER-FLANKS-BOX", "NEW-BUNDLE-MIXED-STRAND-PARTS-ONE-STRAND",
    ]
    private let header = "id,sequence,secondary_sequence,sample_name\n"
    private let stale = "S1,ACGTACGTAC,TTTTGGGGCC,S1\n"
    private let other = "S2,TTTTGGGGCC,AAGGAAGGAA,S2\n"
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("aff7-c-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    /// The record of a run whose `kit` names the definition `name` holding `text`, written as the plan writes it.
    private func run(
        _ name: String, _ text: String, engine: String? = nil, app: String = "Lungfish 2026.11.23 (15288)",
        workflow: String = "lungfish fastq demultiplex"
    ) throws -> ProvenanceEnvelope {
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        var explicit: [String: ParameterValue] = ["kit": .string(url.path)]
        if let engine { explicit["engine"] = .string(engine) }
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = workflow
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.options = ProvenanceOptions(explicit: explicit)
        return envelope
    }

    private func shown(_ envelope: ProvenanceEnvelope, kind: AffectedResultKind? = nil) -> [String] {
        guard let kind = kind ?? AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    func testTheRowNamesItsKindBuildsFixAndWords() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == rowID }, rowID)
        XCTAssertEqual(row.kinds.map(\.rawValue), ["fastqDemultiplexPlanStaleThreePrimeCell"])
        XCTAssertEqual(row.firstBuild, 14503, "8f60dd82c carried the typed cell into the run")
        XCTAssertEqual(row.lastBuild, 15288, "Preview 2026.11.23 lacks ded90dc22")
        XCTAssertEqual(row.fixCommit, "ded90dc22", "lane W3B-3's fix")
        XCTAssertEqual(AffectedResults.fixCommitBuilds["ded90dc22"], 17223)
        XCTAssertEqual(row.sentence, "If a barcode of this run with no second index kept another barcode's first index in its "
            + "3' cell, the version that ran it searched that sample on a pair of indexes almost no read carries, so the sample "
            + "can hold almost none of its reads.")
        XCTAssertEqual(row.whatToDo, "If so, type the second index that sample's reads carry in that cell, or give the barcode "
            + "that second index in the kit, then run Demultiplex Barcodes again with this version and redo what was made from "
            + "that sample's files.")
    }

    func testAPlanRunWhoseSecondIndexIsAnotherRowsFirstIndexShowsTheRow() throws {
        XCTAssertTrue(shown(try run("Reads demux plan 0123456789ab.csv", header + stale + other)).contains(rowID))
        XCTAssertTrue(shown(try run("Reads demux plan 0123456789ab.csv", header + stale.lowercased() + other)).contains(rowID),
                      "case does not matter")
    }

    func testATypedPairNoOtherRowSharesOrARunNoPlanStartedShowsNone() throws {
        let plan = "Reads demux plan 0123456789ab.csv"
        XCTAssertFalse(shown(try run(plan, header + stale)).contains(rowID), "the other barcode was no sample of the plan")
        XCTAssertFalse(shown(try run(plan, header + "S1,ACGTACGTAC,CCAACCAACC,S1\n" + other)).contains(rowID),
                       "a typed second index that is no row's first index")
        XCTAssertFalse(shown(try run("typed.csv", header + stale + other)).contains(rowID), "no plan started the run")
        XCTAssertFalse(shown(try run(plan, header + stale + other, app: "Lungfish 2026.11.15 (14072)")).contains(rowID),
                       "a build before 8f60dd82c")
        XCTAssertFalse(shown(try run(plan, header + stale + other, app: "Lungfish 2026.12.1 (99999)")).contains(rowID),
                       "a build after lastBuild and after the fix")
    }

    /// No row of this lane shows on a Full-Length ONT MHC, ONT Fluidigm Sample Split or exact-bare result.
    func testNoNewRowShowsOnTheGenotypingFluidigmOrExactBareKinds() throws {
        let plan = "Reads demux plan 0123456789ab.csv"
        let exactBare = try run(plan, header + stale + other, engine: DemultiplexEngine.exactBareBarcode.rawValue)
        XCTAssertTrue(laneRowIDs.isDisjoint(with: shown(exactBare)), "exact-bare")
        let mhc = try run(plan, header + stale + other, workflow: AffectedResults.RecordName.fullLengthONTMHCGenotype)
        XCTAssertTrue(laneRowIDs.isDisjoint(with: shown(mhc, kind: .genotypeCheckpointReuse)), "MHC")
        let fluidigm = try run(plan, header + stale + other, workflow: AffectedResults.RecordName.ontFluidigmSamples)
        XCTAssertTrue(laneRowIDs.isDisjoint(with: shown(fluidigm, kind: .ontFluidigmSampleSplit)), "Fluidigm Sample Split")
        let fluidigmKit = try XCTUnwrap(BarcodeKitRegistry.builtinKits().first { $0.kitType == .fluidigmAccessArray })
        var accessArray = try run(plan, header)
        accessArray.options = ProvenanceOptions(explicit: ["kit": .string(fluidigmKit.id)])
        XCTAssertTrue(laneRowIDs.isDisjoint(with: shown(accessArray)), "Fluidigm Access Array")
    }
}
