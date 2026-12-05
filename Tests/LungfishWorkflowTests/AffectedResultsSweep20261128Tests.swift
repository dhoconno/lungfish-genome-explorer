// AffectedResultsSweep20261128Tests.swift - The affected row of the nf-core staging fix of the sweep of 2026-11-28
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishWorkflow

/// Lane L11 of the sweep of 2026-11-28 (`docs/contracts/SCOPE-AND-DELIVERY.md`, Affected results). BIO rated
/// NFCORE-STAGED-COPY-CASE-ONLY-CLASH S1 (L8-BIO). From 8ce9b923e (build 4367), which first staged a Viral Recon run's
/// inputs under names that kept their case, to Stable 2026.11.21 (15190), two inputs whose names differ only in capital
/// letters were one copy on a Mac volume, so the run read one file's bytes for both. `lungfish workflow run` runs
/// nf-core/viralrecon alone, so the result is a Viral Recon result. The tests read the table by backlog id, so they build at
/// the lane's base, where the row does not exist.
final class AffectedResultsSweep20261128Tests: XCTestCase {
    private static let nfCoreID = "NFCORE-STAGED-COPY-CASE-ONLY-CLASH"

    /// The record `lungfish workflow run nf-core/viralrecon` writes at the root of its run bundle
    /// (`RunSubcommand+NFCore.swift:678-685`), named for the build `appVersion`.
    private func viralReconRecord(_ appVersion: String) -> ProvenanceEnvelope {
        var record = ProvenanceEnvelope.fixture(
            workflowName: "Viral Recon", toolName: "nf-core-viralrecon",
            argv: ["lungfish-cli", "workflow", "run", "nf-core/viralrecon", "--input", "/Project/samplesheet.csv"]
        )
        record.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: appVersion)
        return record
    }

    /// Whether the Viral Recon result whose record names `appVersion` shows the row, as the Inspector and the strip ask.
    private func shows(_ appVersion: String) -> Bool {
        AffectedResults.rows(for: viralReconRecord(appVersion), kind: .viralRecon).contains { $0.backlogID == Self.nfCoreID }
    }

    func testTheNFCoreRowNamesItsKindBuildsAndFix() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == Self.nfCoreID })
        XCTAssertEqual(row.kinds, [.viralRecon])
        XCTAssertEqual(row.firstBuild, 4367, "8ce9b923e, the first staging of nf-core inputs")
        XCTAssertEqual(row.lastBuild, 15190, "Stable 2026.11.21 is the newest build without the fix")
        XCTAssertEqual(row.fixCommit, "d8f74d7f6", "L8's fix as it landed")
        XCTAssertTrue(row.sentence.hasPrefix("If two input files"), "the record cannot show which names clashed")
    }

    func testAViralReconRecordOfStable20261121ShowsTheRowAndALaterBuildDoesNot() {
        XCTAssertTrue(shows("Lungfish 2026.11.21 (15190)"), "Stable 2026.11.21")
        XCTAssertTrue(shows("Lungfish 2026.11.20 (15188)"), "Preview 2026.11.20")
        XCTAssertTrue(shows("Lungfish 2026.11.17 (14707)"), "Preview 2026.11.17")
        XCTAssertTrue(shows("Lungfish 2026.9.6 (4441)"), "2026.9.6, the first release that staged inputs")
        XCTAssertFalse(shows("Lungfish 2026.9.4 (4362)"), "a build before the staging")
        XCTAssertFalse(shows("Lungfish 2026.11.22 (15211)"), "a build that holds the fix")
        func held(_ build: Int) -> Bool {
            AffectedResults.rows(forAppVersion: "Lungfish 2026.11.21 (\(build))", kind: .viralRecon)
                .contains { $0.backlogID == Self.nfCoreID }
        }
        XCTAssertTrue(held(15190))
        XCTAssertFalse(held(15191), "the first build after Stable 2026.11.21")
    }

    func testOnlyAViralReconResultShowsTheNFCoreRow() {
        for kind in AffectedResultKind.allCases where kind != .viralRecon {
            let ids = AffectedResults.rows(forAppVersion: "Lungfish 2026.11.21 (15190)", kind: kind).map(\.backlogID)
            XCTAssertFalse(ids.contains(Self.nfCoreID), "\(kind)")
        }
    }

    func testTheVersionsOf2026Point11Point17To23NameTheBuildsOfTheirTags() {
        // Each build is the commit count of the release's tag (`git rev-list --count v<version>`).
        XCTAssertEqual(AffectedResults.builds(ofVersion: "2026.11.17"), 14224...14707)
        XCTAssertEqual(AffectedResults.builds(ofVersion: "2026.11.18"), 14708...14772)
        XCTAssertEqual(AffectedResults.builds(ofVersion: "2026.11.19"), 14773...15171)
        XCTAssertEqual(AffectedResults.builds(ofVersion: "2026.11.20"), 15172...15188)
        XCTAssertEqual(AffectedResults.builds(ofVersion: "2026.11.21"), 15189...15190)
        XCTAssertEqual(AffectedResults.builds(ofVersion: "2026.11.22"), 15191...15276, "Preview 2026.11.22")
        XCTAssertEqual(AffectedResults.builds(ofVersion: "2026.11.23"), 15277...15288, "Preview 2026.11.23")
        XCTAssertEqual(AffectedResults.builds(ofVersion: "2026.11.24"), 15289...17377, "Preview 2026.11.24")
        XCTAssertNil(AffectedResults.builds(ofVersion: "2026.11.25"), "newer than every published release")
    }

    func testAViralReconRecordOfPreview20261122NamesItsBuildAndHoldsTheFix() {
        XCTAssertFalse(shows("Lungfish 2026.11.22 (15276)"), "Preview 2026.11.22 holds d8f74d7f6 (build 15210)")
        XCTAssertFalse(shows("Lungfish 2026.11.23 (15288)"), "Preview 2026.11.23")
        XCTAssertEqual(AffectedResults.builds(of: viralReconRecord("Lungfish 2026.11.22 (15276)")), 15276...15276)
    }
}
