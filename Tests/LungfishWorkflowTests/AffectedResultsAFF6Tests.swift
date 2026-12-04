// AffectedResultsAFF6Tests.swift - The affected rows of the primer and Viral Recon line-ending faults
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Lane AFF6 (`docs/contracts/SCOPE-AND-DELIVERY.md`, Affected results), reviews CRLF2 (Affected rows A and C) and PIV.
/// Row A, PRIMER-IMPORT-CRLF-COUNT: a primer scheme import up to 15288 counted a BED file with CRLF or lone CR line ends as
/// one line. The Inspector names its kind on a primer scheme bundle whose recount differs from its manifest
/// (`ProvenanceInspectorPrimerSchemeAffectedTests`). Row C, VIRALRECON-PRIMER-BED-CR: a Viral Recon run up to 15288 staged
/// a scheme's BED file with its carriage returns, so iVar or the primer FASTA could hold only the first primer. Its kind is
/// a narrower ``AffectedResultKind/viralRecon``, so the older Viral Recon rows stay as they are.
///
/// The new kinds are read by raw value, so the tests build where they do not exist yet.
final class AffectedResultsAFF6Tests: XCTestCase {
    private let importRowID = "PRIMER-IMPORT-CRLF-COUNT"
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("aff6-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private func kind(_ raw: String) throws -> AffectedResultKind {
        try XCTUnwrap(AffectedResultKind(rawValue: raw), "the kind \(raw)")
    }

