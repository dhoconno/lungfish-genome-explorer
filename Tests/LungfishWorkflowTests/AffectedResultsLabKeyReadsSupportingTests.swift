// AffectedResultsLabKeyReadsSupportingTests.swift - The affected row of a LabKey export's reads_supporting column
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishWorkflow

/// Lane LKRS, LABKEY-READS-SUPPORTING-SUBSTRING (S1, BIO, ruling PRB5-D). From 29eb6b299 (2214) to 15288,
/// `lungfish genotype export-labkey` summed the reads of every call of the sample, at every locus, whose genotype string
/// held the haplotype name as a substring, so `reads_supporting` in `haplotype_calls.csv` read 0 or added reads from other
/// loci on real data. The export writes its record in the folder it writes, under the root `genotype.export.labkey`
/// (`GenotypeExportLabKeySubcommandTests.testExportCommandWritesProvenanceForLabKeyOutputs`). Every such export of those
/// builds holds the fault, so the words do not start with "If".
final class AffectedResultsLabKeyReadsSupportingTests: XCTestCase {
    private let rowID = "LABKEY-READS-SUPPORTING-SUBSTRING"

    private func labKeyExport(app: String = "Lungfish 2026.11.23 (15288)") -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = "genotype.export.labkey"
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.argv = ["lungfish-cli", "genotype", "export-labkey", "--bundle", "/p/run.lungfishgenotype",
                         "--output-dir", "/p/labkey"]
        return envelope
    }

    /// The rows `envelope` shows under the kind its record names, as the Inspector reads a folder's record.
    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    func testTheRowNamesItsKindBuildsFixAndWords() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == rowID }, rowID)
        XCTAssertEqual(row.kinds.map(\.rawValue), ["genotypeLabKeyExport"])
        XCTAssertEqual(row.firstBuild, 2214, "29eb6b299 brought readsSupporting in")
        XCTAssertEqual(row.lastBuild, 15288, "Preview 2026.11.23 lacks the fix")
        XCTAssertEqual(row.fixCommit, "2d979e69e", "lane LKRS, the B1 fold")
        XCTAssertEqual(AffectedResults.fixCommitBuilds["2d979e69e"], 17304)
        XCTAssertEqual(row.sentence, "The reads_supporting column of haplotype_calls.csv in this export is wrong, since the "
            + "version that wrote it added reads from other loci or wrote 0 when the definition's haplotype names differ from "
            + "the reference headers, though the called haplotypes are right.")
        XCTAssertEqual(row.whatToDo, "Export again with this version.")
    }

    func testALabKeyExportOf15288ShowsTheRow() {
        XCTAssertEqual(AffectedResults.kind(of: labKeyExport())?.rawValue, "genotypeLabKeyExport")
        XCTAssertTrue(shown(labKeyExport()).contains(rowID), "an export of Preview 2026.11.23")
        XCTAssertTrue(shown(labKeyExport(app: "Lungfish 2026.11.21 (15190)")).contains(rowID), "an export of Stable 2026.11.21")
    }

    func testAnExportAfterLastBuildOrAnotherRecordShowsNone() {
        XCTAssertFalse(shown(labKeyExport(app: "Lungfish 2026.12.1 (99999)")).contains(rowID),
                       "a build after lastBuild and after the fix")
        var excel = labKeyExport()
        excel.workflowName = "genotype.export.xlsx"
        XCTAssertFalse(shown(excel).contains(rowID), "another genotype export")
    }
}
