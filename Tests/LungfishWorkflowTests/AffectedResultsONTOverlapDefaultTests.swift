// AffectedResultsONTOverlapDefaultTests.swift - The affected row of an ONT demultiplexing run at the overlap of 3
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Lane AFF7 row D (lane W3C-2 row 1, which read red, ruling BIO-D Q6), DEMUX-CLI-OVERLAP-DEFAULT-VS-DIALOG. From 354 to 15288
/// `fastq demultiplex` without `--overlap` searched every kit at 3, so an ONT kit put reads with a chance 3-base match in a
/// sample. Old records name the overlap that ran in the `overlap` option, so the row shows on a Cutadapt run that no plan
/// started, with an ONT kit other than Fluidigm Access Array, at an overlap of 3, the kits lane W3C-2's fix moved to 20.
final class AffectedResultsONTOverlapDefaultTests: XCTestCase {
    private let rowID = "DEMUX-CLI-OVERLAP-DEFAULT-VS-DIALOG"

    private func demux(
        kit: String = "ont-nbd114", overlap: Int? = 3, argv extra: [String] = [], engine: String? = nil,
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
        XCTAssertEqual(row.kinds.map(\.rawValue), ["fastqDemultiplexONTOverlapThree"])
        XCTAssertEqual(row.firstBuild, 354, "4de448dfa set the default of 3")
        XCTAssertEqual(row.lastBuild, 15288, "Preview 2026.11.23 lacks 8df5d5e77")
        XCTAssertEqual(row.fixCommit, "8df5d5e77", "lane W3C-2 row 1")
        XCTAssertEqual(AffectedResults.fixCommitBuilds["8df5d5e77"], 17142)
        XCTAssertEqual(row.sentence, "If this run used an ONT kit and did not set Min Overlap, the version that ran it searched "
            + "barcodes at an overlap of 3 bases, so reads with a chance 3-base match could be put in a sample, most often into the kit's first "
            + "barcode.")
        XCTAssertEqual(row.whatToDo, "If so, run Demultiplex Barcodes again with this version, which searches at the kit's own "
            + "overlap, and redo what was made from its sample files.")
    }

    func testAnONTRunAtTheOverlapOf3ShowsTheRow() {
        XCTAssertTrue(shown(demux()).contains(rowID), "native barcoding, no --overlap")
        XCTAssertTrue(shown(demux(kit: "ont-rbk114-24")).contains(rowID), "rapid barcoding")
        XCTAssertTrue(shown(demux(overlap: nil)).contains(rowID), "an older record that names no overlap ran at 3")
        XCTAssertTrue(shown(demux(engine: "cutadapt")).contains(rowID), "Cutadapt by name")
    }

    /// Review W3C-2 SF2: only a run with no typed `--overlap`, which this version searches at 20. Older commands never wrote
    /// `--overlap 3`, so a command that holds `--overlap` set it.
    func testAnotherOverlapKitEngineOrBuildShowsNone() throws {
        XCTAssertFalse(shown(demux(argv: ["--overlap", "3"])).contains(rowID), "a typed --overlap 3 still runs at 3")
        XCTAssertFalse(shown(demux(argv: ["--overlap=3"])).contains(rowID), "the one-word form")
        XCTAssertFalse(shown(demux(overlap: 20, argv: ["--overlap", "20"])).contains(rowID), "--overlap 20")
        XCTAssertFalse(shown(demux(overlap: nil, argv: ["--overlap", "12"])).contains(rowID), "--overlap 12 in the command only")
        XCTAssertFalse(shown(demux(kit: "truseq-single-a")).contains(rowID), "an Illumina kit keeps 3")
        let fluidigm = try XCTUnwrap(BarcodeKitRegistry.builtinKits().first { $0.kitType == .fluidigmAccessArray })
        XCTAssertFalse(shown(demux(kit: fluidigm.id)).contains(rowID), "Fluidigm Access Array keeps 3")
        XCTAssertFalse(shown(demux(engine: DemultiplexEngine.exactBareBarcode.rawValue)).contains(rowID), "exact-bare")
        XCTAssertFalse(shown(demux(app: "Lungfish 2026.12.1 (99999)")).contains(rowID), "a build after lastBuild and the fix")
        var plan = demux()
        plan.options = ProvenanceOptions(explicit: ["kit": .string("/p/Reads demux plan 0123456789ab.csv"), "overlap": .integer(3)])
        XCTAssertFalse(shown(plan).contains(rowID), "a plan passes the platform's overlap")
    }
}