    func testTheImportRowNamesItsKindBuildsFixAndWords() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == importRowID }, importRowID)
        XCTAssertEqual(row.kinds, [try kind("primerSchemeImportCounts")])
        XCTAssertEqual(row.firstBuild, 1806, "the first build that recorded a primer scheme import's counts")
        XCTAssertEqual(row.lastBuild, 15288, "Preview 2026.11.23 lacks cad917aac")
        XCTAssertEqual(row.fixCommit, "cad917aac", "lane CRLF2's fix")
        XCTAssertEqual(AffectedResults.fixCommitBuilds["cad917aac"], 17142)
        XCTAssertEqual(row.sentence, "The version that imported this primer scheme read its BED file, saved on Windows or with old "
            + "Mac line ends, as one line, so the primer and amplicon counts shown here are too low.")
        XCTAssertEqual(row.whatToDo, "The scheme's BED file is complete, so import it again with this version, which counts "
            + "every primer.")
    }

    // MARK: - Row C, VIRALRECON-PRIMER-BED-CR

    private let viralReconRowID = "VIRALRECON-PRIMER-BED-CR"

    /// The record of a Viral Recon run made by `app` that names the primer BED it staged at `inputs/primers/primers.bed`
    /// (`ViralReconPrimerStager.swift:36-37`, slot `primer_bed`) with `bed` as its bytes, or no file when `bed` is nil.
    private func viralReconRun(staged bed: String?, app: String = "Lungfish 2026.11.23 (15288)") throws -> ProvenanceEnvelope {
        let primers = root.appendingPathComponent("run-\(UUID().uuidString)/inputs/primers", isDirectory: true)
        try FileManager.default.createDirectory(at: primers, withIntermediateDirectories: true)
        let staged = primers.appendingPathComponent("primers.bed")
        if let bed { try Data(bed.utf8).write(to: staged) }
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = "nf-core/viralrecon"
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.files = [ProvenanceFileDescriptor(
            path: staged.path, checksumSHA256: String(repeating: "a", count: 64), fileSize: 12, format: .bed, role: .input
        )]
        return envelope
    }

    private func twoPrimers(_ end: String) -> String {
        "MN908947.3\t30\t54\tnCoV_1_LEFT\t1\t+" + end + "MN908947.3\t385\t410\tnCoV_1_RIGHT\t1\t-" + end
    }

    /// The rows a Viral Recon result shows, whose Inspector kind is the tool's (`ProvenanceInspectorViewModel+Affected.swift:95`).
    private func shownOnViralRecon(_ envelope: ProvenanceEnvelope) -> [String] {
        AffectedResults.rows(for: envelope, kind: .viralRecon).map(\.backlogID)
    }

    func testTheViralReconRowNamesItsKindBuildsFixAndWords() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == viralReconRowID }, viralReconRowID)
        XCTAssertEqual(row.kinds, [try kind("viralReconPrimerBEDWithCR")])
        XCTAssertEqual(row.firstBuild, 1618, "the first build that staged a primer BED for Viral Recon")
        XCTAssertEqual(row.lastBuild, 15288, "Preview 2026.11.23 lacks fff8d801f and 16e28b355")
        XCTAssertEqual(row.fixCommit, "fff8d801f", "lane PIV's fix, the last of the two lanes")
        XCTAssertEqual(AffectedResults.fixCommitBuilds["fff8d801f"], 17150)
        XCTAssertEqual(row.sentence, "If this run's primer scheme came from a BED file saved with old Mac line ends, the version "
            + "that ran it had Viral Recon trim only the first primer, and a BED file saved on Windows could do the same or give "
            + "Viral Recon a primer FASTA with only the first primer, so the other primers stayed on the reads behind the "
            + "variant calls, the consensus or the assembly.")
        XCTAssertEqual(row.whatToDo, "If so, run Viral Recon again with this version, which passes every primer.")
    }

    func testAStagedPrimerBEDWithACarriageReturnOrNoneShowsTheRow() throws {
        for app in ["Lungfish 2026.11.23 (15288)", "Lungfish 2026.11.21 (15190)"] {
            let lf = shownOnViralRecon(try viralReconRun(staged: twoPrimers("\n"), app: app))
            XCTAssertFalse(lf.contains(viralReconRowID), app)
            XCTAssertEqual(shownOnViralRecon(try viralReconRun(staged: twoPrimers("\r"), app: app)), lf + [viralReconRowID], "lone CR, \(app)")
            XCTAssertEqual(shownOnViralRecon(try viralReconRun(staged: twoPrimers("\r\n"), app: app)), lf + [viralReconRowID], "CRLF, \(app)")
            XCTAssertEqual(shownOnViralRecon(try viralReconRun(staged: nil, app: app)), lf + [viralReconRowID], "gone, \(app)")
        }
    }

    func testAnLFStagedBEDOrNoStagedBEDShowsNoNewRow() throws {
        XCTAssertEqual(shownOnViralRecon(try viralReconRun(staged: twoPrimers("\n"))), [], "LF ends")
        var noPrimers = try viralReconRun(staged: twoPrimers("\r"))
        noPrimers.files = []
        XCTAssertEqual(shownOnViralRecon(noPrimers), [], "a run that names no staged primer BED")
        XCTAssertEqual(shownOnViralRecon(try viralReconRun(staged: twoPrimers("\r"), app: "Lungfish dev")), [], "no build number")
    }

    func testTheOlderViralReconRowsStayAsTheyAre() throws {
        let app = "Lungfish 2026.11.11 (13672)"
        let older = shownOnViralRecon(try viralReconRun(staged: twoPrimers("\n"), app: app))
        XCTAssertFalse(older.isEmpty, "build 13672 holds older Viral Recon rows")
        XCTAssertEqual(shownOnViralRecon(try viralReconRun(staged: twoPrimers("\r"), app: app)), older + [viralReconRowID])
        for row in AffectedResults.rows where row.kinds.contains(.viralRecon) {
            XCTAssertFalse(row.kinds.contains { $0.rawValue == "viralReconPrimerBEDWithCR" }, row.backlogID)
        }
    }

    func testNoAFF6RowShowsOnTheGenotypingFluidigmOrDemultiplexKinds() throws {
        let envelope = try viralReconRun(staged: twoPrimers("\r"))
        let kinds: [AffectedResultKind] = [
            .genotypeCheckpointReuse, .ontFluidigmSampleSplit, .fastqDemultiplex, .fastqDemultiplexExactBareNames,
            .fastqDemultiplexExactBareFluidigm, .annotationTrackImport, .variantCalls,
        ]
        for kind in kinds {
            let shown = AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
            XCTAssertFalse(shown.contains(viralReconRowID) || shown.contains(importRowID), "\(kind)")
        }
    }
}
