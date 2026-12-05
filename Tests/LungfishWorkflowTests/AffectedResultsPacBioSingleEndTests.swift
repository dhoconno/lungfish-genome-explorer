// AffectedResultsPacBioSingleEndTests.swift - The affected row of a PacBio single-end kit searched anywhere in a read
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Lane AFF11 row 1 (ruling HIFI-R item 10 and Q2), HIFI-PACBIO-SINGLE-END-ANYWHERE. Up to Preview 2026.11.24 (17377)
/// Cutadapt searched the barcode of a PacBio single-end kit, M13 Universal Primers or a custom kit made on it, anywhere in a
/// read, so with HiFi reads some reads with no barcode went into samples. 81a7546cb searches it near the read ends. The run
/// record holds no read length, so every such record of an affected build shows the row.
final class AffectedResultsPacBioSingleEndTests: XCTestCase {
    private let rowID = "HIFI-PACBIO-SINGLE-END-ANYWHERE"
    private let overlapThreeRowID = "DEMUX-PACBIO-FULL-CONSTRUCT-OVERLAP-3"
    private let fixCommit = "81a7546cb"
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("aff11-hifi-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A `lungfish fastq demultiplex` record of `kit` (a built-in id or a definition's path), written by `app`.
    private func demux(
        kit: String = "m13-universal-primers", overlap: Int? = 13, argv extra: [String] = ["--overlap", "13"],
        engine: String? = nil, app: String = "Lungfish 2026.11.24 (17377)"
    ) -> ProvenanceEnvelope {
        var explicit: [String: ParameterValue] = ["kit": .string(kit)]
        if let overlap { explicit["overlap"] = .integer(overlap) }
        if let engine { explicit["engine"] = .string(engine) }
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = "lungfish fastq demultiplex"
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.options = ProvenanceOptions(explicit: explicit)
        envelope.argv = ["lungfish-cli", "fastq", "demultiplex", "/p/reads.fastq.gz", "--kit", kit, "-o", "/p/out"] + extra
        return envelope
    }

    /// A definition at `name` in the test folder, with two rows and the kit line `kitLine`, as the dialog writes one.
    private func definition(_ name: String, kitLine: String?) throws -> String {
        let url = folder.appendingPathComponent(name)
        let rows = "bc1001,CACATATCAGAGTGCG\nbc1002,ACACACAGACTGTGAG\n"
        try Data(((kitLine.map { "# kit: \($0)\n" } ?? "") + rows).utf8).write(to: url)
        return url.path
    }

    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    private func row() throws -> AffectedResultRow {
        try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == rowID }, rowID)
    }

    func testTheRowNamesItsKindBuildsFixAndWords() throws {
        let row = try row()
        XCTAssertEqual(row.kinds.map(\.rawValue), ["fastqDemultiplexPacBioSingleEndAnywhere"])
        XCTAssertEqual(row.firstBuild, 354, "4de448dfa, the first build a PacBio kit row names, as the PBOV row")
        XCTAssertEqual(row.lastBuild, 17377, "Preview 2026.11.24 searched the kit anywhere")
        XCTAssertEqual(row.fixCommit, fixCommit, "HIFI's fix, landed as 81a7546cb873ef0bcb16ee792c434466a10446d5")
        XCTAssertEqual(AffectedResults.fixCommitBuilds[fixCommit], 17987, "git rev-list --count 81a7546cb at d597c1463")
        XCTAssertEqual(row.sentence, "If this run used M13 Universal Primers or a custom single-end PacBio kit, the version that "
            + "ran it took a barcode found anywhere in a read, so with long reads such as PacBio HiFi some reads with no barcode "
            + "could go into samples, some reads could go into the wrong sample, and a read could lose the bases before a "
            + "chance match.")
        XCTAssertEqual(row.whatToDo, "Run it again with 2026.11.25 or later.")
    }

    /// An M13 record and a custom single-end PacBio record of 17377 show the row, with any overlap, plan or not.
    func testAnM13OrCustomSingleEndPacBioRunOf17377ShowsTheRow() throws {
        XCTAssertTrue(shown(demux()).contains(rowID), "M13 Universal Primers at its overlap of 13")
        XCTAssertTrue(shown(demux(overlap: nil, argv: [])).contains(rowID), "a record that names no overlap")
        XCTAssertTrue(shown(demux(overlap: 3, argv: ["--overlap", "3"])).contains(rowID), "a typed overlap of 3")
        XCTAssertTrue(shown(demux(engine: "cutadapt")).contains(rowID), "Cutadapt by name")
        let custom = try definition("my-pacbio-kit.csv", kitLine: "m13-universal-primers")
        XCTAssertTrue(shown(demux(kit: custom)).contains(rowID), "a custom single-end PacBio kit made on M13")
        let plan = try definition("Reads demux plan 0123456789ab.csv", kitLine: "m13-universal-primers")
        XCTAssertTrue(shown(demux(kit: plan)).contains(rowID), "a plan's definition made on M13")
        XCTAssertTrue(shown(demux(app: "Lungfish 2026.11.21 (15190)")).contains(rowID), "Stable 2026.11.21")
    }

    /// A record at the fix build or later shows none, and a candidate packaged before it does.
    func testTheFixBuildShowsNoneAndACandidateBeforeItShowsTheRow() throws {
        let row = try row()
        XCTAssertTrue(row.mayHold(build: 17377), "Preview 2026.11.24")
        XCTAssertTrue(row.mayHold(build: 17986), "a candidate packaged after it and before 81a7546cb")
        XCTAssertFalse(row.mayHold(build: 17987), "81a7546cb is build 17987")
        XCTAssertFalse(row.mayHold(build: 353), "before the first build")
        XCTAssertFalse(shown(demux(app: "Lungfish 2026.11.25 (17987)")).contains(rowID), "the fix build")
        XCTAssertFalse(shown(demux(app: "Lungfish 2026.12.1 (18100)")).contains(rowID), "a later build")
    }

    /// An ONT single-end kit, Fluidigm, a combinatorial PacBio kit (the MHC route's), a definition with no PacBio kit line
    /// and the Exact Bare engine show none.
    func testAnotherKitOrEngineShowsNone() throws {
        let ont = try XCTUnwrap(BarcodeKitRegistry.kit(byID: "ont-rbk004"))
        XCTAssertEqual(ont.pairingMode, .singleEnd, "the ONT case is a single-end kit")
        XCTAssertFalse(shown(demux(kit: ont.id)).contains(rowID), "an ONT single-end kit")
        let fluidigm = try XCTUnwrap(BarcodeKitRegistry.builtinKits().first { $0.kitType == .fluidigmAccessArray })
        XCTAssertFalse(shown(demux(kit: fluidigm.id)).contains(rowID), "Fluidigm Access Array")
        let sequel = try XCTUnwrap(BarcodeKitRegistry.kit(byID: "pacbio-sequel-16-v3"))
        XCTAssertEqual(sequel.pairingMode, .combinatorialDual)
        XCTAssertFalse(shown(demux(kit: sequel.id)).contains(rowID), "a combinatorial PacBio kit, as the MHC route runs")
        let madeOnSequel = try definition("sequel-rows.csv", kitLine: "pacbio-sequel-16-v3")
        XCTAssertFalse(shown(demux(kit: madeOnSequel)).contains(rowID), "a definition made on a combinatorial PacBio kit")
        let bare = try definition("plain-rows.csv", kitLine: nil)
        XCTAssertFalse(shown(demux(kit: bare)).contains(rowID), "a definition with no kit line is no PacBio kit")
        XCTAssertFalse(shown(demux(kit: "truseq-single-a")).contains(rowID), "an Illumina kit")
        XCTAssertFalse(shown(demux(engine: DemultiplexEngine.exactBareBarcode.rawValue)).contains(rowID), "Exact Bare")
    }

    /// A symmetric PacBio kit is no single-end kit. No built-in kit is one and a definition takes the pairing of the kit its
    /// line names, so no record can name such a kit, and the kit test is asked itself (HIFI's symmetric probe, case d).
    func testASymmetricPacBioKitIsNoSingleEndKit() throws {
        let sequel = try XCTUnwrap(BarcodeKitRegistry.kit(byID: "pacbio-sequel-16-v3"))
        let symmetric = BarcodeKitDefinition(
            id: "custom-pacbio-symmetric", displayName: "Custom PacBio symmetric", vendor: "pacbio", platform: .pacbio,
            pairingMode: .symmetric, barcodes: sequel.barcodes
        )
        XCTAssertFalse(AffectedResults.isAPacBioSingleEndKit(symmetric), "a symmetric PacBio kit")
        XCTAssertFalse(AffectedResults.isAPacBioSingleEndKit(sequel), "a combinatorial PacBio kit")
        XCTAssertTrue(AffectedResults.isAPacBioSingleEndKit(try XCTUnwrap(BarcodeKitRegistry.kit(byID: "m13-universal-primers"))))
    }

    /// A record that also matches the PBOV overlap-3 row shows both sentences, in table order.
    func testARecordOfTheOverlapThreeRowShowsBothSentences() {
        let both = shown(demux(overlap: 3, argv: [], app: "Lungfish 2026.11.23 (15288)"))
        XCTAssertEqual(both.filter { [overlapThreeRowID, rowID].contains($0) }, [overlapThreeRowID, rowID], "\(both)")
    }
}
