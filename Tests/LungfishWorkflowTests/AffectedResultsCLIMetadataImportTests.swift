// AffectedResultsCLIMetadataImportTests.swift - The affected row of a CLI metadata import that replaced a run record
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishWorkflow

/// Lane X1-6A (review X1-6 R2, md:19 IMPORT-METADATA-CLI-OVERWRITES-RUN-RECORD). From 2354e122b on,
/// `lungfish-cli import metadata --bundle` wrote its own `Sample metadata import` record over the result's run record.
/// RECORDS fixed the app's import from build 14224, so TWELVES-IMPORT-REPLACES-RUN-RECORD and
/// RECORDS-AFFECTED-OTHER-RESULT-TYPES end at 14223, and a CLI import from 14224 on showed no row. X1-6's f5a226bc0 joins
/// the CLI's import too, and no tag holds it, so the row runs from 14224 to Preview 2026.11.23 (15288). The CLI's record
/// starts its argv with `lungfish-cli import metadata` (`MetadataSubcommand.swift:146-159`), and the app's with the app's
/// name and `import-sample-metadata` (`SampleMetadataBundleImportService.swift:76-82`).
///
/// The new kind is read by raw value, so the tests build where it does not exist yet.
final class AffectedResultsCLIMetadataImportTests: XCTestCase {
    static let id = "IMPORT-METADATA-CLI-OVERWRITES-RUN-RECORD"
    static let cliKind = "cliMetadataImportReplacedRunRecord"
    /// The rows of a record a metadata import replaced up to 14223, which a CLI record from 14224 on must not show beside this one.
    static let olderReplacedIDs = ["TWELVES-IMPORT-REPLACES-RUN-RECORD", "RECORDS-AFFECTED-OTHER-RESULT-TYPES"]
    /// The results whose run record a metadata import replaced: the 12S kind the Inspector names
    /// (`ProvenanceInspectorViewModel+Affected.swift:38-40`) and ``AffectedResults/kindsWhoseRunRecordAnImportReplaced``.
    static let resultKinds: [AffectedResultKind] = [.twelveSRunRecordReplaced, .taxTriage, .esViritu, .kraken2, .naoMgs, .nvd]

    /// The record `lungfish-cli import metadata --quiet <sheet> --bundle <result>` wrote in a result, as the freeze of
    /// `MetadataImportCLIKeepsRunRecordTests.testFreezeTheImportsOwnRecordInAResultThatHasNone` pins it.
    static func cliRecord(_ appVersion: String) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture(
            workflowName: "Sample metadata import", toolName: "lungfish-cli",
            argv: ["lungfish-cli", "import", "metadata", "--quiet", "/Data/sheet.csv", "--bundle",
                   "/Project/Analyses/esviritu-2026-11-20"]
        )
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: appVersion)
        return envelope
    }

    private func ids(_ envelope: ProvenanceEnvelope, _ kind: AffectedResultKind) -> [String] {
        AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    func testTheRowNamesTheCLIKindBuildsFixAndWords() throws {
        let kind = try XCTUnwrap(AffectedResultKind(rawValue: Self.cliKind), "the kind \(Self.cliKind)")
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == Self.id }, Self.id)
        XCTAssertEqual(row.kinds, [kind])
        XCTAssertEqual(row.firstBuild, 14224, "the rows of the app's import end at 14223 (AffectedResults+S1Sweep.swift:127,140)")
        XCTAssertEqual(row.lastBuild, 15288, "Preview 2026.11.23 is the newest published build, and no tag holds f5a226bc0")
        XCTAssertEqual(row.fixCommit, "f5a226bc0", "X1-6's fix")
        XCTAssertFalse(row.holds(build: 14223), "the two older rows hold 14223 and before")
        XCTAssertTrue(row.holds(build: 14224))
        XCTAssertTrue(row.holds(build: 15288), "Preview 2026.11.23, the newest published build")
        XCTAssertFalse(row.holds(build: 15289), "a build after it holds X1-6's fix")
        XCTAssertEqual(
            row.sentence,
            "A sample metadata import by lungfish-cli may have replaced the record of the run that made this result, so "
                + "its command, times and tool versions are gone."
        )
        XCTAssertEqual(
            row.whatToDo,
            "Run the analysis again, or import the original NAO-MGS or NVD results again, then import the metadata with "
                + "this version."
        )
    }

    /// Each result a CLI import from 14370 to 15288 replaced the record of shows this row and no older row of a replaced
    /// record, so the result shows one sentence about it (review X1-6 R2, the second shape). A candidate from 14224 to
    /// 14369 lacks cc18a4e12 (build 14370) too, so it shows this row beside the older rows, which name the same loss: a
    /// doubled line on an unpublished build (S4, accepted by ruling X3-2-decide Q1).
    func testACLIImportFrom14224To15288ShowsThisRowOnEachResultWhoseRecordItReplaced() {
        let versions = [
            "Lungfish 2026.11.17 (14370)", "Lungfish 2026.11.17 (14707)", "Lungfish 2026.11.21 (15190)",
            "Lungfish 2026.11.23 (15288)",
        ]
        for version in versions {
            for kind in Self.resultKinds {
                let shown = ids(Self.cliRecord(version), kind)
                XCTAssertTrue(shown.contains(Self.id), "\(version) \(kind)")
                XCTAssertFalse(shown.contains { Self.olderReplacedIDs.contains($0) }, "\(version) \(kind) shows one sentence")
            }
        }
        for kind in Self.resultKinds {
            XCTAssertTrue(ids(Self.cliRecord("Lungfish 2026.11.17 (14224)"), kind).contains(Self.id), "14224 \(kind)")
        }
    }
}
