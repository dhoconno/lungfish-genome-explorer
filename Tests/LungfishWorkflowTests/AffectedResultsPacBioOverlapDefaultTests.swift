// AffectedResultsPacBioOverlapDefaultTests.swift - The affected row of a PacBio demultiplexing run at the overlap of 3
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Lane PBOV (ruling PRB5-A item 3, panel P5 row P4), DEMUX-PACBIO-FULL-CONSTRUCT-OVERLAP-3. Up to 15288 `fastq demultiplex`
/// without `--overlap`, and so the dialog with Min Overlap blank, searched a PacBio kit at 3. A kit that searches the whole
/// construct then put reads with no barcode in samples, and some reads in the wrong sample. The row reuses the test of the
/// ONT row (`AffectedResultsONTOverlapDefaultTests`) for PacBio kits that search the whole construct.
final class AffectedResultsPacBioOverlapDefaultTests: XCTestCase {
    private let rowID = "DEMUX-PACBIO-FULL-CONSTRUCT-OVERLAP-3"
    private let fixCommit = "a5e2c7e32"

    private func demux(
        kit: String = "m13-universal-primers", overlap: Int? = 3, argv extra: [String] = [], engine: String? = nil,
        app: String = "Lungfish 2026.11.23 (15288)"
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

    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    func testTheRowNamesItsKindBuildsFixAndWords() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == rowID }, rowID)
        XCTAssertEqual(row.kinds.map(\.rawValue), ["fastqDemultiplexPacBioOverlapThree"])
        XCTAssertEqual(row.firstBuild, 354, "4de448dfa set the default of 3, as for the ONT row")
        XCTAssertEqual(row.lastBuild, 15288, "Preview 2026.11.23 searched a PacBio kit at 3")
        XCTAssertEqual(row.fixCommit, fixCommit, "lane PBOV")
        XCTAssertEqual(AffectedResults.fixCommitBuilds[fixCommit], 17299, "git rev-list --count a5e2c7e32 on the lane")
        XCTAssertEqual(row.sentence, "If this run used a PacBio kit that searches the whole barcode construct, such as M13 "
            + "Universal Primers or a custom single-end or symmetric PacBio kit, and did not set Min Overlap, the version that "
            + "ran it searched at 3 bases, so reads with no barcode could go into samples, and some reads could go into the "
            + "wrong sample.")
        XCTAssertEqual(row.whatToDo, "Set Min Overlap to 12, or pass --overlap 12, and run it again.")
    }

    /// A PacBio record from 15288 with no `--overlap` shows the row.
    func testAPacBioRunWithNoOverlapShowsTheRow() {
        XCTAssertTrue(shown(demux()).contains(rowID), "M13 Universal Primers, no --overlap")
        XCTAssertTrue(shown(demux(overlap: nil)).contains(rowID), "an older record that names no overlap ran at 3")
        XCTAssertTrue(shown(demux(engine: "cutadapt")).contains(rowID), "Cutadapt by name")
        XCTAssertFalse(shown(demux()).contains("DEMUX-CLI-OVERLAP-DEFAULT-VS-DIALOG"), "the ONT row names ONT kits only")
    }

    /// One with `--overlap` does not, nor another kit, engine or build.
    func testATypedOverlapAnotherKitEngineOrBuildShowsNone() throws {
        XCTAssertFalse(shown(demux(argv: ["--overlap", "3"])).contains(rowID), "a typed --overlap 3")
        XCTAssertFalse(shown(demux(argv: ["--overlap=3"])).contains(rowID), "a typed --overlap=3")
        XCTAssertFalse(shown(demux(overlap: 14, argv: ["--overlap", "14"])).contains(rowID), "this version's record")
        XCTAssertFalse(shown(demux(kit: "pacbio-sequel-16-v3")).contains(rowID), "a combinatorial PacBio kit")
        let fluidigm = try XCTUnwrap(BarcodeKitRegistry.builtinKits().first { $0.kitType == .fluidigmAccessArray })
        XCTAssertFalse(shown(demux(kit: fluidigm.id)).contains(rowID), "Fluidigm Access Array keeps 3")
        XCTAssertFalse(shown(demux(kit: "truseq-single-a")).contains(rowID), "an Illumina kit keeps 3")
        XCTAssertFalse(shown(demux(kit: "ont-nbd114")).contains(rowID), "an ONT kit has its own row")
        XCTAssertFalse(shown(demux(engine: DemultiplexEngine.exactBareBarcode.rawValue)).contains(rowID), "exact-bare")
        XCTAssertFalse(shown(demux(app: "Lungfish 2026.12.1 (99999)")).contains(rowID), "a build after lastBuild and the fix")
        var plan = demux()
        plan.options = ProvenanceOptions(explicit: ["kit": .string("/p/Reads demux plan 0123456789ab.csv"), "overlap": .integer(3)])
        XCTAssertFalse(shown(plan).contains(rowID), "a plan passes the platform's overlap")
    }
}
